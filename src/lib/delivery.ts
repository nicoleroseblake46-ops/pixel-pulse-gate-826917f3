export const GIFT_CODE_PENDING = "Gift code pending — we’ll add it here after our supplier provides it.";

/** A waiting message is separate from fulfillment and never counts as a code. */
export const orderWaitingMessage = (item: unknown, sharedMessage?: unknown): string => {
  if (typeof sharedMessage === "string" && sharedMessage.trim()) return sharedMessage.trim();
  if (!item || typeof item !== "object" || Array.isArray(item)) return GIFT_CODE_PENDING;
  const value = (item as Record<string, unknown>).delivery_message;
  return typeof value === "string" && value.trim() ? value.trim() : GIFT_CODE_PENDING;
};

/** Inventory fulfillment accepts supplier codes, never legacy payment-card payloads. */
export const inventoryGiftCode = (value: unknown): string | undefined => {
  if (typeof value !== "string" || !value.trim()) return undefined;
  const code = value.trim();
  if (/(?:\d[ -]?){13,19}|\b(?:PAN|CVV|CVC)\b/i.test(code)) return undefined;
  return code;
};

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
