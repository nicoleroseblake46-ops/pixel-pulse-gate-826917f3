# Project Architecture Rules

- Build administrative activity views from existing profile and visitor records, with client-side grouping, pagination, and cached parallel enrichment so the interface remains responsive without adding duplicate storage.
- Link Telegram chats to authenticated site accounts through short-lived, hashed, single-use tokens; check the linked profile on every customer message so ticket eligibility cannot be bypassed by finding the bot directly.
- Copy validated inventory supplier codes into order metadata only on server-side purchase or payment approval; never trust checkout delivery fields, so product deletion cannot lose fulfillment or expose legacy card payloads.
- Resolve undelivered-order messages from a shared app setting before legacy per-item messages, keeping codes separate so a message never counts as fulfillment.