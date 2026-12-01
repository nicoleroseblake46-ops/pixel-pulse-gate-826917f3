import { describe, expect, it } from "vitest";
import { supplierGiftCode, toGiftCodeCartItem } from "@/lib/delivery";

describe("gift-code-only fulfillment", () => {
  it("strips automatic and full-card delivery fields from cart items", () => {
    const item = {
      id: "cards-123",
      name: "Gift product",
      meta: "Demo inventory",
      price: 25,
      delivery: "4111111111111111|12/30|123",
      full_card: "4111111111111111|12/30|123",
      manual_delivery: "legacy payload",
      extras: "EMAIL: person@example.com",
    };

    expect(toGiftCodeCartItem(item)).toEqual({
      id: "cards-123",
      name: "Gift product",
      meta: "Demo inventory",
      price: 25,
    });
  });

  it("never treats a legacy delivery field as a gift code", () => {
    expect(supplierGiftCode({ delivery: "4111111111111111|12/30|123" })).toBeUndefined();
  });

  it("returns only the manually entered supplier gift code", () => {
    expect(supplierGiftCode({ gift_code: "  SUPPLIER-CODE-123  " })).toBe("SUPPLIER-CODE-123");
  });

  it("keeps an empty gift code pending", () => {
    expect(supplierGiftCode({ gift_code: "   " })).toBeUndefined();
  });
});
