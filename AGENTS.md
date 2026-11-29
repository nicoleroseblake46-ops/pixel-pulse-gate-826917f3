# Project Architecture Rules

- Build administrative activity views from existing profile and visitor records, with client-side grouping, pagination, and cached parallel enrichment so the interface remains responsive without adding duplicate storage.
- Link Telegram chats to authenticated site accounts through short-lived, hashed, single-use tokens; check the linked profile on every customer message so ticket eligibility cannot be bypassed by finding the bot directly.
- Restrict customer profile writes to username/avatar columns, guard protected fields in the database, and allow financial credits only through validated administrator actions; client-reported checks must never authorize refunds.