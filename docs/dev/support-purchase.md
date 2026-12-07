# Підтримка проєкту: добровільна покупка

Lidarka безкоштовна для всіх без обмежень: усі режими, увесь експорт, необмежена кількість моделей, без обов'язкових підписок, реєстрації й реклами. Підтримати проєкт можна **добровільною** разовою покупкою в застосунку «Підтримати проєкт» (non-consumable, близько 4,99 $), і це єдиний спосіб. На знак подяки підтримувач бачить бейдж **SUPPORTER ♥** і отримує **ранній доступ до експериментальних функцій**: у 1.0 це **AI-обробка** на пристрої ([ai-cleanup](ai-cleanup.md)), далі те, що з'явиться згодом. Ми не продаємо функції, а дякуємо ними ([Для підтримувачів](#для-підтримувачів)). Підтримувач бачить розділ **«Для підтримувачів»**: перемикач «AI-обробка», родмап і «Запропонувати функцію» (лист розробнику з власної пошти). Чи є AI-обробка в збірці, вирішує перемикач релізу `ReleaseScope.aiProcessing` (у 1.0 увімкнено); без нього тексти її не називають. Ні власного мережевого коду, ні сервера чеків немає: StoreKit перевіряє покупку на пристрої.

Рішення власника від 2026-12-05 і 2026-12-06. Коди підтримки з підписом Ed25519 і Patreon прибрано 2026-12-06 ([що прибрано](#що-прибрано-2026-12-06)).

## Де що лежить

| Що | Файл |
|---|---|
| Id продукту (`<bundle id>.supporter`), StoreKit 2: завантаження, покупка, `Transaction.updates`, entitlements, відновлення; `entry` і гейт `unlocks(_:)` | `App/Support/SupportStore.swift` |
| `PremiumFeature` (гейт) і `SupportEntry` (де й що показувати), чиста логіка | `Packages/LidarkaCore/Sources/ScanCore/Premium.swift` |
| Бейдж SUPPORTER ♥ (`SupporterBadge`, у шапці — `SupporterHeaderBadge`) | `App/Support/SupporterBadge.swift` |
| Меню «…» бібліотеки (`LibraryMoreMenu`) і бейдж у шапці | `App/Library/LibraryScreen.swift` |
| Перша секція Налаштувань | `App/Settings/SettingsScreen.swift` (`SupportRow(…, showsBadge: true)`) |
| Екран «Підтримати проєкт», рядок у Налаштуваннях і «Про застосунок» | `App/Support/SupportScreen.swift` |
| Розділ «Для підтримувачів» (`SupportersSection`), перемикачі експериментальних функцій (`ExperimentalFeature.shipping(in:)` / `inThisBuild`), лист «Запропонувати функцію» (`FeatureRequestMailer`) | `App/Support/SupportersSection.swift` |
| AI-обробка: хто бачить дію (`AICleanupAvailability`), екран, тексти (`AIText`, лише з `ReleaseScope.aiProcessing`); рядок, що з AI звучить інакше (`ScopedText.supportersSee`) | `Packages/LidarkaCore/Sources/ScanCore/AICleanup.swift`, `App/AI/`, `App/Shared/ScopedText.swift` ([ai-cleanup](ai-cleanup.md)) |
| Екран «Родмап» і його джерело | `App/Support/RoadmapScreen.swift`, `App/Support/Roadmap.json` |
| Лист (`FeatureRequestMail`), читання родмапу (`Roadmap`), видимість розділу (`SupportEntry.showsSupportersSection`), чиста логіка | `Packages/LidarkaCore/Sources/ScanCore/Supporters.swift` |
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
  Supporter: Бейдж SUPPORTER ♥, розділ «Для підтримувачів»
```

- **Слухач `Transaction.updates`** стартує в `LidarkaApp.init`. Він ловить схвалення Ask to Buy, покупки з інших пристроїв, повернення й відкликання.
- **Offer code App Store — лише опція власника, не шлях, який ми просуваємо.** Якщо власник колись подарує комусь offer code на `com.dutchakdev.lidarka.supporter` (App Store Connect › In-App Purchases › Offer Codes) і людина погасить його в застосунку App Store, це така сама покупка: вона приходить у `Transaction.updates` або `currentEntitlements` і робить людину підтримувачем без жодного інтерфейсу в застосунку.
- **`finish()`** викликається для кожної транзакції одразу: доставляти нічого. Непідтверджена (unverified) транзакція теж закривається, але підтримувачем не робить.
- **Ціна** береться лише з `Product.displayPrice` і ніколи не зашивається в код. Єдиний виняток — режим скріншотів внутрішніх збірок: там StoreKit не викликається, а ціна — з фікстури ([скріншоти](screenshots.md#маршрути--lkscreenshotroute)).
- **Недоступний продукт** (немає мережі, продукт ще не створено в App Store Connect) показує спокійне повідомлення «Підтримка зараз недоступна». Банер-підказка тоді не з'являється.

## Для підтримувачів

Рішення власника від 2026-12-06, остаточне позиціонування:

- **Lidarka безкоштовна для всіх без обмежень:** усі режими, увесь експорт, необмежена кількість моделей. Без обов'язкових підписок, входу, реєстрації й реклами.
- **Підтримка — добровільна разова покупка.** На знак подяки підтримувачі отримують **ранній доступ до експериментальних функцій**:
  - **AI на пристрої** (On-device AI): працює локально на Neural Engine, без інтернету, нічого не завантажує, без акаунта й хмари. У 1.0 — **«AI-обробка»**: «Вирізати предмет» або «Очистити простір» ([ai-cleanup](ai-cleanup.md)), якщо пройде поріг на iPhone (гейт G2); уточнення глибини (S-AI-1) відкладено ([план продукту](../02-product-plan.md#ai-на-пристрої));
  - згодом те, що з'явиться далі, наприклад десктопний компаньйон з дорожньої карти.
- **Ми не продаємо функції, а дякуємо ними.**
- «Підтримати проєкт» легко знайти: меню «…» бібліотеки й перша секція Налаштувань. Хто купив, бачить бейдж **SUPPORTER ♥** у шапці бібліотеки, а замість екрана покупки — [розділ «Для підтримувачів»](#розділ-для-підтримувачів): експериментальні функції, «Запропонувати функцію» і родмап.

**Правила текстів** (App Store 2.3 Accurate Metadata і 3.1.1):

- Тексти, що виходять зі збіркою (у застосунку, в App Store, опис покупки), називають лише ті переваги, які в цій збірці вже є.
- Збірка без AI-обробки (`ReleaseScope.aiProcessing` вимкнено) описує покупку як підтримку плюс ранній доступ до експериментальних функцій, щойно вони з'являться, **без жодної конкретної функції**, а підтримувач отримує бейдж, родмап і «Запропонувати функцію»: «Підтримувачі бачать родмап і можуть запропонувати функцію».
- Збірка з AI-обробкою (1.0) каже й про неї: «Підтримувачі отримують ранній доступ до AI-обробки, бачать родмап і можуть запропонувати функцію.» Обидва варіанти вибирає `ScopedText` (`AIText` існує лише з перемикачем), а `AppTests/ReleaseScopeTextTests` перевіряє обидва стани. Фразу «нічого не відкриває» з текстів у застосунку, опису покупки, App Store і сайту прибрано 2026-12-06: вона перестала бути правдою.
- Дорожню карту показувати можна, але ніколи як те, що купує покупка.

### Де видно підтримку

| Місце | Ще не підтримує | Підтримувач |
|---|---|---|
| Бібліотека, меню «…» | ♡ «Підтримати проєкт», далі тема | ♥ «Ви підтримуєте Lidarka ♥», далі тема |
| Бібліотека, шапка | нічого | капсула **SUPPORTER ♥** під «Скани»; тап відкриває «Для підтримувачів» |
| Налаштування, перша секція | ♡ «Підтримати проєкт», під ним «Разовий добровільний внесок. Усі основні функції лишаються безкоштовними.», › | ♥ **SUPPORTER ♥** «Дякуємо за підтримку», › |
| Екран «Підтримати проєкт» | обіцянка, рядок «Підтримувачі отримують ранній доступ до AI-обробки, бачать родмап і можуть запропонувати функцію.» (без AI-обробки в збірці — «Підтримувачі бачать родмап…»), кнопка з ціною, «Відновити покупки», дрібний шрифт | розділ «Для підтримувачів» |
| Переглядач, кнопка «AI-обробка» | пояснення, «Ранній доступ для підтримувачів», «Про підтримку» (екран «Підтримати проєкт»); нічого не запускається | запускає обробку; кнопки немає, якщо перемикач «AI-обробка» вимкнено ([ai-cleanup](ai-cleanup.md#хто-бачить-і-коли-не-працює)) |
| Про застосунок, остання картка | «Підтримати проєкт» з тим самим рядком | «Ви підтримуєте Lidarka ♥» |
| Банер-підказка в бібліотеці | за [правилом](#правило-підказки), без змін | ніколи |

**Чому меню «…», а не нова іконка.** На аркуші 3 у тулбарі лише дві кнопки: кільце черги й сонце (тема). У застосунку їх уже більше: кільце, «Імпортувати», тема, шестерня, а у внутрішніх збірках ще ключ. П'ята окрема іконка перевантажила б тулбар. Тому сонце стало «…»: у ньому «Підтримати проєкт» першим пунктом, а під ним тема (підменю з поточним значенням). Кількість кнопок та сама, що й до зміни, а перемикання теми коштує один додатковий тап.

**Бейдж.** *Рішення власника 2026-12-06: «SUPPORTER ♥», а не «PREMIUM».* Капсула, як «Максимум · Mac» на картках: заливка `accent`, текст `fgOnAccent`, тож вона монохромна і в світлій, і в темній темі. Текст «SUPPORTER ♥» однаковий в обох мовах (`SupportL10n.sameInEveryLanguage`). VoiceOver читає «Підтримувач Lidarka, дякуємо», підказка — «Відкриває «Для підтримувачів»». Бейдж стоїть у підзаголовку навігаційної панелі: `.subtitle` для вбудованого заголовка, `.largeSubtitle` для великого (iOS 26). Висота панелі фіксована, тож бейдж росте з Dynamic Type до `xxxLarge`, а далі показує Large Content Viewer, як інші елементи панелі. Хто ще не підтримав, бейджа не бачить узагалі.

Що показувати, вирішує `SupportEntry` (`.offer` / `.supporter`, `showsBadge`), а читається він через `SupportStore.entry`. Тести: `ScanCoreTests/PremiumTests.swift`, `AppTests/SupportStoreTests.swift` (`thePurchaseIsThePremiumGate`), `ScreenshotSupportOfferTests`.

### Розділ «Для підтримувачів»

*Рішення власника 2026-12-06.* Підтримувач потрапляє сюди з бейджа в шапці, з меню «…» і з першої секції Налаштувань: розділ заміняє колишній стан «Дякуємо». Хто не підтримує, бачить екран покупки з одним чесним рядком про те, що отримують підтримувачі, і без жодної майбутньої функції.

```mermaid
flowchart TD
  S["«Для підтримувачів»"] --> T["Подяка й бейдж SUPPORTER ♥"]
  S --> E["Експериментальні функції<br/>перемикач на кожну з цієї збірки"]
  S --> M["Запропонувати функцію"]
  S --> R["Родмап: Зараз · Далі · Пізніше"]
  M --> C{"Є поштовий акаунт?"}
  C -->|так| MC["Системний редактор листа<br/>MFMailComposeViewController"]
  C -->|ні| MT{"mailto: відкрився?"}
  MT -->|так| MA["Поштовий застосунок"]
  MT -->|ні| AD["Адреса lidarka@aws.ci<br/>і «Скопіювати адресу»"]
```

**Експериментальні функції.** Кожна функція з цієї збірки має свій перемикач (`ExperimentalFeature.inThisBuild`, ключ `experimental.<case>`; стан до першого дотику — `PremiumFeature.isOnByDefault`). Функція працює, лише коли людина — підтримувач, перемикач увімкнено і функція є в збірці (`SupportStore.isActive(_:)`). У 1.0 це одна функція, **«AI-обробка»**: увімкнена, доки підтримувач її не вимкне, з рядком про те, що вона робить. `ExperimentalFeature.shipping(in:)` повертає її лише з `ReleaseScope.aiProcessing`; без неї розділ показує один спокійний рядок «Експериментальні функції з'являтимуться тут» і не називає майбутніх функцій.

**Запропонувати функцію.** Лист на **lidarka@aws.ci** з темою «Lidarka: запит на функцію» / "Lidarka: feature request". Тіло: коротке запитання, місце для відповіді, а під рискою — версія й збірка, коміт і модель пристрою (`FeatureRequestMail.Footer`), і більше нічого. Людина бачить і може змінити весь лист перед надсиланням. Застосунок сам нічого не надсилає: лист іде з власної пошти людини. Якщо поштового акаунта немає, відкривається `mailto:` з тим самим листом. Якщо й це не вдалося, розділ показує адресу і кнопку «Скопіювати адресу».

Приватність: це добровільний лист, який людина надсилає сама, тож за правилами Apple App Privacy це «optional disclosure» (рідко, не основна функція, людина щоразу сама вирішує), і «Data Not Collected» лишається. Листи на lidarka@aws.ci використовуються лише для відповіді; ця сама адреса — контакт для питань приватності (політика приватності на сайті й у [app-store.md](../release/app-store.md#політика-приватності-текст-для-сторінки)).

**Родмап** (лише для підтримувачів). Групи «Зараз / Далі / Пізніше», без дат. Першим рядком екран каже, що це план, а не обіцянка, і не те, що купує підтримка. Зміст іде з [плану продукту](../02-product-plan.md): зараз — 1.0 (MVP) і «AI-обробка, ранній доступ» (у збірці без неї — «AI на пристрої, експериментально»); далі — Приміщення, Вимірювання, компаньйон для Mac; пізніше — AI-інструменти для моделей (очищення, доповнення).

Джерело одне: `App/Support/Roadmap.json`, обидві мови поруч:

```json
{
  "now":   [ { "title": { "en": "…", "uk": "…" }, "detail": { "en": "…", "uk": "…" } } ],
  "next":  [ … ],
  "later": [ … ]
}
```

Як змінити родмап:

1. Відредагуйте `App/Support/Roadmap.json`: пункти йдуть у порядку показу, кожен має `title` і `detail` англійською та українською.
2. Без дат: рік (1900–2099) у тексті — помилка читання (`Roadmap.ReadError.hasADate`). Порожня група чи пропущений переклад теж помилка.
   Пункт, який залежить від перемикача релізу, має `"with": "aiProcessing"` (показати лише з ним) або `"without": "aiProcessing"` (лише без нього). Невідома назва перемикача — помилка читання (`unknownSwitch`).
3. Оновіть очікування в `AppTests/SupportersTests.swift` (`theBundledRoadmapReadsInBothLanguages`): тест звіряє назви пунктів, щоб родмап не розійшовся з планом продукту непомітно.
4. `run test`: тест `theBundleCarriesTheRepositorysRoadmap` перевіряє, що в застосунок потрапив саме цей файл.

Мова: мова застосунку (`Bundle.main.preferredLocalizations`), для будь-якої іншої — англійська.

### Гейт для експериментальної функції

```swift
// Packages/LidarkaCore/Sources/ScanCore/Premium.swift
public enum PremiumFeature: String, CaseIterable, Sendable {
    case aiRefinement   // «AI-обробка» (App/AI, docs/dev/ai-cleanup.md); назва case — ключ перемикача
}

// В експериментальній функції (будь-який екран під RootView):
@Environment(SupportStore.self) private var support
// …
if support.unlocks(.aiRefinement) { /* запустити обробку */ } else { /* пояснити й відкрити «Підтримати проєкт» */ }
```

Гейт читає переглядач через `AICleanupAvailability` (ScanCore, тести на Linux): `.hidden` (немає в релізі або перемикач вимкнено), `.earlyAccess` (не підтримувач), `.unavailable(причина)`, `.ready`. Як ним користується функція:

1. **Новий case у `PremiumFeature` (наступна експериментальна функція раннього доступу) додається лише за рішенням власника.** Тест `onlyTheOnDeviceAIIsGated` впаде й нагадає оновити P1 у [плані продукту](../02-product-plan.md).
2. Функція додається в `ExperimentalFeature.inThisBuild` (`App/Support/SupportersSection.swift`) зі своєю назвою (рядок у `SupportL10n` і `Support.xcstrings`): так у розділі «Для підтримувачів» з'являється її перемикач, а рядок «з'являтимуться тут» зникає сам. Тест `aiCleanupIsTheExperimentalFeature` у `AppTests/SupportersTests.swift` треба оновити тоді ж.
3. Екран читає `support.isActive(.aiRefinement)` (підтримувач, перемикач увімкнено, функція в збірці), а щоб пояснити закриту функцію — `support.unlocks(.aiRefinement)`. `SupportStore` спостережуваний (`@Observable`), тож покупка, відновлення чи повернення коштів одразу відкривають або закривають функцію.
4. Закрита функція видима: пояснення, що вона робить, і кнопка на екран «Підтримати проєкт». Звичайні функції ніколи не ховаються й не обмежуються.
5. Тест функції з StoreKit Test: до покупки закрито, після відкрито, після refund знову закрито (як `thePurchaseIsThePremiumGate`).

### Коли з'явиться AI-обробка

AI-обробка в збірці 1.0 є (`ReleaseScope.aiProcessing`, гейт G2 у [плані 1.0](../release/1.0-plan.md)). Якщо на iPhone вона не пройде поріг, перемикач вимикають, і застосунок сам повертається до текстів без неї ([правила](#для-підтримувачів)). Чекліст (✅ — зроблено в репозиторії, ☐ — ще треба):

1. ✅ **Гейт і перемикач.** Функція в `ExperimentalFeature.inThisBuild`, переглядач читає гейт через `AICleanupAvailability` ([кроки](#гейт-для-експериментальної-функції)). Покупка лишається тим самим non-consumable `com.dutchakdev.lidarka.supporter`, нового продукту не треба.
2. ✅ **Наявні підтримувачі отримують функцію автоматично.** Їхня покупка — non-consumable entitlement у `Transaction.currentEntitlements`, тож після оновлення застосунку вона відкриває AI без жодної міграції. На новому пристрої чи після перевстановлення — «Відновити покупки» або автоматично з `currentEntitlements`.
3. ✅ **Назва й головна думка.** «AI-обробка» / "AI cleanup" (у плані продукту й родмапі без неї — «AI на пристрої» / "On-device AI"). Працює локально на Neural Engine, без інтернету, нічого не завантажується, без акаунта й хмари. Це подяка підтримувачам (ранній доступ до експериментальної функції), а не платна функція.
4. **Тексти в тому самому релізі, en і uk** (готові тексти нижче):
   - ✅ екран «Підтримати проєкт»: `supportersSee` з AI-обробкою — «Підтримувачі отримують ранній доступ до AI-обробки, бачать родмап і можуть запропонувати функцію.» (`AIText`, `ScopedText.supportersSee`). `pitch`, `smallPrint` і `aboutDetail` лишено як є: вони правдиві з AI-обробкою й без неї (тексти для 1.0 нижче — варіант на розсуд власника);
   - ✅ родмап: «AI-обробка, ранній доступ» з `"with": "aiProcessing"`, старий пункт «AI на пристрої, експериментально» з `"without"`;
   - ✅ онбординг, друга картка: «Усі основні функції працюють без оплати, і Lidarka нічого не збирає.» (`App/Onboarding/OnboardingView.swift`, `App/Localizable.xcstrings`) — чесна й з AI-обробкою, й без неї: AI для підтримувачів не основна функція. Так само «App Store не відповів. Усі основні функції працюють і без нього.» (`SupportL10n.unavailableMessage`);
   - ✅ README, рядок про підтримку; ✅ P1 у [плані продукту](../02-product-plan.md) і цей документ;
   - ☐ сайт en і uk: головна (рядок про підтримку), FAQ підтримки; перевірка HTML ([website](website.md));
   - ☐ App Store ([app-store.md](../release/app-store.md)): тексти з AI і без є; вибрати варіант за G2, дописати `<…>` у нотатках для App Review (дія — «AI cleanup» у нижній панелі переглядача), за потреби новий review screenshot;
   - ☐ `App/Lidarka.storekit`: Description покупки — той самий, що в App Store Connect (`Tip + early access to on-device AI`).
5. ✅ **Приватність не змінюється**: AI-обробка — Vision на пристрої, без ваг і мережі. Загалом, якщо обробка лишається на пристрої, дані не покидають iPhone, «Data Not Collected» і privacy manifest ті самі. Якщо ж ваги моделі завантажуватимуться з мережі, це перший мережевий запит застосунку поза StoreKit: тоді оновити фразу «apart from StoreKit the app makes no network requests» у нотатках для App Review, політику приватності («the app has no servers») і перевірити required-reason API. Тоді й фразу «нічого не завантажується» уточнити: стосується даних людини, а не ваг моделі.
6. ✅ **Бейдж SUPPORTER ♥** лишається як є.

#### Тексти для 1.0

Вставляти лише в релізі, де AI-обробка справді є (`ReleaseScope.aiProcessing`). Довжини перевірено.

**App Store, опис: абзац замість «FREE, FOR REAL» / «СПРАВДІ БЕЗКОШТОВНО»**

```text
FREE, FOR REAL
Every mode, every export, unlimited models: free for everyone. No subscription required, no sign-in, no ads. If Lidarka helps you, you can support the project with an optional one-time purchase. As a thank-you, supporters get early access to experimental features, starting with On-device AI: it runs on your iPhone's Neural Engine, works offline and uploads nothing. We don't sell features; we thank supporters with them. The source code is public on GitHub.
```

```text
СПРАВДІ БЕЗКОШТОВНО
Усі режими, увесь експорт, необмежена кількість моделей — безкоштовно для всіх. Без обов'язкових підписок, реєстрації й реклами. Якщо Lidarka вам допомагає, можна підтримати проєкт добровільною разовою покупкою. На знак подяки підтримувачі першими отримують експериментальні функції, і перша з них — AI на пристрої: працює на Neural Engine вашого iPhone, без інтернету, нічого не завантажує. Ми не продаємо функції, а дякуємо ними. Код застосунку публічний, на GitHub.
```

**Покупка (IAP): Display Name ≤ 30, Description ≤ 45** (і в `App/Lidarka.storekit`)

| Локаль | Display Name | Description |
|---|---|---|
| en | `Support Lidarka` (15, як зараз) | `Tip + early access to on-device AI` (34) |
| uk | `Підтримати Lidarka` (18, як зараз) | `Підтримка й ранній доступ до AI на пристрої` (43) |

**Review notes покупки**

```text
Optional support. Every regular feature is free. As a thank-you, supporters get early access to experimental features; in this version that is On-device AI, which runs entirely on the device.
```

**Нотатки для App Review, абзац про покупку** (`<…>` — дописати, де саме в застосунку запускається AI)

```text
Lidarka is a free 3D scanner: every mode and every export is free, with no limits. There is one
optional non-consumable in-app purchase, "Support Lidarka" (the library's "…" menu › Support the
project, the first section of Settings, or About). As a thank-you it gives early access to
experimental features; in this version that is On-device AI, which runs on the device's Neural
Engine, offline, and uploads nothing. To review it: buy "Support Lidarka" with the sandbox account,
open any model and tap "AI cleanup" in the viewer's bottom bar. Without the purchase it explains
the feature and links to Support the project. It runs on Quick LiDAR scans made in the app (it
needs their LiDAR depth and keyframes), so on the demo model it says so in one line; to see it run,
make a Quick LiDAR scan of an object on a table and tap AI cleanup in its viewer. After the purchase,
Support the project becomes "For supporters": a switch for each experimental feature, the roadmap and
"Suggest a feature" (an email the person sends from their own mail app). Restore Purchases is on the
support screen. No sign-in; apart from StoreKit the app makes no network requests.
```

**Екран «Підтримати проєкт», `pitch`**

```text
Lidarka is free for everyone, and it stays that way: every mode, every export, unlimited models. If Lidarka is useful to you, a one-time contribution helps the project grow. As a thank-you, you get early access to experimental features, starting with On-device AI: it runs on your iPhone's Neural Engine, offline, and nothing is uploaded.
```

```text
Lidarka безкоштовна для всіх і такою залишиться: усі режими, увесь експорт, необмежена кількість моделей. Якщо застосунок вам корисний, разова підтримка допоможе проєкту рости. На знак подяки ви першими отримуєте експериментальні функції, і перша з них — AI на пристрої: працює на Neural Engine вашого iPhone, без інтернету, нічого не завантажується.
```

`smallPrint` для 1.0: en `A one-time purchase. Every regular feature stays free; supporters get early access to experimental features.` · uk «Разова покупка. Усі звичайні функції лишаються безкоштовними, а підтримувачі першими отримують експериментальні.»

## Що прибрано 2026-12-06

Рішення власника: підтримка — лише покупка в застосунку. Коди підтримки й Patreon прибрано повністю, без заміни на інший механізм кодів. Того ж дня бейдж став «SUPPORTER ♥», а підтримувачі отримали власний розділ (останні три рядки таблиці).

| Що було (v0.6–v0.7) | Що з ним тепер |
|---|---|
| Коди підтримки: Crockford base32 + підпис Ed25519, `SupportCode`, `SupportCodeVerifier`, `CrockfordBase32`, `SupportLink` (ScanCore) і їхні тести | видалено |
| Таблиця публічних ключів `SupportCodeKeys`, перевірка CryptoKit, `RedeemedSupportCode` | видалено |
| Збережений код у UserDefaults, ключ `support.redeemedCode` | `SupportStore.init` видаляє його при запуску (`retiredRedeemedCodeKey`); тест `theRetiredSupporterCodeIsDeletedAtLaunch` |
| Посилання `lidarka://support/redeem?code=…` і схема `lidarka` (`CFBundleURLTypes` у `project.yml`) | видалено: схема більше нічим не використовувалась |
| «Маєте код підтримки?», поле коду, «Активувати» й тексти помилок коду (9 рядків `Support.xcstrings`) | видалено |
| Інструмент видачі `scripts/support/support-code.cjs`, його тест і `test-vector.json` | видалено |
| Patreon: FAQ сайту, політика приватності, README, план продукту, нотатки для App Review (абзац про 3.1.3(b)) | прибрано всюди |
| Бейдж «PREMIUM» і VoiceOver «Lidarka Premium, …» | бейдж «SUPPORTER ♥», VoiceOver «Підтримувач Lidarka, дякуємо» |
| Стан «Дякуємо» на екрані підтримки з рядком «У застосунку нічого не змінюється…» | розділ «Для підтримувачів»; рядок тепер «Ваш внесок іде в те, що буде далі.» |
| «Нічого не відкриває» в текстах застосунку (`aboutDetail`, `smallPrint`), описі покупки, App Store, на сайті й у README | замінено на «Усі основні функції лишаються безкоштовними» і «Підтримувачі бачать родмап і можуть запропонувати функцію» |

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
| StoreKit Test (`SKTestSession` з `App/Lidarka.storekit`): покупка, скасування, помилка й повтор, Ask to Buy (схвалення / відмова), refund, відновлення, немає мережі, немає продукту, покупка ззовні при наступному запуску, гейт для підтримувачів, видалення старого коду | `AppTests/SupportStoreTests.swift` | `bash scripts/remote-xcode/remote-xcode.sh run test` |
| Рядки `en`/`uk`, текст власника дослівно, SUPPORTER ♥ однаковий в обох мовах, жодних «open source» / «Apache», жодних кодів, Patreon і схеми `lidarka://` | `AppTests/SupportStringsTests.swift` | те саме |
| Режим скріншотів: пропозиція й стан підтримувача без StoreKit | `AppTests/ScreenshotFixtureTests.swift` | те саме |
| Розділ для підтримувачів: видимість за покупкою, перемикачі, лист (тема, запитання, футер — і нічого більше; `mailto:` з тим самим листом), читання родмапу й його помилки (порожня група, пропущений переклад, дата) | `ScanCoreTests/SupportersTests.swift` | `scripts/swift-linux.sh test` |
| Те саме в застосунку: розділ з'являється й зникає з покупкою, у збірці одна експериментальна функція — AI-обробка (`aiCleanupIsTheExperimentalFeature`; без `aiProcessing` — жодної), лист із цією збіркою й пристроєм, вбудований родмап читається en/uk і збігається з файлом у репозиторії; рядки розділу | `AppTests/SupportersTests.swift`, `SupportStoreTests` (`thePurchaseIsThePremiumGate`), `SupportStringsTests` (`supportersCopy`) | `bash scripts/remote-xcode/remote-xcode.sh run test` |

**Локально в Xcode.** Схема `Lidarka` запускає застосунок із `App/Lidarka.storekit` (`run.storeKitConfiguration`), тож покупка йде без App Store Connect. Транзакції видно в Debug › StoreKit › Manage Transactions: звідти їх можна повернути (refund), видалити, а також схвалити чи відхилити Ask to Buy.

**TestFlight (sandbox).** Покупки в TestFlight ідуть через sandbox App Store і не списують гроші. Перевіряється лише там:

- що продукт справді приходить з App Store Connect (id, ціна в локальній валюті, локалізовані назва й опис);
- реальний лист оплати, вхід в Apple Account, Face ID;
- `AppStore.sync()` з реальним обліковим записом;
- покупка на одному пристрої з'являється на іншому через `Transaction.updates`;
- повернення коштів (refund) у sandbox: `revocationDate` має прийти в `Transaction.updates`, і статус зникає. Спосіб ініціювати повернення в sandbox звіряйте з актуальною документацією Apple («Testing refund requests»); локально те саме робить Xcode › Manage Transactions або `SKTestSession.refundTransaction`;
- Ask to Buy з реальною родиною Family Sharing;
- бейдж SUPPORTER ♥ і розділ «Для підтримувачів» після справжньої sandbox-покупки й після «Відновити покупки» на другому пристрої;
- «Запропонувати функцію» на пристрої: з поштовим акаунтом відкривається заповнений системний лист; без акаунта — `mailto:` або адреса з «Скопіювати адресу» (Simulator листів не надсилає).

## Що має бути в App Store Connect

1. **Paid Applications Agreement** підписано, а **банківські й податкові дані** заповнено (Business). Без цього продукт не завантажується навіть у sandbox.
2. **In-App Purchase → Non-Consumable** з Product ID `com.dutchakdev.lidarka.supporter` і Reference Name, наприклад «Supporter (lifetime)».
3. **Ціна:** $4.99 (інші країни — автоматично).
4. **Локалізації** (назва ≤ 30, опис ≤ 45 символів): en — «Support Lidarka» / «Support, roadmap and feature suggestions»; uk — «Підтримати Lidarka» / «Підтримка, родмап і пропозиції функцій». Ті самі тексти в `Lidarka.storekit`; джерело — таблиця в [app-store.md](../release/app-store.md#покупка-в-застосунку-підтримати-проєкт).
5. **Family Sharing** — вимкнено (як у `Lidarka.storekit`). Це не обов'язково, але так простіше пояснювати.
6. **Review screenshot:** екран «Підтримати проєкт» з кнопкою й ціною, `iphone69-<locale>-light-support.png` із задачі `screens`; **Review notes** — з таблиці в app-store.md.
7. **Перший IAP подається разом із версією застосунку:** на сторінці версії в розділі «In-App Purchases and Subscriptions» додайте продукт, і він піде на рев'ю разом зі збіркою.
8. **App Privacy** лишається «Data Not Collected»: дані покупки обробляє Apple, а застосунок нічого не передає з пристрою. Лист «Запропонувати функцію» людина надсилає сама зі своєї пошти, коли захоче: це «optional disclosure» за правилами Apple ([деталі](#розділ-для-підтримувачів)).

## Відповідність App Review

Прочитано 2026-12-05 на https://developer.apple.com/app-store/review/guidelines/ (розділи 2.3, 3.1.1, 3.1.1(a), 3.1.3, 3.2.2).

- **3.1.1:** «Apps may use in-app purchase currencies to enable customers to "tip" the developer or digital content providers in the app.» Покупка за своєю суттю чайові з подякою: бейдж SUPPORTER ♥ і розділ «Для підтримувачів» (родмап, лист розробнику), а в 1.0 ще й ранній доступ до AI-обробки. Усі основні функції застосунку працюють без неї, а розділ і AI-обробка відкриваються лише через IAP, як і вимагає «If you want to unlock features or functionality within your app, … you must use in-app purchase» ([чекліст](#коли-зявиться-ai-обробка)).
- **2.3 Accurate Metadata:** не можна описувати функції, яких у застосунку немає. Тому текст про AI-обробку є лише в збірці, де вона є (`ReleaseScope.aiProcessing`, `ReleaseScopeTextTests`).
- **3.1.1, відновлення:** «…you should make sure you have a restore mechanism for any restorable in-app purchases.» Кнопка «Відновити покупки» (`AppStore.sync()` лише після тапу) розташована на тому ж екрані.
- **3.1.3, вступ, і 3.1.1(a) (anti-steering):** у застосунку немає ні слова про інші способи оплати, ні посилань на них, у жодній країні. Інших способів і немає: підтримка — лише IAP.
- **3.2.2(x):** не можна змушувати людину до дій, пов'язаних зі стором, «in order to access functionality». Банер-підказку можна закрити, вона з'являється максимум двічі й нічого не блокує; меню «…» і перша секція Налаштувань — звичайні пункти, які нічого не перекривають.

## Експорт і приватність

- **`ITSAppUsesNonExemptEncryption = false` лишається правильним.** Після видалення кодів підтримки застосунок не використовує жодної криптографії сам: CryptoKit більше не імпортується, а транзакції перевіряє StoreKit (ОС). За документацією Apple ([Complying with encryption export regulations](https://developer.apple.com/documentation/security/complying-with-encryption-export-regulations), прочитано 2026-12-05) значення `NO` ставлять, якщо застосунок «only uses forms of encryption that are exempt from export compliance documentation requirements».
- **Privacy manifest** (`App/PrivacyInfo.xcprivacy`): StoreKit не належить до required-reason API, а UserDefaults (CA92.1) уже задекларовано; згадку про збережений код з коментаря прибрано. Нових даних, що залишають пристрій, немає, тому «Data Not Collected» лишається. «Запропонувати функцію» не має мережевого коду: лист складає й надсилає системна пошта (MessageUI або `mailto:`), а що в ньому буде, людина бачить до надсилання.
