# Design System: Remote Buddy Website

## 1. Visual Identity & Genre
- **Genre**: `modern-minimal` (restrained technical hardware-utility craft, bilingual `zh-CN` / `en`).
- **Paper & Ink**: Cool mineral off-white paper (`--color-paper: oklch(98.5% 0.005 235)`) layered over secondary band paper (`--color-paper-2: oklch(96.2% 0.009 236)`), paired with deep navy-slate ink (`--color-ink: oklch(21.5% 0.048 256)`).
- **Accent & Hardware Navy**: Deep teal accent (`--color-accent: oklch(44% 0.115 183)`) for primary interactive focus, active pills, and filled controls; brand deep hardware navy (`--color-navy: oklch(26% 0.078 256)`) and bright mint (`--color-mint: oklch(80% 0.125 182)`) reserved for the tactile remote device and the `#how` dark architectural workflow band.
- **Typography**: Self-hosted system display/body sans stacks (`SF Pro Display` / `PingFang SC` / `Hiragino Sans GB` / `Segoe UI`) with zero external font CDNs for reliable fast loads; monospace (`--font-outlier`) for HID usages, firmware codes, keyboard shortcuts, and counters (`tabular-nums`).

## 2. Structural Grammar & Tokens
- **Spacing scale (`--space-*`)**: Strict 4px scale (`2, 4, 8, 12, 16, 24, 40, 64, 96, 144`) applied to every `padding`, `margin`, and `gap`. Multi-column grids share `--gap-columns: 24px` (`16px` under `40rem`).
- **Surface rule**: 1px hairline borders (`--color-rule`) with crisp `12px` / `16px` radii and flat surfaces (`--shadow-card: none`), reserving elevation shadows solely for the hero remote hardware stage and active 3D gallery focus slide. Never stack bordered cards inside bordered cards or add 4px accent side stripes.
- **Section openings**: Direct display headings and concise leads; never prepend small decorative eyebrows above section heads.
- **Iconography & Chrome**: Unified stroke inline SVGs (`aria-hidden="true"`) replacing emoji glyphs; real framed macOS app screenshots without synthetic window traffic-light dots.

## 3. Page Architecture (Shared Across All 10 Routes)
- **Header (`.nav`)**: Single inline navigation bar (`min-height: 64px`) with Remote Buddy icon/mark, concise route links, and bilingual pill toggle (`中文 | English`).
- **Homepage (`index.html`, `index.en.html`)**: `Stage` hero (typographic lockup, 1 primary filled CTA + 1 outlined secondary CTA, spec items, tilted capsule `#talk` remote echoing the app/menubar icon alongside animated signal bars and live workspace pane), alternating paper/mist bands for `<ol>` features, highlights, scenarios, Cathedral 3D gallery, video stage, compatibility split, dark navy `#how` signal pipeline, privacy rules, and grounded footer.
- **Subpages (`device*`, `g9n9n-compatibility*`, `faq*`)**: Clean left-aligned `Banner` header (`.downloads-head`), `.devices-table-wrap` responsive tables, `.devices-grid` hardware/guide cards, and expandable `.troubleshooting-card` `<details>` panels on FAQ.
- **Downloads (`downloads/`)**: Shares the site `<header>`, `<footer>`, and OKLCH design tokens while preserving its original `main` body, `downloads.js` manifest logic, and macOS teal vs. Windows blue dual-platform visual hierarchy.
