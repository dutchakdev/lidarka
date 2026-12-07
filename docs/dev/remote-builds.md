# Віддалені збірки: диспетчер `remote-xcode`

Lidarka розробляється на Linux-хості розробки: там репозиторій, worktrees і тести портабельного ядра (`scripts/swift-linux.sh test`). Усе, що потребує Xcode, — збірка застосунку, тести на симуляторі, TestFlight — виконує build-Mac (один чи кілька). Задачу туди відправляє диспетчер `scripts/remote-xcode/remote-xcode.sh` через SSH. Якщо ви працюєте прямо на Mac у Xcode, диспетчер вам не потрібен: див. [CONTRIBUTING](../../CONTRIBUTING.md).

```mermaid
flowchart LR
  subgraph dev["Linux-хост розробки"]
    D["remote-xcode.sh<br/>probe · choose · run · stop · fetch"]
    S[("~/.lk-build<br/>testflight.lock · testflight-last-build · history.tsv")]
    L["build/remote/UTC-job.log<br/>build/screens/run-id/*.png"]
    D --- S
    D --> L
  end
  subgraph mac["build-Mac (один чи кілька, SSH-аліаси з git config)"]
    E["entry<br/>forced command build-ключа"]
    C[("~/lk-build/lidarka<br/>клон + pre-receive hook")]
    Q[("~/lk-build/queue")]
    R["runner<br/>LaunchAgent у консольній сесії"]
    E --> Q --> R --> C
  end
  D -- "ssh probe" --> E
  D -- "git push refs/lk-build/sha" --> C
  D -- "ssh run job sha [N]<br/>лог стрімиться назад" --> E
  D -- "ssh fetch screens run-id<br/>tar з PNG" --> E
  R --> TF[(TestFlight)]
```

Ключові властивості:
- **Mac збирає лише коміти.** Брудне дерево (зокрема невідстежувані файли) диспетчер відхиляє. Коміт доставляється `git push` у постійний клон на Mac; GitHub-доступу на Mac немає.
- **Build-ключ обмежений.** Його рядок в `authorized_keys` має `command=` на entry і `restrict`. Entry приймає лише `probe`, `run` (задача, sha і, для `testflight`/`appstore`, номер білда, для `listing-*` — `<variant>:<screens run id>`), `stop`, `fetch screens` і push у свій клон, решту відхиляє з кодом 2.
- **Збірка йде в консольній сесії Mac.** Runner є LaunchAgent: там розблокований login keychain (потрібен для підпису) і є window server для симулятора.
- **Один запуск на Mac.** Це гарантує build-lock. Кожна задача працює в окремій групі процесів. Після завершення, переривання чи падіння runner прибирає за задачею.
- **Ключ App Store Connect зберігається лише на Mac** (`~/.appstoreconnect/lidarka.env`). `testflight.sh` і `listing.sh` маскують його значення у виводі (`lk_asc_env`, `lk_mask` у `scripts/ci/common.sh`).

## Команди

```sh
bash scripts/remote-xcode/remote-xcode.sh probe                      # стан кожного Mac, по рядку JSON
bash scripts/remote-xcode/remote-xcode.sh choose test                # який Mac узяв би задачу
bash scripts/remote-xcode/remote-xcode.sh run build                  # HEAD на найкращому Mac
bash scripts/remote-xcode/remote-xcode.sh run test --host build-mac  # саме цей Mac (якщо придатний)
bash scripts/remote-xcode/remote-xcode.sh run test --sha 1a2b3c4     # інший коміт (4–40 hex)
bash scripts/remote-xcode/remote-xcode.sh run test --full            # усе: важкі синтетичні тести й усі сцени Vision
bash scripts/remote-xcode/remote-xcode.sh run screens                # скріншоти iPhone + iPad → build/screens/<run-id>/
bash scripts/remote-xcode/remote-xcode.sh run testflight             # архів → upload → VALID
bash scripts/remote-xcode/remote-xcode.sh run testflight --appstore  # кандидат для App Store: без внутрішніх інструментів
bash scripts/remote-xcode/remote-xcode.sh run testflight --appstore --check  # той самий шлях до upload, нічого не завантажує
bash scripts/remote-xcode/remote-xcode.sh run listing plan           # лістинг App Store: що відрізняється в ASC (лише читає)
bash scripts/remote-xcode/remote-xcode.sh run listing apply --variant noai --screens 20261207T203528Z-10379363  # залити; без submit
bash scripts/remote-xcode/remote-xcode.sh stop build-mac 20261205T120651Z-18496348   # зупинити осиротілий запуск
bash scripts/remote-xcode/remote-xcode.sh fetch build-mac 20261205T120651Z-18496348  # забрати PNG запуску screens вручну
```

