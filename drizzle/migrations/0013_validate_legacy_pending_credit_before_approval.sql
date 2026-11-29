DO $migration$
DECLARE definition text;
BEGIN
  SELECT pg_get_functiondef('public.approve_payment(uuid)'::regprocedure) INTO definition;
  IF position('SELECT balance INTO cur_balance' IN definition) = 0 THEN RAISE EXCEPTION 'Approval definition differs from inspected version'; END IF;
  definition := replace(definition, 'SELECT balance INTO cur_balance', 'IF p.amount IS NULL OR p.amount <= 0 OR p.amount::text IN (''NaN'',''Infinity'',''-Infinity'') THEN RAISE EXCEPTION ''Invalid deposit amount''; END IF;
  p.bonus_amount := CASE p.amount WHEN 100 THEN 8 WHEN 200 THEN 20 WHEN 500 THEN 65 WHEN 1000 THEN 150 ELSE 0 END;
  p.total_credit := p.amount + p.bonus_amount;
  SELECT balance INTO cur_balance');
  EXECUTE definition;
  SELECT pg_get_functiondef('public.admin_adjust_balance(uuid,numeric,text)'::regprocedure) INTO definition;
  IF position('_amount IS NULL OR _amount = 0' IN definition) = 0 THEN RAISE EXCEPTION 'Adjustment definition differs from inspected version'; END IF;
  EXECUTE replace(definition, '_amount IS NULL OR _amount = 0', '_amount IS NULL OR _amount = 0 OR _amount::text IN (''NaN'',''Infinity'',''-Infinity'')');
END $migration$;