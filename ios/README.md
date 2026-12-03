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
- More → Notifications: sample alert previews, permission handling, foreground banners/sound, clear-preview control, and tap-to-open Calendar. Synthetic content only; no live reminders or server pushes are enabled.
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

## Preview notifications without a paid membership

After pulling and rebuilding, open **More → Notifications** on the simulator or your iPhone. Choose an example and tap **Send preview in 10 seconds**; allow notifications when asked. Lock the phone or switch apps and tap the alert to open Calendar. Examples are explicitly marked as samples and never change saved bills. This button schedules a local one-shot notification, not an APNs delivery test. Scheduling another preview replaces the pending preview. Use **Clear preview alerts** to cancel or dismiss it. The setting screen links to iPhone Settings if permission was denied. Focus, silent mode and system notification settings can affect presentation.

To simulate an incoming push on the Mac:

1. Run BillsOS on an iPhone **Simulator** and sign in or explore sample data.
2. Use More → Notifications to grant notification permission. You can clear the resulting preview.
3. Drag `ios/NotificationSamples/bill-reminder.apns` onto the Simulator window, or run this from the repository root in Terminal:

```sh
xcrun simctl push booted com.billsos.personal ios/NotificationSamples/bill-reminder.apns
```

If you changed the bundle identifier, update both the command and `Simulator Target Bundle` in the sample. The sample routes to March 2027, which is included in demo data. Notification taps select Calendar and the requested month when available. The calendar keeps its normal month if that date is outside the loaded forecast. If signed out, sign in first; the navigation request is retained until the workspace opens.

Check foreground banner, background/lock-screen alert, tap-to-calendar navigation, denied permission recovery, repeated samples, and cancellation. Do not infer APNs delivery success from this simulation. No push entitlement, remote device registration, APNs key, server scheduler or background refresh is configured. Live native pushes require a paid Apple Developer team and server integration; the app still builds with free Personal Team signing.
