# Реліз в App Store

Що потрібно, щоб Lidarka вийшла в App Store: тексти лістингу, відповіді на анкети App Store Connect (ASC), нотатки для App Review і чекліст сабміту. Білди й версії описані в [releasing](../dev/releasing.md), тут — усе, що заповнюється в ASC. План релізу з треками й воротами G1/G2 — у [1.0-plan](1.0-plan.md).

```mermaid
flowchart LR
  C["run testflight --appstore --check<br/>шлях App Store без upload"] --> R["release.sh major --appstore<br/>v1.0.0 + тег + білд VALID"]
  R --> T["тест на пристроях<br/>протокол, G1 і G2"]
  T --> M["ASC: лістинг, анкети,<br/>скріншоти, нотатки"]
  M --> S["Submit for Review<br/>(вручну, власник)"]
  S --> P["Manual release<br/>після Approve"]
```

Сабміт і реліз робить лише власник, у веб-інтерфейсі ASC. Скрипти репозиторію нічого на рев'ю не відправляють і метадані не змінюють.

## Два варіанти: з AI і без AI

Чи входить «AI-обробка» в 1.0, вирішує поріг G2 ([план продукту, §6](../02-product-plan.md#6-обсяг-робіт-mvp--v2)): після протоколу на iPhone. Тому кожен текст, який залежить від AI, тут має два варіанти. Беремо **один** варіант на всі поля, той, що відповідає білду на рев'ю (App Review 2.3: опис лише того, що є в застосунку).

| Поле | Без AI (за замовчуванням) | З AI |
|---|---|---|
| Promotional text | [без AI](#лістинг) | [з AI](#лістинг) |
| Description | [базовий текст](#description-4000) | базовий + [заміни для AI](#з-ai-заміни-в-описі) |
| Скріншоти | [5 кадрів](#скріншоти), файли `…-noai.png` | [7 кадрів](#скріншоти): ті самі 5 без суфікса + `ai-supporter`, `versions-supporter` |
| Покупка: Description, Review notes, review screenshot | [таблиця](#покупка-в-застосунку-підтримати-проєкт), колонка «без AI» | колонка «з AI» |
| Нотатки для App Review | [без AI](#без-ai) | [з AI](#з-ai) |
| Застосунок: екран підтримки, родмап | як зараз | тексти з [support-purchase](../dev/support-purchase.md#тексти-для-10) у тому ж релізі |

## Лістинг

Локалі: **English (U.S.)** — основна, бо `developmentLanguage: en`; **Ukrainian**. Ліміти полів у дужках, довжини перевірено.

| Поле | English | Українська |
|---|---|---|
| Name (30) | `Lidarka: 3D LiDAR Scanner` (25) | `Lidarka: 3D-сканер LiDAR` (24) |
| Subtitle (30) | `Free, private 3D scans` (22) | `Безкоштовні 3D-скани без хмари` (30) |
| Promotional text (170), без AI | Scan objects, furniture and rooms into 3D models on your iPhone or iPad. No account, no cloud, no subscription, no ads: your scans stay on your device. (151) | Скануйте предмети, меблі й кімнати в 3D-моделі на iPhone чи iPad. Без акаунта, хмари, підписки й реклами: скани лишаються на вашому пристрої. (141) |
| Promotional text (170), з AI | Scan objects, furniture and rooms into 3D models on your iPhone or iPad. No account, no cloud, no ads. Supporters get early access to on-device AI. (147) | Скануйте предмети, меблі й кімнати в 3D-моделі на iPhone чи iPad. Без акаунта, хмари й реклами. Підтримувачі першими отримують AI на пристрої. (142) |
| Keywords (100) | `photogrammetry,object capture,usdz,stl,obj,glb,3mf,3d print,3d model,mesh,point cloud,ar,scan` (93) | `фотограмметрія,3d друк,3d модель,сканування,usdz,stl,obj,glb,3mf,ar,меш,об'єкт,хмара точок,скан` (95) |

«Кімнати» в промотексті — це Швидкий LiDAR (меш кімнати), не режим «Приміщення» з планом. Слова з Name окремо в Keywords не повторюємо: App Store індексує їх і так. Keywords називають лише те, що вже є в релізі; «room», «floor plan» і «measure» додаємо разом із режимом «Приміщення» та вимірюванням.

**Категорії:** основна — **Graphics & Design**, додаткова — **Utilities**. У Graphics & Design менше застосунків, ніж у Photo & Video, і там уже стоять 3D-інструменти. **Ціна:** Free, усі території; одна добровільна покупка — нижче. **Age rating:** [анкета](#вікова-категорія) → **4+**.

**What's New:** для першої версії ASC цього поля не показує. Від 1.0.1 — коротко, що змінилось для людини, en і uk.

### Description (4000)

Опис оновлюємо з кожним релізом, який додає режим. Нижче — текст для обсягу 1.0 без AI: Об'єкт, Ділянка, Швидкий LiDAR, обробка на пристрої, переглядач, базове редагування, експорт, AR, імпорт. Формулювання звірено з білдом 2026-12-07: «усі основні функції безкоштовні» (не «усе»), «Відповідність LiDAR ±N мм» (не «точність»), «код на GitHub» (не «open source»), фон обробки — як є на iPhone і iPad.

**English**

```text
Lidarka turns your iPhone or iPad into a 3D scanner. Walk around an object, and the app guides every pass, then builds a textured 3D model right on your device.

FREE, FOR REAL
Every core feature is free for everyone: every scan mode, every export format, unlimited models. No subscription, no ads, no account. If Lidarka helps you, you can support the project with an optional one-time purchase; supporters see the roadmap and can suggest a feature. The source code is on GitHub.

PRIVATE BY DESIGN
Scans never leave your device unless you export or share them. No cloud, no analytics, no tracking.

SCAN
• Object: a guided capture with passes, flipping and live coverage, made for small and medium things
• Quick LiDAR: a live mesh that grows as you walk, for furniture, people, cars and rooms; the model is ready seconds after you stop, and its details show how closely it matches the LiDAR depth ("Matches LiDAR within ±4 mm")
• Area: sculptures, corners of a room, anything you can't put on a table
• Models come out at their real-world size

PROCESS ON YOUR DEVICE
• Reconstruction runs on the iPhone or iPad itself
• It can continue in the background, and after an interruption it picks up where it stopped

VIEW, EDIT, EXPORT
• Orbit the model, see its real size, place it in your room with AR
• Crop, remove the floor, set the scale; the original always stays
• Export USDZ, OBJ, STL, GLB, PLY and 3MF, with presets for 3D printing, AR and web, games and raw data (Quick LiDAR raw data opens in COLMAP and Nerfstudio)
• Import models from Files and AirDrop

WHICH DEVICES
Scanning needs LiDAR: iPhone 12 Pro and later Pro models, iPad Pro 2020 and later (Object and Area need iPad Pro 2021 or later; the 2020 models scan with Quick LiDAR). On other iPhones and iPads, Lidarka imports, views, edits and exports models and shows them in AR, and a sample model is built in.
```

**Українська**

```text
Lidarka перетворює iPhone чи iPad на 3D-сканер. Обійдіть предмет — застосунок підкаже кожен прохід і збере текстуровану 3D-модель просто на пристрої.

СПРАВДІ БЕЗКОШТОВНО
Усі основні функції безкоштовні для всіх: усі режими сканування, усі формати експорту, необмежена кількість моделей. Без підписки, реклами й акаунта. Якщо Lidarka вам допомагає, можна підтримати проєкт добровільною разовою покупкою; підтримувачі бачать родмап і можуть запропонувати функцію. Код застосунку — на GitHub.

ПРИВАТНІСТЬ ЗА ЗАМОВЧУВАННЯМ
Скани не залишають пристрій, доки ви самі їх не експортуєте чи не надішлете. Без хмари, аналітики й стеження.

СКАНУВАННЯ
• Об'єкт: зйомка з підказками, проходами, перевертанням і покриттям у реальному часі — для малих і середніх речей
• Швидкий LiDAR: живий меш, що росте, поки ви ходите, — для меблів, людей, авто й кімнат; модель готова за секунди після зупинки, а в деталях видно, наскільки вона збігається з глибиною LiDAR («Відповідність LiDAR ±4 мм»)
• Ділянка: скульптури, куток кімнати, усе, що не покладеш на стіл
• Моделі виходять у реальному розмірі

ОБРОБКА НА ПРИСТРОЇ
• Реконструкція йде на самому iPhone чи iPad
• Може продовжуватися у фоні, а після переривання продовжується з того ж місця

ПЕРЕГЛЯД, РЕДАГУВАННЯ, ЕКСПОРТ
• Обертайте модель, дивіться реальні розміри, ставте її в кімнату через AR
• Обрізання, прибрати підлогу, задати масштаб; оригінал завжди лишається
• Експорт USDZ, OBJ, STL, GLB, PLY і 3MF з пресетами для 3D-друку, AR і вебу, ігор і сирих даних (сирі дані Швидкого LiDAR відкриваються в COLMAP і Nerfstudio)
• Імпорт моделей з Файлів і AirDrop

ПРИСТРОЇ
Для сканування потрібен LiDAR: iPhone 12 Pro і новіші Pro-моделі, iPad Pro 2020 і новіші (для «Об'єкта» й «Ділянки» — iPad Pro 2021 і новіші; моделі 2020 року сканують Швидким LiDAR). На інших iPhone та iPad Lidarka імпортує, показує, редагує й експортує моделі, показує їх в AR, а зразок моделі вже вбудовано.
```

«±4 мм» — приклад формату, не обіцянка: число в застосунку своє для кожного скану. Фраза «Код застосунку — на GitHub» правдива: репозиторій публічний з 2026-12-07.

#### З AI: заміни в описі

Лише якщо «AI-обробка» в білді на рев'ю (G2 пройдено). Перед вставкою звірити кожне слово з тим, що робить дія в білді (R1).

Абзац «FREE, FOR REAL» / «СПРАВДІ БЕЗКОШТОВНО» замінити на:

```text
FREE, FOR REAL
Every core feature is free for everyone: every scan mode, every export format, unlimited models. No subscription, no ads, no account. If Lidarka helps you, you can support the project with an optional one-time purchase. As a thank-you, supporters get early access to experimental features, starting with on-device AI: it runs on your iPhone's or iPad's Neural Engine, works offline and uploads nothing. We don't sell features; we thank supporters with them. The source code is on GitHub.
```

```text
СПРАВДІ БЕЗКОШТОВНО
Усі основні функції безкоштовні для всіх: усі режими сканування, усі формати експорту, необмежена кількість моделей. Без підписки, реклами й акаунта. Якщо Lidarka вам допомагає, можна підтримати проєкт добровільною разовою покупкою. На знак подяки підтримувачі першими отримують експериментальні функції, і перша з них — AI на пристрої: працює на Neural Engine вашого iPhone чи iPad, без інтернету, нічого не завантажує. Ми не продаємо функції, а дякуємо ними. Код застосунку — на GitHub.
```

У «VIEW, EDIT, EXPORT» / «ПЕРЕГЛЯД, РЕДАГУВАННЯ, ЕКСПОРТ» після рядка про обрізання додати:

```text
• AI processing (early access for supporters, experimental): one action cleans a scan you made. For an object it keeps the object and removes the table, the room and hands; for a room it removes people and small holes. The result is a new version; the original stays
```

```text
• AI-обробка (ранній доступ для підтримувачів, експериментально): одна дія чистить ваш скан. У предмета лишає сам предмет і прибирає стіл, кімнату й руки; у кімнати прибирає людей і дрібні дірки. Результат — нова версія, оригінал лишається
```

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

`<d>` — `iphone69` або `ipad13`, `<l>` — `en` або `uk`. Кадри 1, 4, 5, 7 в обох варіантах однакові до пікселя (звірено 2026-12-07), відрізняються переглядач (кнопка AI-обробки) і екран покупки. Разом: без AI — 5 кадрів × 2 пристрої × 2 локалі = 20 файлів, з AI — 7 × 2 × 2 = 28. Завантажувати в ASC › версія 1.0 › Previews and Screenshots: iPhone 6.9″ Display і iPad 13″ Display, для кожної локалі свої, тим самим порядком.

**Чого на кадрах немає, перевірено в коді фікстури:** режиму «Приміщення» (жодного скану з `mode: .room`, тож і фільтра «Приміщення»; «Вітальня» й диван — Швидкий LiDAR), Mac (жодної моделі якості `.max`, тож ні «Максимум · Mac», ні «LiDAR + Mac»), внутрішніх інструментів (меню-ключ у режимі скріншотів вимкнено, `InternalTools.showsMenu`), чисел точності, крім «Відповідність LiDAR ±N мм». Кадри 1, 2, 4, 5, 7 — стан людини, яка ще не підтримала (без бейджа SUPPORTER ♥). Кадри 3 і 6 — стан підтримувача, бо AI-обробка — ранній доступ для підтримувачів; бейдж на цих екранах не видно. У кадрах `-noai` UI-тест падає, якщо на екрані є хоч слово про AI-обробку чи ранній доступ. Темні кадри (`-dark-`) є лише для варіанта «з AI» і годяться так само; беремо одну тему на весь набір.

Зйомку з покриттям (S09) симулятор не знімає: немає камери й LiDAR. Її кадр, якщо потрібен, — з пристрою вручну, тим самим розміром.

## Покупка в застосунку: «Підтримати проєкт»

Одна добровільна покупка, і це єдиний спосіб підтримати проєкт. Усі основні функції безкоштовні для всіх: усі режими, увесь експорт, необмежена кількість моделей (принцип P1 у [плані](../02-product-plan.md)). На знак подяки підтримувач бачить бейдж SUPPORTER ♥ і розділ «Для підтримувачів» (родмап, «Запропонувати функцію»), а з AI — ще й ранній доступ до неї; ми не продаємо функції, а дякуємо ними. Тексти, що виходять зі збіркою, називають лише ті переваги, які в ній уже є ([правила](../dev/support-purchase.md#для-підтримувачів)).

| Поле ASC | Без AI | З AI |
|---|---|---|
| Type | **Non-Consumable** (разова, lifetime, відновлюється на інших пристроях) | те саме |
| Product ID | `com.dutchakdev.lidarka.supporter` (`<bundle id>.supporter`) | те саме |
| Reference Name | Supporter (lifetime) | те саме |
| Price | **$4.99** (інші країни — автоматично за курсом Apple) | те саме |
| Display Name (30) | en `Support Lidarka` · uk `Підтримати Lidarka` | те саме |
| Description (45) | en `Support, roadmap and feature suggestions` (40) · uk `Підтримка, родмап і пропозиції функцій` (38) | en `Tip + early access to on-device AI` (34) · uk `Підтримка й ранній доступ до AI на пристрої` (43) |
| Family Sharing | вимкнено: це підтримка від конкретної людини | те саме |
| Review screenshot | `iphone69-en-light-support-noai.png` (1320 × 2868) | `iphone69-en-light-support.png` (1320 × 2868) |
| Review notes | `Optional support. Every core feature of the app is free. Supporters see a roadmap screen and a Suggest a feature link that opens an email in their own mail app.` | `Optional support. Every core feature of the app is free. As a thank-you, supporters get early access to experimental features; in this version that is On-device AI processing, which runs entirely on the device. Supporters also see a roadmap and a Suggest a feature link (an email from their own mail app).` |

У `App/Lidarka.storekit` (локальний StoreKit для тестів і Xcode) — Display Name і Description з колонки «з AI», бо 1.0 зараз збирається з AI-обробкою. Якщо G2 вирішить «без AI», в одному коміті з вимкненням `ReleaseScope.aiProcessing` замінити там `description` на тексти колонки «без AI»; Product ID у ньому той самий, що в ASC (тест `ScreenshotSupportOfferTests.theStoreKitProductIsTheAppStoreConnectOne`).

**Review screenshot** знімає та сама задача `screens`, що й скріншоти стору: маршрут `support`, файли `<device>-<locale>-<appearance>-support[-noai].png` у `build/screens/<run-id>/`. На кадрі — стан людини, яка ще не підтримала: кнопка «Support · $4.99» / «Підтримати · 4,99 $», «Відновити покупки»; з AI — ще й рядок про ранній доступ до AI на пристрої, у `-noai` його немає. ASC приймає один знімок на покупку (не локалізований), тож беремо `iphone69-en-light-support.png` (з AI) або `iphone69-en-light-support-noai.png` (без AI). Текст над кнопкою (`pitch`) однаковий в обох варіантах і серед того, на що йде підтримка, називає «AI tools to clean up and complete models»: так задумано, бо це напрям, а не перевага покупки; інший текст — на розсуд власника ([тексти для 1.0](../dev/support-purchase.md#тексти-для-10)). Ціна на кадрі — з фікстури, а не зі StoreKit: UI-тести запускають застосунок без StoreKit-конфігурації ([чому](../dev/screenshots.md#маршрути--lkscreenshotroute)). Вона дорівнює ціні з таблиці; змінили ціну — змініть `ScreenshotFixture.supporterPriceCents` і `App/Lidarka.storekit` (тест `ScreenshotSupportOfferTests` звіряє їх).

**Що потрібно до першого продажу:**
- У ASC › Business підписана **Paid Applications Agreement**, заповнені банківські й податкові дані. Без цього продукт не продається, а в sandbox його може не бути видно.
- Перша покупка йде на рев'ю **разом з версією застосунку**: на сторінці версії 1.0, у розділі «In-App Purchases», додати продукт.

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

Результат — **4+**.

## Accessibility Nutrition Labels

Необов'язкові. Заявляємо функцію лише тоді, коли всі основні сценарії (зйомка, обробка, переглядач, експорт, налаштування) з нею проходяться. Що перевірити може репозиторій, а що — лише людина на пристрої:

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

Поле «Notes» в App Review Information (англійською). Sign-in required: **No**. Contact information: ім'я, телефон, email власника — заповнює він сам.

### Без AI

```text
Lidarka is a free 3D scanner. Every core feature is free. There is one optional non-consumable
in-app purchase, "Support Lidarka": a voluntary contribution (the library's "…" menu › Support the
project, the first section of Settings, or About). As a thank-you, supporters see a small
"SUPPORTER ♥" badge in the library, and Support the project becomes "For supporters": the
project's roadmap and "Suggest a feature", which opens an email to the developer in the person's
own mail app (the app sends nothing itself). Every scanning, viewing, editing and export feature
works without the purchase. The in-app purchase is the only way to support the project: the app
does not link to or mention any other payment. No sign-in. Apart from StoreKit the app makes no
network requests: everything runs on the device. Settings › Report for the developer makes a ZIP
of the on-device technical log; it leaves the device only through the share sheet when the person
taps Share.

Devices without LiDAR: scanning needs LiDAR (iPhone 12 Pro or a later Pro, iPad Pro 2020 or later).
On other devices the library says so in a banner ("Scanning needs an iPhone Pro or iPad Pro with
LiDAR", with "Compatible devices"), and the app works in a limited mode: import, viewer, editing,
export and AR Quick Look.

To try the viewer, editing, export and AR on any device without scanning: in the empty library tap
"Try the viewer". It adds a sample model, "Ceramic vase", which the app builds itself, and opens it.
From there: Edit (crop, floor, scale), Export (USDZ, OBJ, STL, GLB, PLY, 3MF) and AR.

To scan (a device with LiDAR): tap Scan in the library. Object: walk around a small object on a
table; the model is then reconstructed on the device, which can take several minutes and can
continue in the background (BGContinuedProcessingTask, with system progress). Quick LiDAR: walk
around a chair or a room and tap stop; the model is ready in seconds.
```

### З AI

Перший абзац замінити на цей; решта — як у варіанті без AI. `<…>` дописати за білдом R1. Якщо дія AI вимагає скану з LiDAR (вона працює з кадрами зйомки, а демо-ваза їх не має), рецензент без LiDAR-пристрою її не спробує: тоді в поле **Attachment** App Review Information додати запис екрана з iPhone (покупка в sandbox → скан → «AI-обробка» → нова версія → повернення оригіналу).

```text
Lidarka is a free 3D scanner: every core feature is free, with no limits. There is one optional
non-consumable in-app purchase, "Support Lidarka" (the library's "…" menu › Support the project,
the first section of Settings, or About). As a thank-you it gives early access to experimental
features; in this version that is On-device AI processing, which runs on the device's Neural
Engine, offline, and uploads nothing. To review it: buy "Support Lidarka" with the sandbox
account, then <where the AI action is, and which scans it needs>. Without the purchase the same
place explains the feature and links to Support the project. After the purchase, Support the
project becomes "For supporters": a switch for each experimental feature, the roadmap and "Suggest
a feature" (an email the person sends from their own mail app). Restore Purchases is on the support
screen. A screen recording of the AI action on an iPhone with LiDAR is attached. No sign-in; apart
from StoreKit the app makes no network requests.
```

## Чекліст сабміту

### Репозиторій (R3) — зроблено

- [x] **Шлях App Store працює на Mac, без upload.** `run testflight --appstore --check` 2026-12-07, build-Mac, коміт `24458e5`: архів без `LIDARKA_INTERNAL`, `internal tools in Lidarka: none (0 of 8 markers)`, `.ipa` підписаний Apple Distribution, `get-task-allow: false`, `OK: … nothing uploaded`. Перший прогін знайшов помилку перевірки: рядок «Lidarka AI cleanup lab» із FusionCore відхиляв **кожну** App Store-збірку; виправлено ([релізи й версії](../dev/releasing.md#перевірка-без-завантаження)).
- [x] **Тексти en/uk звірено з обсягом 1.0**: лістинг вище; у застосунку «усі основні функції» замість «усе» (онбординг, екран підтримки), обмежений режим називає імпорт, перегляд, редагування, експорт і AR; родмап називає справжні формати. Тести `AppReviewTests.noLineOverPromises` і `ReleaseScopeTextTests`.
- [x] **Без LiDAR**: банер з причиною, «Сумісні пристрої», рядки режимів «Потрібен LiDAR»; демо «Керамічна ваза» (процедурна, з коду MeshCore: у застосунку не займає місця, скан ≈ 2 МБ) у порожній бібліотеці на кожному пристрої. Тести `AppReviewTests` (демо мале, відкривається знову, експортується в усі формати).
- [x] **Приватність**: manifest збігається з кодом, мережевого коду немає, експортне шифрування — `false` в архіві й `.ipa`.
- [x] **Скріншоти**: набори обох варіантів і маршрути вище, `screens` знімає обидва за один запуск (з AI — ще `ai-supporter` і `versions-supporter`); Room, Mac, внутрішніх інструментів і чисел точності, крім «Відповідність LiDAR ±N мм», на кадрах немає. `App/Lidarka.storekit` — тексти покупки «з AI», Product ID як в ASC.

### Власник — по порядку

1. ✅ **O3 · Репозиторій і сайт публічні** (2026-12-07): `github.com/dutchakdev/lidarka`, `<base>/privacy/` і `<base>/support/` відкриваються.
2. **ASC › Business:** Paid Applications Agreement підписана, банк і податки активні.
3. **ASC › App Information:** Name, Subtitle, категорії, Content Rights («не містить контенту третіх сторін»), Age Rating за [анкетою](#вікова-категорія) (4+), Privacy Policy URL `<base>/privacy/`.
4. **ASC › App Privacy:** Data Not Collected → Publish.
5. **ASC › Pricing and Availability:** Free, усі території.
6. **ASC › In-App Purchases:** створити «Підтримати Lidarka» за [таблицею](#покупка-в-застосунку-підтримати-проєкт), Ready to Submit, review screenshot.
7. **O1 · протокол на iPhone** на TestFlight-збірці з R1–R3 → **G1** (основні флоу) і **G2** (поріг AI) → вибрати варіант «з AI» чи «без AI» для всіх полів цього документа. «Без AI» в коді — один рядок: `aiProcessing: false` у `ReleaseScope.current` (`Packages/LidarkaCore/Sources/ScanCore/ReleaseScope.swift`), разом з очікуваннями двох тестів, що його закріплюють (`DeviceCapabilitiesTests`, `ReleaseScopeTextTests`), і `description` покупки в `App/Lidarka.storekit`; скріншоти — набір `-noai` з того самого запуску `screens`. Перевірити покупку в TestFlight (sandbox) і обмежений режим на пристрої без LiDAR (або в симуляторі).
8. **Кандидат:** на релізному коміті `bash scripts/remote-xcode/remote-xcode.sh run testflight --appstore --check` → `OK`; потім `bash scripts/release/release.sh major --appstore` → `v1.0.0`, білд VALID, тег `build/<N>`. У ASC для рев'ю вибирати саме цей білд, не TestFlight-білд з інструментами.
9. **ASC › версія 1.0:** скріншоти iPhone 6.9″ та iPad 13″ (обидві локалі) — [набір обраного варіанта](#скріншоти), Promotional Text, Description, Keywords, Support URL `<base>/support/`, Marketing URL `<base>/`, білд, **In-App Purchases → додати «Підтримати Lidarka»**, App Review Information (нотатки, контакт, з AI — запис екрана), Version Release — **Manually release this version**.
10. **Accessibility Nutrition Labels** (необов'язково): лише те, що пройдено на пристрої ([таблиця](#accessibility-nutrition-labels)).
11. **Submit for Review**, після Approve — **Release**.
