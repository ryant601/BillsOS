# Apple apps: iPhone and Mac

The Xcode project has **Spareday** (iPhone) and **SparedayMac** (native macOS 14+) schemes. To run the desktop app, choose SparedayMac → My Mac → Run. Sign in with the same Spareday household account; existing bank connections and saved categories are shared. See [Mac setup](BillsOSMac/README.md) for signing, capabilities and desktop shortcuts.

## Run both apps from Xcode

Choose **Spareday Run Both**, select your iPhone or an iPhone simulator, and press **⌘R**. The Mac app builds and launches during the Run action. Xcode attaches its debugger to the iPhone app. Running again relaunches the Mac build so it picks up changes.

Both targets use their usual signing settings. If the Mac build fails, check the Run log in Xcode’s Report navigator. Use **SparedayMac** when you want to attach the debugger to the Mac app.

# BillsOS for iPhone — first native slice

Open `Spareday.xcodeproj` on a Mac with Xcode. Target: iOS 17+, SwiftUI, no third-party dependencies. The app talks to the existing HTTPS Railway service. There are no passwords, signing keys or household balances in this source tree.

## Included

- Native login using the same BillsOS username/password; the session cookie is stored in the device Keychain. Passwords are never saved by the app.
- This Week: Sunday–Saturday date range in New York time, projected week-end cash, the remaining week’s low, and all current-week calendar items (including income and already completed items). No next-week rows are included.
- Calendar: month picker, projected month end, payment/income rows and paid/unpaid checkoffs.
- Add menu on This Week and Calendar: native one-time expense and monthly bill forms with name, amount, first/payment date, category, payment method and notes. Saved entries update the shared forecast and web Control Center. Repeated submissions are deduplicated; stale revisions keep the form details available for refresh/retry.
- Household app icon with a dollar sign on each figure, supplied as an opaque 1024px AppIcon asset.
- Read-only demo available without a login, with clearly marked fictional data.
- Pull to refresh and refresh when the app becomes active. Server version conflicts require refresh before retrying; no silent offline writes.
- More: links to the website for large edits, debt planning and the bonus sandbox. Safari has its own session; users may need to sign in there separately.
- Manage → Settings → Notifications: sample alert previews, permission handling, foreground banners/sound, clear-preview control, and tap-to-open Calendar. Synthetic content only; no live reminders or server pushes are enabled.
- Financial screens obscured in the app switcher. No financial snapshots are persisted offline.

The server’s existing `credit-card-manager.projection` supplies all daily balances, including saved amount/date overrides and opening-balance adjustments. The native app never implements its own forecast math. Marking a payment paid changes its status only; it does not transfer money or change forecast cash.

## Run on your Mac

1. Check Applications for **Xcode**. If it is missing, install Apple’s Xcode from the Mac App Store, launch it and finish its component installation.
2. Clone `ryant601/BillsOS`, then open `ios/Spareday.xcodeproj`.
3. Select scheme **Spareday**, choose an iPhone simulator and press Run. Use **Explore with sample data** first.
4. For a physical iPhone, open the BillsOS target’s Signing & Capabilities settings, choose your Apple team and change `com.billsos.personal` to an available bundle identifier. Select your connected iPhone and follow Xcode’s device/signing instructions.
5. Sign in with the existing BillsOS account. Compare the same month/date with the website before using payment checkoffs.

Apple setup references:
- https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices
- https://developer.apple.com/documentation/xcode/preparing-your-app-for-distribution

## Validation

The GitHub Actions workflow builds the app for the simulator on macOS without a signing identity. This is a compilation check, not a device or TestFlight release. Weekly date-boundary checks run via `ios/Tests/WeekWindowTests.swift` in the macOS workflow before the app build. Backend behavior is covered by `test/mobile-api.test.js`; run `npm test` at the repo root. The Linux development workspace cannot run Xcode or the iOS simulator.

