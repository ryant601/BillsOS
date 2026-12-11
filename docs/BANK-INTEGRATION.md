# Everyday spending bank connection foundation

## Previous integration

The archived March 2026 budget dashboard used Teller. The later `ryant601/V3-Budget-Tracker` main/index.html and app.js use Plaid Link and a Render `/api/plaid` proxy, while retaining Teller-named functions. Neither source establishes the owner's current Plaid tier, production access, credentials, or existing consent status. Current BillsOS bank imports were retired in October. Do not reactivate those routes or copy historical access tokens into this integration without verification.

## Scope

The new owner-only `/api/bank/*` API maintains an independent spending ledger. It has no calendar write dependency and never inserts purchases, funding transfers, bank balances or reconciliation rows into bills.json. The retired `/spending` snapshot pages and import machinery stay retired. Scope is consented USD depository checking accounts; the owner chooses which one to view. Initial history requested is 90 days; provider availability and import readiness vary. Merchant/category totals are posted purchases only, with pending spending, credits/refunds and transfers shown separately. Bank available balance is not reduced again by pending totals. Search covers the latest 500 returned transactions; narrow the date range for other rows. Summary totals use the entire selected range.

## Phone flow

Spending tab → Accounts (bank icon) → Add bank account. Plaid Hosted Link opens in the system's external browser. This is deliberately a browser flow (`hosted_link.is_mobile_app: false`), not an embedded/mobile authentication session. The previous mobile Hosted Link request failed because Plaid requires a registered Universal Link for mobile mode. Apple's free Personal Team cannot sign the Associated Domains capability. Do not restore mobile mode until a paid team, valid Universal Link, registered redirect and device OAuth tests are ready.

The server uses a fixed HTTPS completion page at `https://billsos-production.up.railway.app/bank-link/complete`. It contains no financial data or success assertion, ignores all incoming parameters, and offers a user-initiated Open BillsOS link plus manual switch-back instructions. If the deployment domain changes, update the fixed completion URL. No new Plaid redirect setting is required for this browser flow; Plaid handles browser OAuth returns. `PLAID_REDIRECT_URI` is not sent for this flow.

Back in the Spending tab, the phone reloads pending sessions and checks the result. Check unfinished connection is also available after app termination or a delayed completion. App-lock remains enabled and can reset navigation when switching apps; return to Spending if needed. The return link only navigates to the Spending tab. Only authenticated server `/link/token/get` results can connect an account; a browser return is never proof of success. Tokens are exchanged and persisted server-side before account loading, with the existing owner/cookie binding and retry protection. No bank credentials or access tokens pass through the completion page or app deep link. Older app clients are asked to update before a link is issued.

Live bank authentication, cancellation, OAuth return and complete history still require device acceptance testing. This changes the flow, not Plaid account access or bank compatibility.

## One-time server setup

Set these only in the Railway service's private variable editor; never commit them or paste secret values in chat:

- `PLAID_CLIENT_ID`: existing Plaid application's client ID.
- `PLAID_SECRET`: matching secret for the chosen environment.
- `PLAID_ENV`: explicitly `sandbox`, `production`, or legacy `development` if the existing account still supports it. Default is sandbox; sandbox uses sample accounts, not real bank data. The code does not infer account tier or production approval.
- `BANK_DATA_ENCRYPTION_KEY`: 32 random bytes encoded as base64. Generate once with `node -e "console.log(require('node:crypto').randomBytes(32).toString('base64'))"` in a private terminal. Back it up securely. Keep this key stable across deploys; losing/replacing it prevents decryption of existing bank data. Do not silently reset an unreadable ledger.
- No mobile `PLAID_REDIRECT_URI` is needed or used by the external browser flow. A future embedded mobile flow requires registered Universal Links and separate signing setup.

Enable Transactions for the existing Plaid application/environment. Confirm supported access and any usage/billing terms in the Plaid dashboard before connecting real accounts. No live service is called unless keys and the encryption key are configured. A missing setup produces an honest disabled Add bank account state. This change does not create a Plaid account or enable paid products. It does not read or migrate the old Render proxy's secrets or access tokens.

## Storage and access

`BILLS_DATA_DIR/bank-ledger.enc` is an atomic AES-256-GCM encrypted store with a random IV, authentication tag, schema-bound authenticated data and mode 0600. It includes bank tokens, account metadata, transaction history, manual classifications and short-lived link sessions. The encryption key is separate in environment configuration. The bank modules, encrypted data, raw JSON and data directories are blocked by static serving. Back up the encrypted ledger and encryption key securely and separately. Owner sessions alone can read or mutate bank data; viewer and widget tokens cannot. Link completion is bound to the owner and initiating session cookie digest. No provider errors containing request bodies, secrets or tokens are logged or returned.

