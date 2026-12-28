# Blueprint brand identity

The current implementation uses the existing cobalt plan icon and a simplified matching mark. The original creative studies remain available as future alternatives. Architect’s Studio remains an exploratory workspace reference and native appearance requirements continue to guide the application. The explicit current design selection in [interface.md](interface.md) points to the brand board; confirm the intended workspace selection before changing either reference.

## From thought to form

Blueprint is a creative studio for developing software ideas. It should feel thoughtful, inventive, precise and quietly confident.

- Primary tagline: **Discuss it. Design it. Build it.** (existing product promise)
- Supporting headline: **Give your ideas shape.**
- Positioning: a creative partner that happens to build software.
- Avoid generic AI sparkles, robot imagery, terminal aesthetics and construction clichés.

## Logo and app icon

The current brand mark is a framed plan divided into three distinct panels. It mirrors the existing application icon and suggests ideas being organized into a working form. Use the bold cobalt symbol on light backgrounds and the ivory variant on dark brand canvases. Pair the symbol with the title-case Blueprint wordmark and retain generous space around the mark.

The application icon retains its rich blue rounded-square tile, fine drafting grid and outlined plan for large sizes. The compact icon artwork uses the same silhouette without the fine grid and dashed outline, so the three-panel geometry remains readable at 16, 32 and 64 pixels. Native appearance and semantic colors continue to apply within the working interface.

| Asset | Purpose |
|---|---|
| [Primary mark](../docs/assets/branding/blueprint-mark.svg) | Editable vector symbol in cobalt |
| [Reversed mark](../docs/assets/branding/blueprint-mark-reversed.svg) | Ivory symbol on dark surfaces |
| [Wordmark lockup](../docs/assets/branding/blueprint-lockup.svg) | Name and symbol for light backgrounds |
| [Reversed wordmark lockup](../docs/assets/branding/blueprint-lockup-reversed.svg) | Matching transparent ivory logo for dark backgrounds |
| [Template mark](../Resources/BlueprintMark.png) | Transparent 256 × 256 application resource, suitable for native tinting |
| [Compact icon source](../docs/assets/branding/blueprint-icon-compact.svg) | Editable artwork for small macOS icon sizes |
| [Application icon](../Resources/Blueprint.icns) | Native packaged, multi-resolution icon |
| [README hero light](../docs/assets/branding/readme-hero.png) and [dark](../docs/assets/branding/readme-hero-dark.png) | Recognisable identity using the full-size application icon |
| [Product social preview](../docs/assets/branding/social-preview.png) | 1280 × 640 share image with the native icon, established brand typography and actual Fieldnote design workspace capture |
| [Social preview renderer](../docs/assets/branding/social-preview.swift) | Editable AppKit composition using the packaged icon source and genuine native screenshot |

The compact exports were rendered using `sips`, packaged with `iconutil` and extracted again for comparison. The 128 pixels and larger icon representations were confirmed pixel-identical to the previous bundle. The 16 and 32 pixel designs were inspected against the previous versions at enlarged size for silhouette readability.

The light and reversed lockups share the same geometry and typography. Both were rendered with native AppKit on their intended ivory and graphite backgrounds and inspected at 356 × 100 and 178 × 50 pixels. The reversed ivory foreground has approximately 15:1 contrast on graphite.

### Identity studies

[Visual brand board](designs/brand-board/preview.html) compares three exploratory directions:

- **01 – The Draft:** open angular B, architectural drafting geometry, ivory on cobalt, clean sans-serif wordmark. The closest expression of 'from thought to form'.
- **02 – The Folio:** folded plan sheet, cobalt on ivory, editorial serif wordmark. Warm, tactile and document-oriented; may read as a generic document utility at small sizes.
- **03 – The Form:** open architectural frames surrounding a rising geometric shape, bright blue on graphite, modern sans-serif wordmark. Abstract and technical, with a less literal connection to the name.

The board includes illustrative 64, 32 and 16 px icon studies, logo lockups, mark treatments, palette samples and light/dark welcome presentations using The Draft. These remain exploratory design references. The current shipped identity uses the existing plan mark described above rather than any of these studies.

## Reference colour palette

| Role | Colour | Hex |
|---|---|---|
| Signature | Blueprint Blue | #2454D6 |
| Deep brand blue | Ink Blue | #17358C |
| Dark appearance accent | Drafting Blue | #88A4FF |
| Editorial paper | Warm Ivory | #F5F2E9 |
| Dark brand canvas | Graphite | #191D26 |
| Light brand text | Carbon | #202632 |

