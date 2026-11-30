# Merge readiness – Partner Network (feature/business-partner-network)

Status: **NOT ready to merge or deploy.** Nothing here has touched `main` or production Supabase.

## Verified on the isolated test project (`sarkarisewa-partner-test`)
`RUNTIME-TESTS.sql` (11 sections, synthetic data, rolled back) passed: partner data isolation, admin authorization, registration cannot self-verify, lead routing, 10 free lead quota (11th stays `new`), status workflow, notifications, routing failure never loses an enquiry.

## Bugs fixed in this round
- Registration used to overwrite an existing profile from editable `user_metadata` (could bypass admin verification). Now create-only.
- A routing error rolled back the customer's enquiry. Routing is now isolated; lead stays `new`.
- Password recovery and email-confirm landing were missing in `auth.html`. Added.
- `partner-route-lead` leaked database error text. Removed.
- supabase-js CDN / esm.sh versions pinned.
- `assemble.mjs` now skips `partner-network` so it cannot be published as a public page on merge.
- README: stale text and literal `\n` artefacts fixed.

## Blockers before any merge
1. **~95 unrelated public-site files** differ from `main` on this branch (income/caste certificate pages, other guides, DocGuide/CscTool components). Split them out or review separately; they are not part of this project.
2. `config.js` points to the **test** project. Must never ship with production.
3. Edge Functions are **not deployed**; Turnstile site key is a placeholder.
4. Two test-project migrations (`partner_rpc_execute_hardening`, `partner_network_status_null_validation`) have no file in the repo. Replay the 7 files in README order on a fresh DB and re-run `RUNTIME-TESTS.sql`.
5. Admin bootstrap process not decided.

## Open decisions (owner)
- Rejected leads cannot be reassigned and quota is not refunded (needs unique-constraint redesign).
- Advisor warnings accepted for now: intended SECURITY DEFINER RPC wrappers.

## Not started
Browser push, performance-based premium eligibility, legacy partner import, CSC/VLE document verification, complaints/disputes, browser end-to-end tests, production integration plan.
