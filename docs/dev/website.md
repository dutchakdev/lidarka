# Сайт: `site/` на GitHub Pages

Публічний сайт Lidarka: головна, політика приватності й підтримка, англійською та українською. Його адреси App Store Connect вимагає як Privacy Policy URL і Support URL ([реліз в App Store](../release/app-store.md)).

## Базова адреса

**`<base>` = `https://dutchakdev.github.io/lidarka`** (репозиторій `github.com/dutchakdev/lidarka`, Pages з GitHub Actions).

Це єдине місце в документації, де записано `<base>`; решта документів посилається сюди. Сторінки сайту використовують лише відносні посилання, тож від `<base>` не залежать.

| Сторінка | English | Українська |
|---|---|---|
| Головна | `<base>/` | `<base>/uk/` |
| Приватність (Privacy Policy URL) | `<base>/privacy/` | `<base>/uk/privacy/` |
| Підтримка (Support URL) | `<base>/support/` | `<base>/uk/support/` |

**Змінити адресу** (інший репозиторій або власний домен):
1. Оновити `<base>` вище.
2. Власний домен: Settings › Pages › Custom domain (файл `CNAME` для деплою через Actions не потрібен) і DNS у реєстратора.
3. Оновити Privacy Policy URL, Support URL і Marketing URL в App Store Connect.
4. Якщо змінилась адреса **репозиторію**: замінити `github.com/dutchakdev/lidarka` у `site/**/*.html`, `CONTRIBUTING.md`, `CODE_OF_CONDUCT.md`, `SECURITY.md`, `TRADEMARKS.md`, `.github/ISSUE_TEMPLATE/config.yml` і `README.md` (`git grep -l github.com/dutchakdev/lidarka`).

## Структура

```
site/
  index.html              EN · головна
  privacy/index.html      EN · політика приватності
  support/index.html      EN · підтримка (FAQ)
  uk/…                    те саме українською
  assets/style.css        стилі: токени DesignTokens, світла/темна тема
  assets/icon-256.png, icon-512.png, apple-touch-icon.png (180), favicon-32.png
  favicon.ico             16 / 32 / 48
```

- **Без збірки:** звичайні HTML і CSS, жодного JavaScript, зовнішніх шрифтів, трекерів, cookies чи аналітики. Шрифти — системний стек. `<meta name="referrer" content="no-referrer">`.
- **Інтерактив без JavaScript:** перемикачі режимів зйомки, видів переглядача й пресетів експорту — приховані `<input type="radio">` + `:checked ~`, тож працюють і без скриптів, і з клавіатури.

## Головна: секції

Макети всіх екранів — з [дизайну v1](../../design/lidarka-design-v1.pdf); кожна секція посилається на нього коментарем у HTML.

| # | Секція | Екран дизайну | Що показує |
|---|---|---|---|
| 1 | Hero | S01/S02, HUD зйомки | слоган, «Скануй що завгодно», HUD Object із живим кільцем покриття, картка «Деталі скану», банер добровільної підтримки та бейдж SUPPORTER ♥ |
| 2 | Принципи | S02 | «Твоє — назавжди»: безкоштовно, без акаунта, реклами, на пристрої, код на GitHub |
| 3 | Зйомка | S08, S11, S19 | три режими з підказками; клай-силует замість текстури — свідоме рішення 1.0 |
| 4 | Переглядач і редактор | S16, S17 | текстура / глина / сітка / обрізання XYZ |
| 5 | На пристрої й бібліотека | S15, S05, S12, S03 | фонова черга, сховище, «Огляд зйомки» (сирі кадри, покриття, вибір обробки), бібліотека сканів |
| 6 | Експорт | S20 | пресети, формати, оцінка розміру; «Розширено» — деталізація, текстури, одиниці, вісь |
| 7 | Пристрої | S02, S27 | повний скан і переглядач без LiDAR |
| 8 | Налаштування й підтримка | S26 | налаштування сканування/експорту, «Підтримати проєкт» |
| 9 | Фінал | — | CTA на чорному: заглушка App Store, GitHub, приватність |

- **Лише обсяг 1.0.** Макети не показують того, чого немає в релізі: режиму «Приміщення», обробки на Mac, чисел точності. Слова «open source» / «відкритий код» не вживаємо: ліцензія PolyForm Perimeter, тож кажемо «код на GitHub» ([план, §6](../02-product-plan.md)).
- **Макети, а не скріншоти.** Бібліотека й «Огляд зйомки» — статичні макети в HTML/CSS (без скриптів): вони лишаються різкими на будь-якому екрані й перекладаються разом зі сторінкою. Ілюстрації в hero і переглядачі — інлайн-SVG, пофарбовані токенами теми.
- **Бренд:** кольори — з `DesignTokens` ([дизайн-система](design-system.md)): монохром, акцент `#171717` у світлій темі й `#F8F8F6` у темній; колір лише для попереджень (`state.warning`). Тема — за `prefers-color-scheme`.
- **Доступність:** семантичні `header` / `nav` / `main` / `footer`, `lang` на `<html>` і на перемикачі мови, `hreflang`, посилання «Перейти до змісту», `aria-current` на поточній сторінці, контраст за матрицею токенів (≥ 4.5:1 для тексту).
- **Іконки** — лише зменшені копії `design/app-icon-1024.png`. Перегенерувати після зміни іконки:

```sh
for s in 512 256 180; do magick design/app-icon-1024.png -filter Lanczos -resize ${s}x${s} -strip site/assets/icon-$s.png; done
mv site/assets/icon-180.png site/assets/apple-touch-icon.png
magick design/app-icon-1024.png -filter Lanczos -resize 32x32 -strip site/assets/favicon-32.png
magick design/app-icon-1024.png -strip -define icon:auto-resize=48,32,16 site/favicon.ico
```

**Редагування.** Шапка й підвал однакові на всіх шести сторінках: змінюючи їх, змініть усі. Нова сторінка — тека з `index.html` в обох мовах, посилання в навігації кожної сторінки, перемикач мови вказує на відповідник. Текст політики приватності — той самий, що в [app-store.md](../release/app-store.md#політика-приватності-текст-для-сторінки): міняються обидва разом.

**Заглушка App Store** на головній (обидві мови, коментар `App Store:` у HTML): після виходу замінити офіційним бейджем Apple (Marketing Resources) з посиланням на застосунок.

## Перевірка локально

```sh
python3 -m http.server -d site 8000      # http://localhost:8000/
docker run --rm -v "$PWD/site:/site:ro" ghcr.io/validator/validator:latest vnu --skip-non-html --also-check-css /site
```

## Деплой

```mermaid
flowchart LR
  P["push у main<br/>(зміни в site/ або pages.yml)"] --> W[".github/workflows/pages.yml"]
  M["Run workflow (вручну)"] --> W
  W --> C["checkout → configure-pages<br/>→ upload-pages-artifact (site/)"]
  C --> D["deploy-pages → середовище github-pages"]
  D --> S["сайт: базова адреса"]
```

Workflow використовує офіційні дії `actions/configure-pages@v6`, `actions/upload-pages-artifact@v5`, `actions/deploy-pages@v5` (мажорні версії перевірено за релізами GitHub, грудень 2026). Права — мінімальні: `contents: read`, а для деплою `pages: write` та `id-token: write`.

**Один раз у репозиторії:** Settings › Pages › Build and deployment › Source: **GitHub Actions**. Без цього `configure-pages` падає.
