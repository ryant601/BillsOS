# Spareday UI audit

December 11, 2026. The [Spareday design skill](../.agents/skills/spareday-design/SKILL.md) owns the shared [design standards](../.agents/skills/spareday-design/references/design-system.md). The audit starts at each shipping route or native navigation entry point and includes the screens those entries open. Runtime checks use synthetic calendar and bank values.

## Design decisions and fixes

- Keep Midnight’s navy and teal canvas, sea-glass accent, and quiet entry warmth. Use native SF and system controls on Apple platforms. Use Newsreader where the web page already uses editorial headings, with sans-serif labels and tabular figures for the ledger.
- Put dated events and their amounts in one row at wide sizes. Stack the amount at narrow widths rather than truncating either the item name or amount. The native Calendar and Spending activity use the same adaptive row.
- Group Bonus Sandbox in payout, set-asides, and allocation. Remove decorative section numbers on web. Hide the inapplicable deductions field in Actual net, and retain the manually entered amount when the user switches back during the current editing session. The existing estimate formula and saved-draft format remain in use.
- Show the Daily Guide’s two afternoon amounts as separately labeled values. Keep balance freshness, transfer date, cushion, and rounding where the current feature defines them.
- Keep the native category picker searchable, show the selected option, and give the user a Done action. Use a compact button row that keeps the current category visible in the transaction editor.
- Keep income tables scrollable inside their named regions. Reflow funding inputs into individual rows on narrow screens. Stack Report dates and totals and wrap Report tabs at 400 px and below.
- Identify the current web page in navigation. The compact and desktop Calendar menus keep focus inside when open and return it on Escape. Remove the static sync claim in the menu. Use the saved appearance for web sign-in, with a system appearance fallback.
- Use native empty-state patterns for Calendar search and unpaid filters. Keep the light and dark swatches, and use an appearance menu at accessibility text sizes.

## Web inventory

| Surface | Screens and interactions reviewed | Design result |
| --- | --- | --- |
| Sign-in | Username, password, invalid sign-in, landing transition, return from bank link | Labeled fields, shared surface, theme, and announced credentials error. Existing sign-in and bank-return behavior retained. |
| Home | Projected week, cash-flow focus, balance details, upcoming bills, quick actions, detail drawer | Keep forecast dates and sources prominent. Use the existing drawer and return focus on dismissal. |
| Calendar | Month switcher, list and boxes, calendar highlights, day items, quick entry, export, occurrence editor, split, forecast and timing suggestions | Keep negative days, week controls, editing and selected month. Fix hidden desktop drawer focus. |
| Credit Cards | Portfolio, card editor, statement, payoff planner, scenario comparison and update dialogs | Retain one primary action per editor and shared field/button behavior. |
| Liabilities | Portfolio, liability and installment editors, payoff and history actions | Retain the existing modal form and confirmations. |
| Bonus Sandbox | Actual net, Estimate deductions, set-asides, allocation, saved inputs, comparisons and plan application | Clarify the editing sequence and mode-specific controls. Preserve approvals and calculations. |
| Reports | Overview, categories, cards, forecast, what-if, liabilities, export and print | Keep table and chart scrolling local. Stack monetary totals on phone widths. |
| Your plan | Paycheck plan, Breathing room, Savings pockets, Scenarios, Weekly review, Activity | Check each tab’s routing and read order. Keep the existing shared field surface on the planning forms. |
| Control Center | Recurring bills, one-time items, recurring and one-time income, funding, import, comparisons and advanced tools | Fix page overflow, retain row-level editing and preserve validation, previews and status feedback. |
| Legacy and retired surfaces | Rollback calendar, retired spending, old import and assistant pages | Rollback was checked separately. Everyday Spending, Daily Guide and bank categorization are native surfaces. The retired web routes remain retired. |

## Native inventory

| Surface | Screens and interactions reviewed | Design result |
| --- | --- | --- |
| Sign-in and lock | Owner sign-in, sample mode, app lock, privacy settings | Keep native toolbars, secure field behavior and the sample-data boundary. |
| This Week | Cash outlook, week chart, payment rows, cash details, Mac ledger and inspector | Use native window and sheet behavior. Stack long iPhone payment names and amounts at narrow widths. |
| Bills Calendar | Month, filters, search, account summary, expanded cash outlook, occurrence editor, add item, payment day suggestions | Improve month picker initialization, empty results, long rows and secondary text contrast. Keep the Mac inspector and iPhone navigation. |
| Spending and Daily Guide | Bank balance, retrieval age, planned versus posted transfer, daily guide and details, period, charts, categories, merchants, recent activity, disconnected and no-activity states | Align the two afternoon values with their labels. Use a menu for iPhone spending periods and let custom ranges stack. Keep money and freshness rules intact. |
| Activity and transaction categories | Search, filters, Mac activity window and inspector, iPhone sheet, automatic category, existing category, custom category, transaction type, Cancel and Save | Keep the current category visible in the editor. Use a selected-state checkmark and a labeled dismissal action in the picker. |
| Debt | Credit cards, liabilities, account details, balance and liability editors, payoff comparison, saved comparisons | Keep native pickers, sheets, destructive confirmations and exposure of amounts. |
| Bonus Sandbox | Actual net, Estimate deductions, payout date, earmarks, cash floor, saved inputs, comparisons, recorded balances and custom allocation | Keep payout and set-asides together in one or two columns as space and text size allow. Give fields explicit screen-reader labels. |
| Manage and Your plan | Saved bill and income lists, add/edit forms, one-time income, recent changes, weekly review, paycheck, breathing room, savings pockets, scenarios, activity and search | Keep current navigation and the native form and toolbar patterns. |
| Reports | Month range, charts, forecast summary, month details, print/export where provided | Verify report entry and retain native navigation, chart labels and language distinguishing projected amounts. |
| Settings | Appearance, four palette previews, privacy, notifications, widget, web links, sign-out and Spending account settings | Use a menu at accessibility sizes and retain a visible and announced palette selection. Permission and bank workflows keep their current system behavior. |

## Verification

- Web layout targets were 320, 390, 768 and 1440 CSS px in light and dark. Horizontal scrolling is intentional inside wide tables and reports charts. The page itself should fit the viewport.
- Native targets were two iPhone simulator sizes and multiple Mac window widths. Sample builds exercised both Bonus Sandbox amount modes, Daily Guide and spending with a fixture account, Calendar, the category editor and Settings. Additional Dynamic Type testing covered Calendar and Settings.
- Capture representative screenshots with synthetic data. Keep screenshots and temporary sample-only launch hooks outside the repository. A screenshot check covers the rendered fixture, while source review covers authenticated write flows, deferred screens and system permission prompts.
- For future changes, keep the affected screen and its loading, empty, error and success states in the test matrix. Include keyboard focus or VoiceOver, light and dark, relevant native palettes, narrow width and a short window or phone where applicable.

This audit did not change credentials, bank connections, financial formulas, or saved household records. The existing web palette choice is light or Midnight dark. Additional palettes remain native.
