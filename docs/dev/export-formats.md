# Експорт: формати, одиниці, пресети (`MeshCore`)

Портабельне ядро експорту живе в `Packages/LidarkaCore/Sources/MeshCore`. Воно залежить лише від Foundation і вендореного meshoptimizer, тому збирається й тестується на Linux (`scripts/swift-linux.sh test`). Apple-шар (крок 5, аркуш 15 дизайну, екран S20) робить три речі: завантажує USDZ скану в `TriangleMesh`, за потреби зменшує текстуру, викликає `MeshExporter.export` і віддає файли в share sheet або Files. Усі шість форматів, зокрема USDZ, пише MeshCore, тож вихід однаковий на iOS 26 і 27 і перевіряється на Linux. Редагування меша перед експортом (обрізка, зріз підлоги, масштаб) описане в [mesh-editing.md](mesh-editing.md).

```mermaid
flowchart LR
  U["model.usdz скану"] -->|"Apple-шар: Model I/O"| M["TriangleMesh<br/>метри · Y вгору<br/>normals · UV · MeshMaterial"]
  M -->|"MeshSimplifier.welded"| W["зварений меш"]
  W --> E["MeshExporter.export"]
  E -->|"targetTriangleCount"| S["MeshSimplifier<br/>(meshoptimizer)"]
  S --> T["ExportTransform<br/>центр → вісь → одиниці"]
  E -->|"без спрощення"| T
  T --> F["OBJ · PLY · GLB · 3MF · STL · USDZ"]
  F --> X["[ExportFile]: ім'я + байти"]
  X -->|"Apple-шар"| SH["Поділитися · Files · AirDrop"]
  W -.->|"MeshStatistics"| EST["ExportSizeEstimator<br/>«120 000 ▲ · 11,2 МБ»"]
```

## Швидкий старт (для кроку 5)

```swift
import MeshCore

// 1. Після завантаження USDZ один раз зварити вершини (Model I/O часто віддає їх «по кутах»).
let mesh = MeshSimplifier.welded(try TriangleMesh(
    positions: positions, indices: indices, normals: normals, uvs: uvs,
    material: MeshMaterial(name: "scan", baseColorTexture: try MeshTexture(encoded: jpegData))))

// 2. Лист експорту: пресет → опції → живий підпис.
let preset = ExportPreset.print3D
var options = preset.defaultOptions                  // мм, Z вгору, центр у нулі
options.targetTriangleCount = 120_000                // слайдер «Деталізація»
let stats = MeshStatistics(mesh)                     // тримати, поки рухається слайдер
let bytes = ExportSizeEstimator.bytes(for: stats, format: .threeMF, options: options, title: "Керамічна ваза")

// 3. «Поділитися».
let files = try MeshExporter.export(mesh, format: .threeMF, options: options, title: "Керамічна ваза")
// [keramichna-vaza.3mf] — записати в тимчасову теку й віддати в UIActivityViewController
```

Розмір текстури (`options.textureSize`) MeshCore не застосовує: пікселі він не декодує. Apple-шар зменшує зображення до `TextureSize.targetPixelSize(width:height:)` і кладе нові байти в `MeshMaterial` до виклику `export`.

## Система координат і одиниці

- **Вхід** — простір зйомки: **метри, Y вгору, правостороння система** (ARKit, USD, glTF). Трикутники йдуть проти годинникової стрілки, якщо дивитися ззовні.
- **UV** — у конвенції OBJ/USD: (0, 0) — лівий нижній кут зображення, v росте вгору. GLB-writer сам перевертає v (`1 − v`), бо в glTF початок угорі.
- **`ExportTransform`** застосовується в такому порядку: зсув (якщо «Центрувати в нулі», центр bbox іде в 0), поворот під вісь, масштаб в одиниці.
- **Y → Z** — поворот на +90° навколо X: `(x, y, z) → (x, −z, y)`. Старий «верх» (+Y) стає +Z, старий «перед» (+Z, до глядача) стає −Y. Це «перед» у Blender. Поворот не змінює орієнтацію системи, тому порядок обходу трикутників і нормалі лишаються правильними без жодних перевертань.
- **Одиниці** (`ExportUnit`, raw values як у налаштуванні `units`): `mm` ×1000, `cm` ×100, `m` ×1, `in` ×1/0.0254. Текстові формати пишуть координати з точністю ~1 мкм (м: 6 знаків, см: 4, мм: 3, дюйми: 5), без зайвих нулів у кінці. Числа форматуються однаково на всіх платформах і в усіх локалях, тож вихід детермінований до байта.

