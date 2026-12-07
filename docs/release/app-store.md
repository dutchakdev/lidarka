# Реліз в App Store

Що потрібно, щоб Lidarka вийшла в App Store: тексти лістингу, відповіді на анкети App Store Connect (ASC), нотатки для App Review і чекліст сабміту. Білди й версії описані в [releasing](../dev/releasing.md), тут — усе, що заповнюється в ASC.

```mermaid
flowchart LR
  R["release.sh major<br/>v1.0.0 + тег"] --> TF["remote-xcode run testflight<br/>білд VALID"]
  TF --> T["тест на пристроях<br/>чеклісти capture / processing"]
  T --> M["ASC: лістинг, анкети,<br/>скріншоти, нотатки"]
  M --> S["Submit for Review<br/>(вручну, власник)"]
  S --> P["Manual release<br/>після Approve"]
```

Сабміт і реліз робить лише власник, у веб-інтерфейсі ASC. Скрипти репозиторію нічого на рев'ю не відправляють і метадані не змінюють.

## Лістинг

Локалі: **English (U.S.)** — основна, бо `developmentLanguage: en`; **Ukrainian**. Ліміти полів у дужках, довжини перевірено.

| Поле | English | Українська |
|---|---|---|
| Name (30) | `Lidarka: 3D LiDAR Scanner` | `Lidarka: 3D-сканер LiDAR` |
| Subtitle (30) | `Free, private 3D scans` | `Безкоштовні 3D-скани без хмари` |
| Promotional text (170) | Scan objects, furniture and rooms into 3D models on your iPhone or iPad. No account, no cloud, no subscription, no ads: your scans stay on your device. | Скануйте предмети, меблі й кімнати в 3D-моделі на iPhone чи iPad. Без акаунта, хмари, підписки й реклами: скани лишаються на вашому пристрої. |
| Keywords (100) | `photogrammetry,object capture,usdz,stl,obj,glb,3d print,3d model,mesh,point cloud,ar,scan,texture` | `фотограмметрія,3d друк,3d модель,сканування,usdz,stl,obj,glb,ar,меш,об'єкт,хмара точок,скан` |

Слова з Name окремо в Keywords не повторюємо: App Store індексує їх і так. Keywords називають лише те, що вже є в релізі. «room», «floor plan» і «measure» додаємо разом із режимом «Приміщення» та вимірюванням.

**Категорії:** основна — **Graphics & Design**, додаткова — **Utilities**. У Graphics & Design менше застосунків, ніж у Photo & Video, і там уже стоять 3D-інструменти. **Ціна:** Free, усі території; одна добровільна покупка — нижче, «Покупка в застосунку». **Age rating:** в анкеті всюди «None», виходить **4+**.

### Description (4000)

Опис оновлюємо з кожним релізом, який додає режим. Нижче — текст для обсягу 1.0: Об'єкт, Ділянка, Швидкий LiDAR, обробка на пристрої, переглядач, базове редагування, експорт, AR, імпорт.

**English**

```text
Lidarka turns your iPhone or iPad into a 3D scanner. Walk around an object, and the app guides every pass, then builds a textured 3D model right on your device.

FREE, FOR REAL
No subscription, no ads, no account, no paid features: everything is free for everyone. If Lidarka helps you, you can support the project with an optional one-time purchase. Every core feature stays free; supporters see the roadmap and can suggest a feature. The source code is public on GitHub.

PRIVATE BY DESIGN
Scans never leave your device unless you export or share them. No cloud, no analytics, no tracking.

SCAN
• Object: a guided capture with passes, flipping and live coverage, made for small and medium things
• Quick LiDAR: a live mesh that grows as you walk, for furniture, people, cars and rooms; the model is ready seconds after you stop
• Area: sculptures, corners of a room, anything without a turntable
• The LiDAR scanner and Apple's Object Capture give true scale

PROCESS ON YOUR DEVICE
• Reconstruction runs on the iPhone or iPad itself
• Keeps going in the background and resumes after an interruption

VIEW, EDIT, EXPORT
• Orbit the model, see its real size, place it in your room with AR
• Crop, remove the floor, set the scale; the original always stays
• Export USDZ, OBJ, STL, GLB, PLY and 3MF, with presets for 3D printing, AR and web, games and raw data (Quick LiDAR raw data opens in COLMAP and Nerfstudio)
• Import models from Files and AirDrop

WHICH DEVICES
Scanning needs LiDAR: iPhone 12 Pro and later Pro models, iPad Pro 2020 and later. On other iPhones and iPads, Lidarka opens, views, imports and exports models.
```

