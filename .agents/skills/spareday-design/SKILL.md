---
name: spareday-design
description: Design, modify, or audit Spareday’s web, macOS, and iOS interfaces. Use for changes to UI, accessibility, appearance, navigation, layout, interaction, or user-facing states.
---

# Spareday design

Before editing, read [design system](references/design-system.md). For a screen audit, use the inventory and validation targets in [UI audit](../../../docs/SPAREDAY-UI-AUDIT.md). Use the installed frontend-design skill alongside this one when available.

1. Identify the user’s task, screen entry point, surrounding states, and existing shared components. On web, inspect HTML served by `npm start`. On native, check the shared view and each platform’s container.
2. Keep the household’s money in view. Put dated events, amounts, and their source in the same reading order. Separate bank-reported available cash, projected cash, pending activity, and planned transfers with explicit text.
3. Reuse the documented tokens and component roles. Keep native navigation, pickers, toolbars, and accessibility semantics. Define genuinely shared additions at the owning token or component layer.
4. Preserve financial semantics, write confirmations, access rules, and persisted preferences. Test with synthetic data and an isolated server or native demo. Use read-only checks for production.
5. Verify touched flows at narrow and wide widths, in light and dark, and in relevant custom palettes. Check keyboard or VoiceOver labels, Dynamic Type where available, reduced motion, and loading, empty, error and success states. Capture representative renders when possible. Record the actual coverage and any gaps in the handoff.