Деякі формати фіксують одиниці або вісь. `ExportOptions.resolved(for:)` підставляє ці значення, а UI показує їх і вимикає відповідні контроли:

| Формат | Одиниці | Вісь | Чому |
|---|---|---|---|
| GLB | метри | Y | так вимагає специфікація glTF 2.0 |
| USDZ | метри | Y | AR Quick Look показує модель 1:1 |
| 3MF | на вибір (атрибут `unit`) | Z | об'єм друку в 3MF має Z вгору |
| OBJ · STL · PLY | на вибір | на вибір | у форматі немає метаданих одиниць чи осі |

## Формати

| Формат | Файли | Що всередині | Нотатки |
|---|---|---|---|
| **OBJ** | `<ім'я>.obj` + `<ім'я>.mtl` + `<ім'я>-texture.jpg/png` | `v` / `vt` / `vn`, `usemtl`, `f v/vt/vn` (спільний індекс) | MTL: дифузний матеріал (`Kd 1 1 1`, `Ks 0 0 0`, `illum 1`) із `map_Kd`. Файли посилаються один на одного відносними іменами, тому лежать поруч. Без матеріалу виходить один `.obj` |
| **PLY** | `<ім'я>.ply` | binary little-endian 1.0: `x y z`, `nx ny nz` (якщо є), `red green blue` (хмара точок), грані `list uchar uint vertex_indices` | коментарі заголовка називають одиниці й вісь. UV і текстура не пишуться: PLY тут — формат сирої геометрії |
| **GLB** | `<ім'я>.glb` | glTF 2.0 binary: POSITION (з min/max), NORMAL, TEXCOORD_0, індекси UInt32, `pbrMetallicRoughness` (metallic 0, roughness 1) із вбудованою `baseColorTexture`, `asset.generator = "Lidarka"` | усі bufferView вирівняні на 4 байти; JSON доповнений пробілами, BIN нулями. Ім'я вузла — назва скану (UTF-8) |
| **3MF** | `<ім'я>.3mf` | ZIP (OPC): `[Content_Types].xml`, `_rels/.rels`, `3D/3dmodel.model` з `unit`, одним об'єктом і одним build item | core-специфікація: лише геометрія, без кольору й текстур. Перед записом вершини зварюються за позицією, тож закритий скан приходить у слайсер manifold. Трикутники з повтором вершини відкидаються (їх забороняє специфікація) |
| **STL** | `<ім'я>.stl` | binary: 80-байтний заголовок, лічильник, 50 байт на трикутник | нормаль грані рахується з позицій. Для хмари точок недоступний |
| **USDZ** | `<ім'я>.usdz` | ZIP зі stored-записів, дані кожного вирівняні на 64 байти: `<ім'я>.usda` (кореневий шар, перший у пакеті) + `<ім'я>-texture.png/jpg`. Шар: `metersPerUnit = 1`, `upAxis = "Y"`, `defaultPrim`; `Xform` (kind `component`) → `Mesh` (points, faceVertexCounts/Indices, normals і `primvars:st` per vertex, extent, `subdivisionScheme = "none"`) → `Materials/<матеріал>`: `UsdPreviewSurface` (metallic 0, roughness 1) ← `UsdUVTexture` (sRGB, repeat) ← `UsdPrimvarReader_float2` (`st`) | `USDZWriter`, без фреймворків Apple. Назва скану йде в `doc`, імена примів — санітизовані ідентифікатори (`keramichna_vaza`). Без текстури — сірий `diffuseColor` (0,75). Числа як в OBJ: ~1 мкм, детерміновано. Padding — extra-поле `0x1986`, як у OpenUSD |

