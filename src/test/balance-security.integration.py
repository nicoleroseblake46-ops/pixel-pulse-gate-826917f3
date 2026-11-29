"""Live customer authorization regressions; run after lovable auth-session --create-test-user.

Uses only the disposable test account. A test deposit is removed when the test
account expires. No real payment is sent, approved, or credited.
The default run checks customer restrictions. Run AdminBalanceSecurityTests
explicitly only after temporarily granting admin to that same disposable user;
remove the temporary role and test payments afterwards.
"""
import unittest

from playwright.async_api import async_playwright
from lovable_playwright_defaults import signed_in_context


class BalanceSecurityTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.playwright = await async_playwright().start()
        self.browser = await self.playwright.chromium.launch(headless=True)
        self.context = await signed_in_context(self.browser)
        self.page = await self.context.new_page()
        await self.page.goto("http://localhost:8080/profile", wait_until="domcontentloaded")
        await self.page.get_by_role("button", name="Save changes").wait_for(timeout=30000)
        self.identity = await self.page.evaluate("""async () => {
          const {supabase} = await import('/src/integrations/supabase/client.ts');
          const {data} = await supabase.auth.getSession();
          if (!data.session) throw new Error('Customer sign-in required');
          const {data: profile, error} = await supabase.from('profiles').select('balance,username').eq('id',data.session.user.id).single();
          if (error) throw new Error('Profile read failed');
          return {id:data.session.user.id,balance:Number(profile.balance),username:profile.username};
        }""")

    async def asyncTearDown(self):
        await self.browser.close()
        await self.playwright.stop()

    async def call(self, expression, args=None):
        return await self.page.evaluate("""async (args) => {
          const {supabase} = await import('/src/integrations/supabase/client.ts');
          const result = await (EXPRESSION);
          return {data:result.data,code:result.error?.code,error:!!result.error};
        }""".replace("EXPRESSION", expression), args)

    async def assert_unchanged(self):
        result = await self.call("supabase.from('profiles').select('balance').eq('id',args).single()", self.identity['id'])
        self.assertFalse(result['error'])
        self.assertEqual(float(result['data']['balance']), self.identity['balance'])

    async def test_customer_cannot_set_own_balance_to_one_million(self):
        result = await self.call("supabase.from('profiles').update({balance:1000000}).eq('id',args)", self.identity['id'])
        self.assertTrue(result['error'])
        self.assertEqual(result['code'], '42501')
        await self.assert_unchanged()

    async def test_customer_cannot_create_funded_profile(self):
        result = await self.call("supabase.from('profiles').insert({id:args,balance:1000000})", self.identity['id'])
        self.assertTrue(result['error'])
        self.assertEqual(result['code'], '42501')
        await self.assert_unchanged()

    async def test_customer_cannot_remove_own_ban(self):
        result = await self.call("supabase.from('profiles').update({banned_at:null}).eq('id',args)", self.identity['id'])
        self.assertTrue(result['error'])
        self.assertEqual(result['code'], '42501')

    async def test_customer_cannot_claim_unverified_checker_refund(self):
        result = await self.call("supabase.rpc('refund_checker_fee',{_count:1000000,_price_per_check:1})")
        self.assertTrue(result['error'])
        self.assertEqual(result['code'], '42501')
        await self.assert_unchanged()

    async def test_customer_cannot_claim_automatic_order_refund(self):
        result = await self.call("supabase.rpc('auto_refund_dead_card',{_payment_id:args})", self.identity['id'])
        self.assertTrue(result['error'])
        self.assertEqual(result['code'], '42501')
        await self.assert_unchanged()

    async def test_customer_cannot_use_admin_adjustment(self):
        result = await self.call("supabase.rpc('admin_adjust_balance',{_user_id:args,_amount:1000000,_note:'security test'})", self.identity['id'])
        self.assertTrue(result['error'])
        await self.assert_unchanged()

    async def test_customer_cannot_approve_deposit(self):
        for function in ['approve_payment', 'confirm_payment']:
            with self.subTest(function=function):
                result = await self.call("supabase.rpc(args.function,{_payment_id:args.id})", {'function': function, 'id': self.identity['id']})
                self.assertTrue(result['error'])
        await self.assert_unchanged()

    async def test_forged_deposit_cannot_authorize_credit_or_refund(self):
        result = await self.call("""supabase.from('payments').insert({
          user_id:args,coin:'BTC',amount:100,bonus_amount:1000000,total_credit:1000000,
          wallet_address:'SECURITY_TEST_NO_FUNDS_SENT',status:'pending',cart_total:1,
          refund_status:'approved',metadata:{auto_deducted:1,admin_id:args}
        }).select('id,status,bonus_amount,total_credit,refund_status,metadata').single()""", self.identity['id'])
        self.assertFalse(result['error'])
        payment = result['data']
        self.assertEqual(payment['status'], 'pending')
        self.assertEqual(float(payment['bonus_amount']), 8)
        self.assertEqual(float(payment['total_credit']), 108)
        self.assertIsNone(payment['refund_status'])
        self.assertNotIn('auto_deducted', payment['metadata'])
        refund = await self.call("supabase.rpc('request_refund',{_payment_id:args,_reason:'security test'})", payment['id'])
        self.assertTrue(refund['error'])
        await self.assert_unchanged()

    async def test_username_save_still_reads_back_through_profile(self):
        username = 'security_' + self.identity['id'][:8]
        field = self.page.locator('input').first
        await field.fill(username)
        await self.page.get_by_role('button', name='Save changes').click()
        await self.page.get_by_text('Profile updated', exact=True).wait_for()
        await self.page.reload(wait_until='domcontentloaded')
        await self.page.get_by_role('button', name='Save changes').wait_for()
        await self.page.wait_for_function("name => document.querySelector('input')?.value === name", arg=username)
        self.assertEqual(await self.page.locator('input').first.input_value(), username)


