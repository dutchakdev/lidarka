# Підтримка проєкту: добровільна покупка й код підтримки

Усі функції Lidarka безкоштовні для всіх. Є одна **добровільна** разова покупка «Підтримати проєкт» (non-consumable, близько 4,99 $). Вона **нічого не відкриває і нічого не змінює**, лише допомагає проєкту рости: нові режими, AI-обробка моделей. Той самий статус «Ви підтримуєте Lidarka ♥» можна отримати **кодом підтримки**, який власник видає поза застосунком. Код перевіряється офлайн підписом Ed25519. Ні власного мережевого коду, ні сервера чеків немає.

Рішення власника від 2026-12-05. Від 2026-12-06 підтримувач бачить бейдж **PREMIUM**, а в майбутньому лише йому буде доступна додаткова AI-обробка на пристрої ([Lidarka Premium](#lidarka-premium)). Поки її немає, покупка, як і раніше, нічого не відкриває.

## Де що лежить

| Що | Файл |
|---|---|
| Id продукту (`<bundle id>.supporter`), StoreKit 2: завантаження, покупка, `Transaction.updates`, entitlements, відновлення, коди; `entry` і гейт `unlocks(_:)` | `App/Support/SupportStore.swift` |
| `PremiumFeature` (гейт) і `SupportEntry` (де й що показувати), чиста логіка | `Packages/LidarkaCore/Sources/ScanCore/Premium.swift` |
| Бейдж PREMIUM (`PremiumBadge`, у шапці — `PremiumHeaderBadge`) | `App/Support/PremiumBadge.swift` |
| Меню «…» бібліотеки (`LibraryMoreMenu`) і бейдж у шапці | `App/Library/LibraryScreen.swift` |
| Перша секція Налаштувань | `App/Settings/SettingsScreen.swift` (`SupportRow(…, showsPremium: true)`) |
| Таблиця публічних ключів кодів (`keyID → Ed25519`), перевірка CryptoKit, збережений код | `App/Support/SupportCodeKeys.swift` |
| Екран «Підтримати проєкт», рядок у Налаштуваннях і «Про застосунок» | `App/Support/SupportScreen.swift` |
| Банер-підказка в бібліотеці, лічильник запусків (`AppSession`) | `App/Support/SupportPromptBanner.swift` |
| Тексти (`en` → `uk`, таблиця `Support`) | `App/Support/SupportL10n.swift`, `App/Support/Support.xcstrings` |
| Правило підказки (чиста логіка) | `Packages/LidarkaCore/Sources/ScanCore/SupportPrompt.swift` |
| Формат коду, base32, посилання `lidarka://support/redeem` | `Packages/LidarkaCore/Sources/ScanCore/SupportCode.swift` |
| Видача кодів (інструмент власника) | `scripts/support/support-code.cjs` |
| Локальна конфігурація StoreKit (⌘R у Xcode, тести) | `App/Lidarka.storekit`; схема `run.storeKitConfiguration` у `project.yml` |
| Ключі `AppSettings` | `support.prompt.*`, `support.redeemedCode`, `app.launches` |

Id продукту виводиться з bundle id під час роботи: офіційна збірка має `com.dutchakdev.lidarka.supporter`. Форк із власним `LK_BUNDLE_ID` (`config/app-ids.local.conf`) отримує `<свій id>.supporter` без змін у коді. Форку треба лише створити такий продукт у своєму App Store Connect і замінити `productID` в `App/Lidarka.storekit`.

## Стани

`isSupporter = покупка в entitlements || активований код`. `hasPurchase` завжди береться з `Transaction.currentEntitlements`, куди не потрапляють повернуті (refund) і відкликані транзакції.

```mermaid
stateDiagram-v2
  [*] --> Loading: start() при запуску
  Loading --> Unavailable: немає мережі / продукт не налаштований
  Unavailable --> Loading: «Спробувати ще раз» або відкриття екрана
  Loading --> Available: Product.products(for:)
  Available --> Purchasing: «Підтримати · ціна»
  Purchasing --> Available: userCancelled
  Purchasing --> Failed: помилка або unverified
  Failed --> Purchasing: «Спробувати ще раз»
  Purchasing --> Pending: Ask to Buy
  Pending --> Supporter: схвалено (Transaction.updates)
  Purchasing --> Supporter: success, verified → finish()
  Available --> Supporter: «Відновити покупки» (AppStore.sync) або код
  Supporter --> Available: refund / revocation (revocationDate), якщо коду немає
  Supporter: Дякуємо! Ви підтримуєте Lidarka.
```

- **Слухач `Transaction.updates`** стартує в `LidarkaApp.init`. Він ловить схвалення Ask to Buy, покупки з інших пристроїв, повернення й відкликання.
- **`finish()`** викликається для кожної транзакції одразу: доставляти нічого. Непідтверджена (unverified) транзакція теж закривається, але підтримувачем не робить.
- **Ціна** береться лише з `Product.displayPrice` і ніколи не зашивається в код. Єдиний виняток — режим скріншотів внутрішніх збірок: там StoreKit не викликається, а ціна — з фікстури ([скріншоти](screenshots.md#маршрути--lkscreenshotroute)).
- **Недоступний продукт** (немає мережі, продукт ще не створено в App Store Connect) показує спокійне повідомлення «Підтримка зараз недоступна». Банер-підказка тоді не з'являється.

## Lidarka Premium

Рішення власника від 2026-12-06:

1. «Підтримати проєкт» має бути легко знайти: у меню бібліотеки й першою секцією Налаштувань.
2. Хто купив, бачить бейдж **PREMIUM** у шапці бібліотеки.
3. Усі звичайні функції лишаються повністю безкоштовними. Підтримувачам буде доступна лише **додаткова AI-обробка на пристрої** (модель уточнення глибини; зараз це спайк, у застосунку її немає), якщо вона вийде. Більше нічого не закривається.

### Де видно підтримку

| Місце | Ще не підтримує | Підтримувач |
|---|---|---|
| Бібліотека, меню «…» | ♡ «Підтримати проєкт», далі тема | ♥ «Ви підтримуєте Lidarka ♥», далі тема |
| Бібліотека, шапка | нічого | капсула **PREMIUM** під «Скани»; тап відкриває екран підтримки з подякою |
| Налаштування, перша секція | ♡ «Підтримати проєкт», під ним «Разовий добровільний внесок. Нічого не відкриває.», › | ♥ **PREMIUM** «Дякуємо за підтримку ♥», › |
| Про застосунок, остання картка | «Підтримати проєкт» з тим самим рядком | «Ви підтримуєте Lidarka ♥» |
| Банер-підказка в бібліотеці | за [правилом](#правило-підказки), без змін | ніколи |

**Чому меню «…», а не нова іконка.** На аркуші 3 у тулбарі лише дві кнопки: кільце черги й сонце (тема). У застосунку їх уже більше: кільце, «Імпортувати», тема, шестерня, а у внутрішніх збірках ще ключ. П'ята окрема іконка перевантажила б тулбар. Тому сонце стало «…»: у ньому «Підтримати проєкт» першим пунктом, а під ним тема (підменю з поточним значенням). Кількість кнопок та сама, що й до зміни, а перемикання теми коштує один додатковий тап.

**Бейдж.** Капсула, як «Максимум · Mac» на картках: заливка `accent`, текст `fgOnAccent`, тож вона монохромна і в світлій, і в темній темі. Текст «PREMIUM» однаковий в обох мовах (`SupportL10n.sameInEveryLanguage`). VoiceOver читає «Lidarka Premium, дякуємо за підтримку», підказка — «Відкриває «Підтримати проєкт»». Бейдж стоїть у підзаголовку навігаційної панелі: `.subtitle` для вбудованого заголовка, `.largeSubtitle` для великого (iOS 26). Висота панелі фіксована, тож бейдж росте з Dynamic Type до `xxxLarge`, а далі показує Large Content Viewer, як інші елементи панелі. Хто ще не підтримав, бейджа не бачить узагалі.

Що показувати, вирішує `SupportEntry` (`.offer` / `.premium`, `showsBadge`), а читається він через `SupportStore.entry`. Тести: `ScanCoreTests/PremiumTests.swift`, `AppTests/SupportStoreTests.swift` (`thePurchaseIsThePremiumGate`), `ScreenshotSupportOfferTests`.

### Гейт для майбутньої функції

```swift
// Packages/LidarkaCore/Sources/ScanCore/Premium.swift
public enum PremiumFeature: String, CaseIterable, Sendable {
    case aiRefinement   // додаткова AI-обробка на пристрої: спайк, у застосунку її немає
}

// У майбутній функції (будь-який екран під RootView):
@Environment(SupportStore.self) private var support
// …
if support.unlocks(.aiRefinement) { /* запустити обробку */ } else { /* пояснити й відкрити LibraryRoute.support */ }
```

Поки що гейт ніде не читається. Як ним користуватиметься функція:

1. **Новий case у `PremiumFeature` додається лише за рішенням власника.** Тест `onlyTheOnDeviceAIIsGated` впаде й нагадає оновити P1 у [плані продукту](../02-product-plan.md).
2. Екран читає `support.unlocks(.aiRefinement)`. `SupportStore` спостережуваний (`@Observable`), тож покупка, відновлення чи повернення коштів одразу відкривають або закривають функцію.
3. Закрита функція видима: пояснення, що вона робить, і кнопка на екран «Підтримати проєкт». Звичайні функції ніколи не ховаються й не обмежуються.
4. Тест функції з StoreKit Test: до покупки закрито, після відкрито, після refund знову закрито (як `thePurchaseIsThePremiumGate`).

### Коли з'явиться AI-обробка

Доки функції немає в застосунку, покупка **нічого не відкриває** і всі тексти так і кажуть. App Store не дозволяє продавати чи рекламувати функції, яких у застосунку немає (2.3 Accurate Metadata, 3.1.1). Тексти про покупку, онбординг, сайт і App Store до того часу не змінюються. Чекліст для релізу, у якому AI-обробка з'являється:

1. **Гейт.** Функція читає `unlocks(.aiRefinement)`. Покупка лишається тим самим non-consumable `com.dutchakdev.lidarka.supporter`, нового продукту не треба.
2. **Наявні підтримувачі отримують функцію автоматично.** Їхня покупка — non-consumable entitlement у `Transaction.currentEntitlements`, тож після оновлення застосунку вона відкриває AI без жодної міграції. На новому пристрої чи після перевстановлення — «Відновити покупки» або автоматично з `currentEntitlements`.
3. **Тексти в тому самому релізі, en і uk:**
   - екран «Підтримати проєкт»: `pitch`, `smallPrint` («Нічого не відкриває…»), `thanksMessage` («Нічого не змінюється…»); рядок під «Підтримати проєкт» у Налаштуваннях і «Про застосунок» (`aboutDetail`); тест `theOwnersCopy` у `AppTests/SupportStringsTests.swift`;
   - онбординг, остання картка: «Усе працює без оплати, і Lidarka нічого не збирає.» (`App/Onboarding/OnboardingView.swift`, `App/Localizable.xcstrings`) — звичайні функції й далі без оплати, але фраза не має обіцяти більше;
   - сайт en і uk: головна («It unlocks nothing» / «Вона нічого не відкриває»), FAQ підтримки; перевірка HTML ([website](website.md));
   - README, рядок про підтримку;
   - App Store ([app-store.md](../release/app-store.md)): опис (абзац «FREE, FOR REAL» / «СПРАВДІ БЕЗКОШТОВНО»), Display Name і Description покупки (зараз «A tip for the project. Unlocks nothing.»; ті самі тексти в `App/Lidarka.storekit`), Review notes покупки й загальні нотатки для App Review (що відкриває покупка і як це перевірити в sandbox), за потреби новий review screenshot;
   - P1 у [плані продукту](../02-product-plan.md) і цей документ.
4. **Приватність не змінюється**, якщо обробка лишається на пристрої: дані не покидають iPhone, «Data Not Collected» і privacy manifest ті самі. Якщо ж ваги моделі завантажуватимуться з мережі, це перший мережевий запит застосунку поза StoreKit: тоді оновити фразу «apart from StoreKit the app makes no network requests» у нотатках для App Review, політику приватності («the app has no servers») і перевірити required-reason API.
5. **Бейдж PREMIUM** лишається як є.

## Код підтримки

Код — альтернативний шлях до того самого статусу. У застосунку є лише нейтральний рядок «Маєте код підтримки?» на екрані «Підтримати проєкт». Він відкриває поле й кнопку «Активувати». Про те, де код взяти, застосунок **нічого не каже** (див. [App Review](#відповідність-app-review)).

```mermaid
sequenceDiagram
  actor P as Підтримувач
  participant W as Сайт / Patreon
  actor O as Власник
  participant T as support-code.cjs
  participant A as Lidarka (iPhone)
  P->>W: підтримує проєкт
  W-->>O: повідомлення про підтримку
  O->>T: issue --key-id 1 --channel patreon --note …
  T-->>O: код і lidarka://support/redeem?code=…
  T->>T: рядок у ~/.config/lidarka/issued-codes.tsv (без ключа)
  O->>P: лист із посиланням
  P->>A: тапає посилання на iPhone
  A->>A: екран «Підтримати проєкт», код уже в полі
  P->>A: «Активувати»
  A->>A: base32 → підпис Ed25519 → таблиця ключів (офлайн)
  A-->>P: «Дякуємо! Ви підтримуєте Lidarka.»
```

**Формат.** Payload має 11 байт: версія `1`, id ключа, канал (`1` = Patreon), день видачі (`UInt16` big-endian, днів від 2026-01-01 UTC), 6 випадкових байт id коду. Після нього йде підпис Ed25519 над payload, 64 байти. Разом 75 байт, тобто 120 символів Crockford base32 без padding, згрупованих по 5 через дефіс:

```
07402-0AJM6-SC7N7-5YR0N-6HK8Z-…-07XGC        (24 групи)
```

Розбір ігнорує регістр, пробіли й дефіси, а `O` читає як `0`, `I`/`L` як `1`. Окремої контрольної суми немає: перевіркою слугує підпис. Помилки мають спокійні тексти:

| `SupportCodeError` | Коли | Текст |
|---|---|---|
| `damaged` | не та довжина, символ поза алфавітом, невідома версія | «Код виглядає неповним» |
| `unknownKey` | id ключа немає в таблиці цієї збірки | «Цей код не розпізнано» (оновіть застосунок) |
| `invalid` | підпис не сходиться (одрук чи вигаданий код) | «Цей код недійсний» |

**Перевірка.** Застосунок містить таблицю `keyID → публічний ключ` (`SupportCodeKeys`). Коди не мають терміну дії. Код, чийого id ключа в таблиці немає, **відхиляється (fail closed)**. Ключ 1 власника внесено 2026-12-05 (`SupportCodeKeys.key1`); коди з ним працюють, починаючи з v0.6.0.

**Зберігання — UserDefaults, не Keychain.** Код не секрет і нічого не відкриває. UserDefaults уже задекларовано в privacy manifest (CA92.1), а збережений код перевіряється заново при кожному запуску: якщо ключа в таблиці немає, код не рахується. Перевстановлення застосунку його забуває, і тоді код просто вставляють знову. Один код працює на будь-якій кількості пристроїв, і це нормально, бо нічого не відкривається. Зберігаються сам код, id коду, канал, id ключа й дата активації.

**Посилання** `lidarka://support/redeem?code=<код>` (схема `lidarka` у `CFBundleURLTypes`, `project.yml`) відкриває екран «Підтримати проєкт» з кодом у полі. Активує код лише тап «Активувати», мовчки він не застосовується ніколи.

### Ранбук власника

1. **Один раз** (ключ 1 уже зроблено 2026-12-05): `node scripts/support/support-code.cjs keygen --key-id 1`. Приватний ключ записується в `~/.config/lidarka/support-signing-1.pem` (0600, перезапис заборонено), а в stdout виводиться **лише** публічний ключ (base64, 32 байти).
2. Вставити цей рядок у `SupportCodeKeys.key1` (`App/Support/SupportCodeKeys.swift`) і випустити збірку. Коди працюють лише в збірках, які вже мають цей ключ.
3. **Резервна копія:** `support-signing-1.pem` зберігайте офлайн (менеджер паролів або зашифрований носій). У репозиторій, логи й чати він не потрапляє ніколи. Без нього нові коди цим ключем видати не вийде, хоча старі працюватимуть і далі.
4. **На кожного підтримувача:** `node scripts/support/support-code.cjs issue --key-id 1 --channel patreon --note "<хто/коли>"`. Інструмент виводить код і посилання `lidarka://…`, а рядок (дата, id ключа, канал, id коду, нотатка) дописує в `~/.config/lidarka/issued-codes.tsv`. Посилання з кодом надсилайте листом.
5. **Ротація** (ключ скомпрометовано або просто час): `keygen --key-id 2`, додати `2:` у таблицю, нові коди видавати з `--key-id 2`. Старий id лишається в таблиці, щоб видані коди працювали. Скомпрометований ключ можна прибрати з таблиці: тоді всі його коди перестануть рахуватися в нових збірках.

`LIDARKA_SUPPORT_DIR` змінює теку `~/.config/lidarka`, і тести інструмента цим користуються.

## Правило підказки

У бібліотеці один раз з'являється неблокуючий банер «Подобається Lidarka? Підтримайте проєкт» з кнопкою «Детальніше» (відкриває екран підтримки) і ×. Він показується, лише якщо виконано **все** з переліку:

1. є щонайменше **3 готові моделі, зняті на цьому пристрої**. Демо й імпорт не рахуються (`origin == nil`, статус `ready`, файл моделі на місці);
2. це **не перший запуск** застосунку (`app.launches > 1`), тобто не сесія онбордингу й перших сканів;
3. зараз **не йде зйомка й не працює черга обробки**;
4. продукт завантажено, і людина **ще не підтримувач** (`canOffer`);
5. людина **ніколи не купувала** (`support.prompt.supported`; навіть після повернення коштів банер більше не з'являється);
6. банер ще **жодного разу не закривали**, **або** його закрили один раз, відтоді минуло **≥ 60 днів** і з'явилось **більше власних готових моделей**, ніж було в момент закриття.

× і «Детальніше» однаково рахуються як закриття. Після другого закриття банер не з'являється вже ніколи. Пам'ять: `support.prompt.dismissals`, `support.prompt.lastDismissedAt`, `support.prompt.readyModelsAtDismissal`, `support.prompt.supported`. Тести: `ScanCoreTests/SupportPromptTests.swift`.

## Тестування

| Що | Де | Команда |
|---|---|---|
| Правило підказки, формат коду, base32, посилання, таблиця ключів (замість підпису підставлено заглушку) | `ScanCoreTests/SupportPromptTests.swift`, `SupportCodeTests.swift` | `scripts/swift-linux.sh test` |
| Інструмент видачі: keygen (0600, без перезапису, друкує лише публічний ключ), issue, журнал, тестовий вектор | `scripts/support/support-code.test.cjs` | `node --test scripts/support/support-code.test.cjs` |
| StoreKit Test (`SKTestSession` з `App/Lidarka.storekit`): покупка, скасування, помилка й повтор, Ask to Buy (схвалення / відмова), refund, відновлення, немає мережі, немає продукту | `AppTests/SupportStoreTests.swift` | `bash scripts/remote-xcode/remote-xcode.sh run test` |
| Ed25519 (CryptoKit) на векторі, підписаному Node-інструментом; підміна байта; чужий ключ; fail closed; статус від коду | `AppTests/SupportCodeVerificationTests.swift` | те саме |
| Рядки `en`/`uk`, текст власника дослівно, жодних «open source» / «Apache» у каталогах | `AppTests/SupportStringsTests.swift` | те саме |

**Тестовий вектор** (`scripts/support/test-vector.json`) підписано одноразовим ключем, приватну частину якого ніде не збережено. Його id `200` ніколи не буде виробничим, і тест перевіряє, що в таблиці збірки його немає.

**Локально в Xcode.** Схема `Lidarka` запускає застосунок із `App/Lidarka.storekit` (`run.storeKitConfiguration`), тож покупка йде без App Store Connect. Транзакції видно в Debug › StoreKit › Manage Transactions: звідти їх можна повернути (refund), видалити, а також схвалити чи відхилити Ask to Buy. У Simulator і в TestFlight сирий код теж можна вставити вручну.

**TestFlight (sandbox).** Покупки в TestFlight ідуть через sandbox App Store і не списують гроші. Перевіряється лише там:

- що продукт справді приходить з App Store Connect (id, ціна в локальній валюті, локалізовані назва й опис);
- реальний лист оплати, вхід в Apple Account, Face ID;
- `AppStore.sync()` з реальним обліковим записом;
- покупка на одному пристрої з'являється на іншому через `Transaction.updates`;
- повернення коштів (refund) у sandbox: `revocationDate` має прийти в `Transaction.updates`, і статус зникає. Спосіб ініціювати повернення в sandbox звіряйте з актуальною документацією Apple («Testing refund requests»); локально те саме робить Xcode › Manage Transactions або `SKTestSession.refundTransaction`;
- Ask to Buy з реальною родиною Family Sharing;
- deep link `lidarka://support/redeem?code=…` з листа на реальному iPhone.

## Що має бути в App Store Connect

1. **Paid Applications Agreement** підписано, а **банківські й податкові дані** заповнено (Business). Без цього продукт не завантажується навіть у sandbox.
2. **In-App Purchase → Non-Consumable** з Product ID `com.dutchakdev.lidarka.supporter` і Reference Name, наприклад «Supporter (lifetime)».
3. **Ціна:** $4.99 (інші країни — автоматично).
4. **Локалізації** (назва ≤ 30, опис ≤ 45 символів): en — «Support Lidarka» / «A tip for the project. Unlocks nothing.»; uk — «Підтримати Lidarka» / «Підтримка проєкту. Нічого не відкриває.» Ті самі тексти в `Lidarka.storekit`; джерело — таблиця в [app-store.md](../release/app-store.md#покупка-в-застосунку-підтримати-проєкт).
5. **Family Sharing** — вимкнено (як у `Lidarka.storekit`). Це не обов'язково, але так простіше пояснювати.
6. **Review screenshot:** екран «Підтримати проєкт» з кнопкою й ціною, `iphone69-<locale>-light-support.png` із задачі `screens`; **Review notes** — з таблиці в app-store.md.
7. **Перший IAP подається разом із версією застосунку:** на сторінці версії в розділі «In-App Purchases and Subscriptions» додайте продукт, і він піде на рев'ю разом зі збіркою.
8. **App Privacy** лишається «Data Not Collected»: дані покупки обробляє Apple, а застосунок нічого не передає з пристрою.

Ключ підпису кодів до App Store Connect не має стосунку і нікуди не завантажується.

## Відповідність App Review

Прочитано 2026-12-05 на https://developer.apple.com/app-store/review/guidelines/ (розділи 3.1.1, 3.1.1(a), 3.1.3, 3.1.3(b), 3.2.2).

- **3.1.1:** «Apps may use in-app purchase currencies to enable customers to "tip" the developer or digital content providers in the app.» Наша покупка за своєю суттю чайові: вона йде через IAP і нічого не відкриває. Вимогу «If you want to unlock features or functionality within your app, … you must use in-app purchase» вона не зачіпає, бо функціональності за нею немає.
- **3.1.1, відновлення:** «…you should make sure you have a restore mechanism for any restorable in-app purchases.» Кнопка «Відновити покупки» (`AppStore.sync()` лише після тапу) розташована на тому ж екрані.
- **3.1.3(b) Multiplatform Services:** «Apps that operate across multiple platforms may allow users to access content, subscriptions, or features they have acquired in your app on other platforms or your web site, … provided those items are also available as in-app purchases within the app.» Статус «підтримувач», отриманий на сайті чи в Patreon (код), той самий, що продається в застосунку як IAP. Код теж нічого не відкриває.
- **3.1.3, вступ (anti-steering):** «Apps in this section cannot, within the app, encourage users to use a purchasing method other than in-app purchase, … Developers can send communications outside of the app to their user base about purchasing methods other than in-app purchase.» Тому в застосунку немає ні слова про Patreon, сайт чи інші способи оплати, ні посилань на них. Є лише нейтральне «Маєте код підтримки?». Patreon рекламується тільки на сайті й у README, а коди приходять листом.
- **3.1.1(a):** поза США застосунки «may not include buttons, external links, or other calls to action that direct customers to purchasing mechanisms other than in-app purchase». У нас таких елементів немає в жодній країні.
- **3.2.2(x):** не можна змушувати людину до дій, пов'язаних зі стором, «in order to access functionality». Банер-підказку можна закрити, вона з'являється максимум двічі й нічого не блокує.

## Експорт і приватність

- **`ITSAppUsesNonExemptEncryption = false` лишається правильним.** Ed25519 тут використовується лише для перевірки підпису, тобто для автентифікації. Шифрування для конфіденційності тут немає. За документацією Apple ([Complying with encryption export regulations](https://developer.apple.com/documentation/security/complying-with-encryption-export-regulations), прочитано 2026-12-05) значення `NO` ставлять, якщо застосунок «only uses forms of encryption that are exempt from export compliance documentation requirements». BIS ([Cryptography for data confidentiality](https://www.bis.gov/learn-support/encryption-controls/cryptography-for-data-confidentiality); [Authentication and other uses of encryption that are not controlled](https://www.bis.doc.gov/index.php/all-articles/223-new-encryption/1229-authentication)) зазначає, що автентифікація й цифровий підпис не належать до «cryptography for data confidentiality» з Cat. 5 Part 2. Криптографію надає ОС (CryptoKit), а власної немає.
- **Privacy manifest** (`App/PrivacyInfo.xcprivacy`) не змінюється. StoreKit не належить до required-reason API, а UserDefaults (CA92.1) уже задекларовано. Нових даних, що залишають пристрій, немає, тому «Data Not Collected» лишається.
