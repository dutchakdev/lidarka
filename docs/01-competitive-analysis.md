# 01 · Конкурентний аналіз — iOS 3D-сканери

> Зріз станом на **2026-12-05**. Ціни/рейтинги — US App Store та офіційні сторінки; що не вдалося перевірити першоджерелом — позначено *(неперевірено)*. Reddit недоступний для краулера — болі зібрані з відгуків App Store, HN, форумів Apple/Unreal, Prusa/iFixit/Hackaday.

## TL;DR

1. **Лідери пішли в B2B.** Polycam → AEC/страхування (плани, ESX, Enterprise), Scaniverse → Niantic Spatial (VPS, роботика, кредити), Matterport (CoStar) прибрав дешеві плани. **Споживач/просюмер, що сканує об'єкти, лишився без фокусного продукту.**
2. **Головна монетизація ринку = головна скарга:** пейвол на експорт (Polycam Free — лише GLTF, Qlone — весь експорт платний), тижневі підписки (3d Scanner App), невдалі хмарні обробки, що з'їдають ліміт.
3. **Втрата сканів — системна біль** (RealityScan, Scaniverse, KIRI, magicplan, Polycam) + платформи зникають (Luma, Trnio, WIDAR, Capture).
4. **Малі об'єкти обслуговуються погано:** LiDAR надто грубий, фото-пайплайни гублять геометрію/дно, масштаб «випадковий», немає підготовки до 3D-друку.
5. **On-device уже доведено** (Object Capture, Scaniverse Classic, Scantic, Voxelio) — хмара більше не обов'язкова.
6. **Ніхто не публікує точність цифрою**; незалежний тест ISPRS 2026 показав сантиметрові й нерівномірні похибки.
7. **Ризик платформи Apple:** Object Capture падає на iPhone 17 Pro (iOS 26.4–26.5), RoomPlan з iOS 26.4 занижує розміри на 4–6″; новий iPhone Duo без LiDAR.

