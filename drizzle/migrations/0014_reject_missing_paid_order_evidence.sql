DO $migration$
DECLARE definition text; function_signature text;
BEGIN
  FOREACH function_signature IN ARRAY ARRAY['public.request_refund(uuid,text)','public.review_refund(uuid,boolean)'] LOOP
    SELECT pg_get_functiondef(function_signature::regprocedure) INTO definition;
    IF position('NOT (p.coin = ''BALANCE'' OR p.metadata->>''auto_deducted'' = p.cart_total::text)' IN definition) = 0 THEN RAISE EXCEPTION 'Refund definition differs from inspected version'; END IF;
    EXECUTE replace(definition, 'NOT (p.coin = ''BALANCE'' OR p.metadata->>''auto_deducted'' = p.cart_total::text)', '(p.coin = ''BALANCE'' OR p.metadata->>''auto_deducted'' = p.cart_total::text) IS DISTINCT FROM true');
  END LOOP;
END $migration$;