Хмара точок (`PointCloud`: позиції, необов'язкові sRGB-кольори й нормалі) експортується лише в PLY. Для решти форматів `MeshExporter` кидає `ExportError.formatNeedsMesh(format)`, а лист експорту вимикає ці чипи й пише «STL, 3MF та інші потребують меша: хмара точок виходить у PLY».

`ZipArchive.stored(_:alignment:)` (stored-записи + CRC-32, детерміновані дати 1980-01-01; `alignment: 64` для USDZ, за замовчуванням без вирівнювання) доступний і напряму: так можна віддати OBJ+MTL+текстуру одним файлом.

### Типи файлів (UTI)

| Формат | `typeIdentifier` | MIME |
|---|---|---|
| USDZ | `com.pixar.universal-scene-description-mobile` | `model/vnd.usdz+zip` |
| GLB | `org.khronos.glb` * | `model/gltf-binary` |
| OBJ | `public.geometry-definition-format` | `model/obj` |
| STL | `public.standard-tesselated-geometry-format` | `model/stl` |
| 3MF | `org.3mf.3mf` * | `model/3mf` |
| PLY | `public.polygon-file-format` | `application/octet-stream` |

\* Система ці типи не оголошує, тому застосунок оголошує їх у `UTImportedTypeDeclarations` (`project.yml` → Info.plist) з такими ідентифікаторами, розширеннями й MIME. Тест `TypeIdentifierTests` (лише на Apple-платформах) перевіряє, що USDZ, OBJ, STL і PLY збігаються з системними типами. Для GLB і 3MF він лише логує, що знайшов: це залежить від встановлених застосунків. На build-Mac знайшлися `org.khronos.glb` (цей ідентифікатор ми й узяли) і `com.shapr3d.3d-manufacturing.3mf` (тип стороннього застосунку, тому лишаємо свій).

## Пресети (S20)

| `ExportPreset` | Картка | Формати (перший — за замовчуванням) | Опції за замовчуванням |
|---|---|---|---|
| `print3D` | 3D-друк | 3MF · STL | мм, Z, центр, текстура — не застосовується |
| `arWeb` | AR і сайти | USDZ + GLB | м, Y, центр, текстура 2K |
| `gameEditor` | Гра, 3D-редактор | GLB · OBJ + текстури | м, Y, центр, текстура 4K |
| `pointCloud` | Хмара точок | PLY | м, Z, центр |
| `rawData` | Сирі дані | — (кадри + пози, COLMAP / Nerfstudio — окремий експорт, не MeshCore) | — |

Raw values пресетів (`print`, `ar-web`, `game`, `point-cloud`, `raw`) зберігаються в налаштуванні `export.preset`. Глобальне налаштування одиниць користувача UI може накласти поверх опцій пресета.

## Імена файлів

`ExportFileName.make(from:)` перетворює назву скану на безпечне ім'я: «Керамічна ваза» → `keramichna-vaza`.

- Українська транслітерується за офіційною таблицею (постанова КМУ № 55 від 27.01.2010). Є, Ї, Й, Ю, Я на початку слова дають Ye, Yi, Y, Yu, Ya, а в інших позиціях ie, i, i, iu, ia. «зг» → `zgh`. Ь і апостроф (`'`, `’`, `ʼ`) випадають, і апостроф не починає нового слова: «Знам'янка» → `znamianka`.
- Літери лише російської абетки: ё → yo, ъ → —, ы → y, э → e. Решта кирилиці йде за українською таблицею (и → y).
- Латиниця втрачає діакритику (é → e). Усе інше (пробіли, розділові знаки, емодзі) стає дефісом.
- Результат: лише `[a-z0-9-]`, без дефісів на краях і подвійних, до 64 символів (обрізається по межі слова). Імена пристроїв Windows (`con`, `nul`, `com1`…) отримують суфікс `-scan`. Порожній результат — `scan`. Функція ідемпотентна.
- `make(from:format:)` додає розширення: `keramichna-vaza.usdz`. Текстура OBJ має ім'я `<ім'я>-texture.<png|jpg>`.

## Оцінка розміру

`ExportSizeEstimator.bytes(for:format:options:title:)` рахує суму байтів усіх файлів експорту для `MeshStatistics`. Ця структура легка, тож її можна тримати й перераховувати на кожен рух слайдера. Якщо задано `options.targetTriangleCount`, кількість вершин масштабується пропорційно трикутникам.

- **STL, PLY** — точний розрахунок з тих самих констант, що й у writer-ів.
- **GLB** — точний бінарний буфер плюс наближений JSON (±сотні байтів).
- **OBJ, 3MF, USDZ** — довжина чисел рахується з bbox у цільових одиницях: вважається, що координати рівномірно розподілені в межах bbox. Для поверхні сфери це точно (теорема Архімеда), для сканів близько до того. Для 3MF враховано зварювання за позицією (`V ≈ T/2 + 2`). Для USDZ незмінний текст шару береться з тих самих шаблонів, що й у `USDZWriter`, плюс заголовки ZIP і середній padding.
- **Текстура** — розмір закодованого файлу. Для меншого `textureSize` він масштабується за площею.

Точність на тестовому «скані» (горбкувата сфера, 39 600 ▲, 20 301 вершина, нормалі, UV зі швом, текстура 1,5 МБ):

| Формат | повна деталізація (мм/м/дюйми, з центром і без) | 20 000 ▲ | 5 000 ▲ |
|---|---|---|---|
| STL | 0 % | 0 % | 0 % |
| PLY | 0 % | −1 % | −6 % |
| GLB | 0 % | −0,3 % | −0,7 % |
| OBJ | +3,3…+3,4 % | +2,3 % | +0,1 % |
| 3MF | −0,1…+0,2 % | +0,1 % | +0,4 % |
| USDZ | +2,8…+3,1 % | +1,6 % | −0,3 % |

Тест вимагає ±10 %. Для PLY і GLB оцінка при сильному спрощенні трохи занижує розмір: шви UV спрощуються гірше за решту поверхні, тож вершин лишається відносно більше. 3MF цього не має, бо зварює вершини за позицією. Golden-тести проходять і на Linux x86_64, і на симуляторі iOS (arm64), тобто вихід однаковий до байта на обох платформах.

## Спрощення (слайдер «Деталізація»)

`MeshSimplifier` — обгортка над **meshoptimizer** 1.3 (MIT), вендореним у `Sources/CMeshOptimizer`.

1. `welded(_:)` зливає побітово однакові вершини (позиція + нормаль + UV) і прибирає невикористані. Без цього меш «по кутах» не має топології.
2. `simplify(_:targetTriangles:options:)` колапсує ребра за quadric error. Нормалі (вага 0,5) і UV (вага — обернена середня UV-площа трикутника, за рекомендацією meshoptimizer) входять у метрику. **Шви UV зберігаються**: вершина шва зберігається двічі (та сама позиція, різні UV), і meshoptimizer колапсує такі вершини лише вздовж шва, ніколи поперек. Тест перевіряє, що жоден трикутник після спрощення не перетинає шов.
3. Трикутники впорядковуються під кеш вершин GPU, невикористані вершини відкидаються.

`Options`: `maxRelativeError` (nil означає без обмеження, бо слайдер просить кількість), `lockBorder` (не рухати краї отворів і зрізів), `pruneSmallParts` (дозволити викидати дрібні відокремлені шматки). Результат містить `relativeError` у частках розміру меша. Ціль може бути не досягнута, якщо топологія не дає колапсувати далі або спрацював ліміт похибки. `simplify(_:targetPoints:)` проріджує хмару точок за сіткою (з урахуванням кольору), тому кількість точок виходить рівною цілі або трохи меншою.

**Чому C-інтерфейс, а не Swift–C++ interop.** Таргет `CMeshOptimizer` компілюється як C++, а Swift імпортує `meshoptimizer.h` як C-модуль (у header-і є `extern "C"`). C++ interop у Swift «заразний»: кожен модуль, що імпортує MeshCore, разом із застосунком мусив би вмикати interop. Через C-інтерфейс нічого вмикати не треба. SwiftPM і Xcode самі лінкують стандартну бібліотеку C++.

## Читачі (імпорт)

Портабельні читачі для імпорту (S28) і для переглядача: вони відкривають і наш експорт, і файли з інших програм. Числа повертаються такими, як у файлі. glTF за специфікацією зберігає метри й Y вгору, а STL, PLY і OBJ одиниць не мають, тож масштаб вирішує застосунок. USDZ і OBJ читає Apple-шар (Model I/O).

| API | Що читає | Що повертає |
|---|---|---|
| `GLBReader.read(_:) -> TriangleMesh` | glTF 2.0 binary. Береться кожен трикутний примітив із дерева вузлів сцени за замовчуванням; якщо сцени немає, обхід іде від усіх кореневих вузлів. Трансформи вузлів (`matrix` або TRS, по всій ієрархії) запікаються в позиції, а в нормалі — через inverse-transpose. Дзеркальний трансформ повертає обхід трикутників проти годинникової стрілки. Режими 4 (трикутники), 5 (strip) і 6 (fan); індекси u8/u16/u32 або без індексів; `byteStride` і зсуви акесорів; `TEXCOORD_0` як float або normalized u8/u16, з v назад у конвенції OBJ. Буфери — BIN-чанк або `data:` URI (base64) | матеріал: коли всі примітиви мають один матеріал — його ім'я та base colour-текстура (PNG або JPEG з bufferView чи `data:` URI); коли матеріали різні — ім'я першого без текстури. Нормалі й UV лишаються, лише якщо вони є в усіх примітивах |
| `STLReader.read(_:) -> TriangleMesh` | binary розпізнається за розміром (84 + 50 · n), навіть коли заголовок починається з `solid`; зайві байти після трикутників допускаються. ASCII: регістр і пробіли довільні, кілька `solid` в одному файлі, полігон із понад трьома вершинами розбивається віялом | неіндексований меш, по 3 вершини на трикутник. Нормаль грані рахується з позицій (нормалі з файлу часто нульові). Вироджені трикутники й трикутники з NaN відкидаються |
| `PLYReader.read(_:) -> ImportedGeometry` | `ascii`, `binary_little_endian`, `binary_big_endian` 1.0; усі скалярні типи та псевдоніми (`int8`…`float64`). Вершини: `x y z`, `nx ny nz`, `red green blue` (цілі 0–255, 16-бітні масштабуються, float 0–1), UV як `s t`, `u v` або `texture_u texture_v`. Грані: список `vertex_indices` або `vertex_index` будь-яких типів, полігони розбиваються віялом. Невідомі елементи й властивості, зокрема списки, пропускаються в кожному кодуванні | є грані → `.mesh` (кольори вершин відкидаються: у `TriangleMesh` немає кольору); граней немає → `.pointCloud` з кольорами й нормалями. Точки з NaN відкидаються |
| `ZipReader` | `entries(in:)` читає центральний каталог; EOCD шукається з кінця, тож коментар архіву не заважає. `contents(of:in:)` віддає stored або deflate і звіряє CRC-32. Для записів із data descriptor (біт 3) розміри беруться з центрального каталогу. `safeRelativePath(_:)` повертає nil для абсолютного шляху, `..`, `\`, порожніх компонентів і диска `C:` | імена декодуються як UTF-8 |
| `Inflate.decompress(_:expectedSize:)` | raw DEFLATE (RFC 1951) без zlib: stored, fixed і dynamic Huffman. Вихід обмежено `expectedSize` (захист від zip-бомб), а без нього — 4 ГіБ | |

**Помилки** (`ModelReadError`):
- `unrecognizedFormat` — файл не цього формату;
- `malformed("…")` — обрізаний або суперечливий файл; рядок — стабільна англійська причина для логів, а не текст для UI;
- `unsupported("…")` — `draco`, `meshopt`, `quantization`, `sparse`, `external-buffer`, `gltf-version-1`, `points`, `lines`, `ply-encoding`, `zip64`, `zip-multi-disk`, `zip-encrypted`, `zip-method-<n>`, `too-many-vertices`;
- `empty` — немає жодного трикутника (чи точки).

**Надійність.** Кожне читання перевіряє межі, тож пошкоджений файл дає помилку, а не падіння. Кількості з заголовків (вершини PLY, `count` акесорів glTF) не резервують більше пам'яті, ніж уміщує сам файл. Тести на Linux (`GLBReaderTests`, `STLReaderTests`, `PLYReaderTests`, `ZipReaderTests`, `InflateTests`) покривають:
- round-trip наших writer-ів (GLB, STL, PLY, ZIP);
- «чужі» файли, написані вручну: ASCII PLY з квадами, CRLF і зайвими елементами; big-endian PLY з `double` і `int`-лічильниками; ASCII STL; GLB з u16-індексами, ієрархією TRS, interleaved `byteStride` і normalized UV; Draco в `extensionsRequired`;
- фікстури python3 `zlib` / `zipfile`: stored, fixed і dynamic блоки, збіги на відстані 32 133 байти, data descriptors, UTF-8 імена;
- fuzz: кожен префікс валідних файлів і перевернуті байти.

Binary STL на 250 000 трикутників читається менш ніж за секунду навіть у debug-збірці.

**Обмеження.** glTF: лише `TEXCOORD_0` і base colour. Не враховуються текстура з `texCoord` ≠ 0, `KHR_texture_transform`, анімації, скіни, morph targets; `.gltf` з окремими файлами не читається; WebP- і KTX2-текстури не беруться. PLY: UV на кутах граней (списки `texcoord` з MeshLab) і кольори вершин мешу не читаються. ZIP: ZIP64, шифрування й методи, крім stored і deflate, не підтримуються. Імена CP437 з не-ASCII байтами приходять із символами-замінниками; службові `__MACOSX/` відфільтровує застосунок.

## Перевірка

- **Тести MeshCore** (Swift Testing, `scripts/swift-linux.sh test`, а на Mac `remote-xcode run test`) розбирають вихід кожного writer-а незалежними читачами з `Tests/MeshCoreTests/Readers.swift`: OBJ построково; PLY — заголовок і бінарні дані; GLB — заголовок, JSON-чанк через `JSONSerialization`, BIN-чанк, min/max, вирівнювання; 3MF — центральний каталог ZIP, CRC кожного запису, XML через `XMLParser`; USDZ — порядок записів (`.usda` перший), зсув даних кожного запису кратний 64 (за локальними заголовками), CRC, приміти й атрибути шару, масиви, прочитані назад у меш, текстура є лише з UV. PNG-енкодер перевіряє власний незалежний декодер (чанки, CRC, zlib-заголовок, stored-блоки, Adler-32).
- **Golden-файли**: куб у кожному форматі (`Tests/MeshCoreTests/Golden/`) звіряється побайтово. Якщо зміна виходу навмисна, golden-файли перегенеровують і переглядають diff:

  ```sh
  docker run --rm --user "$(id -u):$(id -g)" -e HOME=/tmp -e LK_UPDATE_GOLDEN=1 \
    -v "$PWD/Packages/LidarkaCore:/work" -w /work swift:6.4.2 \
    swift test --scratch-path /work/.build/linux --filter GoldenFileTests
  ```

- **Зовнішні валідатори.** З `LK_EXPORT_SAMPLES=/work/.build/samples` тести пишуть зразки (куб, текстурована сфера, повна й спрощена до 2000 ▲, і демо-ваза) у `Packages/LidarkaCore/.build/samples`. Результати на 2026-12-05:

  | Перевірка | Результат |
  |---|---|
  | Khronos glTF-Validator 2.0.0-dev.3.10 (npm `gltf-validator`) на `cube.glb`, `sphere-full.glb`, `sphere-2000.glb` | 0 помилок, 0 попереджень, 0 info, 0 hints |
  | `unzip -t` на всіх `.3mf` | No errors |
  | lib3mf 2.5.0, strict mode, на всіх `.3mf` | читається без попереджень; одиниці правильні; `IsManifoldAndOriented` = true |
  | trimesh: OBJ, PLY, STL, GLB | читаються; розміри збігаються; текстура OBJ і GLB підхоплюється |
  | Pixar `UsdUtils.ComplianceChecker(arkit=True)` (те, що запускає `usdchecker --arkit`) на `cube.usdz`, `sphere-full.usdz`, `sphere-2000.usdz`, `demo-vase.usdz` | 0 errors, 0 warnings, 0 failed checks |
  | OpenUSD UsdValidation (usd-core 26.11): усі валідатори груп Core, Geom, Shade (зокрема `ShaderSdrCompliance`), Utils/Usdz (`UsdzPackageValidator`, `RootPackageValidator`, `FileExtensionValidator`), Skel, Lux, Media | 0 issues |
  | `Usd.Stage.Open` + читання назад | `metersPerUnit` 1, `upAxis` Y, `kind` component, усі грані — трикутники, `extent` = обчисленому, матеріал прив'язаний, текстура розв'язується всередині пакета |
  | Негативний контроль: той самий куб, перепакований Python `zipfile` (stored, без вирівнювання) | обидва чекери ловлять `ByteAlignment` / `ByteMisalignment` — тобто перевірка справжня |
  | Python `zlib` на `demo-vase-texture.png` (вихід `PNGEncoder`) | CRC усіх чанків і Adler-32 збігаються; 512 × 256 RGB, 393 472 байти рядків |

  Як відтворити USDZ-перевірку. Колесо usd-core 24.11 ще має `ComplianceChecker`, але не має плагіна `usdShaders`, тож правило `ShaderPropertyTypeConformanceChecker` там завжди падає з «invalid shader node». У 26.11 плагін є, а `ComplianceChecker` прибрали на користь UsdValidation. Тому чекер 24.11 (чистий Python, `pxr/UsdUtils/complianceChecker.py`) запускається на бібліотеці 26.11 із двома шимами перейменувань: `Usd.ZipFile` → `Sdf.ZipFile`, `Sdr.ShaderNode.GetInputNames` / `GetInput` → `GetShaderInputNames` / `GetShaderInput`:

  ```python
  # pip install usd-core==26.11; complianceChecker.py скопійований з usd-core==24.11
  from pxr import Usd, Sdf, Sdr, UsdValidation
  Usd.ZipFile = Sdf.ZipFile
  Sdr.ShaderNode.GetInputNames = Sdr.ShaderNode.GetShaderInputNames
  Sdr.ShaderNode.GetInput = Sdr.ShaderNode.GetShaderInput
  from complianceChecker import ComplianceChecker
  checker = ComplianceChecker(arkit=True)
  checker.CheckCompliance("cube.usdz")          # GetErrors(), GetWarnings(), GetFailedChecks()
  context = UsdValidation.ValidationContext(keywords=["UsdCoreValidators", "UsdGeomValidators",
      "UsdShadeValidators", "UsdUtilsValidators", "UsdzValidators", "UsdSkelValidators",
      "UsdLuxValidators", "UsdMediaValidators"])
  errors = context.Validate(Usd.Stage.Open("cube.usdz"))
  ```

  Остаточна перевірка — AR Quick Look на пристрої (крок 5).

## Обмеження

- Один матеріал на меш і лише base colour. Normal/roughness-карти не пишуться.
- USDZ містить текстовий шар (USDA), а не бінарний USDC: ≈ 55 Б на трикутник без текстури (демо-ваза, 31 104 ▲ → 1,7 МБ шару), за оцінкою приблизно вдвічі більше за USDC, і текст розбирається повільніше за бінарний формат. Для сканів у сотні тисяч трикутників варто спростити (слайдер) або згодом додати USDC-writer. ZIP без стиснення, як того вимагає USDZ.
- USDZ: `doubleSided = 0` — відкриті краї (зріз без кришки) зсередини не видно. Колір без текстури — сірий 0,75; кольори вершин (хмара точок) у USDZ не пишуться.
- 3MF — core-специфікація без розширення Materials, тож кольору й текстури немає. ZIP складається зі stored-записів без стиснення, тому 3MF приблизно в 3–5 разів більший, ніж міг би бути (≈ 65 Б на трикутник). Рішення на потім — вендорити deflate (miniz, MIT).
- OBJ з текстурою — це три файли. Share sheet має віддати їх разом, або Apple-шар пакує їх через `ZipArchive.stored`.
- PLY-меш не містить UV і текстури.
- GLB, запис ZIP і весь ZIP обмежені 4 ГіБ (ZIP64 не пишеться), ZIP — до 65 535 записів (`ExportError.fileTooLarge`).
- Порожній меш (0 трикутників після спрощення) дає `ExportError.emptyMesh`.

## Сторонній код і ліцензії

| Компонент | Версія | Ліцензія | Де |
|---|---|---|---|
| meshoptimizer | 1.3 (tag `v1.3`, commit `9e1f07b`) | MIT | `Packages/LidarkaCore/Sources/CMeshOptimizer/` — копія upstream `src/` без змін, `LICENSE.md`, `VENDORED.md` (джерело й кроки оновлення) |

Компілюються лише п'ять файлів, функції яких викликає `MeshSimplifier`: `allocator`, `indexgenerator`, `simplifier`, `vcacheoptimizer`, `vfetchoptimizer` (`sources:` у `Package.swift`). Решта лежить без змін, щоб оновлення зводилося до копіювання. Якщо Swift почне викликати нову функцію, її файл треба додати до `sources:` (про пропуск повідомить помилка лінкування).

Повний текст ліцензії лежить у [`THIRD_PARTY_NOTICES.md`](../../THIRD_PARTY_NOTICES.md). Інших залежностей немає: writer-и, ZIP і CRC-32 написані з нуля. Політика залежностей (лише MIT/BSD/Apache/zlib, без GPL/LGPL/CGAL) описана в [02 · План продукту, §9.1](../02-product-plan.md).