**Українська**

```text
Lidarka перетворює iPhone чи iPad на 3D-сканер. Обійдіть предмет — застосунок підкаже кожен прохід і збере текстуровану 3D-модель просто на пристрої.

СПРАВДІ БЕЗКОШТОВНО
Без підписки, реклами, акаунта й платних функцій: усе безкоштовно для всіх. Якщо Lidarka вам допомагає, можна підтримати проєкт добровільною разовою покупкою. Усі основні функції лишаються безкоштовними, а підтримувачі бачать родмап і можуть запропонувати функцію. Код застосунку публічний, на GitHub.

ПРИВАТНІСТЬ ЗА ЗАМОВЧУВАННЯМ
Скани не залишають пристрій, доки ви самі їх не експортуєте чи не надішлете. Без хмари, аналітики й стеження.

СКАНУВАННЯ
• Об'єкт: зйомка з підказками, проходами, перевертанням і покриттям у реальному часі — для малих і середніх речей
• Швидкий LiDAR: живий меш, що росте, поки ви ходите, — для меблів, людей, авто й кімнат; модель готова за секунди після зупинки
• Ділянка: скульптури, куток кімнати, усе, що не покладеш на стіл
• LiDAR і Apple Object Capture дають точний масштаб

ОБРОБКА НА ПРИСТРОЇ
• Реконструкція йде на самому iPhone чи iPad
• Продовжується у фоні й відновлюється після переривання

ПЕРЕГЛЯД, РЕДАГУВАННЯ, ЕКСПОРТ
• Обертайте модель, дивіться реальні розміри, ставте її в кімнату через AR
• Обрізання, прибрати підлогу, задати масштаб; оригінал завжди лишається
• Експорт USDZ, OBJ, STL, GLB, PLY і 3MF з пресетами для 3D-друку, AR і вебу, ігор і сирих даних (сирі дані Швидкого LiDAR відкриваються в COLMAP і Nerfstudio)
• Імпорт моделей з Файлів і AirDrop

ПРИСТРОЇ
Для сканування потрібен LiDAR: iPhone 12 Pro і новіші Pro-моделі, iPad Pro 2020 і новіші. На інших iPhone та iPad Lidarka відкриває, показує, імпортує й експортує моделі.
```

Перед сабмітом звірити кожен пункт опису з білдом, який іде на рев'ю. App Review відхиляє опис функцій, яких у застосунку немає (guideline 2.3, Accurate Metadata).

## Скріншоти

| Набір | Розмір (портрет) | Потрібен |
|---|---|---|
| iPhone 6.9″ | 1320 × 2868 | так |
| iPad 13″ | 2064 × 2752 | так, бо `TARGETED_DEVICE_FAMILY` = iPhone + iPad |

Менші дисплеї ASC масштабує з цих.

**Пайплайн:** `bash scripts/remote-xcode/remote-xcode.sh run screens` знімає з симуляторів iPhone 18 Pro Max і iPad Pro 13″ кожен екран фікстурної бібліотеки, uk і en, світла й темна тема, і кладе PNG у `build/screens/<run-id>/` з перевіреними розмірами ([скріншоти](../dev/screenshots.md)). Для стору беремо `iphone69-<locale>-<appearance>-<screen>.png` і `ipad13-…` (не `ipad13-landscape`), окремо для кожної локалі ASC.

| # | Екран | Файл (`<screen>`) |
|---|---|---|
| 1 | бібліотека | `library` |
| 2 | обробка на пристрої | `processing` |
| 3 | переглядач із моделлю | `viewer` |
| 4 | деталі скану (розміри, якість, обсяги) | `details` |
| 5 | експорт із пресетами | `export` |

Зйомку з покриттям (S09) симулятор не знімає: немає камери й LiDAR. Її кадр, якщо потрібен, — з пристрою вручну, тим самим розміром.

## Покупка в застосунку: «Підтримати проєкт»

