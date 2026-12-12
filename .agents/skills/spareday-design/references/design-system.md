# Spareday design system

Spareday is a household cash-flow ledger. The visual hierarchy starts with the question for the screen: what is due, how much is available, or what would change. Use one prominent monetary figure per task and quieter labels, dates, and supporting amounts. Group by purpose, such as payout and set-asides in Bonus Sandbox. Align labels to the reading edge and comparable amounts to the trailing edge. Stack a value under its label when either would be clipped.

## Foundations

| Role | Light Midnight | Dark Midnight |
| --- | --- | --- |
| Canvas | `#F7FAF9` | `#09131F` |
| Canvas tint | `#E3F2EC` | `#063B36` |
| Base panel | `#FFFFFF` | White at low opacity on the canvas |
| Interactive accent | `#045E4D` | `#6EE3B8` |
| Attention and negative balances | `#A8381C` | `#FF9B79` |
| Entry warmth | `#FFBC94` as a subtle tint | Same tint at lower opacity |

Obtain the active accent, panel, and border from `Theme` in native views and the active web theme variables. Button labels, status labels, borders, and focus rings must remain legible in both modes. Midnight, Coastal, Plum, and Sepia are the shipped native palettes. Verify palettes using actual controls and charts as well as their swatches. Keep income, negative, warning, and pending semantics independent of palette. Web currently supports light and Midnight dark. The browser and native appearance settings are device-local.

- **Type** — Use Newsreader for established web page headings and Inter or system UI for web controls and ledger text. Native uses semantic SF text styles and Dynamic Type. Use tabular digits for comparable amounts. Keep case conversational and help text short.
- **Spacing** — Base steps are 4, 8, 12, 16, 20, and 24. Use 12–16 for compact canvas gaps, 20 for comfortable panel insets, and 24 for section separation. Let native Forms, Lists, and toolbars use system insets.
- **Shape and depth** — Use 12 for custom entry fields, 16 for grouped highlights, and 24 for prominent native panels. Native surfaces use a border and tone. Reserve web shadows for visual elevation, such as a sheet above its scrim.
- **Targets and contrast** — Aim for at least 44 × 44 on touch, including icon-only controls. Provide visible keyboard focus and an accessible name. Use WCAG AA contrast targets of 4.5:1 for normal text and 3:1 for large text and meaningful control boundaries. Pair color with text, an icon, or a control state.

## Components and layouts

- Use native bordered/prominent buttons and standard focus and keyboard behavior. Name the result of an action, such as “Save changes.” In editors, Cancel dismisses or restores the draft and Save reports its own outcome. Keep destructive actions separate and preserve their existing confirmation.
- Use the shared native `sparedayEntryField()` or the web entry surface in `interactions.css` for custom fields. Keep persistent visible labels, keyboard-appropriate input, placeholders distinct from values, and visible validation. Let native date and menu controls retain platform behavior.
- Use native iOS navigation, tabs and sheets. Use Mac sidebars, window and inspector layouts, resizable content, and conventional keyboard shortcuts. Web dialogs must trap keyboard focus, support Escape, return focus to the trigger, and scroll within the viewport. Persistent web navigation identifies the current page.
- Show one content column on iPhone and narrow desktop panes. Widen to independent columns only where their actual available widths support the content. Preserve the reading order when resizing. Keep lists and editors scrollable at short heights. Use local overflow only for deliberate data tables or charts.
- Use motion to explain a user action. Web uses the documented durations in `interactions.css`. Native respects Reduce Motion and standard system presentation behavior.
- Keep a previously loaded result visible during refresh when its freshness is clear. Loading text should identify the operation. Empty states should name the empty set and offer the next relevant action. Errors should preserve entries and show a retry action when appropriate. Announce asynchronous feedback through an accessible status where supported.

## Financial screen invariants

- **Bonus Sandbox** — Keep the payout method and fields together, then show amounts set aside and the amount available for debt. Make comparing scenarios visually distinct from saving inputs.
- **Daily Guide and Spending** — Label the bank’s available amount and retrieval age, separate posted and planned funding, and keep “Rest of today” and the full-day rate legible after noon. Keep local cushion, freshness, and funding rules intact.
- **Calendar** — Show the date, item, payment status, and projected ending. Keep low and negative days discoverable in both calendar views and preserve persistent month, view and week states.
- **Categories and settings** — Make selected category, search, create, automatic reset, and save distinct. Show appearance and color palette as separate preferences, with a visible and announced selection.
