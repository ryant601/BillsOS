# BillsOS for iPhone — first native slice

Open `BillsOS.xcodeproj` on a Mac with Xcode. Target: iOS 17+, SwiftUI, no third-party dependencies. The app talks to the existing HTTPS Railway service. There are no passwords, signing keys or household balances in this source tree.

## Included

- Native login using the same BillsOS username/password; the session cookie is stored in the device Keychain. Passwords are never saved by the app.
- This Week: Sunday–Saturday date range in New York time, projected week-end cash, the remaining week’s low, and all current-week calendar items (including income and already completed items). No next-week rows are included.
- Calendar: month picker, projected month end, payment/income rows and paid/unpaid checkoffs.
- Add menu on This Week and Calendar: native one-time expense and monthly bill forms with name, amount, first/payment date, category, payment method and notes. Saved entries update the shared forecast and web Control Center. Repeated submissions are deduplicated; stale revisions keep the form details available for refresh/retry.
- Household app icon with a dollar sign on each figure, supplied as an opaque 1024px AppIcon asset.
- Read-only demo available without a login, with clearly marked fictional data.
- Pull to refresh and refresh when the app becomes active. Server version conflicts require refresh before retrying; no silent offline writes.
- More: links to the website for large edits, debt planning and the bonus sandbox. Safari has its own session; users may need to sign in there separately.
- Financial screens obscured in the app switcher. No financial snapshots are persisted offline.

The server’s existing `credit-card-manager.projection` supplies all daily balances, including saved amount/date overrides and opening-balance adjustments. The native app never implements its own forecast math. Marking a payment paid changes its status only; it does not transfer money or change forecast cash.

## Run on your Mac

1. Check Applications for **Xcode**. If it is missing, install Apple’s Xcode from the Mac App Store, launch it and finish its component installation.
2. Clone `ryant601/BillsOS`, then open `ios/BillsOS.xcodeproj`.
3. Select scheme **BillsOS**, choose an iPhone simulator and press Run. Use **Explore with sample data** first.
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
