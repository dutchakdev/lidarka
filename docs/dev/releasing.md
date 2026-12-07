# Релізи й версії

Lidarka версіонується за [semver](https://semver.org/). Версія живе в одному файлі, `VERSION`. Реліз робить `scripts/release/release.sh`: рахує наступну версію з conventional commits, дописує `CHANGELOG.md`, комітить і ставить тег `vX.Y.Z`. Кожен TestFlight-білд, який App Store Connect прийняв (VALID), отримує тег `build/<N>` на своєму коміті. Руками версію ніхто не міняє.

| Що | Де | Хто пише |
|---|---|---|
| Версія (`CFBundleShortVersionString`) | `VERSION`: один рядок `MAJOR.MINOR.PATCH`, лише цифри | тільки `release.sh` |
| Номер білда (`CFBundleVersion`) | резервує диспетчер, останній — у `~/.lk-build/testflight-last-build` | `remote-xcode.sh run testflight` ([віддалені збірки](remote-builds.md)) |
| Історія змін | `CHANGELOG.md`, секція на версію | `release.sh` |
| Реліз | annotated-тег `vX.Y.Z` на коміті `chore(release): vX.Y.Z` | `release.sh` |
| TestFlight-білд | annotated-тег `build/<N>`, повідомлення `TestFlight <версія> (<N>)` | `remote-xcode.sh` після VALID |

Усі теги локальні. Публікує їх лише власник (`git push`), скрипти нічого не пушать.

## Політика semver

Рівень релізу — найвищий серед комітів від останнього тегу `v*`. Merge-коміти не рахуються, коміти зі змердженої гілки — рахуються.

| Коміт | До 1.0 (0.x) | Від 1.0 |
|---|---|---|
| `feat` | minor | minor |
| `fix`, `perf` | patch | patch |
| breaking: `type!:` або рядок `BREAKING CHANGE:` (`BREAKING-CHANGE:`) у тілі | minor | major |
| `docs`, `test`, `chore`, `ci`, `refactor`, `build`, `style`, `revert`, не-conventional | без релізу | без релізу |

- **0.x** — доки немає публічного релізу в App Store. До 1.0 API й формати ще ламаються, тому breaking піднімає лише minor.
- **1.0.0** робиться свідомо, разом із публічним релізом: `release.sh major`.
- **Примусовий рівень** (`major`, `minor`, `patch`) застосовується, хоч би що казали коміти. Приклад: реліз лише з `refactor` чи `docs`. Якщо від останнього тегу немає жодного коміту, релізу немає й так.
- Сам релізний коміт — `chore(release)`, тож у наступний реліз він не входить.

## Обмеження App Store

- **Лише три числа.** `CFBundleShortVersionString` — це до трьох чисел через крапку, без `-beta` чи `-rc`. Тому у `VERSION` суфіксів немає. Наш pre-release канал — TestFlight.
- **Версія росте після кожного релізу в App Store.** Щойно версію випущено, App Store Connect не приймає нових білдів із нею: наступний білд мусить мати вищу версію. Отже, перед поданням на рев'ю — реліз (`release.sh`), і далі вже нова версія.
- **Номери білдів монотонні.** Диспетчер видає номер більший і за UTC-хвилину (`YYYYMMDDHHmm`), і за останній виданий. Номер не залежить від версії й ніколи не повторюється, навіть після невдалого запуску.
- **TestFlight-білди можуть ділити версію:** `0.2.0 (202612061010)`, `0.2.0 (202612061130)`. Між релізами TestFlight-білдів може бути скільки завгодно. Нова версія потрібна тоді, коли є що назвати, і обов'язково — перед App Store.

## Як версія потрапляє в білд

1. `scripts/ci/common.sh` читає `VERSION` і перевіряє формат. Значення експортується як `LK_VERSION`, у лозі задачі з'являється рядок `<job>: version X.Y.Z (VERSION)`.
2. `project.yml` копії версії не має: `MARKETING_VERSION: "${LK_VERSION}"`. Після `xcodegen generate` задача перевіряє, що в `Lidarka.xcodeproj` стоїть саме ця версія. Якщо там інше значення (наприклад, хтось вписав число в `project.yml`), задача падає.
3. Кожен `xcodebuild` (build, test, testflight) додатково отримує `MARKETING_VERSION="$LK_VERSION"`.
4. Перевірка результату. `build` і `test` читають `CFBundleShortVersionString` зібраного `Lidarka.app`, у лозі: `Lidarka.app is version X.Y.Z (CFBundleShortVersionString = VERSION)`. `testflight` перевіряє архів **до** upload: якщо версія не збігається з `VERSION`, нічого не завантажується.

Якщо генеруєте проєкт руками для Xcode, передайте версію: `LK_VERSION="$(cat VERSION)" xcodegen generate`. Без неї версія в Xcode буде порожня.

Так само в білд потрапляє **коміт**: `common.sh` експортує `LK_COMMIT` (`git rev-parse --short=7 HEAD`, у лозі `<job>: commit abc1234`), `project.yml` пише його в Info.plist `LidarkaCommit`, а `build`, `test` і `testflight` логують ключ зібраного застосунку (розбіжність — лише попередження). Без цих скриптів застосунок показує `unknown`. Де він видний — [diagnostics](diagnostics.md#коміт-збірки).

## Команди

```sh
bash scripts/release/release.sh --dry-run          # план: версії, рівень, секція CHANGELOG; нічого не змінює
bash scripts/release/release.sh                    # auto: реліз, якщо є feat / fix / perf / breaking
bash scripts/release/release.sh --testflight       # реліз, потім TestFlight-білд релізного коміту
bash scripts/release/release.sh --appstore         # реліз, потім білд для App Store (без внутрішніх інструментів)
bash scripts/release/release.sh minor              # примусовий рівень: major | minor | patch
git push origin main v0.2.0                        # публікація релізу — вручну
git push origin 'refs/tags/build/*'                # build-теги — за бажанням
node --test scripts/release/*.test.cjs            # тести логіки версій і changelog, release.sh, перевірки App Store
```

`release.sh` **відмовляє** (exit 1, нічого не змінено), якщо:
- дерево брудне (змінені або невідстежувані файли);
- HEAD відʼєднаний або гілка не `main`;
- з HEAD не досяжний жоден тег `vMAJOR.MINOR.PATCH`;
- `VERSION` не дорівнює останньому тегу;
- новий тег уже існує.

`LK_RELEASE_ALLOW_BRANCH=1` знімає перевірку гілки. Це **лише для тестування самого скрипта**, наприклад `LK_RELEASE_ALLOW_BRANCH=1 bash scripts/release/release.sh --dry-run` на feature-гілці. Справжній реліз — тільки з `main`.

Коди виходу: 0 — реліз зроблено або релізувати нічого; 1 — відмова чи помилка; 2 — неправильні аргументи (зокрема `--testflight` разом з `--appstore`). З `--testflight` чи `--appstore` код виходу — це код диспетчера (див. [коди виходу](remote-builds.md#коди-виходу)). Якщо TestFlight-запуск не вдався, реліз (коміт і тег) лишається: білд можна повторити через `bash scripts/remote-xcode/remote-xcode.sh run testflight`.

## Потік

```mermaid
flowchart LR
  C["коміти на main<br/>feat · fix · perf · breaking · …"] --> R["release.sh<br/>останній тег v*, коміти від нього,<br/>рівень за політикою"]
  R -->|нічого релізувати| X["exit 0, без змін"]
  R --> W["VERSION + CHANGELOG.md<br/>коміт chore(release): vX.Y.Z"]
  W --> T["тег vX.Y.Z<br/>(annotated, секція changelog)"]
  T -->|--testflight| D["remote-xcode.sh run testflight<br/>резервує номер N"]
  D --> M["Mac: archive<br/>MARKETING_VERSION = VERSION, build N<br/>перевірка Info.plist → upload"]
  M -->|VALID| B["тег build/N на коміті<br/>TestFlight X.Y.Z (N)"]
  D2["remote-xcode.sh run testflight<br/>між релізами"] --> M
```

TestFlight-білд між релізами (`remote-xcode.sh run testflight` напряму) несе поточну `VERSION` і так само отримує тег `build/<N>`.

## Збірка для App Store

Внутрішні інструменти (`App/Internal`: галерея компонентів, лабораторії, режим скріншотів) компілюються лише з прапорцем `LIDARKA_INTERNAL`. `project.yml` не пише його сам, а бере з `${LK_INTERNAL_CONDITION}`. `scripts/ci/common.sh` задає цю змінну перед `xcodegen generate`:

| Збірка | `LK_INTERNAL_CONDITION` | Інструменти |
|---|---|---|
| `build`, `test`, `screens`, `testflight` | `LIDARKA_INTERNAL` | є, як і досі в кожному TestFlight-білді для команди |
| `appstore` (`testflight.sh --appstore`, `LK_APPSTORE=1`) | порожня | немає |
| `xcodegen generate` вручну, без змінної | порожня | лише в Debug (`#if DEBUG \|\| LIDARKA_INTERNAL`) |

Білд для App Store — це `bash scripts/remote-xcode/remote-xcode.sh run testflight --appstore` або `release.sh --appstore`. Він проходить той самий шлях, що й TestFlight (номер, архів, upload, VALID, тег `build/<N>`), і так само нічого не подає на рев'ю. Подати білд на рев'ю власник вибирає в App Store Connect. Три запобіжники, кожен зупиняє все до upload:

1. **На Linux, до Mac.** Диспетчер читає `project.yml` коміту (`scripts/release/internal-scan.cjs --spec`). Якщо `LIDARKA_INTERNAL` стоїть поза коментарем, запуск відхиляється з кодом 1. Номер білда не витрачається.
2. **Згенерований проєкт.** Після `xcodegen generate` `common.sh` шукає `LIDARKA_INTERNAL` у `project.pbxproj`. Знайшов — `App Store build refused`, нічого не зібрано.
3. **Бінарник.** Після архіву `internal-scan.cjs` шукає в коді застосунку назви внутрішніх типів (`ObjectCleanupLabScreen`, `SpaceCleanupLabScreen`, `ScreenshotFixture`, `FixtureLibrary`, `QuickLidarDiagnosticsView`) і рядки меню («AI cleanup lab», «AI space lab», «Internal tools»). Назви типів Swift зберігає в метаданих будь-якої збірки, де тип є, тож це надійна ознака. Короткі рядки (до 15 байт) компілятор може вбудувати в код, тому вони — лише друга перевірка, і рахуються лише як цілий C-рядок: «Lidarka AI cleanup lab» у заголовку PLY лабораторного прогону (FusionCore, є в кожній збірці) — не меню. До цього уточнення (v0.13.0) перевірка через цей рядок помилково відхиляла кожну App Store-збірку. Знайшов хоч щось — `App Store build refused`, нічого не завантажено.

У лозі кожного TestFlight-білда є рядок `internal tools in Lidarka: …`, і `test` друкує такий самий для Debug-збірки симулятора. Там маркери мають знаходитись: так видно, що перевірка бачить інструменти, коли вони є.

### Перевірка без завантаження

`bash scripts/remote-xcode/remote-xcode.sh run testflight --appstore --check` (задача `appstore-check`) проходить шлях App Store до upload і зупиняється. Нічого не потрапляє в App Store Connect, номер білда не резервується, тег не ставиться. Запускайте перед релізом і після змін у `project.yml`, `App/Internal` чи підписі.

1. Ті самі запобіжники 1–3, що вище.
2. Експорт архіву, підписаний для App Store (`ExportOptions.plist`: `method` = `app-store-connect`, `destination` = `export`). `.ipa` лишається на Mac.
3. Перевірка `.ipa`: bundle id, версія, номер, `ITSAppUsesNonExemptEncryption=false`, privacy manifest, жодного маркера внутрішніх інструментів, підпис **Apple Distribution**, `get-task-allow` = false. Потім `.ipa` видаляється.

У лозі (диспетчер повторює їх у підсумку `remote-xcode: App Store check: …`):

```
appstore-check: internal tools in Lidarka: none (0 of 8 markers)
appstore-check: internal tools: excluded (App Store candidate: the project without LIDARKA_INTERNAL, none in the binary)
appstore-check: the .ipa is signed by Apple Distribution: …
appstore-check: OK: version X.Y.Z, build N checked through the export; nothing uploaded (a check)
```

```mermaid
flowchart LR
  A["run testflight --appstore"] --> S{"project.yml коміту<br/>називає LIDARKA_INTERNAL?"}
  S -->|так| X1["exit 1 на Linux<br/>номер не витрачено"]
  S -->|ні| G["Mac: xcodegen з порожнім<br/>LK_INTERNAL_CONDITION"]
  G --> P{"прапорець у pbxproj?"}
  P -->|так| X2["refused, нічого не зібрано"]
  P -->|ні| AR["archive (Release)"]
  AR --> B{"маркери в бінарнику?"}
  B -->|так| X3["refused, нічого не завантажено"]
  B -->|ні| U["upload → VALID → тег build/N"]
```

### Лістинг App Store

Тексти, анкети, ціни, покупку й скріншоти для App Store Connect бере з `config/app-store/` задача `listing`: `bash scripts/remote-xcode/remote-xcode.sh run listing plan`, потім `run listing apply` ([app-store](../release/app-store.md#синхронізація-з-asc-задача-listing)). Номер версії в ASC — `version` з `listing.json` (`1.0.0`): він має дорівнювати `VERSION` білда, який `release.sh major --appstore` подасть на рев'ю. Задача білд не прикріплює й нічого не подає; тести — `node --test scripts/ci/*.test.cjs`.

## Як читати `CHANGELOG.md`

- **Секція на версію**, новіші зверху: `## [X.Y.Z] - YYYY-MM-DD` (дата релізу, UTC). Формат — [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
- **Групи:**
  - **Added** — `feat`;
  - **Changed** — breaking-зміни (першими, з позначкою **Breaking:** і текстом з `BREAKING CHANGE:`, якщо він є), потім `refactor`;
  - **Fixed** — `fix`;
  - **Performance** — `perf`.
  Інші типи в changelog не потрапляють.
- **Рядок** має вигляд `- **scope:** subject (hash)`. Subject береться з коміту як є, англійською. Хеш короткий: `git show <hash>` покаже зміну.
- **«Maintenance release: no user-facing changes.»** — примусовий реліз без таких змін.
- **Секції «Unreleased» немає:** секції генеруються під час релізу. Що піде в наступний реліз, показує `release.sh --dry-run`.
- **Білди версії:** `git tag -n1 -l 'build/*'` виведе рядки `build/<N>  TestFlight <версія> (<N>)`. Коміт білда: `git rev-list -n1 build/<N>`.
- Текст секції можна поправити звичайним комітом. Заголовок версії й дату не змінюйте.

**Бекфіл 0.1.0.** Тег `v0.1.0` стоїть на `79097ff` — коміті TestFlight-білда `202612051437`. Тег `build/202612051332` стоїть на `edf3f16`, `build/202612051437` — на `79097ff`. Відповідність sha ↔ номер узято з логів `build/remote/*-testflight.log`, бо `~/.lk-build/history.tsv` sha не зберігає. Коміти після `79097ff` (scan bundle, ключі налаштувань тощо) увійдуть у наступний реліз.
