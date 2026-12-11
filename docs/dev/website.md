# Website: `site/` on GitHub Pages

Public website for Lidarka: landing page, privacy policy, and support in English, Ukrainian, Spanish, and Simplified Chinese. App Store Connect requires these URLs as the Privacy Policy URL and Support URL ([App Store release](../release/app-store.md)).

## Base URL

**`<base>` = `https://dutchakdev.github.io/lidarka`** (repository `github.com/dutchakdev/lidarka`, Pages deployed via GitHub Actions).

This is the single place in the documentation where `<base>` is recorded; all other documents link here. Website pages use relative links only, so they do not depend on `<base>`.

| Page | English | Українська | Español | 简体中文 |
|---|---|---|---|---|
| Home | `<base>/` | `<base>/uk/` | `<base>/es/` | `<base>/zh/` |
| Privacy (Privacy Policy URL) | `<base>/privacy/` | `<base>/uk/privacy/` | `<base>/es/privacy/` | `<base>/zh/privacy/` |
| Support (Support URL) | `<base>/support/` | `<base>/uk/support/` | `<base>/es/support/` | `<base>/zh/support/` |

**To change the URL** (another repository or a custom domain):
1. Update `<base>` above.
2. Custom domain: Settings › Pages › Custom domain (a `CNAME` file is not needed when deploying via Actions) and DNS at your registrar.
3. Update Privacy Policy URL, Support URL, and Marketing URL in App Store Connect.
4. If the **repository** URL changed: replace `github.com/dutchakdev/lidarka` in `site/**/*.html`, `CONTRIBUTING.md`, `CODE_OF_CONDUCT.md`, `SECURITY.md`, `TRADEMARKS.md`, `.github/ISSUE_TEMPLATE/config.yml`, and `README.md` (`git grep -l github.com/dutchakdev/lidarka`).

## Structure

```
site/
  index.html              EN · home
  privacy/index.html      EN · privacy policy
  support/index.html      EN · support (FAQ)
  uk/…                    same pages in Ukrainian
  es/…                    same pages in Spanish
  zh/…                    same pages in Simplified Chinese (lang="zh-Hans")
  assets/style.css        styles: DesignTokens palette, light/dark theme
  assets/icon-256.png, icon-512.png, apple-touch-icon.png (180), favicon-32.png
  favicon.ico             16 / 32 / 48
```

- **No build step:** plain HTML and CSS, zero JavaScript, no external fonts, trackers, cookies, or analytics. Fonts use the system stack (including system CJK fallbacks). `<meta name="referrer" content="no-referrer">`.
- **Zero-JS interactivity:** capture mode switches, viewer modes, and export presets use hidden `<input type="radio">` + `:checked ~`, and the 4-language switcher uses a native `<details class="lang-menu">` dropdown, so everything works without scripts and from the keyboard.

## Home Page Sections

All screen mockups come from [design v1](../../design/lidarka-design-v1.pdf); each section references it via an HTML comment.

| # | Section | Design screen | What it shows |
|---|---|---|---|
| 1 | Hero | S01/S02, capture HUD | tagline, "Scan anything.", Object HUD with live coverage ring, "Scan details" card, voluntary support note (four tiers, the same thanks), and a tier badge (`HERO ♥`) |
| 2 | Principles | S02 | "Yours — forever.": free, no account, no ads, on-device, source on GitHub |
| 3 | Capture | S08, S11, S19 | three modes with guidance; flat clay silhouette instead of texture is a deliberate 1.0 choice |
| 4 | Viewer & editor | S16, S17 | texture / clay / wireframe / X·Y·Z crop |
| 5 | On-device & library | S15, S05, S12, S03 | background queue, honest storage, "Review shoot" (raw frames, coverage, processing choice), scan library |
| 6 | Export | S20 | presets, formats, size estimate; "Advanced" — decimation, textures, units, up-axis |
| 7 | Devices | S02, S27 | full scanning and no-LiDAR viewer/converter |
| 8 | Settings & support | S26 | scan/export settings, "Support the project" |
| 9 | Closing CTA | — | dark CTA band: App Store placeholder, GitHub, privacy |

- **1.0 scope only.** Mockups do not show features outside 1.0: Room mode, Mac companion processing, or numeric accuracy claims. We do not use the phrase "open source": the license is PolyForm Perimeter, so we say "source on GitHub" / "public source" ([Product Plan, §6](../02-product-plan.md)).
- **HTML/CSS mockups instead of screenshots.** The library and "Review shoot" views are static HTML/CSS mockups (no scripts): they stay razor-sharp on any display and translate right along with the page. Hero and viewer illustrations are inline SVGs colored with theme tokens.
- **Brand:** colors come from `DesignTokens` ([design system](design-system.md)): monochrome, `#171717` accent in light mode and `#F8F8F6` in dark mode; color is reserved for warnings (`state.warning`), errors, and XYZ axes. Theme follows `prefers-color-scheme`.
- **Accessibility:** semantic `header` / `nav` / `main` / `footer`, `lang` on `<html>` and language links, reciprocal `hreflang` links (`en`, `uk`, `es`, `zh-Hans`, `x-default`), "Skip to content" link, `aria-current="page"` on the current nav item and `aria-current="true"` on the active locale, contrast per the token matrix (≥ 4.5:1 for text).
- **Icons** are downscaled copies of `design/app-icon-1024.png` only. Regenerate after changing the icon:

```sh
for s in 512 256 180; do magick design/app-icon-1024.png -filter Lanczos -resize ${s}x${s} -strip site/assets/icon-$s.png; done
mv site/assets/icon-180.png site/assets/apple-touch-icon.png
magick design/app-icon-1024.png -filter Lanczos -resize 32x32 -strip site/assets/favicon-32.png
magick design/app-icon-1024.png -strip -define icon:auto-resize=48,32,16 site/favicon.ico
```

**Editing.** The header and footer are shared across all twelve pages: when changing them, update all twelve. A new page is a directory with `index.html` in all four languages, navigation links on every page, and language switcher + `hreflang` entries pointing to its equivalents. The English privacy policy text matches [app-store.md](../release/app-store.md#privacy-policy-page-text): keep both in sync.

**App Store placeholder** on the home page (all four languages, comment `App Store:` in HTML): after launch, replace with Apple's official badge (Marketing Resources) linking to the App Store listing.

## Local Verification

```sh
python3 -m http.server -d site 8000      # http://localhost:8000/
docker run --rm -v "$PWD/site:/site:ro" ghcr.io/validator/validator:latest vnu --skip-non-html --also-check-css /site
```

## Deployment

```mermaid
flowchart LR
  P["push to main<br/>(changes in site/ or pages.yml)"] --> W[".github/workflows/pages.yml"]
  M["Run workflow (manual)"] --> W
  W --> C["checkout → configure-pages<br/>→ upload-pages-artifact (site/)"]
  C --> D["deploy-pages → github-pages environment"]
  D --> S["site: base URL"]
```

The workflow uses the official actions `actions/configure-pages@v6`, `actions/upload-pages-artifact@v5`, and `actions/deploy-pages@v5` (major versions verified against GitHub releases, December 2026). Permissions are minimal: `contents: read`, plus `pages: write` and `id-token: write` for deployment.

**One-time repository setup:** Settings › Pages › Build and deployment › Source: **GitHub Actions**. Without this, `configure-pages` fails.
