---
name: reflect-ui
description: Apply the user's design methodology to professional app design, macOS and responsive web UI. Use when designing, implementing or reviewing interfaces, layouts, typography, themes, Markdown, dashboards and accessibility, especially for Reflect Forge.
---

# Design methodology

Use this brief for design work.

> Study these design systems and extract the best practices for professional UI. Use Apple HIG as the base and prioritize usability and accessibility. Pull spacing, grid, typography and responsive rules from the others into one consistent spec. Don't mix spacing scales. Apply it to every page and component, then review everything for inconsistencies.

For a requested audit, inspect the relevant surfaces and report findings without editing them. In Forge, /design-ui applies the system and /audit-ui requests a read-only review.

## Apply one specification

Start by mapping the user's primary tasks, the available window space, and the states of each view. Preserve existing work, familiar shortcuts, undo, approval and cancellation. Set shared tokens before changing individual components. The values below are the user's local design choices.

- Follow [Apple HIG](https://developer.apple.com/design/human-interface-guidelines/) for layout, native interaction, typography and [accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility/). Use the system face for the interface, monospace for code. Start with scalable 15/24 prose, 13/20 labels and 20/28 section headings. Prefer targets of at least 28 pt on Mac and 44 pt on touch screens.
- Use [Fluent 2 layout](https://fluent2.microsoft.design/layout) to define semantic spacing tokens in 4-point increments. Use 4 between icon and text, 8 between peers, 12–16 for control or panel padding, 24 between groups, 32–48 for sections. The [Atlassian spacing](https://atlassian.design/foundations/spacing/) rhythm of 8 is every second step on this scale. Borders and optical corrections can be finer.
- Follow [Carbon](https://carbondesignsystem.com/elements/2x-grid/overview/) for alignment across content, gutters, icons and type. Use [Ant Design's 24 columns](https://ant.design/components/grid/) on dense dashboards, such as 6/12/6 for navigation, work and inspection. Keep prose in one readable column.
- Apply [Material 3 adaptive layouts](https://m3.material.io/foundations/layout/overview) using the actual pane width. When space runs out, stack sections or move secondary views into a drawer. Keep controls reachable and retain focus and reading order.
- Use semantic surface, foreground, accent, border, focus, warning and error colors across every theme. Aim for 4.5:1 text contrast and 3:1 for large text, controls and focus. Label controls and states. Pair color with text. Respect reduced motion and announce status changes once, never each streamed token.
- For agent interfaces, group observed activity and commands. Separate retrieved sources from links in prose. Show real previews only for selected targets, with accessible Stop controls. Render generated code literally with a language label, Copy, Wrap and internal scrolling. Give tables and figures plain-text equivalents and keep links explicit.

## Review the whole experience

Check every affected page, sheet, menu, dialog and reusable component. Include empty, working, approval, error, paused and completed states. Try the narrowest supported window and a wide one, enlarged text, long paths, keyboard navigation, dismissal and focus restoration in each theme. Inspect actual renderings. Record specific failures and retest fixes. Identify any untested devices or assistive technology. Include file locations and expected behavior in audit findings.