8. **Open-source ніша фактично порожня:** єдиний опублікований і відшліфований OSS-сканер — RTAB-Map (SLAM, кімнати, не об'єкти); решта (Forma, ObjectScanner, ScanForge) — ранні прототипи без App Store.

**Висновок для нас:** **найкращий повністю безкоштовний і open-source** сканер. Позиція: *local-first «зняв → отримав придатний файл»*: увесь функціонал і експорт безкоштовно, без акаунта, без реклами, з чесним масштабом/точністю, готовністю до друку і власним fallback-пайплайном поверх Apple API (максимальне покриття LiDAR-пристроїв). Конкуруємо не ціною (вона 0), а **якістю, швидкістю і довірою** — і відкритим кодом як гарантією, що скани не стануть заручниками.

## Карта ринку

```mermaid
quadrantChart
    title Позиціонування (якісна оцінка)
    x-axis "Хмара та акаунт" --> "Local-first без акаунта"
    y-axis "Споживчий" --> "Pro та AEC"
    quadrant-1 "Pro on-device"
    quadrant-2 "Pro хмарні платформи"
    quadrant-3 "Хмарні споживчі"
    quadrant-4 "Наша зона"
    Polycam: [0.25, 0.70]
    Scaniverse new: [0.20, 0.55]
    Scaniverse Classic: [0.80, 0.25]
    KIRI Engine: [0.25, 0.40]
    RealityScan: [0.20, 0.30]
    3d Scanner App: [0.75, 0.45]
    Abound Metascan: [0.35, 0.35]
    Qlone: [0.65, 0.15]
    Heges Record3D: [0.90, 0.40]
    Dot3D: [0.80, 0.85]
    SiteScape: [0.55, 0.80]
    Matterport: [0.15, 0.85]
    Voxelio Scantic: [0.90, 0.30]
    RTAB-Map OSS: [0.92, 0.65]
    Ми ціль: [0.88, 0.20]
```

## Сегмент 1 — споживчі / просюмер сканери об'єктів

| App | Режими | Обробка / акаунт | Експорт (free → paid) | Ціна (US) | Рейтинг |
|---|---|---|---|---|---|
| **Polycam** | фото, LiDAR, Space Mode (iPhone 13+ без LiDAR), splats, 360, дрон, плани | фото/splats у хмарі; акаунт | Free: лише GLTF · Basic: OBJ/FBX/STL/USDZ/PLY/LAS/DXF | Basic $30/міс, $150/рік; Business $400/рік | 4.6 (44K) |
| **Scaniverse** (Niantic Spatial) | splats on-device (Classic), меш, хмарні splats, 360, VPS | Classic — on-device безліміт; нова — хмара за кредити, **новий акаунт** | SPZ, PLY, GLB, FBX, USDZ | Free 20K кредитів, Plus $20/міс, Pro $50/міс (комерція лише Pro) | 4.8 (12K) |
| **KIRI Engine** | фото, featureless (Pro), 3DGS (500 фото / 5 хв), LiDAR | фото/3DGS у хмарі; реєстрація | OBJ/STL/FBX/GLB/USDZ/PLY — безкоштовно (за сайтом) | Pro $49.99–79.99/рік | 4.4 (1.3K) |
| **RealityScan Mobile** (Epic) | фото: AR/Object/manual, автозйомка; без LiDAR | хмара; навчання на сканах (opt-out) | OBJ, Sketchfab | безкоштовно | 3.8 (358) |
| **3d Scanner App** | LiDAR, RoomPlan, TrueDepth, Object Capture, point cloud | на пристрої | найширший: USDZ/OBJ/GLB/STL/PLY/LAS/DXF/KMZ | **тижнева** підписка $2.99–4.99, рік $29.99–69.99 (з 05.2026) | 4.4 (16K) |
| **Abound** (ex-Metascan) | LiDAR, фото, AI (фото/текст→3D) | фото на сервері | USDZ/OBJ/GLTF/FBX/STL | Pro $19.99 / $119.99 | 4.5 (861) |
| **Qlone** | друкований мат + AR-купол | on-device (мат) / хмара | **увесь експорт платний** | разові $15.99–59.99 | 3.9 (1.6K) |
| **Heges** | TrueDepth, LiDAR, стрім екрану на 2-й девайс | on-device, без акаунта | PLY/OBJ/USDZ/STL/GLB | разово $7.99 | 2.8 (309) |
| **Record3D** | RGBD-відео, стрім point cloud | on-device | FBX/GLB/OBJ/PLY, EXR depth | разові $2.99–4.99 | 4.2 (64) |
| **Reality Composer** (Apple) | Object Capture | on-device | лише USDZ | безкоштовно | 4.2 — не оновлюється з 10.2023 |
| **Voxelio** (новий 2026) | LiDAR, RoomPlan, Object Capture, splats, MultiCam | **on-device, без акаунта** | PLY/SPZ/SOG, COLMAP/Nerfstudio, USDZ, DXF | IAP $2.99–89.99, **lifetime $149.99**; free з водяним знаком | 4.0 (3) |
| **Scantic** (новий 08.2026) | splats | повністю on-device | — | безкоштовно | 5.0 (3) |

## Сегмент 1b — open-source на iOS (наша пряма «ліга»)

| Проєкт | Що це | Ліцензія | App Store | Режими | Зрілість |
|---|---|---|---|---|---|
| **[RTAB-Map iOS](https://github.com/introlab/rtabmap)** | SLAM-сканер просторів (ARKit VIO + loop closure) | BSD | так, безкоштовно, 4.8 (43), iOS 15.6+ | LiDAR-меш/point cloud, AprilTag, сирий запис ARKit | відшліфований, але C++/не-Swift UI, не для об'єктів |
| **[Forma](https://github.com/RobiiAragon/Forma)** | «локальна студія» iPhone/iPad/Mac | MIT | ні (у роадмапі) | LiDAR + фото, Object Capture, RoomPlan, splats (Metal-порт msplat), Mac-хелпер | ранній, UI лише іспанською |
| **[ObjectScanner](https://github.com/burakSahinkaya/ObjectScanner)** | 4 рушії за одним `ScanEngine`-контрактом | Apache-2.0 | ні | Object Capture, turntable, TrueDepth, RoomPlan | серйозний pet-project; on-device лише `.reduced` деталізація, full — на Mac |
| **[ScanForge](https://github.com/ma6x9x/ScanForge)** | «companion для друку» | **немає ліцензії** | ні | LiDAR, RoomPlan, Object Capture, Core ML depth | прототип |
| **[CavernSeer](https://github.com/skgrush/CavernSeer)** | зйомка печер: план/розріз | MIT | ні | LiDAR-меш | hobby, застарілий (iOS 14) |
| **[Stray Scanner](https://github.com/strayrobots/scanner)** | запис сирих RGB-D датасетів | MIT | так | сирі RGB-D + пози | стабільний, але не сканер |
| **[StandardCyborgCocoa](https://github.com/StandardCyborg/StandardCyborgCocoa)** | SDK TrueDepth-фьюжну (C++ core) | MIT | — | TrueDepth | компанія закрита, підтримка спільнотою |
| **[MetalSplatter](https://github.com/scier/MetalSplatter)** | рендер Gaussian splats на Metal | MIT | — | рендер PLY/SPZ/.splat | хороша бібліотека, без доків |

**Висновок:** повноцінного, відшліфованого, локалізованого OSS-сканера об'єктів в App Store **немає**. Корисні як бібліотеки/референси: MetalSplatter (рендер splats), RTAB-Map core (loop closure для великих просторів), StandardCyborg `scsdk` (TrueDepth-фьюжн), формат Stray Scanner (сирі RGB-D), `ScanEngine`-патерн ObjectScanner.

**Вибули / покинуті:** Luma 3D Capture (пішли у відео, Genie закрито 01.2026), Trnio (~2023), WIDAR (остання версія 01.2025), Capture: 3D Scan Anything (2019).

### Що варто запозичити (UX-патерни)
- **RealityScan:** живий point cloud з непокритими зонами, focus peaking, інтервальна автозйомка, попередження про перегрів, watertight-меш за замовчуванням в Object-режимі.
- **Qlone:** AR-купол над об'єктом як наочна мапа покриття.
- **Heges:** дзеркалювання екрана на 2-й пристрій для самосканування.
- **Scaniverse:** метричний масштаб безкоштовно, on-device splats.
- **KIRI:** щедрий безкоштовний меш-експорт; «featureless»-режим для однотонних/блискучих.
- **Voxelio:** lifetime-ліцензія, експорт сирого пакета (COLMAP/Nerfstudio).

### Анти-патерни (не робити)
Пейвол на базовий експорт · тижневі підписки · таймери «знижка згорить за 40 хв» · обов'язковий акаунт · списання ліміту за невдалу обробку · міграція без перенесення даних (Scaniverse) · проєкти по 15 ГБ без контролю розміру.

## Сегмент 2 — pro / простори (суміжний, не ціль MVP)

| App | Для кого | Експорт | Ціна |
|---|---|---|---|
| **SiteScape** (FARO → AMETEK) | AEC | E57, CAD/BIM | Pro $49.99; рік $499 |
| **Twindo** (ex-Canvas) | ремонт, архітектори | 2D/3D CAD як сервіс | від $0.18/ft² |
| **magicplan** | ремонт, страхові claims | звіти, Xactimate | $129.99–899.99/рік |
| **Dot3D** | AEC/BIM, форензика | E57/LAS/LAZ/PLY/PTS | $349.99/рік, on-device |
| **PIX4Dcatch** | геодезія (RTK) | PIX4D, ArcGIS, IFC в AR | Professional $159 *(період неперевірено)* |
| **Matterport** (CoStar) | нерухомість | E57/OBJ/RVT/DWG — add-ons | від $90/міс *(неперевірено)* |
| **RoomScan Pro / BeaverPlot / BIM Scanner** | підрядники, scan-to-BIM | DXF/IFC/ESX/PDF | $100–250/рік |
| **Recon-3D** | форензика, ДТП | E57, AprilTag-масштаб | $299–599/рік |

**Висновок:** pro-місце коштує **$250–600/рік**; RoomPlan-застосунки вже продають DXF/IFC за ~$100/рік. Між $0 і $250 — провал, куди можна зайти пізніше з «Room/Space»-режимом.

## Динаміка ринку 2025–2026

| Дата | Подія |
|---|---|
| 2025-02 | CoStar закрив купівлю Matterport ($1.6 млрд); 10.2026 — дешеві плани прибрано |
| 2025-03 | Niantic продав ігри Scopely; Scaniverse → Niantic Spatial; 04.2026 — перезапуск на кредитах |
| 2025-06 | RealityCapture → RealityScan 2.0 (Epic); мобільний безкоштовний, навчання на сканах за замовчуванням |
| 2025-07 | AMETEK закрив купівлю FARO (SiteScape) |
| 2025-11 | Luma — $900M Series C, пішла у відео; Meta SAM 3D Objects (3D з одного фото) |
| 2026-01 | Polycam Space Mode без LiDAR (iPhone 13+, ~800M пристроїв) |
| 2026-01…03 | Bambu MakerWorld вбудував генеративне 3D (PrintU, Meshy-6 → STL/3MF) |
| 2026-05 | 3d Scanner App перейшов на тижневу підписку — хвиля 1★ |
| 2026-06 | Object Capture падає на iPhone 17 Pro (iOS 26.4–26.5), фіксу немає |
| 2026-08 | Scantic: splats повністю офлайн; PocketGS — ~4 хв тренування на iPhone 15 |
| 2026-09 | KIRI — Series A (сотні млн юанів); iPhone Duo без LiDAR |
| 2026-10 | RoomPlan (iOS 26.4) занижує розміри на 4–6″ |

**Тренди:** Gaussian splats на пристрої стали мінімальною вимогою ринку, але для друку/CAD потрібен меш. Генеративне 3D забирає «декоративні» сценарії (фігурки), але не функціональні (деталі, обміри, документування).

Ринок 3D-сканування загалом: **$4.8 млрд (2026, GMI)** / **$7.75 млрд (2025, Technavio)** — методології різні. Окремої оцінки мобільних scan-застосунків немає; проксі: Polycam 10M+ користувачів, KIRI 2M+.

## Jobs-to-be-done (за частотою згадок, якісна оцінка)

| # | Job | Головна біль | Наш фокус |
|---|---|---|---|
| 1 | Обміри кімнат, плани | розміри «пливуть», плани за пейволом | v2 |
| 2 | **Об'єкт → STL для 3D-друку** (запчастини, репліки, фігурки) | дірка знизу, немає основи, масштаб випадковий, експорт платний | **MVP** |
| 3 | As-built / scan-to-BIM | точність, E57/IFC, перегрів | поза скоупом |
| 4 | Нерухомість, тури | ціна за space | поза скоупом |
| 5 | Страхові claims | юридично значущі розміри | поза скоупом |
| 6 | Форензика / ДТП | доказовість, on-device | поза скоупом |
| 7 | Культурна спадщина / колекції | неповні моделі, формат архіву | v1 (меш + splat) |
| 8 | Ігрові / VFX-асети | splat→меш, топологія, повільна хмара | v1–v2 |
| 9 | **Товари для e-commerce / AR** | блискучі товари, 10–15 хв на SKU | **MVP** (USDZ/GLB, AR Quick Look) |
| 10 | Люди, бюсти, тварини, «3D-спогади» | рух об'єкта | v2 (TrueDepth / splats) |

## Ринкові прогалини → наші можливості

| Прогалина (доказ) | Наша відповідь |
|---|---|
| Пейвол на експорт (Polycam, Qlone, Hackaday-кейс) | **Усі формати — безкоштовно, без водяних знаків, без лімітів** |
| Втома від підписок (3d Scanner App, Polycam) | **Повністю безкоштовно й open source** — немає ні підписок, ні IAP, ні реклами |
| Немає відшліфованого OSS-сканера в App Store | Перший «продуктового рівня» OSS-сканер: дизайн, локалізація, доки, стабільні релізи |
| Втрата сканів, зникаючі платформи | **Local-first:** сирі кадри + пози зберігаються, перепроцесинг, бекап у Files/iCloud, експорт «сирого пакета» |
| Хмарні черги 8–18 год | Усе on-device; хмара лише опційно в майбутньому |
| Малі об'єкти погано (LiDAR грубий, дно, масштаб) | Гібрид: деталь з фото (Object Capture), масштаб з LiDAR, flip для дна, автомаска фону |
| Масштаб і виміри за пейволом | Метричний масштаб + лінійка + показ похибки «±X мм» безкоштовно |
| Splat ≠ придатний асет | Один прохід → меш (друк/AR) + опційно splat (поділитися) |
| Блискучі/темні поверхні | Детекція відблисків під час зйомки + підказки (матування, світло) |
| Приватність (Niantic LGM, Epic EULA) | Без акаунта, без навчання на сканах, без аналітики контенту |
| Залежність від Apple API (баги iPhone 17 Pro, RoomPlan) | Власний fallback-пайплайн (LiDAR TSDF/меш) + сирі дані для перепроцесингу |
| Друк потребує ручної підготовки (Prusa) | **Print Prep:** watertight, плоска основа, масштаб у мм, перевірка стінок, 3MF/STL → Bambu/Prusa |

## Джерела

**Споживчі:** [Polycam App Store](https://apps.apple.com/us/app/polycam-3d-scanner-lidar-360/id1532482376) · [poly.cam/pricing](https://poly.cam/pricing) · [Polycam Space Mode 2026](https://poly.cam/press-release/space-mode-access-expanded-2026) · [Scaniverse App Store](https://apps.apple.com/us/app/scaniverse-3d-scanner/id1541433223) · [nianticspatial.com/pricing](https://nianticspatial.com/pricing) · [Niantic LGM](https://www.nianticspatial.com/blog/largegeospatialmodel) · [KIRI App Store](https://apps.apple.com/us/app/kiri-engine-3d-scanner-lidar/id1577127142) · [kiriengine.app/pricing](https://www.kiriengine.app/pricing) · [RealityScan App Store](https://apps.apple.com/us/app/realityscan-mobile/id1584832280) · [RealityScan EULA](https://www.realityscan.com/eula-mobile) · [3d Scanner App](https://apps.apple.com/us/app/3d-scanner-app/id1419913995) · [Abound/Metascan](https://apps.apple.com/us/app/metascan-3d-scanner/id1472387724) · [Qlone](https://apps.apple.com/us/app/qlone-3d-scanner/id1229460906) · [Heges](https://apps.apple.com/us/app/heges-3d-scanner/id1382310112) · [Record3D](https://apps.apple.com/us/app/record3d-3d-videos/id1477716895) · [Reality Composer](https://apps.apple.com/us/app/reality-composer/id1462358802) · [Voxelio](https://apps.apple.com/us/app/voxelio-3d-lidar-scanner/id6764829442) · [Scantic](https://apps.apple.com/us/app/scantic/id6795293934) · [Luma (radiancefields)](https://radiancefields.com/luma-ai)

**Pro:** [SiteScape](https://apps.apple.com/app/id1524700432) · [Twindo/Canvas](https://www.prnewswire.com/news-releases/canvas-is-now-twindo-ushering-in-a-new-standard-for-spatial-intelligence-302679486.html) · [magicplan](https://apps.apple.com/us/app/magicplan/id427424432) · [Dot3D](https://apps.apple.com/us/app/dot3d-lidar-3d-scanning/id1641016966) · [PIX4Dcatch](https://apps.apple.com/us/app/pix4dcatch/id1511483044) · [Matterport plans](https://matterport.com/plans) · [RoomScan Pro](https://apps.apple.com/us/app/-/id1504050801) · [BeaverPlot](https://apps.apple.com/app/beaverplot/id6759852722) · [BIM Scanner](https://apps.apple.com/app/id6740094405) · [Recon-3D](https://apps.apple.com/us/app/recon-3d/id1594797748)

**Ринок і ризики:** [ISPRS 2026 тест точності](https://isprs-archives.copernicus.org/articles/XLIX-M-1-2026/1/2026/isprs-archives-XLIX-M-1-2026-1-2026.pdf) · [RoomPlan регресія](https://developer.apple.com/forums/thread/849917) · [Object Capture iPhone 17 Pro](https://developer.apple.com/forums/thread/828928) · [iPhone Duo без LiDAR](https://macrumors.com/2026/09/11/iphone-duo-is-missing-these-features) · [CoStar/Matterport](https://www.businesswire.com/news/home/20250228873241/en) · [Niantic/Scopely](https://techcrunch.com/2025/03/12/pokemon-go-maker-niantic-is-selling-its-games-division-to-scopely-for-3-5b) · [Niantic Spatial](https://www.geekwire.com/2026/from-pokemon-go-to-physical-ai-niantic-spatial-unveils-its-global-3d-mapping-platform/) · [RealityScan 2.0](https://www.cgchannel.com/2025/06/epic-games-releases-realityscan-2-0-and-realityscan-mobile-1-7/) · [AMETEK/FARO](https://www.faro.com/en/News-Library/2025/AMETEK-Completes-Acquisition-of-FARO-Technologies) · [Luma Series C](https://www.businesswire.com/news/home/20251119678010/en/) · [SAM 3D](https://ai.meta.com/blog/sam-3d/) · [Meshy × MakerWorld](https://3dprintingindustry.com/news/meshy-and-makerworld-team-up-to-put-ai-3d-model-generation-in-bambu-lab-users-hands-250281/) · [KIRI Series A](https://dealroom.co/news/149301-kiri-raises-hundreds-of-millions-of-yuan-to-turn-the-real-world-into-3d/) · [Splats на iPhone](https://digitalproduction.com/2026/08/20/gaussian-splats-on-the-iphone/) · [PocketGS](https://arxiv.org/abs/2601.17354v1) · [GMI](https://www.gminsights.com/industry-analysis/3d-scanning-market) · [Technavio](https://technavio.com/report/3d-scanner-market-industry-analysis)

**Болі:** [ARKit обмеження](https://developer.apple.com/forums/thread/650184) · [HN](https://news.ycombinator.com/item?id=42815995) · [Hackaday](https://hackaday.com/2024/06/25/3d-scanning-phone-edition) · [Prusa](https://blog.prusa3d.com/photogrammetry-2-3d-scanning-simpler-better-than-ever_29393/) · [iFixit](https://www.ifixit.com/Wiki/Dare_to_Repair_Scanning) · [Shopify](https://www.shopify.com/au/blog/shopify-app-3d-scanner) · [RealityScan втрата сканів](https://forums.unrealengine.com/t/realityscan-1-6-release-notes/2307066)
