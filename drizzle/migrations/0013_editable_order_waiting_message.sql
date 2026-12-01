CREATE OR REPLACE FUNCTION public.admin_set_order_message(_payment_id uuid, _item_index integer, _message text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE rec public.payments%ROWTYPE; items jsonb; item jsonb; message text := btrim(COALESCE(_message, ''));
BEGIN
 IF auth.uid() IS NULL OR NOT public.has_role(auth.uid(), 'admin') THEN RAISE EXCEPTION 'Admin access required'; END IF;
 IF length(message) > 2000 THEN RAISE EXCEPTION 'Message is too long'; END IF;
 SELECT * INTO rec FROM public.payments WHERE id = _payment_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Order not found'; END IF;
 items := COALESCE(rec.metadata->'cart_items', '[]'::jsonb);
 IF jsonb_typeof(items) <> 'array' OR _item_index IS NULL OR _item_index < 0 OR _item_index >= jsonb_array_length(items) THEN RAISE EXCEPTION 'Item not found'; END IF;
 item := items->_item_index;
 IF message = '' THEN item := item - 'delivery_message';
 ELSE item := jsonb_set(item, '{delivery_message}', to_jsonb(message), true); END IF;
 items := jsonb_set(items, ARRAY[_item_index::text], item, true);
 UPDATE public.payments SET metadata = jsonb_set(COALESCE(metadata, '{}'::jsonb), '{cart_items}', items, true) WHERE id = _payment_id;
 RETURN items;
END;
$$;
REVOKE ALL ON FUNCTION public.admin_set_order_message(uuid, integer, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_set_order_message(uuid, integer, text) TO authenticated;