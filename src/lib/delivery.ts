export const GIFT_CODE_PENDING = "Gift code pending — we’ll add it here after our supplier provides it.";

type CartItemShape = {
  id: string;
  name: string;
  meta: string;
  price: number;
};

/** Keep only public checkout fields; never carry automatic delivery payloads into an order. */
export const toGiftCodeCartItem = (item: CartItemShape): CartItemShape => ({
  id: item.id,
  name: item.name,
  meta: item.meta,
  price: Number(item.price),
});

/** Only an explicitly admin-entered supplier code counts as delivery. Legacy fields are ignored. */
export const supplierGiftCode = (item: unknown): string | undefined => {
  if (!item || typeof item !== "object" || Array.isArray(item)) return undefined;
  const value = (item as Record<string, unknown>).gift_code;
  if (typeof value !== "string" || !value.trim()) return undefined;
  return value.trim();
};