Before a beta release: validate live login/logout/session expiry on a device, compare projections with the website, verify payment flags in both directions, test background/foreground and failed requests, and test Dynamic Type/VoiceOver on small and large iPhones. Choose the owner’s signing team, and complete Apple’s distribution setup. TestFlight distribution requires an Apple Developer Program team. No signed build or App Store submission is created here.

## Next slices

Quick amount/date edits using the same calendar revisions; native debt/bonus views; notifications/widgets after workflows are validated. The website remains the full planning workspace.

## Preview notifications without a paid membership

After pulling and rebuilding, open **Manage → Settings → Notifications** on the simulator or your iPhone. Choose an example and tap **Send preview in 10 seconds**; allow notifications when asked. Lock the phone or switch apps and tap the alert to open Calendar. Examples are explicitly marked as samples and never change saved bills. This button schedules a local one-shot notification, not an APNs delivery test. Scheduling another preview replaces the pending preview. Use **Clear preview alerts** to cancel or dismiss it. The setting screen links to iPhone Settings if permission was denied. Focus, silent mode and system notification settings can affect presentation.

To simulate an incoming push on the Mac:

1. Run BillsOS on an iPhone **Simulator** and sign in or explore sample data.
2. Use Manage → Settings → Notifications to grant notification permission. You can clear the resulting preview.
3. Drag `ios/NotificationSamples/bill-reminder.apns` onto the Simulator window, or run this from the repository root in Terminal:

```sh
xcrun simctl push booted com.billsos.personal ios/NotificationSamples/bill-reminder.apns
```

If you changed the bundle identifier, update both the command and `Simulator Target Bundle` in the sample. The sample routes to March 2027, which is included in demo data. Notification taps select Calendar and the requested month when available. The calendar keeps its normal month if that date is outside the loaded forecast. If signed out, sign in first; the navigation request is retained until the workspace opens.

Check foreground banner, background/lock-screen alert, tap-to-calendar navigation, denied permission recovery, repeated samples, and cancellation. Do not infer APNs delivery success from this simulation. No push entitlement, remote device registration, APNs key, server scheduler or background refresh is configured. Live native pushes require a paid Apple Developer team and server integration; the app still builds with free Personal Team signing.

## Native planning workspace

- Tap an item name to change its occurrence amount/date/notes or split an unpaid outflow into two exact-cent payments. Preview shows lowest cash, negative days, and affected month-end/low balances through the forecast horizon. Saving verifies the reviewed fingerprint and calendar/source version.
- This Week includes an until-next-payday panel and a daily cash chart. The payday window ends the day before the next recurring paycheck (one-time refunds are not treated as payday). If payday is today, the panel directs you to today's activity. If no paycheck is in the forecast, it shows a two-week window.
- Calendar has all-month search and a persistent unpaid-only filter. Filters affect displayed items only; cash projections always include every scheduled item.
- More → Control Center lists bills, income, one-time items and spending funding, with search, schedule edits, existing creation menus and one-time income creation. Existing occurrence overrides and checkoffs are migrated when repricing a source. Names and special source types/links are preserved. Advanced source attributes remain editable on the web.
- More → Find a payment day compares single-payment dates using the existing web planner and previews monthly consequences before adding the expense. A stale comparison requires refresh/recomparison.
- More → Plan ahead uses the same suggestion engine and acceptance handler as the web. Mortgage/Jeep deadlines and funding exclusions are retained. The native cash cushion is stored in calendar metadata.
- More → Debt planning / Bonus Sandbox use the existing credit-card comparison, draft and save APIs. Compare avalanche, snowball, cash-relief and eligible LMCC/custom scenarios. See balances on deployment date, payments, estimated interest saved, forecast-end debt, potential monthly relief and monthly cash. Reno/savings earmarks are excluded from bill-pay funding. These are forecasts: saving adds planned payments, does not send money, and does not remove recurring bills. Bonus inputs persist locally; newer saved cloud drafts load on entry. Card balances/APRs can be updated natively.
- More → Recent changes provides server-side undo for the last 20 native calendar changes, including checkoffs, new expenses, occurrence edits, source edits and accepted suggestions. Undo checks the exact affected values before restoring; it preserves unrelated changes and refuses if an affected item changed again. Card tracker updates and debt scenario saves use their existing APIs and are not in this undo journal.

