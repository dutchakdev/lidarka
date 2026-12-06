# Підтримка проєкту: добровільна покупка

Усі звичайні функції Lidarka безкоштовні для всіх. Є одна **добровільна** разова покупка в застосунку «Підтримати проєкт» (non-consumable, близько 4,99 $), і це єдиний спосіб підтримати проєкт. Підтримувач бачить бейдж **PREMIUM**, а в майбутньому лише йому буде доступна додаткова AI-обробка на пристрої ([Lidarka Premium](#lidarka-premium)). Поки її немає, покупка **нічого не відкриває і нічого не змінює**, лише допомагає проєкту рости. Ні власного мережевого коду, ні сервера чеків немає: StoreKit перевіряє покупку на пристрої.

Рішення власника від 2026-12-05 і 2026-12-06. Коди підтримки з підписом Ed25519 і Patreon прибрано 2026-12-06 ([що прибрано](#що-прибрано-2026-12-06)).

## Де що лежить

| Що | Файл |
|---|---|
| Id продукту (`<bundle id>.supporter`), StoreKit 2: завантаження, покупка, `Transaction.updates`, entitlements, відновлення; `entry` і гейт `unlocks(_:)` | `App/Support/SupportStore.swift` |
| `PremiumFeature` (гейт) і `SupportEntry` (де й що показувати), чиста логіка | `Packages/LidarkaCore/Sources/ScanCore/Premium.swift` |
| Бейдж PREMIUM (`PremiumBadge`, у шапці — `PremiumHeaderBadge`) | `App/Support/PremiumBadge.swift` |
| Меню «…» бібліотеки (`LibraryMoreMenu`) і бейдж у шапці | `App/Library/LibraryScreen.swift` |
| Перша секція Налаштувань | `App/Settings/SettingsScreen.swift` (`SupportRow(…, showsPremium: true)`) |
| Екран «Підтримати проєкт», рядок у Налаштуваннях і «Про застосунок» | `App/Support/SupportScreen.swift` |
| Банер-підказка в бібліотеці, лічильник запусків (`AppSession`) | `App/Support/SupportPromptBanner.swift` |
| Тексти (`en` → `uk`, таблиця `Support`) | `App/Support/SupportL10n.swift`, `App/Support/Support.xcstrings` |
| Правило підказки (чиста логіка) | `Packages/LidarkaCore/Sources/ScanCore/SupportPrompt.swift` |
| Локальна конфігурація StoreKit (⌘R у Xcode, тести) | `App/Lidarka.storekit`; схема `run.storeKitConfiguration` у `project.yml` |
| Ключі `AppSettings` | `support.prompt.*`, `app.launches`. Старий `support.redeemedCode` (код підтримки v0.6–v0.7) `SupportStore.init` видаляє при запуску |

Id продукту виводиться з bundle id під час роботи: офіційна збірка має `com.dutchakdev.lidarka.supporter`. Форк із власним `LK_BUNDLE_ID` (`config/app-ids.local.conf`) отримує `<свій id>.supporter` без змін у коді. Форку треба лише створити такий продукт у своєму App Store Connect і замінити `productID` в `App/Lidarka.storekit`.

## Стани

`isSupporter` = покупка в entitlements, і більше нічого. `hasPurchase` завжди береться з `Transaction.currentEntitlements`, куди не потрапляють повернуті (refund) і відкликані транзакції.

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
  Available --> Supporter: «Відновити покупки» (AppStore.sync) або транзакція ззовні (Transaction.updates)
  Supporter --> Available: refund / revocation (revocationDate)
  Supporter: Дякуємо! Ви підтримуєте Lidarka. Бейдж PREMIUM
```

- **Слухач `Transaction.updates`** стартує в `LidarkaApp.init`. Він ловить схвалення Ask to Buy, покупки з інших пристроїв, повернення й відкликання.
- **Offer code App Store — лише опція власника, не шлях, який ми просуваємо.** Якщо власник колись подарує комусь offer code на `com.dutchakdev.lidarka.supporter` (App Store Connect › In-App Purchases › Offer Codes) і людина погасить його в застосунку App Store, це така сама покупка: вона приходить у `Transaction.updates` або `currentEntitlements` і дає PREMIUM без жодного інтерфейсу в застосунку.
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

## Що прибрано 2026-12-06

Рішення власника: підтримка — лише покупка в застосунку. Коди підтримки й Patreon прибрано повністю, без заміни на інший механізм кодів.

| Що було (v0.6–v0.7) | Що з ним тепер |
|---|---|
| Коди підтримки: Crockford base32 + підпис Ed25519, `SupportCode`, `SupportCodeVerifier`, `CrockfordBase32`, `SupportLink` (ScanCore) і їхні тести | видалено |
| Таблиця публічних ключів `SupportCodeKeys`, перевірка CryptoKit, `RedeemedSupportCode` | видалено |
| Збережений код у UserDefaults, ключ `support.redeemedCode` | `SupportStore.init` видаляє його при запуску (`retiredRedeemedCodeKey`); тест `theRetiredSupporterCodeIsDeletedAtLaunch` |
| Посилання `lidarka://support/redeem?code=…` і схема `lidarka` (`CFBundleURLTypes` у `project.yml`) | видалено: схема більше нічим не використовувалась |
| «Маєте код підтримки?», поле коду, «Активувати» й тексти помилок коду (9 рядків `Support.xcstrings`) | видалено |
| Інструмент видачі `scripts/support/support-code.cjs`, його тест і `test-vector.json` | видалено |
| Patreon: FAQ сайту, політика приватності, README, план продукту, нотатки для App Review (абзац про 3.1.3(b)) | прибрано всюди |

Приватний ключ підпису (`~/.config/lidarka/support-signing-1.pem`) і журнал виданих кодів лишились лише на машині власника: репозиторій їх ніколи не містив. Тепер вони нічого не відкривають і нікому не потрібні. Видані коди (якщо такі були) у нових збірках нічого не дають: статус підтримувача тепер дає тільки покупка.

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
| Правило підказки; гейт `PremiumFeature` і `SupportEntry` | `ScanCoreTests/SupportPromptTests.swift`, `PremiumTests.swift` | `scripts/swift-linux.sh test` |
| StoreKit Test (`SKTestSession` з `App/Lidarka.storekit`): покупка, скасування, помилка й повтор, Ask to Buy (схвалення / відмова), refund, відновлення, немає мережі, немає продукту, покупка ззовні при наступному запуску, гейт PREMIUM, видалення старого коду | `AppTests/SupportStoreTests.swift` | `bash scripts/remote-xcode/remote-xcode.sh run test` |
| Рядки `en`/`uk`, текст власника дослівно, PREMIUM однаковий в обох мовах, жодних «open source» / «Apache», жодних кодів, Patreon і схеми `lidarka://` | `AppTests/SupportStringsTests.swift` | те саме |
| Режим скріншотів: пропозиція й стан підтримувача без StoreKit | `AppTests/ScreenshotFixtureTests.swift` | те саме |

**Локально в Xcode.** Схема `Lidarka` запускає застосунок із `App/Lidarka.storekit` (`run.storeKitConfiguration`), тож покупка йде без App Store Connect. Транзакції видно в Debug › StoreKit › Manage Transactions: звідти їх можна повернути (refund), видалити, а також схвалити чи відхилити Ask to Buy.

**TestFlight (sandbox).** Покупки в TestFlight ідуть через sandbox App Store і не списують гроші. Перевіряється лише там:

- що продукт справді приходить з App Store Connect (id, ціна в локальній валюті, локалізовані назва й опис);
- реальний лист оплати, вхід в Apple Account, Face ID;
- `AppStore.sync()` з реальним обліковим записом;
- покупка на одному пристрої з'являється на іншому через `Transaction.updates`;
- повернення коштів (refund) у sandbox: `revocationDate` має прийти в `Transaction.updates`, і статус зникає. Спосіб ініціювати повернення в sandbox звіряйте з актуальною документацією Apple («Testing refund requests»); локально те саме робить Xcode › Manage Transactions або `SKTestSession.refundTransaction`;
- Ask to Buy з реальною родиною Family Sharing;
- бейдж PREMIUM після справжньої sandbox-покупки й після «Відновити покупки» на другому пристрої.

## Що має бути в App Store Connect

1. **Paid Applications Agreement** підписано, а **банківські й податкові дані** заповнено (Business). Без цього продукт не завантажується навіть у sandbox.
2. **In-App Purchase → Non-Consumable** з Product ID `com.dutchakdev.lidarka.supporter` і Reference Name, наприклад «Supporter (lifetime)».
3. **Ціна:** $4.99 (інші країни — автоматично).
4. **Локалізації** (назва ≤ 30, опис ≤ 45 символів): en — «Support Lidarka» / «A tip for the project. Unlocks nothing.»; uk — «Підтримати Lidarka» / «Підтримка проєкту. Нічого не відкриває.» Ті самі тексти в `Lidarka.storekit`; джерело — таблиця в [app-store.md](../release/app-store.md#покупка-в-застосунку-підтримати-проєкт).
5. **Family Sharing** — вимкнено (як у `Lidarka.storekit`). Це не обов'язково, але так простіше пояснювати.
6. **Review screenshot:** екран «Підтримати проєкт» з кнопкою й ціною, `iphone69-<locale>-light-support.png` із задачі `screens`; **Review notes** — з таблиці в app-store.md.
7. **Перший IAP подається разом із версією застосунку:** на сторінці версії в розділі «In-App Purchases and Subscriptions» додайте продукт, і він піде на рев'ю разом зі збіркою.
8. **App Privacy** лишається «Data Not Collected»: дані покупки обробляє Apple, а застосунок нічого не передає з пристрою.

## Відповідність App Review

Прочитано 2026-12-05 на https://developer.apple.com/app-store/review/guidelines/ (розділи 2.3, 3.1.1, 3.1.1(a), 3.1.3, 3.2.2).

- **3.1.1:** «Apps may use in-app purchase currencies to enable customers to "tip" the developer or digital content providers in the app.» Поки AI-обробки немає, наша покупка за своєю суттю чайові: вона йде через IAP і нічого не відкриває. Бейдж PREMIUM — лише подяка, не функціональність. Коли AI-обробка з'явиться, покупка відкриватиме її, і це теж через IAP, як і вимагає «If you want to unlock features or functionality within your app, … you must use in-app purchase» ([чекліст](#коли-зявиться-ai-обробка)).
- **2.3 Accurate Metadata:** не можна описувати функції, яких у застосунку немає. Тому жоден текст про покупку не обіцяє AI, доки вона не вийде.
- **3.1.1, відновлення:** «…you should make sure you have a restore mechanism for any restorable in-app purchases.» Кнопка «Відновити покупки» (`AppStore.sync()` лише після тапу) розташована на тому ж екрані.
- **3.1.3, вступ, і 3.1.1(a) (anti-steering):** у застосунку немає ні слова про інші способи оплати, ні посилань на них, у жодній країні. Інших способів і немає: підтримка — лише IAP.
- **3.2.2(x):** не можна змушувати людину до дій, пов'язаних зі стором, «in order to access functionality». Банер-підказку можна закрити, вона з'являється максимум двічі й нічого не блокує; меню «…» і перша секція Налаштувань — звичайні пункти, які нічого не перекривають.

## Експорт і приватність

- **`ITSAppUsesNonExemptEncryption = false` лишається правильним.** Після видалення кодів підтримки застосунок не використовує жодної криптографії сам: CryptoKit більше не імпортується, а транзакції перевіряє StoreKit (ОС). За документацією Apple ([Complying with encryption export regulations](https://developer.apple.com/documentation/security/complying-with-encryption-export-regulations), прочитано 2026-12-05) значення `NO` ставлять, якщо застосунок «only uses forms of encryption that are exempt from export compliance documentation requirements».
- **Privacy manifest** (`App/PrivacyInfo.xcprivacy`): StoreKit не належить до required-reason API, а UserDefaults (CA92.1) уже задекларовано; згадку про збережений код з коментаря прибрано. Нових даних, що залишають пристрій, немає, тому «Data Not Collected» лишається.
