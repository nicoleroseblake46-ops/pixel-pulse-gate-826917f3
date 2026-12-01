CREATE OR REPLACE FUNCTION public.purchase_cart(_items jsonb, _cart_total numeric)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  current_user_id uuid := auth.uid();
  current_balance numeric;
  user_banned_at timestamptz;
  order_id uuid;
  item_ids uuid[];
  server_total numeric;
  found_count int;
  clean_items jsonb;
BEGIN
  IF current_user_id IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  IF _items IS NULL OR jsonb_typeof(_items) <> 'array' OR jsonb_array_length(_items) = 0 OR jsonb_array_length(_items) > 100 THEN
    RAISE EXCEPTION 'Cart is empty';
  END IF;

  SELECT array_agg(DISTINCT (regexp_replace(it->>'id', '^[a-z]+-', ''))::uuid) INTO item_ids
  FROM jsonb_array_elements(_items) it;
  IF array_length(item_ids,1) <> jsonb_array_length(_items) THEN RAISE EXCEPTION 'Invalid cart'; END IF;

  -- Lock inventory rows separately: PostgreSQL does not allow FOR UPDATE on an aggregate query.
  PERFORM pr.id FROM public.products AS pr
  WHERE pr.id = ANY(item_ids) AND pr.is_active
  ORDER BY pr.id
  FOR UPDATE;

  SELECT count(*), coalesce(sum(pr.price),0) INTO found_count, server_total
  FROM public.products AS pr
  WHERE pr.id = ANY(item_ids) AND pr.is_active;
  IF found_count <> array_length(item_ids,1) THEN RAISE EXCEPTION 'Some items are no longer available'; END IF;
  IF server_total <= 0 THEN RAISE EXCEPTION 'Invalid cart total'; END IF;

  -- Store no automatic delivery payload or product secrets in the customer's order.
  SELECT jsonb_agg(
    jsonb_build_object(
      'id', raw.it->>'id',
      'name', coalesce(raw.it->>'name', pr.name),
      'meta', coalesce(raw.it->>'meta', ''),
      'price', pr.price,
      'delivery_status', 'pending'
    ) ORDER BY raw.ord
  ) INTO clean_items
  FROM jsonb_array_elements(_items) WITH ORDINALITY AS raw(it, ord)
  JOIN public.products AS pr
    ON pr.id = (regexp_replace(raw.it->>'id', '^[a-z]+-', ''))::uuid;

  SELECT balance, banned_at INTO current_balance, user_banned_at
  FROM public.profiles WHERE id = current_user_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Profile not found'; END IF;
  IF user_banned_at IS NOT NULL THEN RAISE EXCEPTION 'Account suspended'; END IF;
  IF current_balance < server_total THEN RAISE EXCEPTION 'Insufficient balance'; END IF;

  UPDATE public.profiles SET balance = balance - server_total WHERE id = current_user_id;

  INSERT INTO public.payments (user_id, coin, amount, bonus_amount, cart_total, wallet_address, status, confirmed_at, total_credit, metadata)
  VALUES (current_user_id, 'BALANCE', 0, 0, server_total, 'BALANCE_PURCHASE', 'confirmed', now(), 0,
    jsonb_build_object('cart_items', clean_items, 'payment_method', 'balance', 'fulfillment', 'manual_gift_code'))
  RETURNING id INTO order_id;

  DELETE FROM public.products WHERE id = ANY(item_ids) AND category = 'cards';
  RETURN order_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.approve_payment(_payment_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  p public.payments%ROWTYPE;
  cur_balance numeric;
  items jsonb;
  clean_items jsonb;
BEGIN
  IF NOT public.has_role(auth.uid(), 'admin') THEN RAISE EXCEPTION 'Admin access required'; END IF;
  SELECT * INTO p FROM public.payments WHERE id = _payment_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Payment not found'; END IF;
  IF p.status = 'confirmed' THEN RETURN; END IF;
  IF p.status <> 'pending' THEN RAISE EXCEPTION 'Payment is not pending'; END IF;
  IF p.amount IS NULL OR p.amount <= 0 OR p.amount::text IN ('NaN','Infinity','-Infinity') THEN RAISE EXCEPTION 'Invalid deposit amount'; END IF;

  p.bonus_amount := CASE p.amount WHEN 100 THEN 8 WHEN 200 THEN 20 WHEN 500 THEN 65 WHEN 1000 THEN 150 ELSE 0 END;
  p.total_credit := p.amount + p.bonus_amount;
  SELECT balance INTO cur_balance FROM public.profiles WHERE id = p.user_id FOR UPDATE;
  items := COALESCE(p.metadata->'cart_items', '[]'::jsonb);

  -- Remove any legacy automatic delivery payload before an order becomes visible as confirmed.
  SELECT COALESCE(jsonb_agg(
    jsonb_build_object(
      'id', it->>'id',
      'name', it->>'name',
      'meta', it->>'meta',
      'price', it->>'price',
      'delivery_status', 'pending'
    ) ORDER BY ord
  ), '[]'::jsonb) INTO clean_items
  FROM jsonb_array_elements(items) WITH ORDINALITY AS raw(it, ord);
  items := clean_items;

  IF p.cart_total > 0 AND jsonb_typeof(items) = 'array' AND jsonb_array_length(items) > 0
     AND COALESCE(cur_balance,0) + p.total_credit >= p.cart_total THEN
    UPDATE public.payments SET status = 'confirmed', confirmed_at = now(),
      metadata = jsonb_set(COALESCE(p.metadata, '{}'::jsonb), '{cart_items}', items, true)
        || jsonb_build_object('auto_deducted', p.cart_total, 'fulfillment', 'manual_gift_code')
    WHERE id = _payment_id;
    UPDATE public.profiles SET balance = balance + p.total_credit - p.cart_total WHERE id = p.user_id;
    DELETE FROM public.products pr USING jsonb_array_elements(items) AS it
    WHERE (it->>'id') LIKE 'cards-%' AND pr.category = 'cards'
      AND pr.id::text = substring(it->>'id' from 7);
  ELSE
    UPDATE public.payments SET status = 'confirmed', confirmed_at = now(),
      cart_total = 0,
      metadata = (jsonb_set(COALESCE(p.metadata, '{}'::jsonb), '{cart_items}', '[]'::jsonb, true) - 'unpaid_cart_items')
        || CASE WHEN p.cart_total > 0 THEN jsonb_build_object('unpaid_cart_items', items) ELSE '{}'::jsonb END
    WHERE id = _payment_id;
    UPDATE public.profiles SET balance = balance + p.total_credit WHERE id = p.user_id;
  END IF;
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_set_order_delivery(_payment_id uuid, _item_index integer, _delivery text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  rec public.payments%ROWTYPE;
  items jsonb;
  item jsonb;
  gift_code text := btrim(COALESCE(_delivery, ''));
BEGIN
  IF NOT public.has_role(auth.uid(), 'admin') THEN RAISE EXCEPTION 'Admin access required'; END IF;
  IF gift_code = '' THEN RAISE EXCEPTION 'Enter a supplier gift code'; END IF;
  IF length(gift_code) > 4000 THEN RAISE EXCEPTION 'Gift code is too long'; END IF;

  SELECT * INTO rec FROM public.payments WHERE id = _payment_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Order not found'; END IF;

  items := COALESCE(rec.metadata->'cart_items', '[]'::jsonb);
  IF jsonb_typeof(items) <> 'array' OR _item_index < 0 OR _item_index >= jsonb_array_length(items) THEN
    RAISE EXCEPTION 'Item not found';
  END IF;

  item := items->_item_index;
  item := jsonb_build_object(
    'id', item->>'id',
    'name', item->>'name',
    'meta', item->>'meta',
    'price', item->>'price',
    'gift_code', gift_code,
    'delivery_status', 'delivered',
    'delivery_updated_at', now()
  );
  items := jsonb_set(items, ARRAY[_item_index::text], item, true);

  UPDATE public.payments
  SET metadata = jsonb_set(COALESCE(metadata, '{}'::jsonb), '{cart_items}', items, true)
  WHERE id = _payment_id;

  RETURN items;
END;
$function$;

-- Scrub legacy automatic delivery from every existing order and unpaid-order backup.
UPDATE public.payments AS p
SET metadata = jsonb_set(p.metadata, '{cart_items}', cleaned.items, true)
FROM (
  SELECT p2.id, jsonb_agg(
    jsonb_build_object(
      'id', it->>'id',
      'name', it->>'name',
      'meta', it->>'meta',
      'price', it->>'price',
      'delivery_status', 'pending'
    ) ORDER BY ord
  ) AS items
  FROM public.payments AS p2
  CROSS JOIN LATERAL jsonb_array_elements(p2.metadata->'cart_items') WITH ORDINALITY AS raw(it, ord)
  WHERE jsonb_typeof(p2.metadata->'cart_items') = 'array'
  GROUP BY p2.id
) AS cleaned
WHERE cleaned.id = p.id;

UPDATE public.payments AS p
SET metadata = jsonb_set(p.metadata, '{unpaid_cart_items}', cleaned.items, true)
FROM (
  SELECT p2.id, jsonb_agg(
    jsonb_build_object(
      'id', it->>'id',
      'name', it->>'name',
      'meta', it->>'meta',
      'price', it->>'price',
      'delivery_status', 'pending'
    ) ORDER BY ord
  ) AS items
  FROM public.payments AS p2
  CROSS JOIN LATERAL jsonb_array_elements(p2.metadata->'unpaid_cart_items') WITH ORDINALITY AS raw(it, ord)
  WHERE jsonb_typeof(p2.metadata->'unpaid_cart_items') = 'array'
  GROUP BY p2.id
) AS cleaned
WHERE cleaned.id = p.id;

REVOKE ALL ON FUNCTION public.purchase_cart(jsonb, numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.purchase_cart(jsonb, numeric) TO authenticated;
REVOKE ALL ON FUNCTION public.approve_payment(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.approve_payment(uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.admin_set_order_delivery(uuid, integer, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_set_order_delivery(uuid, integer, text) TO authenticated;
