# tools/ml — спайк S-AI-1 (уточнення глибини LiDAR + RGB)

Інструменти фази A [спайку S-AI-1](../../docs/spikes/s-ai-1-depth-refinement.md). Вони перевіряють, чи стає модель Швидкого LiDAR кращою, якщо глибину ключових кадрів уточнити моделлю [Prompt Depth Anything](https://github.com/DepthAnything/PromptDA) (CVPR 2025). Усе працює на Linux, на CPU, Mac не потрібен. У застосунок звідси нічого не потрапляє.

```mermaid
flowchart LR
  CAP[("capture/<br/>lidar/ + images/kf-*.jpg")] --> R["refine.py<br/>PromptDA ViT-S, CPU"]
  R --> RD[("refined/<br/>refined.json + depth/kf-*.bin")]
  CAP --> E["eval.sh → lidarka-ml-eval<br/>FusionCore: raw · refined · both · fill"]
  RD --> E
  E --> OUT[("eval/<br/>metrics.json · runs/*.ply · renders/")]
  OUT --> C["compose.py"] --> CMP[("eval/compare/kf-*.jpg")]
  M["convert_coreml.py"] --> ML[("~/.cache/lidarka-ml/coreml/*.mlpackage")]
```

## Потрібно

- [`uv`](https://docs.astral.sh/uv/) (сам ставить Python 3.12 і залежності з `uv.lock`; torch — CPU-збірка з `download.pytorch.org/whl/cpu`), `git`.
- Docker для Swift-частини (як `scripts/swift-linux.sh`).
- ~1 ГБ у кеші `~/.cache/lidarka-ml` (або `$LIDARKA_ML_CACHE`): код PromptDA на закріпленому коміті, ваги з Hugging Face на закріплених ревізіях (перевіряються sha256), конвертовані моделі. У репозиторій нічого з цього не потрапляє. Закріплення — у `common.py` (`UPSTREAM_COMMIT`, `MODELS`).

## Запуск

```sh
cd tools/ml
uv sync --group coreml          # один раз

# 1. Уточнити глибину всіх ключових кадрів (≈ 2,4 с на кадр на 6 ядрах CPU)
uv run refine.py ../../reports/<звіт> ../../reports/s-ai-1/refined-vits \
  [--model vits | vits-transparent] [--size 1008x756] [--orientation sensor | upright] \
  [--keyframes kf-000062,kf-000066] [--preview kf-000007,kf-000066 | all]

# 2. Злити й порівняти (Swift, Docker; усі шляхи — відносно першої теки, вона монтується як /data)
./eval.sh ../../reports <звіт>/scan/capture s-ai-1/refined-vits s-ai-1/eval-vits \
  --modes raw,refined,both,fill --align none,offset --voxels 0.015,0.008 [--weight 1] \
  [--views kf-000007,kf-000066] [--keep-small]

# 3. Картинки «фото | меш raw | меш refined | …» з поз ключових кадрів
uv run compose.py ../../reports/<звіт> ../../reports/s-ai-1/eval-vits [--runs raw,refined+offset,both+offset]

# 4. Core ML (ML Program, FP16) — лише конвертація; передбачення потребує macOS (фаза B)
uv run --group coreml convert_coreml.py [--size 1008x756 --size 672x504]
```

`refine.py` друкує час моделі й розбіжність з LiDAR для кожного кадру, а `--preview` пише `preview/kf-*.jpg`: фото | LiDAR (слабкі пікселі затемнено) | уточнена | |різниця| 0–10 см. `lidarka-ml-eval` друкує таблицю (Markdown) і пише `metrics.json`, `runs/<прогін>.ply` (очищений меш MC, метри, осі ARKit) і `renders/<kf>/<прогін>.pgm`.

## Формат уточненої глибини

| Файл | Вміст |
|---|---|
| `refined.json` | `format` = `lidarka-refined-depth`, `formatVersion` 1, `width`/`height`, `orientation` = `sensor`, `model` (репозиторій, ревізія, sha256, коміт коду, пристрій), `frames[]`: `index` і `keyframe` (як у `frames.jsonl`), `depthFile`, `pose` (камера → світ, column-major), `intrinsics` (`fx, fy, cx, cy` кольорової камери, масштабовані до `width × height` так само, як `CameraIntrinsics.scaled`: центри пікселів лишаються центрами), `seconds` (час моделі), `agreement` (з LiDAR на пікселях високої впевненості: медіана, p90 і знакова медіана в см, частка слабких пікселів) |
| `depth/kf-*.bin` | розкладка запису `depth.bin` на `width × height`: UInt16 LE міліметри (0 — немає), потім UInt8 впевненість LiDAR цього кадру (найближчий піксель). Рядки зверху вниз, орієнтація сенсора |

Чому 1008×756: це роздільність, з якою автори подають кадри iPhone (`max_size=1008`), кратна патчу ViT (14) і рівно 4:3, як кадр 1920×1440, тож інтринсики масштабуються однаково по обох осях. Вихід моделі пишеться без перемасштабування. Піксель 1,4 мм на 1 м і 4,2 мм на 3 м — дрібніший за воксель 8 мм. 672×504 — дешевший варіант для пристрою (фаза B).

## Режими й метрики `lidarka-ml-eval`

- **`raw`** — усі записані кадри LiDAR, як «Обробити знову». **`refined`** — лише уточнені ключові кадри. **`both`** — кадри LiDAR, а після кадру, що став ключовим, ще й його уточнена глибина з вагою `--weight`. **`fill`** — як `both`, але уточнена глибина лише на пікселях, де LiDAR був слабким (впевненість нижче середньої): вона доповнює LiDAR і ніде його не перебиває.
- **`--align offset`** віднімає від уточненого кадру його знакову медіану розбіжності з LiDAR. Модель стабільно ставить поверхні на 0,9–1,4 см далі за LiDAR (див. спайк).
- **`--keep-small`** лишає в мешах для метрик дрібні окремі шматки (кран, рейка), які прибирання зазвичай видаляє. Фіналізація завжди йде з налаштуваннями застосунку.
- **Трикутники** — фіналізація як у застосунку (`QuickLidarReconstruction.geometry`) і очищений меш до спрощення: на ньому рахуються метрики.
- **Шум площин.** До 6 найбільших площин (RANSAC) знаходять на першому прогоні `raw`. Для кожного мешу беруться вершини в ±3 см від площини, у межах її клітинок, з нормаллю вздовж неї. RMS — до власної площини, `local` — медіана RMS у квадратах 10 см (шум без повільних хвиль), `shift` — зсув уздовж нормалі (+ до камер).
- **Діри.** `boundary m/m²` — довжина межових ребер на м² поверхні. `missed %` — пікселі, де LiDAR (впевненість ≥ середня) бачить поверхню, а меш з пози ключового кадру — ні або на > 5 см далі. `phantom %` — меш на > 5 см ближче. `weak covered %` — частка пікселів, де LiDAR слабкий, а меш є.
- **Уточнена проти LiDAR** — на пікселях високої впевненості (|Δ| медіана / p90, знакова медіана). На слабких пікселях — проти мешу `raw` з тієї ж пози, окремо подалі від країв глибини.
- **Час** — злиття (`EvalVolume`, CPU, усі ядра) і фіналізація. Це відносні числа: на пристрої злиття йде на GPU.

## Приватність

Скани власника — це його дім. Результати лишаються в `reports/` (git-ignored): уточнені глибини, PLY, рендери, прев'ю й логи. У репозиторій ідуть лише агреговані числа в документі спайку.