| Задача | На Mac, у корені клону (`LK_DERIVED_DATA=~/lk-build/DerivedData`) |
|---|---|
| `build` | `bash scripts/ci/build.sh`: ядро для macOS і застосунок для generic iOS (Debug, без підпису) |
| `test` | `bash scripts/ci/test.sh`: `swift test` для `Packages/LidarkaAI` (Vision на Mac, рядки `S-AI-2 Vision (Mac)`, чотири сцени з десяти), потім тести схеми на симуляторі «LK iPhone 18 Pro Max» без важких синтетичних тестів (їх ганяє Linux). Наприкінці — підсумок із result bundle: `test: N/N scheme tests passed (M skipped: …)`, рядок на кожну сюїту і десять найповільніших. UI-тестів скріншотів тут немає. Деталі — [Тести на Mac](#тести-на-mac) |
| `test-full` | `bash scripts/ci/test.sh --full` (або `run test --full`): те саме, але з важкими тестами на симуляторі й усіма десятьма сценами Vision |
| `screens` | `bash scripts/ci/screens.sh` з `LK_SCREENS_OUT=~/lk-build/screens/<run-id>`: UI-тести `LidarkaScreenshots` на «LK iPhone 18 Pro Max» і «LK iPad Pro 13-inch», PNG з перевіркою розмірів. Диспетчер одразу забирає їх у `build/screens/<run-id>/` ([скріншоти](screenshots.md)) |
| `testflight` | `bash scripts/ci/testflight.sh --build-number <N>`: N резервує диспетчер (див. нижче), версія — з `VERSION` ([релізи й версії](releasing.md)). Внутрішні інструменти в білді є |
| `appstore` | `bash scripts/ci/testflight.sh --build-number <N> --appstore` (або `run testflight --appstore`): кандидат для App Store, без внутрішніх інструментів. Падає й нічого не завантажує, якщо прапорець `LIDARKA_INTERNAL` лишився в згенерованому проєкті або інструменти знайшлись у бінарнику. Ще до Mac диспетчер відмовляє, якщо `project.yml` коміту називає прапорець сам ([релізи й версії](releasing.md#збірка-для-app-store)). Далі все як у `testflight`: lock, номер, тег |
| `appstore-check` | `bash scripts/ci/testflight.sh --appstore --check` (або `run testflight --appstore --check`): шлях `appstore` до upload і не далі. Архів, ті самі перевірки, потім `.ipa`, підписаний для App Store (`destination` = `export`, не `upload`), записується на Mac і перевіряється ще раз: внутрішні інструменти, підпис Apple Distribution, `get-task-allow` = false. **Нічого не завантажується**; ASC лише читається (чи є запис застосунку). Без TestFlight-lock, без номера білда, без тегу; `.ipa` видаляється одразу. Останній рядок: `appstore-check: OK: … nothing uploaded` ([релізи й версії](releasing.md#перевірка-без-завантаження)) |

| `listing-plan`, `listing-apply` | `bash scripts/ci/listing.sh plan\|apply [--variant ai\|noai] --screens ~/lk-build/screens/<run-id>` (або `run listing [plan \| apply]`, за замовчуванням `plan`): лістинг з `config/app-store/` в App Store Connect ([app-store](../release/app-store.md#синхронізація-з-asc-задача-listing)). `plan` лише читає, `apply` змінює й **нічого не подає на рев'ю**. `--variant` — як у коді (`ReleaseScope`), якщо не задано. `--screens` — запуск `screens`, що ще лежить на тому Mac (там три останні), за замовчуванням найновіший у `build/screens/` цього checkout-а; Mac відмовляє (exit 1), якщо такої теки немає. Ключ ASC — як у `testflight`, замаскований. Без TestFlight-lock, номера й тегу. Останній рядок: `asc-listing: OK: plan … N change(s) to make` / `OK: apply … nothing submitted` |

`test-full`, `appstore`, `appstore-check` і `listing-*` з'явились пізніше за решту. Mac знає їх лише після повторного встановлення Mac-частини ([нижче](#перше-встановлення-на-mac)); стара копія відмовляє з кодом 2 і нічого не запускає.

У прикладах `build-mac` — SSH-аліас вашого Mac з `~/.ssh/config`.

### Які Mac: git config клону

Імена Mac не зберігаються в репозиторії. Кожен клон задає їх один раз у своєму git config (він спільний для всіх worktrees клону і ніколи не комітиться):

```sh
git config lidarka.remote.hosts "build-mac laptop-mac"   # SSH-аліаси через пробіл; порядок задає, хто виграє при рівності
git config lidarka.remote.laptops "laptop-mac"           # необов'язково: ті з них, що бувають від батареї
```

Без жодного хоста диспетчер завершується з кодом 2 і підказує ці команди. Змінні середовища на Linux-хості мають пріоритет над git config:

| Змінна | За замовчуванням | Що це |
|---|---|---|
| `LK_REMOTE_HOSTS` | `git config lidarka.remote.hosts` | SSH-аліаси Mac через пробіл. Порядок задає, хто виграє при рівності |
| `LK_REMOTE_LAPTOPS` | `git config lidarka.remote.laptops`, інакше жодного | ноутбуки серед них: мусять бути від мережі й без Low Power Mode |
| `LK_BUILD_SSH_KEY` | `~/.ssh/lk_build_ed25519` | build-ключ. Передається через `-i` з `IdentitiesOnly=yes`. Шлях і вміст ніколи не друкуються |
| `LK_BUILD_HOME` | `~/.lk-build` | стан диспетчера: TestFlight-lock, останній номер білда, історія |

## Що робить `run`

1. **Перевірки.** Спершу перевіряє задачу, `--host` і `--sha`; погане значення ніколи не друкується назад. Брудне дерево → exit 1. Версію Xcode бере з `config/xcode-version` **того коміту**, що збирається.
2. **Лог** пише в `build/remote/<UTC>-<job>.log` (git-ignored). Файл створюється ексклюзивно, тому другий запуск у ту саму секунду отримує `-2.log`. Перший рядок називає sha. Якщо є remote `origin` і жодна його гілка не містить коміт, з'являється попередження, але збірка йде далі.
3. **Вибір Mac.** Усі Mac опитуються паралельно, кожен не довше 8 с. Друкується вердикт кожного і вибір (правила — у розділі [Придатність і вибір](#придатність-і-вибір)). Задачі `testflight` і `appstore` спершу беруть **TestFlight-lock** `~/.lk-build/testflight.lock`: один на всі worktrees Linux-хоста. Поки його тримає інший TestFlight-запуск, диспетчер один раз про це каже і чекає (Ctrl-C перериває очікування, нічого не запускалось). `build` і `test` цей lock не беруть.
4. **Push:** `git push <mac>:lk-build/lidarka <sha>:refs/lk-build/<sha>` тим самим ключем.
5. **Номер білда** (лише `testflight` і `appstore`, під lock). Номер більший і за UTC-хвилину (`YYYYMMDDHHmm`), і за останній виданий (`~/.lk-build/testflight-last-build`). Файл перезаписується **до** запуску, тож номер невдалого запуску теж вважається використаним. Два білди ніколи не матимуть однаковий `CFBundleVersion`, хоч би на якому Mac вони збирались. Якщо файл не містить 12 цифр, запуск відхиляється: впишіть туди найбільший номер білда, який уже є в App Store Connect.
6. **Запуск:** `ssh <mac> run <job> <sha> [N]`. Вивід Mac іде в термінал і в лог. Код виходу збігається з кодом задачі. Після успіху в `~/.lk-build/history.tsv` додається рядок `host<TAB>job<TAB>seconds`.
7. **Тег білда** (лише `testflight` і `appstore`, лише exit 0 і `testflight: OK: build <N>`, тобто VALID). На зібраний коміт ставиться локальний annotated-тег `build/<N>` з повідомленням `TestFlight <версія> (<N>)`. Версію беруть з рядка `testflight: archived …`. Тег нікуди не пушиться. Якщо тег створити не вдалося, це лише попередження.
8. **Скріншоти** (лише `screens`, будь-який exit, крім 69, 71, 75 і 255: PNG невдалого запуску показують, що пішло не так). Диспетчер робить те саме, що `fetch`: `ssh <mac> fetch screens <run-id>` віддає tar. Диспетчер читає його цілим у тимчасову теку і приймає лише плаский набір звичайних файлів з іменами `[a-z0-9-]+.png`, кожен один раз. Потім розпаковує в `build/screens/<run-id>/` (git-ignored; якщо тека вже є, відмова) і друкує кількість і розмір кадру для кожного пристрою (з заголовка PNG). Невдалий fetch — лише попередження: на Mac лишаються три останні запуски, тож `fetch <mac> <run-id>` можна повторити.

**Ctrl-C / TERM / HUP** (exit 130 / 143 / 129) зупиняє запуск на Mac. Диспетчер надсилає `stop <run-id>`, Mac вбиває групу процесів задачі, прибирає, звільняє lock і записує exit. Диспетчер чекає на це до 30 с. **Смерть диспетчера** (навіть `kill -9`) теж зупиняє запуск: stdin ssh — це FIFO, єдиний кінець запису якого тримає диспетчер. Коли диспетчера не стає, entry на Mac бачить EOF і зупиняє запуск. Після `kill -9` у `/tmp` лишається тека `lk-remote-xcode.*`, її можна видалити.

### Коди виходу

| Exit | Значення |
|---|---|
| код задачі | задача відпрацювала; 0 — успіх |
| 130, 143, 129 | перервано на Linux-хості (INT, TERM, HUP); запуск на Mac зупинено |
| 1 | брудне дерево; коміт без `config/xcode-version`; `appstore` для коміту, чий `project.yml` сам називає `LIDARKA_INTERNAL`; push не вдався; немає придатного Mac (причина для кожного — у stderr); TestFlight-lock або номер білда недоступні; немає build-ключа |
| 2 | помилка використання, не задано жодного Mac, або `--sha` не є комітом цього репо; нічого не запускалось |
| 75 | Mac зайнятий іншим запуском або заблокований до втручання оператора (у лозі: «operator recovery needed») |
| 74 | задача відпрацювала, але прибирання на Mac не вдалося (у лозі видно, який шлях). Це не успіх, рядок в історію не пишеться |
| 71 | задачу не запущено: не вдалося прочитати boot session id або записати запис групи процесів. Нічого не чекаутилось |
| 70 | runner запуску помер (наступний runner фіналізував запуск), або процеси задачі не зупинились |
| 69 | за 60 с жоден runner не взяв запуск: на Mac немає залогіненої консольної сесії |
| 255 | ssh не вдався або з'єднання обірвалось. Якщо run id відомий, диспетчер один раз просить Mac зупинити запуск |

## Придатність і вибір

Mac придатний, якщо виконуються всі умови. Перша умова, що не виконалась, стає його причиною відмови:

| Причина | Перевірка |
|---|---|
| `unreachable` | SSH відповів на `probe` за 8 с і повідомив load average, кількість ядер і memory pressure |
| `xcode-mismatch` | `xcodebuild -version` точно збігається з `config/xcode-version` (зараз 27.2) |
| `toolchain` | на PATH Mac (Homebrew першим) є `xcodegen`, `node` і `bun` |
| `disk` | на томі `~/lk-build` вільно щонайменше 23 GiB (поріг 20 GiB + запас 3 GiB) |
| `locked` | build-lock (`~/lk-build/lock`) вільний, у черзі немає свіжого запуску, Mac не заблокований (`~/lk-build/blocked`) |
| `battery` | ноутбук (`lidarka.remote.laptops`) має бути від мережі. Будь-який Mac, що працює від батареї, відхиляється |
| `low-power` | у ноутбука Low Power Mode точно вимкнений. Будь-який Mac з увімкненим режимом відхиляється |

Серед придатних виграє Mac з найменшим очікуваним часом: медіана задачі з `history.tsv` × `max(1, load1/cores)` × 1.5, якщо memory pressure критичний. Якщо час рівний або історії ще немає, задачу бере перший придатний Mac у порядку `lidarka.remote.hosts`. Ставте настільний Mac першим, тоді ноутбук лишається вільним. `--host` пропускає вибір, але не перевірки.

## Тести на Mac

Кожна тестова ціль проходить на Mac **один раз**. Портативне ядро (`Packages/LidarkaCore`) Linux проганяє повністю (`scripts/swift-linux.sh test`), тож Mac бере на себе лише те, що Linux не може:

| Де | Що | Як |
|---|---|---|
| Linux | усе ядро: ScanCore, MeshCore, FusionCore (з важкими синтетичними сценами), DesignTokens, LidarkaMLEval | `scripts/swift-linux.sh test` |
| Mac, нативно | `LidarkaAITests`: Vision на Neural Engine. У симуляторі моделі Vision не працюють, тож у схемі цієї цілі немає | `swift test --package-path Packages/LidarkaAI` |
| Mac, симулятор | `LidarkaTests` (застосунок, з Metal-злиттям проти CPU-еталона), `LidarkaUITests` і легкі тести ядра на iOS | схема `Lidarka` |

**Важкі тести** — це синтетичні сцени FusionCore на секунди-хвилину кожна: очищення простору, вирізання предмета всіх розмірів, маски, дзеркала, маршрут «предмет чи простір», реплеї стрибків пози (і з паузою злиття), витяг поверхні з майже повного пулу під бюджет пам'яті. Сюди ж належить закриття для друку мільйона трикутників у MeshCore (`aMillionTrianglesClose`). Поріг — близько 10 с на Linux. Вони позначені `.tags(.heavy), .heavyRuns` (`Packages/LidarkaCore/Tests/FusionCoreTests/Heavy.swift` і копія в `MeshCoreTests/Heavy.swift`). `test.sh` передає симулятору `TEST_RUNNER_LIDARKA_SKIP_HEAVY=1`, і там вони стають `skipped`. На Linux змінної немає, тож вони йдуть завжди. Новий важкий тест позначайте так само.

**Vision.** `visionOnEverySize` за замовчуванням бере чотири сцени з десяти: чашку, вазу, диван і панораму перед диваном (маршрут у простір). Усі десять — з `LIDARKA_TEST_FULL=1`, тобто `run test --full`.

`run test --full` проганяє все, як раніше: важкі тести на симуляторі й усі сцени Vision. Варто запускати перед релізом і після змін у FusionCore, які Linux перевірив, а iOS — ні.

**Ліміт часу.** Mac спільний, тож зависання має валити тест, а не тримати чергу пів години. Сюїти застосунку, що чекають на асинхронний стан (черга обробки, бібліотека й сховище, зйомка, переглядач, лабораторія Object Capture, діагностика, StoreKit), мають `.timeLimit(.minutes(1))` на кожен тест. Ліміт лише скасовує задачу тесту, тож очікування в тесті мають на скасування реагувати: `ProcessingRunner.waitUntilSettled()` тоді скасовує задачу, на яку чекає, і повертається. Нова сюїта з `await` на стан — з тим самим трейтом.

| Запуск `run test` на build-Mac | До (v0.12.0) | Після (з потоками B і C, більше тестів) |
|---|---|---|
| `swift test` ядра на macOS | ~8 хв (FusionCore 469 с) | — (Linux, ~2 хв) |
| `swift test` LidarkaAI | 263 с, 10 сцен | 125 с, 4 сцени |
| `xcodebuild test`, схема | 1445 с, 843/843 | 516 с, 825/825 + 64 важкі `skipped` |
| Увесь запуск | **2261 с (~38 хв)** | **699 с (~12 хв)** |

Найповільніші сюїти тепер — Quick LiDAR застосунку на симуляторі (модель зйомки ~97 с, Metal проти CPU ~79 с, переобробка з сирих даних ~71 с, сума часу їхніх тестів): їх Linux не замінить. `test.sh` друкує десятку найповільніших після кожного запуску.

## На Mac

```mermaid
sequenceDiagram
  participant D as remote-xcode.sh (Linux)
  participant E as entry (forced command)
  participant Q as ~/lk-build/queue
  participant R as runner (LaunchAgent)
  D->>E: git-receive-pack → refs/lk-build/sha (pre-receive hook)
  D->>E: run job sha [N]
  E->>Q: id.job (75 якщо Mac зайнятий)
  Q-->>R: WatchPaths запускає runner
  R->>R: flock ~/lk-build/lock, задача в окремій групі процесів (після запису id.pgid і дозволу через pipe)
  R->>Q: id.log (наростає)
  E-->>D: лог стрімиться
  R->>R: finalize під lock, сигнали відкладено: група зупинена, прибирання, симулятор, prune
  R->>Q: id.exit, потім lock звільнено
  E-->>D: код виходу
```

| Шлях на Mac | Що це |
|---|---|
| `~/lk-build/bin/remote-xcode-entry.sh` | forced command build-ключа. Це **копія**, яку ставить інсталятор, і вона ніколи не запускається з коміту, що збирається |
| `~/lk-build/bin/remote-xcode-runner.sh` | runner, LaunchAgent `com.dutchakdev.lidarka.build` (WatchPaths на чергу, при завантаженні й кожні 5 хв) |
| `~/lk-build/lidarka` | постійний клон. Hook `pre-receive` приймає лише `refs/lk-build/<sha>`, що вказує на сам `<sha>`. Видалення ref заборонені; зберігаються 10 найновіших ref |
| `~/lk-build/queue/` | `<id>.job` → `<id>.run`, `<id>.log`, `<id>.exit`, а також службові `<id>.pgid`, `<id>.stop`, `<id>.cleanup`. Файли, старші за 14 днів, видаляються |
| `~/lk-build/screens/<run-id>/` | PNG задачі `screens` (0700, справжні каталоги; symlink відхиляє задачу й fetch). Entry віддає їх лише після `<id>.exit`. Зберігаються 3 найновіші запуски |
| `~/lk-build/lock`, `~/lk-build/blocked` | build-lock і причина блокування |
| `~/lk-build/DerivedData` | DerivedData задач. Видаляється після кожного запуску; symlink тут відхиляє задачу |
| `~/lk-build/runner.out` | власний stdout/stderr runner-а |

**Задача** запускається так: `git checkout --force --detach <sha>`, потім `git clean -ffd`. Ігноровані файли лишаються: логи `build/ci/` і кеш SwiftPM `build/ci/swiftpm`. Далі виконується скрипт задачі.

**Finalize** (під lock, сигнали відкладено):
- зупиняє й перевіряє, що від групи процесів задачі нічого не лишилось;
- прибирає:
  - згенеровані `Lidarka.xcodeproj` і `App/Info.plist`;
  - `build/ci/DerivedData`, `build/testflight/*/DerivedData` і `*.xcarchive`, а також `.ipa` перевірки (`build/testflight/check-*/export`, `unpacked`);
  - `test-*.xcresult`, крім 5 найновіших, і `screens-*.xcresult`, крім 4 найновіших (два запуски);
  - `~/lk-build/DerivedData`;
- вимикає симулятори «LK iPhone 18 Pro Max» і «LK iPad Pro 13-inch», якщо задача лишила їх запущеними (на Mac з малою пам'яттю вони заважають наступним задачам);
- prune: файли черги, старші за 14 днів; запуски в `~/lk-build/screens`, крім 3 найновіших; build-refs, крім 10 найновіших;
- записує exit.

**Ніколи** не чіпає `~/Library/Developer/Xcode` і будь-що поза `~/lk-build`, тож Mac можна ділити з іншими проєктами. Кожен шлях видаляється лише тоді, коли його фізичний каталог лежить усередині кореня (клону або `~/lk-build`). Symlink видаляється сам, а не те, на що він вказує.

**Залишки** після падіння runner-а розбирає наступний запуск runner-а ще до будь-якого чекауту. Запис групи процесів `<id>.pgid` зберігає pgid і `kern.bootsessionuuid`. Залежно від стану групи:
- **gone** (інший boot, у групі немає живих процесів, або групу вже очолює інший процес): запис видаляється;
- **ours** (той самий boot, групу очолює `remote-xcode-runner.sh --job <id>`): групу зупиняють і перевіряють;
- **uncertain**: групі не надсилається жодного сигналу, Mac **блокується**. Probe показує `locked`, entry відповідає 75 з причиною.

Оператор у разі блокування:
1. завершує ту групу процесів;
2. видаляє `~/lk-build/queue/<id>.pgid`;
3. виконує `launchctl kickstart gui/$(id -u)/com.dutchakdev.lidarka.build`. Блок зніметься, коли більше нічого не блокує.

### Замки (без Perl)

- **Linux-хост:** `flock -n 8` з util-linux. `flock(1)` ставить lock на дескриптор 8 shell-а, тож lock лишається за відкритим файлом і після виходу `flock`.
- **Mac:** `flock(2)` з libc через Bun FFI (`/opt/homebrew/bin/bun`), на успадкованому дескрипторі. Runner тримає `LOCK_EX` на дескрипторі 9. Entry перевіряє lock спільним неблокуючим `LOCK_SH|LOCK_NB` на власному дескрипторі, який закривається разом із bun.

Lock належить open file description, а не процесу-помічнику. Тому він тримається, поки shell тримає дескриптор, а другий претендент отримує відмову. Інсталятор перевіряє це самотестом. Якщо перевірку неможливо виконати (немає bun), lock вважається зайнятим.

## Перше встановлення на Mac

**Передумови на Mac** (один раз):
- Xcode рівно з `config/xcode-version`, вибраний через `xcode-select`, ліцензія прийнята.
- `brew install xcodegen node oven-sh/bun/bun`.
- **Автоматичний вхід** користувача: агент живе в консольній сесії, без неї запуск завершиться з кодом 69.
- **Віддалений вхід** (System Settings › General › Sharing › Remote Login) і SSH-аліас для Mac у `~/.ssh/config` Linux-хоста (`Host build-mac`, `HostName …`, `User …`). Як Linux-хост бачить Mac — локальна мережа, VPN чи mesh-мережа — справа вашої інфраструктури.
- **sshd keepalive** (`ClientAliveInterval 15`, `ClientAliveCountMax 4`), щоб Mac за хвилину закривав мертве з'єднання й зупиняв запуск. Перевірка: `sudo sshd -T | grep -i clientalive`.
- Для TestFlight: `~/.appstoreconnect/lidarka.env` (режим 600) з `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_PATH` і `.p8`-файл за цим шляхом.

**На Linux-хості** згенеруйте build-ключ, якщо його ще немає:

```sh
ssh-keygen -t ed25519 -N '' -C "lidarka-build@$(hostname)" -f ~/.ssh/lk_build_ed25519
```

**Встановіть Mac-частину** зі закоміченого HEAD. Команда використовує ваш звичайний SSH-доступ до Mac, не build-ключ:

```sh
git archive --add-file="$HOME/.ssh/lk_build_ed25519.pub" HEAD scripts/remote-xcode |
  ssh build-mac 'd="$(mktemp -d)" && tar -xf - -C "$d" &&
    bash "$d/scripts/remote-xcode/remote-xcode-install.sh" --authorize "$d/lk_build_ed25519.pub"; rc=$?;
    rm -rf "$d"; exit $rc'
```

Інсталятор:
1. перевіряє lock через bun (самотест);
2. копіює entry і runner у `~/lk-build/bin`;
3. створює чергу, `~/lk-build/screens`, клон і hook;
4. пише й завантажує LaunchAgent у `gui/<uid>`;
5. з `--authorize` робить копію `~/.ssh/authorized_keys` (`authorized_keys.bak-<UTC>`) і **дописує** рядок build-ключа. Наявні рядки не змінюються. Повторний запуск нічого не дублює. Якщо цей ключ уже є з іншими опціями, інсталятор зупиняється.

Формат рядка:

```
command="/Users/<you>/lk-build/bin/remote-xcode-entry.sh",restrict ssh-ed25519 AAAA… lidarka-build@<dev-host>
```

Без `--authorize` інсталятор лише друкує, який рядок треба додати. Цю ж команду запускайте повторно після кожної зміни `remote-xcode-entry.sh` чи `remote-xcode-runner.sh`: Mac виконує лише встановлені копії.

**Перевірка:** додайте Mac у `git config lidarka.remote.hosts` (див. [вище](#які-mac-git-config-клону)); тоді `bash scripts/remote-xcode/remote-xcode.sh probe` має показати Mac `reachable: true`, і `choose build` має його назвати. Ноутбук без цього ключа просто виходить `unreachable`.

## Перший TestFlight-білд

1. **Запис в App Store Connect** (робить власник): Apps → + → New App, платформа iOS, Name `Lidarka`, Bundle ID `com.dutchakdev.lidarka`, SKU, наприклад `lidarka`. Поки запису немає, `testflight.sh` зупиняється з повідомленням «create the App Store Connect app record for com.dutchakdev.lidarka first». Нічого не збирається й не завантажується.
2. **Bundle ID.** Архів з `-allowProvisioningUpdates` (так архівує `testflight.sh`) сам реєструє bundle id, якщо його немає. Але форма New App пропонує лише вже зареєстровані ID, а `testflight.sh` перевіряє запис **до** архіву. Тому, якщо `com.dutchakdev.lidarka` немає у списку, зареєструйте його вручну: developer.apple.com → Certificates, Identifiers & Profiles → Identifiers → + → App IDs → App, Explicit `com.dutchakdev.lidarka`.
3. **Ключ API** повинен мати роль Admin: інакше хмарні дистрибутивні сертифікати недоступні (403, «Cloud signing permission error»).
4. Запуск: `bash scripts/remote-xcode/remote-xcode.sh run testflight`. Скрипт резервує номер, архівує (Release) з версією з `VERSION`, перевіряє архів (bundle id, версію, номер, `ITSAppUsesNonExemptEncryption=false`, іконку), завантажує й чекає стану VALID до 1 год. Короткі збої мережі чи ASC (`fetch failed`, HTTP 429/5xx) очікування переживає: до 10 повторів через 30 с. Якщо очікування все ж упало після «Upload succeeded», білд уже в ASC. Перезбирати не треба: дочекайтесь VALID у TestFlight і поставте тег руками (`git tag -a build/<N> -m "TestFlight <версія> (<N>)" <коміт>`). Після VALID диспетчер ставить тег `build/<N>`. Новий реліз (версію, changelog, тег `vX.Y.Z`) робить `release.sh --testflight` ([релізи й версії](releasing.md)). Тестерів і групу internal testing налаштовуйте в App Store Connect самі: скрипт їх не чіпає й нічого не подає на рев'ю.

## Якщо щось не так

| Симптом | Що робити |
|---|---|
| `no build Macs configured` | `git config lidarka.remote.hosts "<ssh-аліас> …"` у цьому клоні (див. [вище](#які-mac-git-config-клону)) |
| `build-mac: unreachable` | `ssh -i ~/.ssh/lk_build_ed25519 -o IdentitiesOnly=yes build-mac probe`. Exit 255 означає, що ключ не авторизований, Mac спить або недоступний у мережі. Exit 1 означає, що entry не прочитав load / cores / memory pressure |
| `xcode-mismatch` | на Mac: `xcodebuild -version`, `xcode-select -p`. Пін задає `config/xcode-version` коміту |
| `toolchain (missing: …)` | на Mac: `brew install xcodegen node oven-sh/bun/bun` |
| `locked` надовго | на Mac: `cat ~/lk-build/blocked` (причина блокування); `ls -t ~/lk-build/queue \| head`; дії оператора описані в розділі «Залишки» вище |
| exit 69 | немає консольної сесії: увімкніть автоматичний вхід. Стан агента: `launchctl print gui/$(id -u)/com.dutchakdev.lidarka.build` |
| exit 74 | лог запуску називає шлях, який не вдалося прибрати (symlink чи права) |
| runner мовчить | `~/lk-build/runner.out` на Mac |
| підозра на зіпсований кеш SwiftPM | коли нічого не запущено: `rm -rf ~/lk-build/lidarka/build/ci/swiftpm` на Mac |
| диспетчер убито, запуск висить | `bash scripts/remote-xcode/remote-xcode.sh stop build-mac <run-id>`. Run id є в рядку `remote-xcode: run <id>:` логу |
| скріншоти не прийшли | `bash scripts/remote-xcode/remote-xcode.sh fetch build-mac <run-id>`. Exit 1 і «has not ended» — запуск ще йде; «left no screenshots» — задача не дійшла до тестів (див. лог) |

**Видалення з Mac:**
1. `launchctl bootout gui/$(id -u)/com.dutchakdev.lidarka.build`;
2. `rm ~/Library/LaunchAgents/com.dutchakdev.lidarka.build.plist`;
3. `rm -rf ~/lk-build`;
4. рядок `lidarka-build@…` в `~/.ssh/authorized_keys` прибрати вручну.

**Межа довіри.** Відправити коміт на збірку означає виконати код цього коміту (скрипти `scripts/ci/*`) від імені консольного користувача Mac. Цей користувач має доступ до ключа App Store Connect. Тож build-ключ довірений рівно настільки, наскільки Linux-хост і коміти, які він відправляє.

## Чому так

- **Окреме все:** корінь `~/lk-build`, label `com.dutchakdev.lidarka.build`, refs `refs/lk-build/*`, ключ `lk_build_ed25519`, стан `~/.lk-build`. Mac можна ділити з іншими проєктами: збірки конкурують лише за CPU і пам'ять, а вибір хоста враховує load і memory pressure.
- **Замки без Perl:** `flock(1)` на Linux-хості, Bun FFI `flock(2)` на Mac. Entry перевіряє lock раз на секунду (дві перевірки поспіль = runner помер), бо кожна перевірка запускає bun.
- **Пін Xcode** береться з `config/xcode-version` коміту, а не з константи. Probe додатково повідомляє `xcodegen` / `node` / `bun` (причина `toolchain`).
- **Хости** — у git config клону, не в коді. Правила батареї / Low Power діють для ноутбуків з `lidarka.remote.laptops`, а також для будь-якого Mac, що сам повідомляє про батарею чи Low Power.
- **`authorized_keys`:** `restrict` (суворіше за перелік `no-*`, включно з `no-user-rc`). Інсталятор сам дописує рядок (`--authorize`) з резервною копією.
- **Попередження «не на origin»** з'являється лише тоді, коли remote `origin` існує.
