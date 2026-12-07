# Lidarka

**Безкоштовний** 3D-сканер для iPhone та iPad з LiDAR, з публічним кодом. Предмет на столі → модель для 3D-друку чи AR у правильному масштабі за 5 хвилин. Також великі об'єкти, ділянки поверхні та приміщення.

- **Безкоштовно без обмежень:** усі режими, увесь експорт, необмежена кількість моделей; без обов'язкових підписок, входу, реклами й водяних знаків. Підтримати проєкт можна добровільною разовою покупкою в застосунку. На знак подяки підтримувач бачить бейдж SUPPORTER ♥, родмап і «Запропонувати функцію», а також ранній доступ до експериментальних функцій: у 1.0 це **AI-обробка** на пристрої — вирізати предмет або очистити кімнату, без інтернету ([ai-cleanup](docs/dev/ai-cleanup.md)). Ми не продаємо функції, а дякуємо ними ([support-purchase](docs/dev/support-purchase.md#для-підтримувачів)).
- **Local-first:** уся обробка на пристрої, без акаунта, без аналітики. Максимальна якість — на власному Mac користувача через безкоштовний компаньйон.
- **Native і швидкий:** Swift 6 · SwiftUI · RealityKit · ARKit · Metal · Neural Engine.
- **Усі LiDAR-пристрої:** iPhone 12 Pro і новіші, iPad Pro 2020 і новіші (iOS/iPadOS 26+).
- **Відкриті формати:** USDZ · OBJ · STL · 3MF · GLB · PLY + сирі дані (COLMAP / Nerfstudio).

> **Статус:** MVP у роботі (TestFlight, semver — [CHANGELOG](CHANGELOG.md)). Готово: дизайн-система, бібліотека, захоплення Object/Area, обробка на пристрої, переглядач, редагування, експорт, AR, імпорт, Швидкий LiDAR (чекає перевірки на пристрої — [спайк S2](docs/spikes/s2-metal-tsdf.md)). Далі — підготовка до App Store ([05 · Дизайн v1](docs/05-design-review.md)).

## Документація

