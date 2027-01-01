# Reflect design guide

## Source map

These line numbers refer to build 21. Use the selector and function names in the sections below if the code moves.

| To reproduce | Start here | Reason for the choice |
| --- | --- | --- |
| Layout and visual hierarchy | [UI/theme.css](UI/theme.css) lines 1–29, 73–108 and 142–153, [UI/appearance.css](UI/appearance.css) lines 1–45 and 97–119 | The chat column stays centered, controls remain close to the draft, and a raised surface distinguishes editable content from history. |
| Icons and primary controls | [UI/app.js](UI/app.js) lines 4–42 and 75–108 | Reuse line icons at one optical weight. A filled action stands out against quiet utility buttons. Reserve the same position for Send and Stop. |
| Messages, approvals and streaming | [UI/app.js](UI/app.js) lines 109–134, 362–371 and 424–445, [UI/activity.js](UI/activity.js) lines 13–55 | Keep the answer readable. Put the scope and consequences of a proposed action next to the decision. Show tool evidence on demand. |
| Markdown, code and figures | [UI/markdown.js](UI/markdown.js) lines 5, 17, 48, 60 and 109, [UI/figures.js](UI/figures.js) lines 29, 41 and 90 | Give code, data and diagrams their own local controls and scrolling. Retain a usable text alternative. |
| Keyboard, settings and startup | [UI/app.js](UI/app.js) lines 69–74, 143–178, 194–201, 665–671 and 731–740 | Keep commands available by keyboard. Save only deliberate changes, restore preferences before first use and never lose a draft while switching appearance. |
| Artwork and interaction | [UI/art.js](UI/art.js) line 3, [UI/seasons.js](UI/seasons.js) lines 15, 34, 44, 59, 78 and 167, [weather details](#weather-and-snow) | Let the empty state feel alive. Reduce movement while the person reads or the assistant works. |

## Design rules

> Study these design systems and extract the best practices for professional UI. Use Apple HIG as the base and prioritize usability and accessibility. Pull spacing, grid, typography and responsive rules from the others into one consistent spec. Don't mix spacing scales. Apply it to every page and component, then review everything for inconsistencies.

The reusable [Reflect UI skill](Skills/reflect-ui/SKILL.md) contains the full methodology. [UI/app.js](UI/app.js) holds `designBrief`, `designSpec`, the `/design-ui` implementation request and the read-only `/audit-ui` review. The dimensions here are Reflect’s choices.

| Reference | How to apply it in Reflect |
| --- | --- |
| [Apple HIG](https://developer.apple.com/design/human-interface-guidelines/) and [accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility/) | Use familiar Mac controls, the system face, descriptive actions, visible focus, predictable dismissal and keyboard navigation. Let people read and select text while a response arrives. |
| [Fluent 2](https://fluent2.microsoft.design/layout) | Define one scale in increments of 4. Name the relationship between elements so a spacing change propagates across components. |
| [Atlassian](https://atlassian.design/foundations/spacing/) | Use every second step of the same scale for a rhythm of 8, 16, 24 and 32. Reserve 4 for tight label relationships. |
| [Carbon](https://carbondesignsystem.com/elements/2x-grid/overview/) | Align headings, text, icon centers, field edges and panel insets. Let wide tables and code scroll within their own edges. |
| [Ant Design](https://ant.design/components/grid/) | Use 24 columns when several panels must share space. Forge’s file drawer takes 8 of 24 before width limits. Keep chat in one reading column. |
| [Material 3](https://m3.material.io/foundations/layout/overview) | Measure the pane people are using. Wrap peer controls, collapse secondary navigation or use a drawer before shrinking the writing target. |

**Type and spacing.** [UI/appearance.css](UI/appearance.css) defines the sizing system in `:root`. CSS sizes below use logical pixels at the default WebKit scale. In native code, use scalable text styles and a corresponding point grid.

- Body text uses `--type-body` and `--line-body` for 15/24. Labels use 13/20 and section titles use 20/28. The root is 87.5% of WebKit’s preferred size. Preserve the relative units. [UI/theme.css](UI/theme.css) defines the system font stack and `--mono` for code.
- Use `--label-gap` 4, `--peer-gap` 8, `--panel-inset` 16 and `--group-gap` 24. Choose 12 for compact padding and 32–48 between major sections. Border weights and corner radii serve different purposes.
- Target at least 28 points for Mac controls and 44 for touch. Keep a visible 2-point keyboard focus ring. Aim for 4.5∶1 text contrast and 3∶1 for large text, controls and focus. A label or icon also communicates each state.

## Themes

The effective palette comes from [UI/theme.css](UI/theme.css) followed by [UI/appearance.css](UI/appearance.css). Graphite inherits the base values with later accessibility adjustments. Look for `:root[data-theme=paper]`, `ocean` and `contrast` for overrides. The internal token `--mint` means primary action, even when its actual hue is blue or yellow.

| Token and role | Graphite | Paper | Ocean | High contrast |
| --- | --- | --- | --- | --- |
| `--bg` conversation | `#141618` | `#FBFCFD` | `#101A2B` | `#000000` |
| `--side` rail, code | `#101214` | `#F0F3F5` | `#0B1322` | `#000000` |
| `--raised` composer, dialogs | `#1C1F21` | `#FFFFFF` | `#17253A` | `#101010` |
| `--text` prose | `#E9EDEC` | `#13272D` | `#F1F6FF` | `#FFFFFF` |
| `--muted` secondary labels | `#A2AAAE` | `#4C606A` | `#A0B4CE` | `#EEEEEE` |
| `--mint` primary fill | `#97EBCD` | `#006452` | `#A1D9FF` | `#FFEC70` |
| `--ink` on primary fill | `#112820` | `#FFFFFF` | `#071C31` | `#000000` |
| `--accent` hover and focus | `#77DBBA` | `#006752` | `#8FCEFF` | `#FFEC70` |
| `--control` interactive edges | `#758387` | `#748389` | `#788FAE` | `#FFFFFF` |

Use the quieter `--line` for dividers, `--tint` with a visible marker for selected items, `--warn` with `--warningBg` for pauses, and `--red` with an explanation for errors. Reserve the filled primary button for the main action in each group. In [UI/app.js](UI/app.js), `appearances` and `applyTheme()` set the document theme. [Sources/App.swift](Sources/App.swift) handles `case "appearance"` for the window. [Sources/Browser.swift](Sources/Browser.swift) has a separate `BrowserPalette` and `applyTheme` for native browser controls.

## Window and composer

[UI/index.html](UI/index.html) gives the reading order. [UI/theme.css](UI/theme.css) gives the shell geometry. [UI/appearance.css](UI/appearance.css) refines the sizes, focus and wrapping. Read these three files together.

| Area | Locate | What to preserve |
| --- | --- | --- |
| Window | [Sources/App.swift](Sources/App.swift) · `applicationDidFinishLaunching`, `configureMenu` | The Mac window starts at 1270 × 824 with an 860 × 580 minimum. Leave room for standard window buttons in the 52-point top strip. Exclude interactive controls from drag regions. |
| Navigation | `#rail`, `#recent`, `.sessionRow`, `.bottom` | Keep New and Search high, history scrollable in the middle and Settings reachable at the bottom. The rail goes from 238 to 208 at a viewport width of 1010 and can collapse. A selected row has a 3-point inset marker. Reveal more actions on focus as well as hover. |
| Context | `#work > .dragZone`, `#title`, `.dock` | Put the current conversation on the left and useful secondary actions on the right. For a chatbot, keep the few actions that exist there. Leave space for a long title. |
| Empty state | `main.empty`, `#welcome`, `#suggestions` | Give the greeting and input a common center. Use a short invitation and a few useful starter prompts for Reflect. Hide them once there is a conversation. |
| Conversation | `#log`, `#composeWrap` | The log scrolls independently with a reading width near 720. The composer stays available beneath it, normally capped at 738. Align their centers to prevent a jump on the first reply. |
| Writing surface | `#composer`, `#input`, `#attachments` | Use a raised fill, a 1-point control edge and a 19-point radius. Allow 16 at the top and sides and 12 at the bottom. Show removable attachments above the draft. Start at a 48-point input height, grow up to 20vh, then scroll internally. |
| Action row | `.composeBar`, `.attach`, `#mode`, `#model`, `#dictate`, `#steer`, `#send` | Keep context and mode on the left. A flexible gap puts model, voice and the primary action on the right. Send and mic are 36 square. Send has an 11-point radius. Keep the same target for Stop so it is easy to reach during generation. |
| Compact width | [UI/app.js](UI/app.js) · `ResizeObserver` on `#main`, [UI/voice.css](UI/voice.css) · `#composer` | Below 570 the main pane gets `.narrow` with 16-point side insets. The composer is its own inline-size container. At 28rem the toolbar can wrap and its separator disappears. Keep model labels truncatable and primary controls visible. |

**Icons and states.** In [UI/app.js](UI/app.js), `paths`, `icon()`, `btn()` and `row()` supply line icons and consistent controls. Most icons use a 24-unit view box and rounded 1.7-unit strokes. They inherit `currentColor`. The common display size is 17, with 20 for Send. Put the accessible name on the button. In `nav()`, Send becomes Stop with a new glyph, tooltip and accessible name. The optional steering action becomes Answer when the agent asks a question. Never show an action that the target app cannot honor.

**Keyboard and voice.** Return sends, Shift–Return inserts a line break and IME composition suppresses sending. Escape cancels dictation or dismisses the current transient surface before acting on underlying work. Check `input.onkeydown` and the document `keydown` handler. Forge uses ⌘N for new, ⌘K for search, ⌘B for sidebar, `⌘,` for settings and ⇧⌘D for dictation. [UI/voice.js](UI/voice.js) · `makeDictation` and `dictationText` keep recording, elapsed time, Cancel and Finish inside the composer. Dictation produces an editable draft for review.

## Conversation

1. **Start with the reading experience.** [UI/app.js](UI/app.js) · `entry()` draws the user’s compact right-aligned bubble at up to 90% width. Give the assistant a full reading column with its identity and Copy above the answer. `render()` retains expanded details and wrapped code in the same session. Keep the log quiet for assistive technology and announce meaningful changes through a status region.
2. **Stream through the same renderer.** `window.receiveToken` batches partial updates, ignores stale stream IDs and respects the reader’s scroll position. Forge follows the bottom within 60 points. Chat displays formatted text as it arrives. Quiet agent mode shows progress instead. Stop must cancel real work and prevent late updates from overwriting a newer reply.
3. **Render untrusted text safely.** [UI/markdown.js](UI/markdown.js) · `markup`, `inline`, `reference`, `source`, `listContent` and `table` pair with [UI/reading.css](UI/reading.css). Escape generated HTML. Keep code literal with a language label, Wrap and Copy. Allow scrolling in keyboard-focusable code and table regions. Give task icons Complete or Incomplete labels. Show canonical HTTPS destinations and require a deliberate click.
4. **Keep figures readable.** [UI/figures.js](UI/figures.js) · `forgeFigure`, `chart`, `flow` and `frame` pair with [UI/figures.css](UI/figures.css). A closed `chart` fence can display a bar or line chart. A restricted `mermaid` fence can display a flowchart. Include text equivalents and source. Incomplete or unsupported diagrams remain code.
5. **Separate actions from prose.** [UI/activity.js](UI/activity.js) · `ForgeActivity.transcript`, `tool`, `collect` and `references` pair with [UI/activity.css](UI/activity.css). Group consecutive tool events into Activity. Open failures and undoable edits by default. Summarize commands with actual outcomes. Label pages read separately from search results. Ordinary links in a reply do not establish a visit.
6. **Show decisions at the point of action.** [UI/app.js](UI/app.js) · `reviewCard()` and `settle()` put the scope and a decline path beside the proposed action. [UI/runs.js](UI/runs.js) · `runRow()` separates paused work from completed work. Preserve the user’s prompt on errors. For a chat-only target, use these ideas for applicable actions such as sharing an attachment.

**Optional live previews.** [Sources/Review.swift](Sources/Review.swift) · `DesktopSurface.layout` and `setCorner` resize the same native browser beside chat or into a movable corner preview. [UI/computer.js](UI/computer.js) · `setCorner`, `poll` and `stopPreview` pair with [UI/computer.css](UI/computer.css) for selected desktop windows. [Sources/LiveMonitor.swift](Sources/LiveMonitor.swift) keeps the current image, operation, Pause and Stop visible during continuous use. Reuse this presentation only when Reflect has a real, authorized preview. Keep browser content isolated from the conversation.

## Settings

Use [UI/app.js](UI/app.js) · `show()`, `settings()`, `case 'saveSettings'`, `save()` and `init()` as the sequence from opening to restoring preferences. Keep a draft until Save. Cancel leaves persisted preferences untouched. Apply safe defaults for new fields when loading an older profile.

The base [dialog styles](UI/theme.css) use a raised surface up to 520 wide and 90vh tall, with a 15-point radius. [UI/seasons.css](UI/seasons.css) · `.settingsFields` and `.settingsFields + .actions` put scrolling in the fields area while the heading, Cancel and Save stay accessible. Keep Theme and appearance previews together. Place labels above fields, explanations next to the relevant choice and errors next to the control to fix. Preserve focus on dismissal. Keep model selection separate from appearance.

## Artwork and motion

[UI/art.js](UI/art.js) · `paintLandscape()` draws the original mint moon, layered ridges and reflected bands from a fixed seed. The static `#landscape` belongs to the welcome state. For another Reflect identity, substitute the chatbot’s own illustration and keep its placement.

[UI/seasons.js](UI/seasons.js) · `ForgeSeasons` coordinates `markup`, `mount`, `preview`, `apply` and `setBusy`. [UI/seasons.css](UI/seasons.css) anchors `#seasonRim` above the field and `#seasonSample` in Settings. The bottom 14 points of the rim can cross the rounded border within the composer inset. Decorative layers ignore pointer events and stay out of the accessibility tree. Keep timing independent of message contents.

| Renderer | Visual idea to preserve |
| --- | --- |
| [UI/seasonWinter.js](UI/seasonWinter.js) · `forgeWinter` | Uneven snow along the top edge, fine frost and drifting flakes. |
| [UI/seasonSpring.js](UI/seasonSpring.js) · `forgeSpring` | Flowers and grasses move around fixed roots. |
| [UI/seasonSummer.js](UI/seasonSummer.js) · `forgeSummer` | A narrow strip of water catches sunlight and glints. |
| [UI/seasonAutumn.js](UI/seasonAutumn.js) · `forgeAutumn` | Resting leaves establish depth while loose leaves drift. |

## Weather and snow


Use the composer edge as the surface that catches the weather. Keep the background quieter than the foreground. In a conversation, leave the reading column clear. Keep typing, selecting, scrolling and focus rings usable at all times. The effect can react to an input event without accessing the words.

| Layer | Where to look in build 21 | Implementation |
| --- | --- | --- |
| Pane and field | [UI/index.html](UI/index.html) lines 93 and 103, [UI/seasons.css](UI/seasons.css) · `#weatherSky`, `#seasonRim` | Place the sky inside the chat pane, behind the content. Make the rim a sibling immediately before the composer. Both are decorative. Use `aria-hidden` and ignore pointer events. Keep the field border and buttons legible. |
| Rain | [UI/weatherArt.js](UI/weatherArt.js) · `splash` line 20, `rain` line 36 | Angle drops with the wind. At the rim, switch from falling streaks to expanding ellipses and five droplets on short arcs. Use the typed or clicked pulse for a larger splash. The waterline follows a low-amplitude wave. |
| Wind and calm | [UI/weatherArt.js](UI/weatherArt.js) · `gust`, `wing`, `wind` line 102, `clear` line 121 | Draw two tapered curves with a curled leading edge. Vary the speed, size and phase of leaves. Use soft points of light in calm conditions. |
| Snow | [UI/seasonWinter.js](UI/seasonWinter.js) · `bank`, `settled`, `surface` | Build a textured, uneven shelf once. Anchor its base to the composer and gradually increase its height with an exponential curve. Use the resulting surface for flake occlusion and edge glints. Growth stops at a fixed limit. |
| Motion budget | [UI/seasons.js](UI/seasons.js) · `skyLayout` line 59, `tick` line 78 and [UI/weatherArt.js](UI/weatherArt.js) · `sky` line 136 | A shared timer targets 20 frames per second. The sky caps its backing store at 1.1 million pixels and a scale of 1.25. The smaller rim caps its scale at 2. The sky skips narrow conversations. Stop moving on blur, hidden windows, active runs, modal dialogs or idle. Respect Reduce Motion and high contrast. |
| Settings and storage | [UI/app.js](UI/app.js) · `seasonArt` line 50, `applyTheme` and `settings` lines 194–201, `saveSettings` line 666. [UI/weather.js](UI/weather.js) · `markup`, `edit`, `collect` | Preserve `season`, `seasonMotion`, `weatherBackdrop` and the optional `weatherPlace`. Preview in the dialog. Commit on Save. Cancel discards the draft. Background off releases the sky. Off releases both canvases and stops refresh. Saving any other mode removes the city. |
| City and conditions | [UI/weather.js](UI/weather.js) · `conditions` line 15, `sync` line 72. [Sources/App.swift](Sources/App.swift) · `weatherSearch` through `weatherCredit` around line 440. [Sources/Weather.swift](Sources/Weather.swift) · `WeatherService`, `WeatherDownload` | Start with local-only choices. Find city sends the search text. Picking a result sends coordinates rounded to two decimals. Save only the selected city and those coordinates locally. Keep responses in memory and exclude chat, project and model data. |

**Port in two passes.** Load `seasons.css` after the base styles. Load the four seasonal renderers, `weather.js`, `weatherArt.js` and `seasons.js` before the app controller, as shown in [the shell](UI/index.html). Adapt the element IDs, theme tokens and busy state. Keep the city option hidden until the target host supports it. For a native implementation, use the same layer boundaries, time functions and motion policy with a drawing surface that ignores hits.

Then connect the opt-in provider. Forge uses [Open-Meteo city search](https://open-meteo.com/en/docs/geocoding-api) with GeoNames data and [current conditions](https://open-meteo.com/en/docs). Keep attribution visible. The included free endpoints are for noncommercial use. Review [the provider terms](https://open-meteo.com/en/terms) and select an appropriate plan before commercial release. A city lookup is sufficient. No device location permission is needed.

Snow takes priority over rain, then wind at 20 km/h or gusts at 35 km/h. These are visual choices for Forge. Otherwise use calm light. Refresh approximately every 30 minutes while eligible, retry a failed fetch after five minutes and discard readings older than 90 minutes. If a fresh reading is unavailable, keep writing available and show the weather status in Settings.

**Test the port.** Compare the six scenes and Off, all four themes, the first and settled snow frames, a long draft and a running reply. Check that city search requires an explicit action, Cancel leaves preferences intact, Off survives restart and late responses cannot restore a discarded city. See [weather state tests](Tests/weather.test.cjs), [provider tests](Tests/WeatherTests.swift), [WebKit settings tests](Tests/SeasonQA.swift) and [preview checks](Tests/WeatherPreviewQA.swift). The [preview builder](Tools/weather_preview.py) embeds the actual renderers for a network-free demonstration.