class AdminBalanceSecurityTests(unittest.IsolatedAsyncioTestCase):
    """Run explicitly after temporarily granting admin to the disposable user."""

    async def test_authorized_credit_and_deposit_approval_are_once_only(self):
        async with async_playwright() as playwright:
            browser = await playwright.chromium.launch(headless=True)
            context = await signed_in_context(browser)
            page = await context.new_page()
            await page.goto('http://localhost:8080/profile', wait_until='domcontentloaded')
            await page.get_by_role('button', name='Save changes').wait_for()
            result = await page.evaluate("""async () => {
              const {supabase} = await import('/src/integrations/supabase/client.ts');
              const {data:{session}} = await supabase.auth.getSession();
              if (!session) throw new Error('Test sign-in missing');
              const id = session.user.id;
              const read = async () => {
                const {data,error} = await supabase.from('profiles').select('balance').eq('id',id).single();
                if (error) throw new Error('Balance read failed');
                return Number(data.balance);
              };
              const rpc = async (name,args) => {
                const {error} = await supabase.rpc(name,args);
                if (error) throw new Error(name + ' rejected');
              };
              const original = await read();
              await rpc('admin_adjust_balance',{_user_id:id,_amount:1,_note:'Disposable security test'});
              const adjusted = await read();
              await rpc('admin_adjust_balance',{_user_id:id,_amount:-1,_note:'Undo disposable security test'});
              const {data:payment,error} = await supabase.from('payments').insert({user_id:id,coin:'BTC',amount:20,wallet_address:'SECURITY_TEST_NO_FUNDS_SENT',status:'pending'}).select('id').single();
              if (error) throw new Error('Test deposit failed');
              await rpc('approve_payment',{_payment_id:payment.id});
              const once = await read();
              await rpc('approve_payment',{_payment_id:payment.id});
              const twice = await read();
              await rpc('admin_adjust_balance',{_user_id:id,_amount:-20,_note:'Undo disposable approval test'});
              return {original,adjusted,once,twice,restored:await read()};
            }""")
            self.assertEqual(result['adjusted'], result['original'] + 1)
            self.assertEqual(result['once'], result['original'] + 20)
            self.assertEqual(result['twice'], result['once'])
            self.assertEqual(result['restored'], result['original'])
            await page.reload(wait_until='domcontentloaded')
            await page.get_by_role('button', name='Save changes').wait_for()
            await page.screenshot(path='/tmp/browser/balance-security/profile.png')
            await browser.close()


if __name__ == '__main__':
    unittest.main(defaultTest='BalanceSecurityTests', verbosity=2)