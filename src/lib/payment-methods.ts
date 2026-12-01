export type CoinKey = "BTC" | "LTC" | "USDT/TRC20";
export type PaymentMethod = { address: string; enabled: boolean };
export type PaymentMethods = Record<CoinKey, PaymentMethod>;

export const COINS: CoinKey[] = ["BTC", "LTC", "USDT/TRC20"];

export const DEFAULT_METHODS: PaymentMethods = {
  BTC: { address: "bc1q-demo-0000-not-a-real-address", enabled: true },
  LTC: { address: "L-DEMO-0000-not-a-real-address", enabled: true },
  "USDT/TRC20": { address: "T-DEMO-0000-not-a-real-address", enabled: true },
};

/** Merge stored admin settings over defaults. */
export const resolveMethods = (raw: unknown): PaymentMethods => {
  const src = (raw && typeof raw === "object" ? raw : {}) as Record<string, Partial<PaymentMethod>>;
  const out = {} as PaymentMethods;
  for (const c of COINS) {
    const s = src[c] ?? {};
    out[c] = {
      address: typeof s.address === "string" && s.address.trim() ? s.address.trim() : DEFAULT_METHODS[c].address,
      enabled: typeof s.enabled === "boolean" ? s.enabled : true,
    };
  }
  return out;
};
