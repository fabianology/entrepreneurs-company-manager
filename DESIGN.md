---
name: MILOOM v3
platform: Standard iPhone
appearance: Dark
figma: "https://www.figma.com/design/H24OAtzCyo3eCYWlacU4Wm?node-id=3-2"
colors:
  wordmark-green: "#1F7055"
  gold: "#C1AA78"
  commit: "#166A4E"
  destructive: "#A63830"
  tile-selected: "#2B4651"
  tile-idle: "#1F313A"
  selected-outline: "rgba(94, 146, 190, 0.55)"
  picker-track: "#171717"
  canvas: "#1C1C1C"
  solid-panel: "#111111"
  glass-tint: "rgba(0, 0, 0, 0.60)"
  primary-ink: "#FFFFFF"
  section-ink: "#C6C6C6"
  idle-amount: "#BCC1BE"
  secondary-ink: "rgba(255, 255, 255, 0.66)"
  field-fill: "#161D20"
  field-border: "#394950"
---

# MILOOM v3 · iPhone design guide

Use this guide for standard iPhone mockups and implementation. Start with the matching screen or shared SwiftUI component. A visual update should preserve navigation, data, permissions, validation, and the outcome of each action. Duo, iPad, and other platforms keep their own layouts. The earlier guide, including the named Old Entity Sheet snapshot, is archived. [Figma guide](https://www.figma.com/design/H24OAtzCyo3eCYWlacU4Wm?node-id=3-2) · [Pre-v3 reference](docs/design-before-v3.md)

## Identity and material

Center the original Dashboard wordmark in a **202 × 32 pt** frame. Render the artwork at its original aspect ratio and colors: green lettering, gold and black logogram, flat finish. Keep the animated outline on the Dashboard Assistant control. [Wordmark asset](zifr-ios/Zifr/Assets.xcassets/miloom_dashboard_wordmark.imageset/MiloomDashboardWordmark.pdf)

On Financials, Services, and Vault, place the smooth light-leak artwork behind the report. Apply its 30% black overlay. Use **clear Liquid Glass with a 60% black tint** for report sections. The Dashboard entity header has its own blue-tinted glass treatment and 13 pt corners. Reuse the native materials and their earlier-iOS fallbacks. With Reduce Transparency, report sections become solid black. With Reduce Motion, the light leak stays still. [Artwork](zifr-ios/Zifr/Assets.xcassets/financial-light-leak.imageset/light-leak.png) · [Layout and materials in Figma](https://www.figma.com/design/H24OAtzCyo3eCYWlacU4Wm?node-id=3-136)

## Color and control states

| Use | Treatment |
| --- | --- |
| Selected report tile or segment | Slate blue `#2B4651`, 1 pt `#5E92BE` outline at 55% opacity, white figures. The Vault selected label is white. |
| Inactive report tile | `#1F313A` fill and `#BCC1BE` amount. Leave the tile unoutlined. Selection is conveyed by the fill, rim, and accessible selected state. |
| Monthly / Yearly and other pill pickers | `#171717` track. Inset the selected capsule evenly by 4 pt on every side. |
| Valid Save or Add | Green `#166A4E`. In an edit sheet, Save is subdued until a valid change exists. Restoring the original values returns it to the subdued state. |
| Entity identity and Assistant | Gold `#C1AA78` for entity accents and the Gemini glyph. Use SF Symbols for interface actions; use the original logos for institutions and services. |
| Red accents, destructive actions, and Inbox unread badges | Use MILOOM red `#A63830` wherever a new or revised v3 design calls for red. Use white text on filled red buttons. |
| Editable field | `#161D20` fill, 1 pt `#394950` border, 10 pt corners, 12 pt horizontal padding, at least 44 pt high. |

Financials uses slate-blue action buttons for Transactions, Spending by Category, and Tax Opportunities. Group the first two with Cash Flow and place Tax Opportunities below. Use a black-tinted glass date picker. [Color specimens](https://www.figma.com/design/H24OAtzCyo3eCYWlacU4Wm?node-id=3-52)

## Typography

Sizes are logical points at the default Dynamic Type size. Use system SF Pro for interface text and figures. Scale custom captions relative to their SwiftUI text role.

| Role | Size and weight | Application |
| --- | --- | --- |
| Report title | 16 pt semibold, uppercase | FINANCIALS, SERVICES, VAULT. Set 1 pt below the date; omit “report.” |
| Detail title | 20 pt semibold | Card, institution, subscription, and other detail headers. |
| Section heading | 14 pt regular, `#C6C6C6` | Sentence case above the section. Align its leading edge with panel content. |
| Row title and subtitle | 15 pt semibold / 12 pt regular | Name and amount on the primary line; date or payment source below. |
| Primary amount | 34 pt bold | The principal figure in a summary tile. |
| Metric caption | 13 pt regular, Times New Roman | Captions such as “Cash on hand.” Use 16 pt for the institution investment caption. |

The production serif is `TimesNewRomanPSMT`. The editable Figma samples use Tinos where Times New Roman is unavailable. [Typography specimens](https://www.figma.com/design/H24OAtzCyo3eCYWlacU4Wm?node-id=3-96)

## Geometry

| Relationship | Measure |
| --- | --- |
| Screen edge to outer panel | 20 pt per side. On a 393 pt iPhone the panel is 353 pt wide. |
| Outer panel corners | 24 pt radius |
| End of one section to next heading | 24 pt |
| Panel edge to content | 14 pt. Apply this inset once, including to headings. |
| Tile inset and list-row padding | 12 pt inside tiles; 12 pt horizontal and 8 pt vertical in list rows. |
| Heading to panel, or adjacent tiles | 8 pt |
| Label to value, or title to subtitle | 4 pt |

Use the Dashboard card width across reports and details. Let rows grow and paired fields stack at accessibility sizes. A compact icon or pill still needs a 44 pt touch target. Hide scroll indicators while keeping content scrollable.

## Screen and interaction patterns

- **Reports.** Keep the full-width summary tile with its two smaller contextual tiles. Changing selection updates the list it describes. On Financials, place the bank carousel above “Cash on hand by account.” On Services, place the logo carousel between the summary tiles and the Monthly / Yearly picker. Use 38 pt logos, clear arrow backgrounds, and an edge mask that fades logos beneath the arrows.
- **Navigation.** Order the Command Center tabs Financials, Services, Vault. Tapping a tab returns to its report; horizontal swiping changes pages. The + menu follows the active page. The Dashboard has a centered, outlined Assistant button and a separate Admin entry at the far left.
- **Details.** Use a back arrow and a trailing ellipsis for the editor. Keep the page header open on the background. A physical card lifts from its stack into its position on the detail page and tucks back into the same spot on return. Preserve that transition for standalone cards.
- **Sheets.** Start with the action title and item or entity name; group editable values in outlined fields. In Financials → Add Card, “Keep standalone” shows “Appears as a standalone card, with no institution attached.” “Select existing” reveals the institution picker. Switching placement preserves the draft.
- **Swipe actions.** In the Inbox, swipe right for Mark read and left for Delete. Clip the whole reveal to the panel’s 24 pt outer corners. Keep the moving edge square, carry the black halftone fade with it, and fill the row height. The 104 pt reveal pairs a white SF Symbol with a short label. Preserve each row’s full-swipe and confirmation behavior.

[Interaction specimens](https://www.figma.com/design/H24OAtzCyo3eCYWlacU4Wm?node-id=3-172)

## Implementation references

- Use `PhoneBentoStyle`, `PhoneBentoSpacing`, and `PhoneCommandCenterContentWidth` for tokens and geometry; `phoneSectionHeading()`, `PhoneReviewField`, and `PhoneReportPillPicker` for the repeated controls. [Shared SwiftUI components](zifr-ios/Zifr/Views/Components/SharedComponents.swift)
- Use the shared brand colors and swipe surfaces when extending an existing screen. [Brand colors](zifr-ios/Zifr/Extensions/Color+Zifr.swift) · [Swipe actions](zifr-ios/Zifr/Views/Components/ZifrSwipeActions.swift)