Одна добровільна покупка, і це єдиний спосіб підтримати проєкт. Lidarka безкоштовна для всіх без обмежень: усі режими, увесь експорт, необмежена кількість моделей (принцип P1 у [плані](../02-product-plan.md)). На знак подяки підтримувач бачить у застосунку бейдж SUPPORTER ♥ і отримує ранній доступ до експериментальних функцій; ми не продаємо функції, а дякуємо ними. Тексти, що виходять зі збіркою, називають лише ті переваги, які в ній уже є ([правила](../dev/support-purchase.md#для-підтримувачів)). У цій збірці жодної експериментальної функції ще немає; підтримувач бачить бейдж і розділ «Для підтримувачів» (родмап, «Запропонувати функцію»), тож тексти нижче кажуть саме це. Як вона працює в застосунку, описано в [support-purchase](../dev/support-purchase.md); що змінити тут, коли AI-обробка вийде, — у [чеклісті](../dev/support-purchase.md#коли-зявиться-ai-обробка).

| Поле ASC | Значення |
|---|---|
| Type | **Non-Consumable** (разова, lifetime, відновлюється на інших пристроях) |
| Product ID | `com.dutchakdev.lidarka.supporter` (`<bundle id>.supporter`) |
| Reference Name | Supporter (lifetime) |
| Price | **$4.99** (Tier; інші країни — автоматично за курсом Apple) |
| Display Name (30) | en `Support Lidarka` · uk `Підтримати Lidarka` |
| Description (45) | en `Support, roadmap and feature suggestions` (40) · uk `Підтримка, родмап і пропозиції функцій` (38) |
| Family Sharing | вимкнено: це підтримка від конкретної людини |
| Review screenshot | екран «Підтримати проєкт» з кнопкою й ціною: `iphone69-en-light-support.png` (1320 × 2868) із задачі `screens`, див. нижче |
| Review notes | `Optional support. Every core feature of the app is free. Supporters see a roadmap screen and a Suggest a feature link that opens an email in their own mail app.` |

**Review screenshot** знімає та сама задача `screens`, що й скріншоти стору: маршрут `support`, файли `<device>-<locale>-<appearance>-support.png` у `build/screens/<run-id>/`. На кадрі — стан людини, яка ще не підтримала: кнопка «Support · $4.99» / «Підтримати · 4,99 $», «Відновити покупки». ASC приймає один знімок на покупку (не локалізований), тож беремо `iphone69-en-light-support.png`. Ціна на кадрі — з фікстури, а не зі StoreKit: UI-тести запускають застосунок без StoreKit-конфігурації ([чому](../dev/screenshots.md#маршрути--lkscreenshotroute)). Вона дорівнює ціні з таблиці; змінили ціну — змініть `ScreenshotFixture.supporterPriceCents` і `App/Lidarka.storekit` (тест `ScreenshotSupportOfferTests` звіряє їх).

**Що потрібно до першого продажу:**
- У ASC › Business підписана **Paid Applications Agreement**, заповнені банківські й податкові дані. Без цього продукт не продається, а в sandbox його може не бути видно.
- Перша покупка йде на рев'ю **разом з версією застосунку**: на сторінці версії 1.0, у розділі «In-App Purchases», додати продукт.

## Приватність

- **App Privacy (nutrition label): «Data Not Collected».** Застосунок не має власного мережевого коду, аналітики, крешрепортера чи SDK третіх сторін. Покупку проводить Apple (StoreKit), застосунок лише перевіряє її на пристрої й нікуди не надсилає. Звіти про збої, які користувач сам дозволив ділити з розробниками, збирає Apple, а не застосунок, тож у label їх не вказуємо. Технічний журнал застосунку ([diagnostics](../dev/diagnostics.md)) лежить лише на пристрої; «Звіт для розробника» людина за бажанням надсилає сама через системне меню «Поділитися» — застосунок нічого не передає сам, тож це теж не «collection» і label не змінюється.
- **Privacy manifest:** `App/PrivacyInfo.xcprivacy`. Tracking — ні, зібраних даних — немає. Required-reason API: UserDefaults (`CA92.1`), вільне місце (`E174.1` перевірка перед записом, `85F4.1` показ користувачу, `7D9E.1` у звіті для розробника, який людина надсилає сама й бачить у ньому вільне місце). Новий виклик такого API — нова причина в тій самій зміні.
- **Export compliance:** `ITSAppUsesNonExemptEncryption = false` в Info.plist (`project.yml`). Застосунок не шифрує нічого понад те, що робить сама iOS, тож ASC анкету не показує. `testflight.sh` перевіряє цей ключ у кожному архіві.
- **Privacy Policy URL** — обов'язкове поле: **`<base>/privacy/`** (`<base>` — у [website](../dev/website.md#базова-адреса)). Сторінка — `site/privacy/index.html` (і `site/uk/privacy/`), текст нижче; міняються разом.
- **Support URL** — обов'язкове поле: **`<base>/support/`** (FAQ: пристрої, де скани, експорт, як повідомити про проблему). **Marketing URL** (необов'язкове): `<base>/`.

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

## Нотатки для App Review

Поле «Notes» в App Review Information (англійською):

```text
Lidarka is a free 3D scanner. Every core feature is free. There is one optional non-consumable in-app
purchase, "Support Lidarka": a voluntary contribution (the library's "…" menu › Support the
project, the first section of Settings, or About). As a thank-you, supporters see a small
"SUPPORTER ♥" badge in the library, and Support the project becomes "For supporters": the
project's roadmap and "Suggest a feature", which opens an email to the developer in the person's
own mail app (the app sends nothing itself). Every scanning, viewing and export feature works
without the purchase. The in-app purchase is the only way to support the project: the app does not
link to or mention any other payment. No sign-in;
apart from StoreKit the app makes no network requests: everything runs on the device. Settings › Report for the developer makes a ZIP of the on-device technical log; it
leaves the device only through the share sheet when the person taps Share.

Scanning needs a device with LiDAR (iPhone 12 Pro or a later Pro, iPad Pro 2020 or later). On other
devices the app opens in a limited mode: library, viewer, import, export and AR Quick Look.

To try the viewer, editing, export and AR on any device without scanning, open the bundled demo
model: the library's "Try the viewer" card (Ceramic vase).

To scan: tap Scan in the library. Object: walk around a small object on a table; the model is then
reconstructed on the device, which can take several minutes and continues in the background
(BGContinuedProcessingTask, with system progress). Quick LiDAR: walk around a chair or a room and
tap stop; the model is ready in seconds.
```

Sign-in required: **No**. Contact information: ім'я, телефон, email власника — заповнює він сам.

## Чекліст сабміту

1. **Обсяг релізу погоджено.** Опис, keywords і скріншоти відповідають саме йому.
2. **Пристрої:** пройдено чеклісти [захоплення](../dev/capture.md) і [обробки](../dev/processing.md) на iPhone з LiDAR. Спайк [S1](../spikes/s1-object-capture.md) закрито. Обмежений режим перевірено на пристрої або симуляторі без LiDAR.
3. **Внутрішні інструменти вимкнено.** Білд для рев'ю збирає лише шлях App Store: `release.sh … --appstore` або `remote-xcode.sh run testflight --appstore`. Він генерує проєкт без `LIDARKA_INTERNAL` і падає, нічого не завантаживши, якщо прапорець лишився в проєкті чи інструменти знайшлись у бінарнику. У лозі: `internal tools: excluded (App Store candidate …)` ([релізи й версії](../dev/releasing.md#збірка-для-app-store)). `project.yml` правити не треба. Звичайні TestFlight-білди лишаються з інструментами.
4. **Версія:** `bash scripts/release/release.sh major --appstore` → `v1.0.0`, білд VALID, тег `build/<N>`. У ASC для рев'ю вибирати саме цей білд, не TestFlight-білд з інструментами.
5. **ASC › App Information:** Name, Subtitle, категорії, Content Rights («не містить контенту третіх сторін»), Age Rating 4+, Privacy Policy URL (`<base>/privacy/`).
6. **ASC › App Privacy:** Data Not Collected → Publish.
7. **ASC › Pricing and Availability:** Free, усі території. **ASC › Business:** Paid Applications Agreement, банк, податки — активні.
8. **ASC › In-App Purchases:** продукт «Підтримати Lidarka» за таблицею вище, статус Ready to Submit, review screenshot (`iphone69-en-light-support.png`). Перевірити покупку в TestFlight (sandbox).
9. **ASC › версія 1.0:** скріншоти iPhone 6.9″ та iPad 13″ (обидві локалі), Promotional Text, Description, Keywords, Support URL (`<base>/support/`), Marketing URL (`<base>/`), білд, **In-App Purchases → додати «Підтримати Lidarka»**, App Review Information, Version Release — **Manually release this version**.
10. **Accessibility (необов'язково):** у Accessibility Nutrition Labels заявляємо лише те, що перевірено на пристрої: VoiceOver, Larger Text, Dark Interface, Sufficient Contrast, Reduced Motion.
11. **Submit for Review**, після Approve — **Release**.

**Перед сабмітом:** сайт опубліковано, і `<base>/privacy/` та `<base>/support/` відкриваються ([website](../dev/website.md#деплой)).