### Home Screen widget

The embedded WidgetKit extension uses its own read-only, revocable connection; no App Group or shared owner login is required. Add the widget, then create a connection code in More → Home Screen widget and paste it into the widget's Edit Widget configuration. Codes expire in 10 minutes and redeem once. The extension stores its summary-only token in its own device Keychain. Connections expire in 90 days, can be revoked from the app and are invalidated by owner credential changes. App logout does not revoke separately paired widgets. Widget refresh timing is controlled by iOS; each timeline includes an expiry entry that hides the old summary after one hour. Displayed values are projected cash, not bank balances. No financial snapshots are written to the extension's disk cache.

Xcode signing: both **Spareday** and **SparedayWidget** targets need your same development team. If changing the bundle identifier, set the project build setting **BILLSOS_BUNDLE_ID** (for example `com.yourname.billsos`); the widget identifier derives from it with `.widget`. The extension adds another App ID to free Personal Team usage. No push notification entitlement is added.

Backend additions: `mobile-workspace.js`, `mobile-history.js`, `mobile-widget.js`; auth-protected mobile workspace routes plus narrowly scoped widget pairing/summary routes. Widget pairing credentials are hashed on disk, never stored in the repository, and cannot authorize calendar APIs. New tests cover cross-year edits, split cents/links, source repricing, independent change preservation, undo conflicts, source/calendar version checks, payday windows, read-only widget scope, pairing replay/expiry/revocation and credential changes.

## Amount details and appearance

This Week's scheduled income/outflows, payday-window low, week-end cash and remaining-week low open a medium/large bottom sheet. Calendar's month-end figure opens the same balance breakdown for that month. A chevron marks these actions; ordinary figures in planning forms remain plain text. Income/outflow totals and item lists are computed from the same loaded snapshot and exact date bounds, with cents summed as integers. Paid items remain included. Balance sheets reconcile starting cash, income, outflows, explicit balance resets and projected ending cash; they do not describe bank balances. Rows use the usual shared paid status and occurrence editor. The sheet refreshes its values when calendar data changes.

More → Appearance offers Light, Dark and System, saved on this iPhone. Dark remains the default for existing installs. Light uses pale sage backgrounds, white cards, primary-color outflow text and darker teal/coral accents; System follows the device's scheme. Lists, forms, charts and detail sheets inherit the choice. Widget appearance remains independent. `CashDetailTests.swift` checks precise totals, date boundaries, paid-item inclusion and balance-reset reconciliation in the Mac workflow before the simulator build.

## Remember your signing team across updates

After pulling this update, choose your team for the **Spareday** app target in Xcode one last time, then close Xcode. In Finder open the repository's `ios` folder and double-click **Save-Signing.command**. It reads the team already selected in the project and saves it for both the app and widget. Reopen Xcode and build normally.

The helper creates `ios/Configuration/Local.xcconfig`, which Git ignores. Debug and Release inherit it through `Shared.xcconfig`, so future project-file updates do not replace your team. A custom literal bundle identifier selected in Xcode is also preserved; the widget derives the matching `.widget` identifier. Keep using the same checkout on the same Mac. Cloning/downloading a new folder requires copying the local config or running the helper again. No credentials or signing keys are stored in these files.

For explicit setup, run `python3 ios/scripts/save_signing.py YOUR_TEAM_ID com.yourname.billsos` from the repository root. Existing direct target build-setting overrides still take precedence; use the same team for both targets or remove an obsolete override to inherit the saved value. Do not commit `Local.xcconfig`.

## Primary tabs and account views

