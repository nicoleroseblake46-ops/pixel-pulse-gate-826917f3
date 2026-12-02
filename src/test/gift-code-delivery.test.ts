import { describe, expect, it } from "vitest";
import { inventoryGiftCode, orderWaitingMessage, supplierGiftCode, toGiftCodeCartItem } from "@/lib/delivery";

describe("gift-code-only fulfillment", () => {
  it("accepts the supplier code manually entered in inventory", () => {
    expect(inventoryGiftCode("  SUPPLIER-GIFT-ABC  ")).toBe("SUPPLIER-GIFT-ABC");
  });
  it("never forwards legacy full-card inventory delivery", () => {
    expect(inventoryGiftCode("4111111111111111|12/30|123")).toBeUndefined();
    expect(inventoryGiftCode("4111 1111 1111 1111")).toBeUndefined();
  });
  it("uses the shared message for every undelivered order, including old overrides", () => {
    const message = "Supplier is preparing your gift code";
    expect(orderWaitingMessage({}, message)).toBe(message);
    expect(orderWaitingMessage({ delivery_message: "Old individual message" }, message)).toBe(message);
  });
  it("leaves missing inventory codes undelivered", () => {
    expect(inventoryGiftCode(" ")).toBeUndefined();
  });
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

  it("never treats an admin waiting message as delivered fulfillment", () => {
    const item = { delivery_message: "Supplier preparing your code", gift_code: "" };
    expect(supplierGiftCode(item)).toBeUndefined();
    expect(orderWaitingMessage(item)).toBe(item.delivery_message);
  });

  it("keeps supplier codes separate from order messages", () => {
    const item = { gift_code: "SUPPLIER-123", delivery_message: "Supplier preparing your code" };
    expect(supplierGiftCode(item)).toBe("SUPPLIER-123");
  });
});
