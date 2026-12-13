# BillsOS for Mac

Native SwiftUI macOS 14+ app in the existing `ios/Spareday.xcodeproj`; it is not a browser wrapper or a Mac Catalyst target.

## Run on your Mac

1. Pull the latest `main` in Xcode.
2. Open `ios/Spareday.xcodeproj` if it is not already open.
3. Select the **SparedayMac** scheme, then **My Mac** as the run destination.
4. Use your existing signing team. The Mac target inherits `Configuration/Local.xcconfig` and uses your base bundle identifier with `.mac` appended. If Xcode asks for signing, select your team under SparedayMac → Signing & Capabilities, and use Apple Development signing. Sign to Run Locally cannot provide the provisioned Keychain group.
5. Press **⌘R**. Sign in using the same household username/password as the iPhone/web app. BillsOS keeps the session in the Mac data protection keychain when the build has access. Keep the same team and bundle ID between builds. Opt into Save login with Touch ID once to renew an expired session. Quit with ⌘Q and reopen to verify the login persists. Sign out deliberately removes the saved login. The ad-hoc CI preview uses BillsOSMac.entitlements without the private Keychain group and only checks memory storage when persistence is unavailable. The first run after upgrading from the old login-keychain storage requires a fresh BillsOS sign-in.

The sidebar and calendar adapt to smaller windows, with the detail pane moving below the table when needed. The app appears in the Dock as Spareday. Xcode builds the product named `Spareday Mac.app`. This development build is for local testing; App Store/TestFlight distribution, notarization and automatic Mac updates are not configured.

## Desktop workspace

The sidebar provides This Week, Calendar, Spending, Debt, Your plan, Manage, Reports and Settings. Calendar has a month selector, full cash-flow graph, keyboard-navigable table and a detail inspector; empty days remain visible, and paid items stay in projections. Select an item to edit its occurrence using the same preview and conflict guards as iPhone. Spending has two-column cards, charts and searchable transaction tables with an inline category editor. Forms support keyboard input. Use **⌘N** for a one-time expense and **⌘R** to refresh shared data; **⌘,** opens Settings.

Source schedules, one-time items, debt/bonus scenarios, planning and reports use the same shared SwiftUI screens and server APIs. Widget setup remains an iPhone feature; no Mac widget is included in this version.

## Security and device behavior

App Sandbox is enabled with outgoing-network access; no incoming-server, camera, microphone or broad file-access entitlement is requested. Existing owner/viewer permissions apply to all API calls. The Mac never receives Plaid access tokens. Native bank linking opens in the system browser and returns using `billsos-mac://bank-link-complete`; the server verifies the stored link result before connecting anything. If another desktop or web window is used for banking, return to Spending and check the unfinished connection.

Appearance, protected spending cushion, app-lock preference and local notification permission are separate from the iPhone. Enable Touch ID/Mac-password protection in Settings if desired. It locks when the app loses focus, except while its authentication prompt is already active. Notification alerts are opt-in local reminders generated from the latest saved calendar, not remote push notifications. Reopen/refresh the app after edits made elsewhere. Browser return, real login, Keychain persistence, lock behavior and notification permission/taps require acceptance testing on your Mac.

## Verification

GitHub Actions builds both iPhone simulator and native Mac targets. It ad-hoc signs the disposable CI Mac build and launches it with `--billsos-preview`, a DEBUG-only sample-calendar mode which skips sign-in and makes no bank/API requests. Release builds ignore the flag. The launch check verifies storing and clearing a synthetic session, confirms the process stays running, and saves a screenshot when screen capture is available. The sample image contains synthetic data only.
