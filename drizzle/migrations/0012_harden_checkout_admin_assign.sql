CREATE OR REPLACE FUNCTION public.purchase_cart(_items jsonb, _cart_total numeric)
 RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE
  current_user_id uuid := auth.uid();
  current_balance numeric;
  user_banned_at timestamptz;
  order_id uuid;
  item_ids uuid[];
  server_total numeric;
  found_count int;
BEGIN
  IF current_user_id IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  IF _items IS NULL OR jsonb_typeof(_items) <> 'array' OR jsonb_array_length(_items) = 0 OR jsonb_array_length(_items) > 100 THEN
    RAISE EXCEPTION 'Cart is empty';
  END IF;

  SELECT array_agg(DISTINCT (regexp_replace(it->>'id', '^[a-z]+-', ''))::uuid) INTO item_ids
  FROM jsonb_array_elements(_items) it;
  IF array_length(item_ids,1) <> jsonb_array_length(_items) THEN RAISE EXCEPTION 'Invalid cart'; END IF;

  SELECT count(*), coalesce(sum(price),0) INTO found_count, server_total
  FROM public.products WHERE id = ANY(item_ids) AND is_active FOR UPDATE;
  IF found_count <> array_length(item_ids,1) THEN RAISE EXCEPTION 'Some items are no longer available'; END IF;
  IF server_total <= 0 THEN RAISE EXCEPTION 'Invalid cart total'; END IF;

  SELECT balance, banned_at INTO current_balance, user_banned_at FROM public.profiles WHERE id = current_user_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Profile not found'; END IF;
  IF user_banned_at IS NOT NULL THEN RAISE EXCEPTION 'Account suspended'; END IF;
  IF current_balance < server_total THEN RAISE EXCEPTION 'Insufficient balance'; END IF;

  UPDATE public.profiles SET balance = balance - server_total WHERE id = current_user_id;

  INSERT INTO public.payments (user_id, coin, amount, bonus_amount, cart_total, wallet_address, status, confirmed_at, total_credit, metadata)
  VALUES (current_user_id, 'BALANCE', 0, 0, server_total, 'BALANCE_PURCHASE', 'confirmed', now(), 0,
    jsonb_build_object('cart_items', _items, 'payment_method', 'balance'))
  RETURNING id INTO order_id;

  DELETE FROM public.products WHERE id = ANY(item_ids) AND category = 'cards';
  RETURN order_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.assign_admin_role_by_email(_email text)
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE
  target_id uuid;
  target_username text;
BEGIN
  IF NOT public.has_role(auth.uid(), 'admin') THEN RAISE EXCEPTION 'Admin access required'; END IF;
  SELECT u.id INTO target_id FROM auth.users u WHERE lower(u.email) = lower(trim(_email)) AND u.email_confirmed_at IS NOT NULL LIMIT 1;
  IF target_id IS NULL THEN RAISE EXCEPTION 'No confirmed account found for this email'; END IF;
  INSERT INTO public.user_roles (user_id, role) VALUES (target_id, 'admin') ON CONFLICT (user_id, role) DO NOTHING;
  SELECT username INTO target_username FROM public.profiles WHERE id = target_id;
  RETURN jsonb_build_object('user_id', target_id, 'username', target_username, 'role', 'admin');
END;
$function$;

UPDATE public.products SET full_card = NULL WHERE full_card IS NOT NULL;