Use cobalt selectively for primary actions, selections and identity. Ivory and graphite are optional brand presentation backgrounds, not mandatory application themes. Retain system light/dark appearance, semantic native surfaces and accessible contrast. Status colours retain their semantic meaning.

For branded surfaces, use the following measured colour pairings. Contrast ratios are calculated from the palette's hexadecimal values.

| Foreground / background | Contrast | Suggested use |
|---|---:|---|
| Carbon / Warm Ivory | 13.55:1 | Light editorial text |
| Ink Blue / Warm Ivory | 9.75:1 | Deep-blue editorial titles and product messaging |
| Blueprint Blue / Warm Ivory | 5.66:1 | Light accent text or ivory text on a cobalt action |
| Warm Ivory / Graphite | 15.07:1 | Dark editorial text and reversed identity |
| Drafting Blue / Graphite | 7.07:1 | Dark accent text and links |

Blueprint Blue on Graphite (2.66:1) and Drafting Blue on Warm Ivory (2.13:1) have insufficient contrast for ordinary text or meaningful control outlines. Use the appearance-specific accents above. Continue using native semantic colours for application text, surfaces and status indicators.

## Typography and graphic language

Use native SF Pro for everyday application typography, a carefully spaced sans-serif wordmark and optional system serif headings in editorial brand presentations. Monospace is reserved for code and technical details.

Use open frames, cropped plan outlines and occasional fine drafting lines in marketing and brand presentations. The working interface remains quiet, with conversation and useful artifacts as the focus. Avoid persistent grids behind text, ornamental metadata and excessive cards.

## Voice

Speak like a capable creative colleague: warm, direct, specific and honest. Never imply every suggestion is a commitment or that AI usage is unlimited.

- Welcome: Give your ideas shape.
- Supporting copy: Choose a local folder to explore a new idea or rethink something you’re building.
- Composer: Describe an idea or ask a question…
- Designs empty state: Give your idea a visual direction.
- Specification update: Updated the interface specification.
- General implementation action: Build.
- Scoped proposal: Run task, or Queue task if another task is active.
- Recommendation actions: Discuss, Add to checklist and Prepare task.
- Waiting work: Development queue, with pause and review controls.
- Active build: Building from your specification. (Only during an actual active build.)
- Product description: A native macOS workspace for thinking through ideas, exploring designs and building software with Codex.

The README presentation now includes a matching [dark hero variant](../docs/assets/branding/readme-hero-dark.png) with the existing mark, graphite canvas, ivory wordmark and drafting-blue accent. Light and dark renders were checked at desktop and compact widths.

The product social preview pairs the established identity with a genuine native Fieldnote design workspace capture. The raster source uses the earlier managed-account Fieldnote Studio design-comparison screenshot, cropped to the native window while keeping all visible application controls intact. Its local renderer produces a deterministic 1280 × 640 PNG, and the result was inspected at full size and a 480-pixel share-preview width. The native application icon, mark and palette continue to provide the core brand expression. The README’s [current comparison capture](../docs/screenshots/fieldnote-workspace-designs-final-20261223.jpg) uses the refreshed native interface with copies of the same Fieldnote concepts and a representative planning conversation in an isolated local fixture. The [earlier managed-account capture](../docs/screenshots/fieldnote-workspace-designs-20261223.jpg) remains available as workflow evidence.

## Application and next decisions

The identity is integrated into the welcome experience, toolbar, assistant messages, About window and README. In working views, prefer a small mark or project title. The app icon should be the strongest brand expression. Preserve the existing planning-first layout and native controls.

The current plan mark is the working identity. The alternative studies can inform future decisions about a broader redesign if approved. The wordmark uses system-available sans-serif typography, and no external font is bundled.

## Native application verification

The welcome screen was inspected in an isolated demo before and after the identity change. The [previous welcome](../docs/screenshots/welcome-brand-before.jpg), [current light appearance](../docs/screenshots/welcome-brand-light.jpg) and [current dark appearance](../docs/screenshots/welcome-brand-dark.jpg) show actual application states. Project opening, empty specification and design views, build guidance, image-generation guidance, routine configuration, team prompt generation, About and existing conversations were checked in the rebuilt app.
