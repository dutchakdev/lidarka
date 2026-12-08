# Реліз в App Store

Що потрібно, щоб Lidarka вийшла в App Store: тексти лістингу, відповіді на анкети App Store Connect (ASC), нотатки для App Review і чекліст сабміту. Білди й версії описані в [releasing](../dev/releasing.md), тут — усе, що заповнюється в ASC. План релізу з треками й воротами G1/G2 — у [1.0-plan](1.0-plan.md).

**Єдине джерело лістингу — `config/app-store/`**: `listing.json` (короткі поля, URL, категорії, вікова анкета, ціни, покупка, порядок скріншотів) і текстові файли поруч (описи, нотатки для App Review). Тексти живуть лише там; цей документ пояснює, чому вони такі, і не копіює їх. У ASC їх заливає задача [`listing`](#синхронізація-з-asc-задача-listing).

```mermaid
flowchart LR
  C["run testflight --appstore --check<br/>шлях App Store без upload"] --> R["release.sh major --appstore<br/>v1.0.0 + тег + білд VALID"]
  R --> T["тест на пристроях<br/>протокол, G1 і G2"]
  L["run listing apply<br/>лістинг, анкети, покупка, скріншоти"] --> M
  T --> M["ASC вручну: App Privacy, угода,<br/>контакт App Review, білд, покупка у версії"]
  M --> S["Submit for Review<br/>(вручну, власник)"]
  S --> P["Manual release<br/>після Approve"]
```

Сабміт і реліз робить лише власник, у веб-інтерфейсі ASC. Скрипти репозиторію нічого на рев'ю не відправляють; метадані змінює лише задача `listing`, і лише ті поля, що є в `config/app-store/`.

## Синхронізація з ASC: задача `listing`

```mermaid
flowchart LR
  F["config/app-store/<br/>listing.json + *.txt"] --> P["run listing plan<br/>що відрізняється (лише GET)"]
  SC["screens-запуск<br/>~/lk-build/screens/run-id"] --> P
  P --> A["run listing apply<br/>ASC = репозиторій"]
  A --> P2["run listing plan<br/>0 change(s)"]
  A -. ніколи .-> X["Submit, Release,<br/>білд, TestFlight"]
```

```sh
bash scripts/remote-xcode/remote-xcode.sh run listing plan                 # що змінилося б; нічого не пише
bash scripts/remote-xcode/remote-xcode.sh run listing apply                # заливає; повторний запуск нічого не змінює
bash scripts/remote-xcode/remote-xcode.sh run listing plan --variant noai --screens 20261207T203528Z-10379363
node scripts/ci/asc-listing.cjs check [--variant ai|noai] [--screens build/screens/<run-id>]   # Linux: ліміти ASC, без мережі
node --test scripts/ci/asc-listing.test.cjs                                # те саме + plan/apply проти фейкового ASC
```

- **Де:** на build-Mac, бо ключ ASC лише там (`~/.appstoreconnect/lidarka.env`); `scripts/ci/listing.sh` підвантажує його як `testflight.sh` і маскує в усьому виводі. Скрипт — `scripts/ci/asc-listing.cjs` (Node без залежностей, JWT-клієнт `asc.cjs`; 429/5xx/мережа — до 6 повторів, POST — лише після 429).
- **Варіант:** `--variant ai|noai`, за замовчуванням — як у коді (`ReleaseScope.current.aiProcessing`). Один варіант на всі поля.
- **Скріншоти:** `--screens <run-id>` — запуск `screens`, що ще лежить на тому Mac (там зберігаються три останні); без нього — найновіший у `build/screens/` цього checkout-а. Перевіряються розміри й `sizes.tsv` запуску. Набір міняється, лише коли MD5 файлів не збігаються з `sourceFileChecksum` в ASC: однакові кадри лишаються, решта видаляється, нові завантажуються (reserve → PUT частин → commit з MD5), скрипт чекає `COMPLETE` і ставить порядок. iPhone 6.9″ — `APP_IPHONE_67` (окремого `APP_IPHONE_69` API не має; 1320 × 2868 цей слот приймає, перевірено 2026-12-08), iPad 13″ — `APP_IPAD_PRO_3GEN_129`.
- **`plan`** лише читає (кожен не-GET запит він відхиляє сам) і друкує `= …` (збігається) або `~ would …` (зміна); останній рядок `asc-listing: OK: plan, variant …: N change(s) to make`. **`apply`** робить ці зміни й закінчується `OK: apply …: N change(s) made; nothing submitted`. Після `apply` наступний `plan` має дати `0 change(s)`.
- **Що задає:** Content Rights; App Information — категорії, Name, Subtitle і Privacy Policy URL для кожної локалі (uk — `…/uk/privacy/`), відповіді вікової анкети; версію (немає редагованої — створює: iOS, `version` з `listing.json`, Manual release) — Copyright, Description, Keywords, Promotional Text, Support і Marketing URL, нотатки App Review і «Sign-in required: No»; ціну Free і доступність у всіх територіях — **лише якщо їх ще не задано**; покупку `com.dutchakdev.lidarka.supporter` (створює, якщо немає): Reference Name, review note, Family Sharing вимкнено, Display Name і Description для кожної локалі, ціну $4.99 (USA, решта — еквіваленти Apple), усі території, review screenshot; скріншоти iPhone 6.9″ і iPad 13″ для кожної локалі в порядку з `listing.json`.
- **Чого не робить ніколи:** Submit for Review, Release, не прикріплює білд, не чіпає TestFlight, не видаляє застосунок, версії, білди, локалі чи покупку, не пише контакт App Review (ім'я, телефон, email — їх у репозиторії немає й не буде). Усе це, і те, чого API не вміє, скрипт друкує рядками `asc-listing: owner: …`.
- **Номер версії — `1.0.0`**, а не `1.0`: ASC приймає для версії лише білд з тим самим `CFBundleShortVersionString`, а `release.sh major` дасть `1.0.0`. Автоматично створену при записі застосунку версію «1.0» скрипт перейменовує (поки вона в Prepare for Submission).

## Два варіанти: з AI і без AI

Чи входить «AI-обробка» в 1.0, вирішує поріг G2 ([план продукту, §6](../02-product-plan.md#6-обсяг-робіт-mvp--v2)): після протоколу на iPhone. Тому кожен текст, який залежить від AI, тут має два варіанти. Беремо **один** варіант на всі поля, той, що відповідає білду на рев'ю (App Review 2.3: опис лише того, що є в застосунку).

| Поле | Без AI (за замовчуванням) | З AI |
|---|---|---|
| Promotional text | [без AI](#лістинг) | [з AI](#лістинг) |
| Description | [базовий текст](#description-4000) | базовий + [заміни для AI](#з-ai-заміни-в-описі) |
| Скріншоти | [5 кадрів](#скріншоти), файли `…-noai.png` | [7 кадрів](#скріншоти): ті самі 5 без суфікса + `ai-supporter`, `versions-supporter` |
| Покупка: Description, Review notes, review screenshot | [таблиця](#покупка-в-застосунку-підтримати-проєкт), колонка «без AI» | колонка «з AI» |
| Нотатки для App Review | [`review-notes-noai.txt`](#нотатки-для-app-review) | [`review-notes-ai.txt`](#нотатки-для-app-review) |
| Застосунок: екран підтримки, родмап | як зараз | тексти з [support-purchase](../dev/support-purchase.md#тексти-для-10) у тому ж релізі |

## Лістинг

Локалі: **English (U.S.)** — основна, бо `developmentLanguage: en`; **Ukrainian** (`uk`). Тексти — у `config/app-store/listing.json` › `locales`; ліміти ASC перевіряє `asc-listing.test.cjs` (і `asc-listing.cjs check`) для обох варіантів.

| Поле (ліміт ASC) | Де | Примітка |
|---|---|---|
| Name (30 символів) | `locales.<l>.name` | — |
| Subtitle (30) | `locales.<l>.subtitle` | — |
| Promotional text (170) | `locales.<l>.promotionalText.noai` / `.ai` | різний для варіантів |
| Keywords (**100 байтів**) | `locales.<l>.keywords` | ASC рахує байти UTF-8: кирилиця — 2 байти на літеру |
| Description (4000) | `config/app-store/<l>/description-noai.txt` / `description-ai.txt` | [нижче](#description-4000) |
| Privacy Policy, Support, Marketing URL | `locales.<l>.privacyPolicyUrl`, `supportUrl`, `marketingUrl` | uk — сторінки `/uk/…` сайту |

**Українські Keywords скорочено до 96 байтів** (2026-12-08): у первісному списку було 95 символів, але 151 байт, і ASC його не прийняв би. Прибрано найменш потрібне: «сканування» (є «скан» і «сканер» з Name), «об'єкт», «хмара точок». Інший вибір — правкою `listing.json`; тест не пропустить понад 100 байтів.

«Кімнати» в промотексті — це Швидкий LiDAR (меш кімнати), не режим «Приміщення» з планом. Слова з Name окремо в Keywords не повторюємо: App Store індексує їх і так. Keywords називають лише те, що вже є в релізі; «room», «floor plan» і «measure» додаємо разом із режимом «Приміщення» та вимірюванням.

**Категорії:** основна — **Graphics & Design**, додаткова — **Utilities**. У Graphics & Design менше застосунків, ніж у Photo & Video, і там уже стоять 3D-інструменти. **Ціна:** Free, усі території; одна добровільна покупка — нижче. **Age rating:** [анкета](#вікова-категорія) → **4+**.

**What's New:** для першої версії ASC цього поля не показує. Від 1.0.1 — коротко, що змінилось для людини, en і uk.

### Description (4000)

Опис оновлюємо з кожним релізом, який додає режим. Базовий текст (`description-noai.txt`) — для обсягу 1.0 без AI: Об'єкт, Ділянка, Швидкий LiDAR, обробка на пристрої, переглядач, базове редагування, експорт, AR, імпорт. Формулювання звірено з білдом 2026-12-07: «усі основні функції безкоштовні» (не «усе»), «Відповідність LiDAR ±N мм» (не «точність»), «код на GitHub» (не «open source»), фон обробки — як є на iPhone і iPad. Тест не пропускає в лістингу «open source», «Apache», «all features» і незаповнені `<…>`.

«±4 мм» — приклад формату, не обіцянка: число в застосунку своє для кожного скану. Фраза «Код застосунку — на GitHub» правдива: репозиторій публічний з 2026-12-07.

#### З AI: заміни в описі

Лише якщо «AI-обробка» в білді на рев'ю (G2 пройдено). `description-ai.txt` — той самий базовий текст із двома змінами: абзац «FREE, FOR REAL» / «СПРАВДІ БЕЗКОШТОВНО» розповідає про ранній доступ підтримувачів до AI на пристрої (Neural Engine, без інтернету, нічого не завантажує; «ми не продаємо функції, а дякуємо ними»), а в «VIEW, EDIT, EXPORT» / «ПЕРЕГЛЯД, РЕДАГУВАННЯ, ЕКСПОРТ» після рядка про обрізання — рядок про AI-обробку (предмет: лишає предмет без столу, кімнати й рук; кімната: прибирає людей і дрібні дірки; результат — нова версія, оригінал лишається). Міняючи один файл, перевір, чи не треба змінити й другий.

## Скріншоти

| Набір | Розмір (портрет) | Потрібен |
|---|---|---|
| iPhone 6.9″ | 1320 × 2868 | так |
| iPad 13″ | 2064 × 2752 | так, бо `TARGETED_DEVICE_FAMILY` = iPhone + iPad |

Менші дисплеї ASC масштабує з цих.

**Пайплайн:** `bash scripts/remote-xcode/remote-xcode.sh run screens` знімає з симуляторів iPhone 18 Pro Max і iPad Pro 13″ кожен екран фікстурної бібліотеки, uk і en, світла й темна тема, і кладе PNG у `build/screens/<run-id>/` з перевіреними розмірами ([скріншоти](../dev/screenshots.md)). **Один запуск знімає обидва варіанти:** кадри без суфікса — білд як є (з AI, поки `ReleaseScope.aiProcessing` увімкнено), кадри `-noai` — той самий білд з вимкненою AI-обробкою (аргумент лише режиму скріншотів, [як це працює](../dev/screenshots.md#два-варіанти-з-ai-і-без-ai)). Перезнімати після рішення G2 не треба.

**Фінальний набір**, однаковий для iPhone 6.9″ (`iphone69-…`) і iPad 13″ (`ipad13-…`, не `ipad13-landscape`), окремо для кожної локалі ASC (`en` → English (U.S.), `uk` → Ukrainian), світла тема, у цьому порядку:

| # | Без AI | З AI | Що видно |
|---|---|---|---|
| 1 | `<d>-<l>-light-library-noai.png` | `<d>-<l>-light-library.png` | 8 сканів: об'єкти, Швидкий LiDAR (вітальня, стіл у саду), сирі дані, помилка, імпорт GLB; банер обробки |
| 2 | `<d>-<l>-light-viewer-noai.png` | `<d>-<l>-light-viewer.png` | текстурована керамічна ваза, розміри, AR і експорт під рукою; з AI — ще кнопка AI-обробки з позначкою раннього доступу |
| 3 | — | `<d>-<l>-light-ai-supporter.png` | аркуш AI-обробки над переглядачем «Синього дивана»: «Предмет вирізано» / «Object cut out», що прибрано (частка, стіл і кімната), нова версія, оригінал лишився |
| 4 | `<d>-<l>-light-export-noai.png` | `<d>-<l>-light-export.png` | пресети «Друк / AR-Веб / Гра / Сирі дані», формати |
| 5 | `<d>-<l>-light-details-noai.png` | `<d>-<l>-light-details.png` | розміри, трикутники, текстура, обсяги на диску |
| 6 | — | `<d>-<l>-light-versions-supporter.png` | «Деталі» дивана, «Версії моделі»: «Оригінал» і «AI: вирізаний предмет» (поточна) |
| 7 | `<d>-<l>-light-processing-noai.png` | `<d>-<l>-light-processing.png` | черга: пішак на «Реконструкції», 42 %, «~3 хв» |

`<d>` — `iphone69` або `ipad13`, `<l>` — `en` або `uk`. Цей порядок записано в `listing.json` › `screenshots.shots`, і саме в ньому задача `listing` кладе кадри в ASC. Кадри 1, 4, 5, 7 в обох варіантах однакові до пікселя (звірено 2026-12-07), відрізняються переглядач (кнопка AI-обробки) і екран покупки. Разом: без AI — 5 кадрів × 2 пристрої × 2 локалі = 20 файлів, з AI — 7 × 2 × 2 = 28. Завантажує їх задача `listing` (ASC › версія › Previews and Screenshots: iPhone 6.9″ Display і iPad 13″ Display, для кожної локалі свої).

**Чого на кадрах немає, перевірено в коді фікстури:** режиму «Приміщення» (жодного скану з `mode: .room`, тож і фільтра «Приміщення»; «Вітальня» й диван — Швидкий LiDAR), Mac (жодної моделі якості `.max`, тож ні «Максимум · Mac», ні «LiDAR + Mac»), внутрішніх інструментів (меню-ключ у режимі скріншотів вимкнено, `InternalTools.showsMenu`), чисел точності, крім «Відповідність LiDAR ±N мм». Кадри 1, 2, 4, 5, 7 — стан людини, яка ще не підтримала (без бейджа SUPPORTER ♥). Кадри 3 і 6 — стан підтримувача, бо AI-обробка — ранній доступ для підтримувачів; бейдж на цих екранах не видно. У кадрах `-noai` UI-тест падає, якщо на екрані є хоч слово про AI-обробку чи ранній доступ. Темні кадри (`-dark-`) є лише для варіанта «з AI» і годяться так само; беремо одну тему на весь набір.

Зйомку з покриттям (S09) симулятор не знімає: немає камери й LiDAR. Її кадр, якщо потрібен, — з пристрою вручну, тим самим розміром.

## Покупка в застосунку: «Підтримати проєкт»

Одна добровільна покупка, і це єдиний спосіб підтримати проєкт. Усі основні функції безкоштовні для всіх: усі режими, увесь експорт, необмежена кількість моделей (принцип P1 у [плані](../02-product-plan.md)). На знак подяки підтримувач бачить бейдж SUPPORTER ♥ і розділ «Для підтримувачів» (родмап, «Запропонувати функцію»), а з AI — ще й ранній доступ до неї; ми не продаємо функції, а дякуємо ними. Тексти, що виходять зі збіркою, називають лише ті переваги, які в ній уже є ([правила](../dev/support-purchase.md#для-підтримувачів)).

Усі поля покупки — у `listing.json` › `inAppPurchase`; задача `listing` створює й заповнює її в ASC.

| Поле ASC | Де | Що |
|---|---|---|
| Type | `type` | **Non-Consumable** (разова, lifetime, відновлюється на інших пристроях) |
| Product ID | `productId` | `<bundle id>.supporter`; тест звіряє з `config/app-ids.conf` і `App/Lidarka.storekit` |
| Reference Name | `referenceName` | внутрішня назва в ASC |
| Price | `price` | USD 4.99 (USA); інші країни — автоматично за курсом Apple |
| Display Name (30) | `localizations.<l>.name` | однаковий в обох варіантах |
| Description (45) | `localizations.<l>.description.noai` / `.ai` | з AI — про ранній доступ до AI на пристрої |
| Family Sharing | `familySharable` | вимкнено: це підтримка від конкретної людини (увімкнене ASC вже не дає вимкнути) |
| Availability | `allTerritories` | усі території й нові |
| Review screenshot | `reviewScreenshot.noai` / `.ai` | `iphone69-en-light-support[-noai].png` (1320 × 2868) із запуску `screens` |
| Review notes | `reviewNote.noai` / `.ai` | англійською, для рецензента |

У `App/Lidarka.storekit` (локальний StoreKit для тестів і Xcode) — Display Name і Description варіанта, який вибирає код: зараз «з AI». Якщо G2 вирішить «без AI», в одному коміті з вимкненням `ReleaseScope.aiProcessing` замінити там `description` на `…description.noai` з `listing.json`; тест `asc-listing.test.cjs` звіряє storekit з варіантом коду, а `ScreenshotSupportOfferTests.theStoreKitProductIsTheAppStoreConnectOne` — Product ID.

**Review screenshot** знімає та сама задача `screens`, що й скріншоти стору: маршрут `support`, файли `<device>-<locale>-<appearance>-support[-noai].png` у `build/screens/<run-id>/`. На кадрі — стан людини, яка ще не підтримала: кнопка «Support · $4.99» / «Підтримати · 4,99 $», «Відновити покупки»; з AI — ще й рядок про ранній доступ до AI на пристрої, у `-noai` його немає. ASC приймає один знімок на покупку (не локалізований), тож беремо `iphone69-en-light-support.png` (з AI) або `iphone69-en-light-support-noai.png` (без AI). Текст над кнопкою (`pitch`) однаковий в обох варіантах і серед того, на що йде підтримка, називає «AI tools to clean up and complete models»: так задумано, бо це напрям, а не перевага покупки; інший текст — на розсуд власника ([тексти для 1.0](../dev/support-purchase.md#тексти-для-10)). Ціна на кадрі — з фікстури, а не зі StoreKit: UI-тести запускають застосунок без StoreKit-конфігурації ([чому](../dev/screenshots.md#маршрути--lkscreenshotroute)). Вона дорівнює ціні з таблиці; змінили ціну — змініть `ScreenshotFixture.supporterPriceCents` і `App/Lidarka.storekit` (тест `ScreenshotSupportOfferTests` звіряє їх).

**Що потрібно до першого продажу:**
- У ASC › Business підписана **Paid Applications Agreement**, заповнені банківські й податкові дані. Без цього продукт не продається, а в sandbox його може не бути видно.
- Перша покупка йде на рев'ю **разом з версією застосунку**: на сторінці версії, у розділі «In-App Purchases», додати продукт. Це робить власник під час сабміту: API цей крок робить через review submission, а скрипт на рев'ю нічого не подає.

## Приватність

- **App Privacy (nutrition label): «Data Not Collected».** Застосунок не має власного мережевого коду, аналітики, крешрепортера чи SDK третіх сторін (тест `AppReviewTests.theAppMakesNoNetworkRequestsOfItsOwn` шукає в коді, що йде в застосунок, `URLSession`, `Network`, `WKWebView` тощо). З пристрою щось виходить лише так: покупку проводить Apple (StoreKit), застосунок лише перевіряє її на пристрої; «Запропонувати функцію» — лист із власної пошти людини (MessageUI або `mailto:`); експорт, «Поділитися» й «Звіт для розробника» — системне меню «Поділитися», куди людина сама обирає; посилання відкриває Safari. Звіти про збої, які користувач сам дозволив ділити з розробниками, збирає Apple, а не застосунок, тож у label їх не вказуємо. AI на пристрої (варіант з AI) — Vision і Neural Engine, без ваг з мережі: label не змінюється.
- **Privacy manifest:** `App/PrivacyInfo.xcprivacy`. Tracking — ні, зібраних даних — немає. Тест `AppReviewTests.thePrivacyManifestMatchesTheCode` звіряє його з кодом: категорія задекларована тоді й лише тоді, коли код її API викликає.

  | Категорія | Причина | Де в коді |
  |---|---|---|
  | UserDefaults | `CA92.1` | налаштування (`@AppStorage`), пам'ять підказки підтримки, сповіщення обробки |
  | Disk space | `E174.1` | зйомка перевіряє місце перед записом кадрів (`CaptureMonitors`) |
  | | `85F4.1` | банер «Мало місця» й Налаштування › Сховище (`LibraryLocation`) |
  | | `7D9E.1` | технічний журнал і «Звіт для розробника», який людина бачить і надсилає сама |
  | File timestamp, System boot time, Active keyboards | — | не викликаються (розмір файлу читається через `fileSizeKey`, час — `ContinuousClock`) |

  Новий виклик такого API — нова причина в тій самій зміні, інакше тест упаде.
- **Export compliance:** `ITSAppUsesNonExemptEncryption = false` в Info.plist (`project.yml`). Застосунок не шифрує нічого понад те, що робить сама iOS, тож ASC анкету не показує. `testflight.sh` перевіряє цей ключ в архіві й у `.ipa`.
- **Privacy Policy URL** — обов'язкове поле: **`<base>/privacy/`** (`<base>` — у [website](../dev/website.md#базова-адреса)). Сторінка — `site/privacy/index.html` (і `site/uk/privacy/`), текст нижче; міняються разом.
- **Support URL** — обов'язкове поле: **`<base>/support/`** (FAQ: пристрої, де скани, експорт, як повідомити про проблему). **Marketing URL** (необов'язкове): `<base>/`.
- **Обидві адреси — на GitHub Pages публічного репозиторію** (з 2026-12-07). Сайт деплоїться з `main` при зміні `site/`. ASC і App Review адреси перевіряють, тож перед сабмітом відкрий обидві.

### Політика приватності (текст для сторінки)

```text
Lidarka — Privacy Policy

Lidarka does not collect, store or share any personal data. There are no accounts, no analytics,
no advertising and no tracking, and the app has no servers.

Your scans, photos and models are stored on your device, in the app's container (visible in the
Files app). They leave the device only when you export, share or AirDrop them yourself.

The camera and the LiDAR scanner are used only while you scan. Their frames are processed on the
device.

Lidarka keeps a technical log on your device: what the app did and when, errors, the scanner's
numbers (tracking, speed, memory, heat, free space) and the crash and hang reports iOS gives the
app. It holds no scan names, file names, photos, location or anything you type. The log never
leaves the device by itself. Only if you open Settings > Report for the developer and share the
report (through the system share sheet, to whomever you choose) does it leave, and then it is used
only to find and fix the problem you reported. If you also add a scan's raw data to that report,
it includes that scan's frames and depth.

The optional "Support Lidarka" purchase is processed by Apple. We don't receive your payment
details or your identity; the app checks the purchase on your device only.

If you email us at lidarka@aws.ci (for example with "Suggest a feature" in the app, which opens an
email in your own mail app with the app's version, build and your device model filled in), we see
only what you send and use it only to reply to you. The app itself sends nothing.

If you contact us on GitHub, we see only what you send, and use it only to answer you. GitHub issues
are public: please don't post anything private there.

Contact: lidarka@aws.ci (also for privacy questions), or GitHub issues,
https://github.com/dutchakdev/lidarka/issues
```

AI на пристрої політику не змінює: Vision працює на пристрої й нічого не завантажує. Якщо колись з'являться ваги з мережі, оновити абзац «the app has no servers» ([чекліст](../dev/support-purchase.md#коли-зявиться-ai-обробка)).

## Вікова категорія

Анкета ASC (App Information › Age Rating), відповіді однакові для обох варіантів:

| Питання | Відповідь |
|---|---|
| Parental Controls, Age Assurance (In-App Controls) | No |
| Unrestricted Web Access | No: вбудованого браузера немає, посилання відкриває Safari |
| User-Generated Content | No: скани приватні, у застосунку їх ніхто інший не бачить |
| Messaging and Chat | No |
| Advertising | No |
| Насильство, жахи, нагота й сексуальний зміст, лайка, алкоголь, тютюн і наркотики, азартні ігри й конкурси, медичні чи лікувальні теми, зрілі теми | None / No |
| Loot boxes | No |

Результат — **4+**. У `listing.json` › `ageRating` ці відповіді — два списки атрибутів API: `none` (частота «NONE») і `no` (false). API питає й те, чого в таблиці немає окремим рядком: зброя (`gunsOrOtherWeapons`), здоров'я (`healthOrWellnessTopics`), соцмережі, поширення геолокації, знайомства — для Lidarka це теж None / No. Питання, яке ASC додасть пізніше, скрипт не вгадує: друкує `owner: age rating: "<атрибут>" is not answered`.

## Accessibility Nutrition Labels

Необов'язкові, задача `listing` їх не заповнює: жоден рядок нижче ще не перевірено на пристрої повністю. Заявляємо функцію лише тоді, коли всі основні сценарії (зйомка, обробка, переглядач, експорт, налаштування) з нею проходяться. Що перевірити може репозиторій, а що — лише людина на пристрої:

| Функція | Що є в репозиторії | Статус |
|---|---|---|
| Dark Interface | кожен екран має темний кадр у `screens`; палітра темної теми проходить WCAG AA (`PaletteTests`) | перевірено в репозиторії; власник дивиться темні кадри |
| Sufficient Contrast | `PaletteTests`: кожна пара текст/фон, стан і кнопка — WCAG AA у світлій, темній і темі зйомки | токени перевірено; власник перевіряє екрани зйомки над камерою |
| Larger Text | кадри `screens` на розмірі L; компоненти рендеряться на AX5 (`GalleryRenderTests`); бейдж і панель — Large Content Viewer | **власник перевіряє на пристрої** на AX-розмірах |
| VoiceOver | підписи й підказки на кнопках і картках (`accessibilityLabel`/`Hint`), оголошення стану зйомки | **власник перевіряє на пристрої**: зйомка з VoiceOver |
| Reduced Motion | зйомка, переглядач і кільця прогресу читають `accessibilityReduceMotion` | **власник перевіряє на пристрої** |
| Voice Control, Differentiate Without Color Alone | не перевірялось | **власник перевіряє на пристрої** |
| Captions, Audio Descriptions | відео й аудіо в застосунку немає | не заявляємо |

## Нотатки для App Review

Поле «Notes» в App Review Information (англійською): `config/app-store/review-notes-noai.txt` і `review-notes-ai.txt`; Sign-in required: **No** (`review.demoAccountRequired`). Абзаци — рядками без жорстких переносів, бо ASC показує текст як є. Contact information (ім'я, телефон, email) заповнює власник сам: у репозиторії її немає, і задача `listing` її не пише.

- **Без AI:** що таке покупка й що вона дає (бейдж, «For supporters»: родмап і «Suggest a feature» з власної пошти), що все працює без неї й мережевих запитів, крім StoreKit, немає; пристрої без LiDAR і обмежений режим; демо «Ceramic vase» через «Try the viewer»; як сканувати на пристрої з LiDAR.
- **З AI:** перший абзац про ранній доступ до AI-обробки: як її переглянути (покупка в sandbox → скан «Швидкий LiDAR» з сирими даними в переглядачі → **AI cleanup** → **Start**; демо й імпорт кадрів не мають, [ai-cleanup](../dev/ai-cleanup.md#хто-бачить-і-коли-не-працює)); решта — як без AI. Текст обіцяє **запис екрана** в полі Attachment App Review Information: його додає власник (O4 у [плані](1.0-plan.md)) — рецензент без LiDAR-пристрою інакше функцію не спробує (покупка в sandbox → скан → «AI-обробка» → нова версія → повернення оригіналу).

## Чекліст сабміту

### Репозиторій (R3) — зроблено

- [x] **Шлях App Store працює на Mac, без upload.** `run testflight --appstore --check` 2026-12-07, build-Mac, коміт `24458e5`: архів без `LIDARKA_INTERNAL`, `internal tools in Lidarka: none (0 of 8 markers)`, `.ipa` підписаний Apple Distribution, `get-task-allow: false`, `OK: … nothing uploaded`. Перший прогін знайшов помилку перевірки: рядок «Lidarka AI cleanup lab» із FusionCore відхиляв **кожну** App Store-збірку; виправлено ([релізи й версії](../dev/releasing.md#перевірка-без-завантаження)).
- [x] **Тексти en/uk звірено з обсягом 1.0**: лістинг вище; у застосунку «усі основні функції» замість «усе» (онбординг, екран підтримки), обмежений режим називає імпорт, перегляд, редагування, експорт і AR; родмап називає справжні формати. Тести `AppReviewTests.noLineOverPromises` і `ReleaseScopeTextTests`.
- [x] **Без LiDAR**: банер з причиною, «Сумісні пристрої», рядки режимів «Потрібен LiDAR»; демо «Керамічна ваза» (процедурна, з коду MeshCore: у застосунку не займає місця, скан ≈ 2 МБ) у порожній бібліотеці на кожному пристрої. Тести `AppReviewTests` (демо мале, відкривається знову, експортується в усі формати).
- [x] **Приватність**: manifest збігається з кодом, мережевого коду немає, експортне шифрування — `false` в архіві й `.ipa`.
- [x] **Скріншоти**: набори обох варіантів і маршрути вище, `screens` знімає обидва за один запуск (з AI — ще `ai-supporter` і `versions-supporter`); Room, Mac, внутрішніх інструментів і чисел точності, крім «Відповідність LiDAR ±N мм», на кадрах немає. `App/Lidarka.storekit` — тексти покупки «з AI», Product ID як в ASC.

### Задача `listing` — ASC з репозиторію

Що заливає `run listing apply` ([вище](#синхронізація-з-asc-задача-listing)) і що зараз в ASC — у розділі [Стан ASC](#стан-asc). Повторювати після кожної зміни `config/app-store/`, варіанта чи нового запуску `screens`; `run listing plan` має показувати `0 change(s)`.

### Власник — по порядку

Те, що лишається людині: API цього не вміє або це рішення власника.

1. ✅ **O3 · Репозиторій і сайт публічні** (2026-12-07): `github.com/dutchakdev/lidarka`, `<base>/privacy/` і `<base>/support/` відкриваються.
2. **ASC › Business:** Paid Applications Agreement підписана, банк і податки активні. Лише веб-інтерфейс; без цього покупка не продається й не пройде рев'ю.
3. **ASC › App Privacy:** Data Not Collected → **Publish**. Анкети App Privacy в API немає.
4. **O1 · протокол на iPhone** на TestFlight-збірці з R1–R3 → **G1** (основні флоу) і **G2** (поріг AI) → варіант «з AI» чи «без AI». «Без AI» в коді — один рядок: `aiProcessing: false` у `ReleaseScope.current` (`Packages/LidarkaCore/Sources/ScanCore/ReleaseScope.swift`), разом з очікуваннями двох тестів, що його закріплюють (`DeviceCapabilitiesTests`, `ReleaseScopeTextTests`), і `description` покупки в `App/Lidarka.storekit`; потім `run listing apply` (варіант візьметься з коду, скріншоти — набір `-noai` того самого запуску `screens`). Перевірити покупку в TestFlight (sandbox) і обмежений режим на пристрої без LiDAR (або в симуляторі).
5. **Кандидат:** на релізному коміті `bash scripts/remote-xcode/remote-xcode.sh run testflight --appstore --check` → `OK`; потім `bash scripts/release/release.sh major --appstore` → `v1.0.0`, білд VALID, тег `build/<N>`.
6. **ASC › версія 1.0.0:**
   - **Build** — саме білд з тегом `build/<N>` кандидата, не TestFlight-білд з інструментами (задача `listing` білд не прикріплює);
   - **In-App Purchases** → додати «Support Lidarka» (перша покупка йде на рев'ю з версією);
   - ✅ **App Review Information** → контакт (заповнено 2026-12-08; у репозиторії його немає);
   - з AI — **Attachment**: запис екрана AI-обробки (O4), бо нотатки його обіцяють.
7. **Accessibility Nutrition Labels** (необов'язково): лише те, що пройдено на пристрої ([таблиця](#accessibility-nutrition-labels)).
8. `run listing plan` → `0 change(s)`; переглянути сторінку версії в ASC очима (скріншоти, тексти обох локалей).
9. **Submit for Review**, після Approve — **Release** (Manual release уже задано).

## Стан ASC

2026-12-08, варіант **з AI**, скріншоти запуску `screens` `20261207T221002Z-16997142` (коміт `3e566dd`): `run listing apply` зробив 21 зміну, наступний `run listing plan` — `0 change(s) to make`.

| Що | Стан |
|---|---|
| App Information | Name, Subtitle, Privacy Policy URL — en-US і uk (uk додано); Graphics & Design + Utilities; Content Rights: без контенту третіх сторін; вікова анкета — 25 відповідей None / No |
| Версія | `1.0.0` (була автоматична «1.0»), Prepare for Submission, Manual release, © 2026 Roman Dutchak; Description, Keywords, Promotional Text, Support і Marketing URL — en-US і uk; нотатки App Review («з AI»), Sign-in required: No |
| Ціна й доступність | Free; 172 території і нові: **без China mainland** (потрібні ICP-реєстрація й Security Assessment, які нам недоступні), **Росії й Білорусі** (рішення власника); 2026-12-08, у вебі. Mac (Apple silicon) і Apple Vision Pro **вимкнено**: без LiDAR там лише перегляд, на них не тестуємо |
| Покупка `com.dutchakdev.lidarka.supporter` | Non-Consumable, Ready to Submit; $4.99 (USA); Display Name і Description en-US, uk; усі території; review screenshot `iphone69-en-light-support.png`; Family Sharing вимкнено |
| Скріншоти | по 7 на локаль: iPhone 6.9″ (`APP_IPHONE_67`) і iPad 13″ (`APP_IPAD_PRO_3GEN_129`), en-US і uk, усі `COMPLETE` |
| App Privacy | **Data Not Collected**, опубліковано 2026-12-08 (у вебі) |
| App Review Information | контакт власника (ім'я, телефон, `lidarka@aws.ci`) збережено 2026-12-08 у вебі; у репозиторії його немає |
| Не зроблено (лише власник) | Paid Applications Agreement (Processing: банк перевіряють до 24 год; W-8BEN **Active** з 2026-12-08, договір США–Україна, ст. 12(2), 10 %); DSA: trader (ФОП), контакти введено, але форма не пройшла (схоже, ліміт запитів), повторити; білд; покупка на сторінці версії; запис екрана AI-обробки; Submit ([по порядку](#власник--по-порядку)) |

`APP_IPHONE_DUO` (iPhone Duo) для 1.0 не потрібен: за [специфікацією Apple](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/) його скріншоти стануть обов'язковими з квітня 2027 для застосунків на SDK iOS 27.1+. API цей тип уже знає, `screens` кадрів під нього поки не знімає. Тож додати їх до того, як перейдемо на новий SDK.