All mutations are serialized within the single Node process. Classification, account selection and disconnect use the bank revision to reject stale changes. This store follows the existing single-service, single-process volume architecture; multiple writable replicas require transactional shared storage before enabling bank connections.

## Sync behavior

`/transactions/sync` accumulates every page before publishing transactions, balances and the cursor together. On `TRANSACTIONS_SYNC_MUTATION_DURING_PAGINATION`, restart the whole update once at its original cursor. All other failures keep prior activity, balances and cursor, record an actionable connection state and do not publish partial data. Row identity is environment/account/provider transaction ID. Modified rows retain user classification. Removed rows stay in encrypted history as inactive. A posted row's explicit pending-transaction link retires the pending row and carries classification; no same-amount/date merchant guess removes legitimate purchases. Currency/account consent boundaries are enforced. Only active selected-account rows count.

Sync bank activity fetches Plaid's available cached activity and balances; it does not force a bank refresh or promise real-time data. A sixty-second per-connection cooldown prevents repeated taps. Owner sign-in and saved-session restore on iPhone and Mac request a refresh for the selected spending account. Automatic attempts wait two hours after the last sync or attempt across devices, skip banks that need reconnection, and run independently of calendar loading. Manual sync remains available with its existing cooldown. Reconnect uses Hosted Link update mode. Disconnect calls `/item/remove`, erases the stored token and marks accounts unauthorized, retaining historical rows with disconnected state. No bank funds are moved.

## Validation

`npm test` covers encryption/tampering, owner/session boundaries, hosted verification, idempotent exchange, safe callbacks, exact cents, transfers, credits, pending replacements, classification retention, pagination restarts, atomic failed sync, disconnect revocation, and sanitized fixed-host requests using synthetic Plaid responses. Production HTTP tests verify authenticated routing and private asset blocking. Mac CI compiles the app and checks callback URL/state boundaries. No test connects to a real bank. Live Plaid account access, supported bank sign-in, complete initial history and device OAuth return remain activation checks.

Official references: https://plaid.com/docs/link/hosted-link/ ; https://plaid.com/docs/api/link/ ; https://plaid.com/docs/api/products/transactions/ ; https://plaid.com/docs/transactions/transactions-data/

## Spending dashboard

Spending is one of five primary tabs: This Week, Calendar, Spending, Debt, Manage. General Settings, Reports, privacy and notification settings are accessible via Manage's gear. Bank connection/account controls live under Spending's bank icon. The owner confirmed a real connection and imported transactions on December 4; that is user-reported device validation, not automated coverage of every OAuth institution.

The dashboard shows the bank's available balance with retrieval age, next planned Fund Spending Account row from the shared calendar, and an optional daily guide. The guide divides max(available minus the user's local spending cushion, zero) across the days before the next planned transfer. Starting at noon Eastern, it counts today as half a day and shows separate amounts for the rest of today and any remaining full days. It excludes today's planned funding, hides for missing balances, disconnected accounts and data older than 36 hours, does not subtract pending holds twice and does not claim to reserve future charges. Its explanatory sheet and planned-funding label distinguish it from the bills forecast. The spending cushion is separate from the bills recommendation floor.

The persisted period selector offers Since transfer, Week, Month and Dates. Since transfer uses the latest active, posted incoming bank transfer's whole date, not a guessed deposit or a calendar mark; it falls back to this month when no transfer is found. The date-level import cannot order purchases before/after a transfer on the same date. The UI explains that users should choose Dates if this was not regular funding. Week is Sunday through today in New York time. All totals and category/merchant/daily summaries are computed over all matching ledger rows. Equal-length prior-period comparisons are shown conservatively only when initial history reports completion and saved activity extends to that window.

Tappable posted/pending/credit totals, categories and merchants open a searchable activity sheet. Purchases, pending purchases, posted credits and posted transfers have explicit filters. Filtering/search happens server-side before the 500-row display cap, so a less-common merchant is not lost behind 500 newer unrelated rows. Summary totals remain for the full period and are not recomputed from truncated lists. Existing classification edits remain available. Funding transfers and credits stay separate from purchases; no calendar writes or bank money movement are added.
