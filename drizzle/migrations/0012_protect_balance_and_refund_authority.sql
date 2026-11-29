REVOKE ALL ON public.profiles FROM anon;
REVOKE INSERT, UPDATE ON public.profiles FROM authenticated;
REVOKE INSERT (id, username, avatar_url, created_at, balance, banned_at), UPDATE (id, username, avatar_url, created_at, balance, banned_at) ON public.profiles FROM authenticated;
GRANT SELECT ON public.profiles TO authenticated;
GRANT UPDATE (username, avatar_url) ON public.profiles TO authenticated;
GRANT ALL ON public.profiles TO service_role;

CREATE OR REPLACE FUNCTION public.guard_profile_financial_fields()
RETURNS trigger LANGUAGE plpgsql SET search_path = public AS $$
BEGIN
  IF current_user NOT IN ('postgres', 'service_role') AND (
    NEW.balance IS DISTINCT FROM OLD.balance OR NEW.banned_at IS DISTINCT FROM OLD.banned_at OR
    NEW.id IS DISTINCT FROM OLD.id OR NEW.created_at IS DISTINCT FROM OLD.created_at
  ) THEN RAISE EXCEPTION 'Protected account fields cannot be changed directly' USING ERRCODE = '42501'; END IF;
  RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION public.guard_profile_financial_fields() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER guard_profile_financial_fields BEFORE UPDATE ON public.profiles FOR EACH ROW EXECUTE FUNCTION public.guard_profile_financial_fields();

CREATE OR REPLACE FUNCTION public.prepare_pending_payment()
RETURNS trigger LANGUAGE plpgsql SET search_path = public AS $$
BEGIN
  IF current_user IN ('postgres','service_role') AND NEW.coin IN ('BALANCE','ADMIN_ADJUST') THEN RETURN NEW; END IF;
  IF NEW.coin NOT IN ('BTC','LTC','USDT/TRC20') OR NEW.amount IS NULL OR NEW.amount <= 0 OR NEW.amount::text IN ('NaN','Infinity','-Infinity') THEN
    RAISE EXCEPTION 'Invalid deposit';
  END IF;
  IF TG_OP = 'INSERT' THEN
    IF current_user NOT IN ('postgres','service_role') THEN
      IF auth.uid() IS NULL OR NEW.user_id IS DISTINCT FROM auth.uid() OR NOT EXISTS (SELECT 1 FROM public.profiles WHERE id = auth.uid() AND banned_at IS NULL) THEN
        RAISE EXCEPTION 'Account unavailable' USING ERRCODE = '42501';
      END IF;
    END IF;
    NEW.status := 'pending'; NEW.confirmed_at := NULL;
    NEW.refund_status := NULL; NEW.refund_reason := NULL; NEW.refund_requested_at := NULL;
    NEW.metadata := COALESCE(NEW.metadata, '{}'::jsonb) - 'auto_deducted' - 'admin_id' - 'delta';
  END IF;
  NEW.bonus_amount := CASE NEW.amount WHEN 100 THEN 8 WHEN 200 THEN 20 WHEN 500 THEN 65 WHEN 1000 THEN 150 ELSE 0 END;
  NEW.total_credit := NEW.amount + NEW.bonus_amount;
  RETURN NEW;
END $$;
CREATE TRIGGER validate_credit_on_approval BEFORE UPDATE ON public.payments FOR EACH ROW WHEN (OLD.status = 'pending' AND NEW.status = 'confirmed' AND NEW.coin IN ('BTC','LTC','USDT/TRC20')) EXECUTE FUNCTION public.prepare_pending_payment();
REVOKE ALL ON FUNCTION public.prepare_pending_payment() FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.request_refund(_payment_id uuid, _reason text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE p public.payments%ROWTYPE;
BEGIN
  IF auth.uid() IS NULL OR NOT EXISTS (SELECT 1 FROM public.profiles WHERE id = auth.uid() AND banned_at IS NULL) THEN RAISE EXCEPTION 'Account unavailable'; END IF;
  SELECT * INTO p FROM public.payments WHERE id = _payment_id FOR UPDATE;
  IF NOT FOUND OR p.user_id IS DISTINCT FROM auth.uid() THEN RAISE EXCEPTION 'Order unavailable'; END IF;
  IF p.refund_status = 'requested' THEN RETURN; END IF;
  IF p.refund_status IS NOT NULL THEN RAISE EXCEPTION 'Refund already reviewed'; END IF;
  IF p.status <> 'confirmed' OR p.cart_total <= 0 OR NOT (p.coin = 'BALANCE' OR p.metadata->>'auto_deducted' = p.cart_total::text) THEN RAISE EXCEPTION 'Only paid orders can be refunded'; END IF;
  UPDATE public.payments SET refund_status = 'requested', refund_reason = left(_reason,2000), refund_requested_at = now() WHERE id = _payment_id;
END $$;
CREATE OR REPLACE FUNCTION public.review_refund(_payment_id uuid, _approve boolean)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE p public.payments%ROWTYPE;
BEGIN
  IF NOT public.has_role(auth.uid(), 'admin') THEN RAISE EXCEPTION 'Admin access required'; END IF;
  SELECT * INTO p FROM public.payments WHERE id = _payment_id FOR UPDATE;
  IF NOT FOUND OR p.refund_status IS DISTINCT FROM 'requested' THEN RAISE EXCEPTION 'No refund pending'; END IF;
  IF p.status <> 'confirmed' OR p.cart_total <= 0 OR NOT (p.coin = 'BALANCE' OR p.metadata->>'auto_deducted' = p.cart_total::text) THEN RAISE EXCEPTION 'Only paid orders can be refunded'; END IF;
  IF _approve THEN
    UPDATE public.payments SET refund_status = 'approved' WHERE id = _payment_id;
    UPDATE public.profiles SET balance = balance + p.cart_total WHERE id = p.user_id;
  ELSE UPDATE public.payments SET refund_status = 'denied' WHERE id = _payment_id; END IF;
END $$;
REVOKE ALL ON FUNCTION public.refund_checker_fee(integer,numeric), public.auto_refund_dead_card(uuid) FROM PUBLIC, anon, authenticated;
COMMENT ON FUNCTION public.refund_checker_fee(integer,numeric) IS 'DEPRECATED: unverified client refund disabled; use administrator-reviewed paid-order refunds.';
COMMENT ON FUNCTION public.auto_refund_dead_card(uuid) IS 'DEPRECATED: unverified client refund disabled; use administrator-reviewed paid-order refunds.';
REVOKE ALL ON FUNCTION public.admin_adjust_balance(uuid,numeric,text), public.request_refund(uuid,text), public.review_refund(uuid,boolean), public.confirm_payment(uuid), public.handle_new_user(), public.set_updated_at() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.handle_new_user(), public.set_updated_at() FROM authenticated;
GRANT EXECUTE ON FUNCTION public.admin_adjust_balance(uuid,numeric,text), public.request_refund(uuid,text), public.review_refund(uuid,boolean), public.confirm_payment(uuid) TO authenticated;
GRANT ALL ON public.payments TO service_role;