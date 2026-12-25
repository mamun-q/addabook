# Production checklist — AddaBook (audited 2026-12-25)

| # | Item | Status |
|---|------|--------|
| 1 | CDN | ✅ GitHub Pages CDN + jsDelivr for supabase-js (SRI pinned) |
| 2 | Database indexes | ⚠️ 3 existed (stage4); 7 more prepared in fix-client-errors-2026-12-25.sql — apply pending |
| 3 | Code splitting | ❌ single-file app.js (~4,400 lines). Splitting is a risky refactor; deferred deliberately |
| 4 | Connection pooling | ✅ Supabase-managed (PgBouncer) |
| 5 | Dark mode | ✅ html.dark toggle, persisted (adda-theme) |
| 6 | Toast messages | ✅ toast() (+ action button since 2026-12-25) |
| 7 | Clear form errors | ✅ inline auth/form errors in Bangla |
| 8 | Undo button | ✅ post delete 6s undo window (2026-12-25) |
| 9 | Two-factor login | ⚠️ mfa.html live; enrollment parked by owner decision |
| 10 | Row level security | ✅ RLS on all tables + security stages 1–5 |
| 11 | Webhook signatures | N/A — no incoming webhooks exist |
| 12 | Dependencies updated | ✅ supabase-js pinned 2.121.0 via CDN with SRI |
| 13 | Error tracking | ✅ beacon to insert-only client_errors (apply fix-client-errors-2026-12-25.sql) |
| 14 | Feature flags | ✅ admin feature switches (app_settings) |
| 15 | Health checks | ✅ probe added to meetbook-health checker (2026-12-25) |
| 16 | Staging site | ❌ GitHub Pages has no free branch previews; needs own domain/host move first |

Phone rendering: NOT TESTED for 2026-12-25 changes.