Primary navigation is **This Week / Calendar / Manage / Debt / More**. Manage hosts the existing Control Center with bills, income, funding and one-time items; its history toolbar opens Recent changes. Calendar now contains Find a payment day and Plan ahead. More focuses on appearance, notifications, Reports, widget setup, advanced web access and account settings. All destinations have relevant SF Symbol icons. Notification and widget taps retain the Calendar destination with stable `AppTab` identifiers.

Debt hosts the credit-card overview, card balance/APR updates, recorded-limit utilization, due days, monthly payments and monthly estimates. Payoff comparison and Bonus Sandbox are accessible from its top panel. The Liabilities segment uses the web's existing liability APIs for account details, add/edit/archive/remove/restore, bill linking, fixed-payment estimates, and preview/save of calendar-aware payment plans. Account edits never implicitly create payments; linked bills stay managed in Manage to prevent duplicates. Preview/save verifies the liability revision, regenerated payment fingerprint and cash buffer using the existing server checks. Removed liabilities retain their calendar payments. Debt refreshes on foreground entry and supports pull to refresh.

Reports is a native read-only forecast summary with month/range selection, income/outflow and cash charts, categories, monthly item drilldowns, and payments configured to end. The protected `/api/mobile/reports` adapter uses the same `reports.analyze` and `scheduledEndings` functions as the web, built from the canonical adjusted projection. Transfers and balance adjustments remain separated from bills/expenses. It reports scheduled cash flow, not bank-posted activity or everyday-account merchant spending. No debt/forecast calculation is duplicated in Swift.

New checks cover five-tab identifiers and shared report classification, cross-month amounts/dates, month-to-month cash reconciliation, viewer read access and nonmutation. Existing per-Mac signing configuration is retained.

## Supported device and warning policy

The app and widget target iPhone only (`TARGETED_DEVICE_FAMILY = 1`). Native iPad layouts and multitasking are not currently targeted; the project does not use the deprecated full-screen opt-out to hide orientation diagnostics. Change handlers use the iOS 17 zero-argument/two-argument `onChange` APIs, with the default non-initial execution behavior retained. CI treats Swift compiler warnings as errors, so new compiler deprecations must be addressed before publishing. Xcode's separate “Update to recommended settings” editor advisory requires reviewing the specific suggestions shown by the installed Xcode version; its upgrade marker is not artificially advanced to dismiss the banner.

## Shared planning workspace

This Week links to **Your plan**; Manage has the same destination. Paycheck windows, monthly breathing room, savings pockets, weekly reviews, named debt comparisons and planning activity are also available at `/planning.html` on the web. Each section has an icon. The existing five primary tab identities are retained.

`planning-workspace.js` reads the canonical adjusted calendar and report classifications. Paycheck flexibility is the lowest daily ending forecast minus the chosen floor and bill-pay earmarks, floored at zero. Same-day recurring receipts are grouped; the following payday is excluded. The next paycheck window ends at the next receipt or the forecast boundary. Funding transfers count once. Opening resets and genuine corrections reconcile separately. Intraday ordering is not modeled.

Pockets store manual earmarks and target dates; external savings do not reduce bill-pay cash. Bill-pay earmarks reduce displayed flexibility without creating duplicate expense rows. Future monthly contributions are suggestions only. Shared debt comparisons, extra-card payments and liability payment plans add bill-pay earmarks to the chosen cash floor; the effective floor is disclosed, and a changed earmark invalidates a saved comparison fingerprint. Weekly reviews record a checked bank balance separately from that day's ending forecast, without resetting it. Saved scenarios regenerate using the exact shared card/liability comparison and verify its fingerprint; keeping one creates no payments. The existing planner remains the only place to preview and schedule a debt plan. Payoff relief is conditional on confirmed payoff and removing future bills, not automatic.

Planning data lives in `BILLS_DATA_DIR/planning.json`, separate from calendar full saves. Owner mutations require the planning revision, calendar revision and source update timestamp. Thirty planning changes support item-scoped undo with same-item conflict detection; reviews retain sixty entries, scenarios twelve, pockets fifty. Calendar history retains its existing separate journal. Read-only sessions may read, widget tokens may not. No bank connection or existing user data is migrated.

