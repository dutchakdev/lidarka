# Spec · Переглядач, редагування, експорт, AR, імпорт (крок 5 MVP)

> 2026-12-05 · джерела: [ТЗ](../03-design-brief.md) S16, S17, S20, S21, S27, S28; [05 · Дизайн v1](../05-design-review.md); [`design/lidarka-design-v1.pdf`](../../design/lidarka-design-v1.pdf), аркуші 13 (переглядач), 14 (редагування), 15 (експорт), 17 (імпорт); [експорт у MeshCore](../dev/export-formats.md); [каркас](2026-12-05-app-shell.md).

**Мета:** готовий скан відкривається у власному переглядачі, а не в Quick Look. Модель можна обертати, дивитися як текстуру, глину чи сітку, обрізати й масштабувати без втрати оригіналу, віддати потрібним файлом за два дотики, показати в AR у реальному розмірі. Будь-яку модель з «Файлів» можна імпортувати й працювати з нею так само.

**Не входить (v1.0):** «Виміряти» (S18), «Друк» (S19), режим «Точність» (немає даних точності по вершинах), інструменти «Зріз площиною» з гізмо обертання і «Вирівняти», закриття дірок, iPad inspector, `.scan` і SPZ в імпорті, пози камер для COLMAP / Nerfstudio (зйомка їх поки не пише).

## Рішення

| Питання | Рішення | Чому |
|---|---|---|
| Хто пише USDZ | **Портабельний writer у MeshCore**: USDA-шар + текстура в stored ZIP з вирівнюванням 64 байти | `Entity.write(to:)` пише лише `.reality`; `MDLAsset.canExportFileExtension("usdz")` на iOS повертає `false` (перевіряє тест на симуляторі); USDKit є лише з iOS 27, а мінімум — iOS 26. Один шлях для iOS 26 і 27, детермінований вихід, перевірка `usdchecker --arkit` на Linux |
| Завантаження моделі | USDZ і OBJ — Model I/O → `TriangleMesh` (UV, нормалі, байти base colour); GLB, PLY, STL — портабельні читачі MeshCore | як у брифі; читачі тестуються на Linux |
| Показ у переглядачі | USDZ — `Entity(contentsOf:)` (повна якість матеріалів); решта — `MeshDescriptor` з `TriangleMesh` | RealityKit не відкриває GLB / PLY / STL |
| Режим «Сітка» | справжній wireframe: `UnlitMaterial.triangleFillMode = .lines` (iOS 18+) | рендерить ребра трикутників, без імітацій |
| Режим «Глина» | `SimpleMaterial` нейтрально-сірий, roughness 0,8, неметал | нейтральна форма без текстури |
| Камера | власна orbit-камера (`PerspectiveCamera`, вертикальний FOV 60°) з UIKit-жестами | потрібні «скинути вид», turntable і проєкція 3D → екран для ручок обрізки |
| Ручки S17 | SwiftUI-оверлей над RealityView: кути бокса й ручки граней проєктуються тією ж матрицею, що й камера | точні дотики 44 pt, кольори осей з літерами, без hit-test у 3D |
| Редагування | ланцюжок `MeshEdit` (crop / cut / scale) над незмінним джерелом, undo/redo = курсор; «Готово» пише **нову** модель `models/<якість>-N.usdz` + `ModelEntry` (`pipelineVersion` = `<джерело>+edit`) | оригінал не губиться ніколи |
| Імпорт | новий бандл через staging-теку й одне перейменування; модель конвертується в USDZ (USDZ копіюється як є); у маніфесті — нове необов'язкове поле `origin` | бібліотека, AR і експорт працюють однаково для всіх моделей; старі збірки ігнорують ключ |
| Хмара точок (PLY без граней) | зберігається як `models/imported.ply`; переглядач малює точки маленькими тетраедрами з кольором через текстуру-палітру | RealityKit не малює точки й вершинні кольори |
| «Зберегти у Files» | `UIDocumentPickerViewController(forExporting:asCopy:)` | `fileExporter` для кількох файлів різних типів залежить від `Transferable`-типу; пікер зберігає точні імена файлів |
| «Сирі дані» | ZIP `capture/images`, потоково з файлів (`ZipFileWriter`) | сотні мегабайтів кадрів не можна тримати в пам'яті |

## План

1. **ScanCore:** `ScanOrigin` (поле `origin` у маніфесті, відкритий набір видів), `ScanLibrary.addScan` (staging + rename), `addModel` (нова версія моделі). Тести на Linux.
2. **MeshCore (два паралельні агенти):** читачі GLB / PLY / STL, `ZipReader` + портабельний `Inflate`; операції `clipped` / `cropped` / `scaled`, `MeshEdit`, `EditHistory`, `FloorDetector`, `USDZWriter`, `PNGEncoder`, `RGBAImage`, `PointCloud(vertices:texture:)`, `DemoModel.vase()`; `ZipFileWriter`. Тести на Linux, `usdchecker --arkit`.
3. **Apple-шар:** `ModelIOLoader` (USDZ / OBJ → `TriangleMesh`), `ModelFileLoader` (усі формати + ZIP), `ImageCoding` (декод, зменшення, кодування текстур), `SceneFactory` (entity з `TriangleMesh`, матеріали, світло).
4. **S16** `ModelViewerScreen` + `ViewerModel`, orbit-камера, інфо-чип, тулбар, меню «…».
5. **S17** `EditScreen`: обрізка з ручками X/Y/Z, підлога (автовизначення + висота), масштаб (одна сторона), undo/redo, збереження нової версії.
6. **S20** `ExportSheet`: пресети, «Розширено», живий розмір, «Поділитися · N МБ», «Зберегти у Files».
7. **S21** AR Quick Look без масштабування контенту, підказка при першому вході.
8. **S28** імпорт: тулбар бібліотеки, кнопка S27, «Відкрити в Lidarka», картки прогресу й помилки; демо «Спробуй переглядач».
9. **S25** «Ліцензії бібліотек»: Apache-2.0 і meshoptimizer (MIT) з `THIRD_PARTY_NOTICES.md`.
10. Рядки en + uk, VoiceOver / Dynamic Type / Reduce Motion, тести застосунку (конвеєр експорту на згенерованій моделі), документація `docs/dev/viewer-export.md`.