| Документ | Зміст |
|---|---|
| [01 · Конкурентний аналіз](docs/01-competitive-analysis.md) | 30+ застосунків (споживчі, pro, open source), ринок 2025–2026, JTBD, прогалини |
| [02 · План продукту](docs/02-product-plan.md) | принципи, режими, матриця пристроїв, обсяг MVP → v2, архітектура, бюджети продуктивності, ризики, дорожня карта, відкриті рішення |
| [03 · ТЗ на дизайн](docs/03-design-brief.md) | бренд, принципи, IA, флоу, специфікація 29 екранів + Mac, компоненти, візуальна система, доступність, копірайтинг, формат здачі |
| [04 · Назва](docs/04-naming.md) | шортлист і рішення: **Lidarka** |
| [05 · Дизайн v1](docs/05-design-review.md) | рев'ю макетів ([PDF](design/lidarka-design-v1.pdf)): покриття ТЗ, токени, правки, порядок реалізації MVP |
| [Розробка: віддалені збірки](docs/dev/remote-builds.md) | диспетчер збірок на build-Mac, хости в git config, задачі, перше встановлення |
| [Розробка: версії й релізи](docs/dev/releasing.md) | semver з комітів, `CHANGELOG.md`, теги `vX.Y.Z` і `build/<N>`, TestFlight |
| [Розробка: формати експорту](docs/dev/export-formats.md) | OBJ · PLY · GLB · 3MF · STL, одиниці й осі, пресети, оцінка розміру, спрощення (meshoptimizer); [сторонній код](THIRD_PARTY_NOTICES.md) |
| [Розробка: структура застосунку](docs/dev/app-structure.md) | екрани, модулі, потік даних, як додати екран |
| [Розробка: захоплення](docs/dev/capture.md) | режими Object/Area/Швидкий LiDAR, світчер і hand-off, тири, стани сесії, бандл скану, чекліст на пристрої |
| [Розробка: Швидкий LiDAR](docs/dev/quick-lidar.md) | S12: Metal TSDF, живий меш, стрибки пози, фіналізація (і її пам'ять), дзеркала, сирі дані (формат, COLMAP / Nerfstudio), пам'ять і нагрів, обмеження; відхилення від дизайну |
| [Розробка: обробка на пристрої](docs/dev/processing.md) | черга реконструкції, фонові задачі й їхні межі, GPU-entitlement, коди збоїв |
| [Розробка: переглядач, експорт, імпорт](docs/dev/viewer-export.md) | S16 переглядач, S17 редагування, S20 експорт, S21 AR, S28 імпорт, ліцензії бібліотек; відхилення від дизайну |
| [AI-обробка й версії моделі](docs/dev/ai-cleanup.md) | «Вирізати предмет» / «Очистити простір» на пристрої, ранній доступ для підтримувачів, версії в «Деталях», текстура без кімнати, перемикач релізу |
| [Розробка: операції над мешем](docs/dev/mesh-editing.md) | обрізка, підлога, масштаб, демо-модель, читачі форматів |
| [Розробка: діагностика](docs/dev/diagnostics.md) | журнал на пристрої (JSONL, категорії й події), бортовий самописець Швидкого LiDAR, MetricKit, «Звіт для розробника» (ZIP, короткий звіт), читач `scripts/diag/report.cjs`, replay на Linux і повтор прогону AI cleanup lab (`scripts/diag/ai-lab.sh`) |
| [Перевірка на iPhone](docs/dev/device-test-protocol.md) | протокол ручних тестів: «Object», «Quick LiDAR» (предмети й кімнати), AI-лабораторії, розміри рулеткою, як надіслати звіт; поріг для AI в 1.0 |
| [Розробка: дизайн-система](docs/dev/design-system.md) | токени (з джерелом у PDF), компоненти `LidarkaUI` → екрани, правила, галерея |
| [Розробка: скріншоти](docs/dev/screenshots.md) | режим скріншотів (фікстура, маршрути), UI-тести, задача `screens` (iPhone + iPad, uk/en, світла/темна), розміри для App Store |
| [План релізу 1.0](docs/release/1.0-plan.md) | що лишилося до 1.0: розробка (AI-обробка, друк, рев'ю), задачі власника, ворота G1/G2 і поріг для AI |
| [Реліз в App Store](docs/release/app-store.md) | лістинг en/uk, приватність (privacy manifest, nutrition label), нотатки для App Review, чекліст сабміту |
| [Розробка: сайт](docs/dev/website.md) | статичний сайт на GitHub Pages (`site/`, en/uk): головна, приватність, підтримка; деплой і базова адреса |
| [Спайк S1 · Object Capture](docs/spikes/s1-object-capture.md) | лабораторія на пристрої, протокол тесту, результати |
| [Спайк S2 · Metal TSDF](docs/spikes/s2-metal-tsdf.md) | Швидкий LiDAR на пристрої: частоти, фіналізація, похибка розміру, пам'ять; протокол і таблиця результатів |
| [Спайк S-AI-1 · Уточнення глибини](docs/spikes/s-ai-1-depth-refinement.md) | Prompt Depth Anything (LiDAR + RGB) для Швидкого LiDAR: ліцензії, A/B злиття на Linux ([`tools/ml`](tools/ml/README.md)), вердикт, план фази B на пристрої |
| [Спайк S-AI-2 · «Вирізати предмет»](docs/spikes/s-ai-2-object-cleanup.md) | AI-очищення скану Швидкого LiDAR масками Vision з ключових кадрів: алгоритм (`ObjectCleanup`), синтетичні тести, Vision на Mac / Simulator, лабораторія на пристрої, вердикт, ескіз інтеграції; S-AI-2b — малі й великі предмети та маршрут «AI-обробки» (предмет чи простір, `AIProcessingKind`) |
| [Спайк S-AI-3 · AI-обробка кімнати](docs/spikes/s-ai-3-space-cleanup.md) | гілка «простір»: люди (Vision) і те, що рухалось (LiDAR), рівні стіни, підлога й стеля (допуск 1 см, рельєф лишається), дрібні дірки, сміття (`SpaceCleanup`); класи ARKit (internal-запис сітки) і запасний шлях на геометрії; ліцензії моделей; ціна запису й протокол на iPhone; вердикт |

## Як ми розробляємо

```sh
scripts/swift-linux.sh test                     # портабельне ядро на Linux (Docker, swift:6.4.2)
bash scripts/ci/build.sh                        # на Mac: ядро + застосунок (generic iOS, без підпису)
bash scripts/ci/test.sh [--full]                # на Mac: Vision нативно, схема на власному симуляторі (без важких тестів; --full — з ними)
bash scripts/remote-xcode/remote-xcode.sh run test   # з Linux: задача на build-Mac (docs/dev/remote-builds.md)
```

Проєкт Xcode генерується з `project.yml` (XcodeGen), тож `.xcodeproj` у репозиторії немає: `LK_VERSION="$(cat VERSION)" xcodegen generate`, потім відкрити `Lidarka.xcodeproj` (внутрішні інструменти тоді є лише в Debug; для Release додайте `LK_INTERNAL_CONDITION=LIDARKA_INTERNAL`). Версія — лише у файлі `VERSION` (semver), релізи й теги — `scripts/release/release.sh` ([docs/dev/releasing.md](docs/dev/releasing.md)).

- **Код і тести** живуть на Linux-хості розробки. Портабельне ядро (`ScanCore`, `MeshCore`) збирається і тестується там через `swift test`.
- **Усе, що потребує Xcode** (збірка застосунку, тести на симуляторах, TestFlight), виконує віддалений Mac. Задачу туди відправляє SSH-диспетчер, який бере тільки закомічений код.
- **Зйомку й реконструкцію** перевіряємо лише на фізичних LiDAR-пристроях через TestFlight: симулятор не має камери й LiDAR.
- **Контриб'ютори** працюють у звичайному Xcode на Mac (Apple Silicon, Xcode з `config/xcode-version`): [CONTRIBUTING](CONTRIBUTING.md) (англійською).

Детально — [план, §9.2](docs/02-product-plan.md#92-інфраструктура-розробки-linux-хост--build-mac-).

## Ліцензія

**[PolyForm Perimeter 1.0.1](LICENSE)** ([NOTICE](NOTICE)). Код можна читати, збирати, змінювати й використовувати для себе. Не можна надавати продукт, що конкурує з Lidarka, — зокрема публікувати її чи похідну в App Store або іншому сторі. Публікує лише автор. Це source-available, а не open source у сенсі OSI ([план §9.1](docs/02-product-plan.md#91-код-і-фінансування)). Назва, іконка й лого не ліцензуються — [TRADEMARKS](TRADEMARKS.md). Сторонній код має власні ліцензії — [THIRD_PARTY_NOTICES](THIRD_PARTY_NOTICES.md).

## Участь

[CONTRIBUTING](CONTRIBUTING.md) (внески — з ліцензійним грантом автору) · [Code of Conduct](CODE_OF_CONDUCT.md) · [вразливості — приватно](SECURITY.md) · [issues](https://github.com/dutchakdev/lidarka/issues)