Source editing supports a payment-account label, validated HTTPS biller URL and promotional APR end date. Favorites appear first in Manage. Manage → Settings → Privacy enables Face ID/device-passcode authentication and locks after backgrounding. Manage → Settings → Notifications optionally schedules local reminders from the most recently refreshed calendar; it does not register for APNs or require paid signing. Open the app regularly to replace stale reminders after changes elsewhere. Signing out or an observed session expiry clears pending device alerts. Local reminders and Face ID require testing on the user's device; CI verifies compilation, not real authentication/notification delivery.

Validation: `npm test`, Mac simulator build with compiler warnings as errors, and `scripts/check-planning-browser.cjs` (Playwright) for synthetic-data desktop/phone flows, persisted pockets, review, monthly endings, activity, light mode, page errors and horizontal overflow. The Planning workspace checks workflow installs Playwright and saves layout screenshots. No production credentials or finance data are used.

## Hiding items in Manage

Swipe left on a saved bill, income item, one-time event or funding row and choose Hide, or use Hide from Manage in its editor. Show hidden items reveals them with an eye-slash badge; swipe Restore or use Restore in Manage in the editor. The filter preference stays on this iPhone, while hidden item identities are shared through `planning.json` (`hiddenSources`, keyed by collection and source ID). Calendar rows, forecasts, paid flags, debt links and source schedules are unchanged. Owner-only visibility changes use the existing planning/calendar/source concurrency guards and planning undo journal; hidden schedules remain searchable in the separate finance search. Hiding is separate from the Active switch, which changes a recurring schedule.

## Everyday spending / Plaid groundwork

Manage and More contain Everyday spending (cart icon). Add bank account uses Plaid Hosted Link in the system authentication sheet, with server-verified completion and callback state checks; no new signing capability or SDK dependency is added to the personal-team build. Bank access tokens and cached activity are encrypted on the server and never shipped in API responses. Choose a consented USD checking account, use Sync bank activity, review posted/pending spending and category/merchant summaries, search the returned transactions, edit classifications, reconnect or disconnect. Calendar forecasts are independent. The app-root authentication object retains an in-flight system session across app-lock navigation resets.

Connection setup remains disabled until the existing Plaid application's environment/credentials and bank encryption key are privately configured. See `docs/BANK-INTEGRATION.md` for setup, safeguards and activation checks. This phase has manual sync, no live-bank validation or automatic background/webhook refresh. Sandbox is clearly labeled sample accounts only. A device test of bank authentication, cancellation, OAuth return, app-lock interaction and complete initial import is required before claiming the live connection works.

## December 4, 2026: Browser bank connection for Personal Team builds

The mobile Hosted Link request required a registered Universal Link, which free Personal Team signing cannot support. Everyday spending now requests an external-browser Hosted Link (`is_mobile_app: false`) and opens it with UIApplication, then verifies stored pending sessions on return/reopening Spending. The public `/bank-link/complete` page is a static handoff with an Open BillsOS button; it contains no bank result or credentials. App-lock stays enabled. Older clients receive APP_UPDATE_REQUIRED before a link is issued. See `docs/BANK-INTEGRATION.md` for the current flow; this supersedes the earlier ASWebAuthenticationSession description. No Associated Domains entitlement or SDK is added. Real-bank flow remains a device acceptance check.

## First-class Spending tab

Five primary tabs are This Week, Calendar, Spending, Debt and Manage. More is consolidated into Manage's Settings gear; Reports, widgets, appearance, privacy, notifications, web links and sign-out remain available there. Spending owns its bank controls and browser-return destination. Its card dashboard includes available balance age, calendar funding, an optional cushion-aware daily guide, persisted periods, category donut, daily spending chart, merchant summaries, recent activity and server-filtered transaction drilldowns. See `docs/BANK-INTEGRATION.md` for the calculation and freshness limits. The calendar and bank ledger remain independent. A new phone build is required to see the navigation and dashboard.
