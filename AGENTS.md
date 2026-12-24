# AGENTS.md — Opened chat

Память проекта для будущих сессий. Читай это первым, чтобы не тратить токены на повторное исследование.

## Состояние 0.9.70 (81)

- Пункт «О приложении» в настройках всех движков открывает единую компактную страницу: фирменный `AppBackdrop` как на главной (не отдельная тема), акцентный знак, фактическая версия, три карточки с тонкими двухцветными контурами, краткое описание функций, ссылка на исходники. RU/EN/UK; прокрутка только при нехватке места или увеличенном размере текста.

- Единое нативное подменю «Сортировка» в главном `…` всех движков: последние активные, новые, старые и по названию с иконками и галочкой; отдельный фильтр закреплённых. Выбор сохраняется отдельно по профилю, закреплённые остаются вверху и поддерживаются также в OpenCode. Пустой фильтр показывает кнопку сброса; сортировка не меняет объём удаления всех чатов, swipe удаляет только выбранную видимую строку.

- Единые метаданные интеграций: название только в заголовке, адрес отдельной строкой с сокращением посередине, ниже хештеги фактических возможностей. API-ключ — #api, API-токен (GitHub/Codemagic/Cloudflare) — #api/token; локальные инструменты и нативные плагины без подтверждённой авторизации не получают выдуманных тегов. Для RU/EN/UK локализуются функциональные теги, общие технические остаются одинаковыми.

- Конструктор MCP-карточек для всех движков: `opened_list_actions({service:"mcp"})` возвращает описание и примеры `opened-mcp-card` только по запросу. Нативные карточки в общем чате: результат с текстом/строками либо форма с текстовым, числовым полем, переключателем, выбором вариантов и видимыми фиксированными JSON-параметрами. Пользователь проверяет имя инструмента, источник и все аргументы, подтверждает; агент получает структурированный ответ (или черновик, если чат занят), сверяет с актуальной схемой и действительно вызывает инструмент через штатный доступ. Карточка сама ничего не исполняет, не принимает секреты и не подтверждает выполненный вызов.

- Долговременная память интеграций теперь короткая: агент получает только указатель, не полный каталог. opened_list_actions по категории или сервису выдаёт названия, состояние, команды и маркеры. opened_custom по запросу читает сохранённые рецепты, выполняет одобренные API GET, POST только по отдельному подтверждению, и обнаруживает/вызывает управляемые remote HTTPS MCP.
- Карточки запроса API-ключа, сохранения/изменения/удаления команды и подключения MCP. Ключ вводится в SecureField и не входит в чат, отправляется только фиксированному согласованному HTTPS-хосту; агент получает фактический статус без значения ключа. После сохранения отправляется короткое уведомление. Команды/алиасы/MCP хранятся на сервере между чатами. MCP в каждом движке, GPT-плагины отдельно только в Codex; подсказка «Попросите агента подключить MCP-инструмент», отдельная память и управление.

- Категория «Веб-поиск и браузер», Steel с ключом проекта и обычной карточкой предложения подключения. Реальные облачные сессии через Steel Commands API: навигация, снимок accessibility дерева, клики, ввод, клавиши, прокрутка, вкладки и завершение. Gateway Codex — динамический инструмент; Claude — ограниченный MCP; Hermes — узкий локальный мост в явно разрешённой нативной оболочке; OpenCode — локальный MCP. Ключ остаётся на сервере, просмотр только через приватный view-only URL/официальный Steel dashboard, в истории только ID и метаданные. Сессия максимум 5 минут, без автокапч/прокси, нет активного тестирования платного API. После обновления сервера для Codex начните новый чат. Нативные инструменты и UI ещё требуют проверки после команды «Пуш».

- Свайп вниз в настройках или на странице подключения обновляет качество активного сервера, в основных настройках также безопасно перепроверяет прямые адреса остальных подключений. Оставлен только read-only статус, отдельных кнопок пинга нет; невыбранные спящие прокси не будятся.

- У невыбранных серверов убрана отдельная кнопка ручного пинга и её подтверждение. В строке остались осциллограф, последнее измерение и стрелка переключения; ручная кнопка в активном подключении тоже удалена. Спящие прокси не пробуждаются фоновыми запросами.

- На странице подключения всех движков можно переименовать текущий сервер через строку с карандашом. Меняется только отображаемое имя сохранённого UUID профиля, без переподключения, изменения ключей, рабочих папок, чатов и логов.

- Поиск моделей/провайдеров во всех движках и каталог интеграций используют фирменное поле без непрозрачной системной плашки. Поиск по имени, ID, wire model OpenCode и нескольким словам с нормализацией регистра/разделителей; счётчики провайдера остаются общими, видимость моделей не меняется. В интеграциях ищутся реальные отображаемые названия и сервисы.

- Выход списка чатов после подключения в стиле референса Live Photo: краткий эффект печати единой стеклянной карточки из верхней безопасной области под Dynamic Island, раскрытие сверху вниз и расширение до измеренной позиции реального списка. Затем проявляются нативные строки с прежними действиями; не переигрывается при возврате из чата, соблюдается Reduce Motion. Без имитации или управления системным островом.

- Нижняя нативная панель закреплена за корневым списком чатов, скрывается только на экранах навигационных назначений. При возврате нет переключения видимости по запоздалому изменению пути; Codex/Claude/Hermes откладывают обновление списка до окончания обычной анимации возврата, отменяя при повторном входе. Нативные жесты сохранены; визуальная проверка на устройстве ещё нужна.

- Новые ответы и основной текст карточек печатаются по словам из реальных серверных обновлений; скорость адаптируется к объёму порции. История не переигрывается, VoiceOver/Reduce Motion показывают текст сразу, подтверждения действий/голос получают полный текст. Ручной жест прокрутки вверх прекращает авто-follow до возврата к низу или кнопки вниз.
- Шапка главной: кнопка нового чата и компактный прежний Opened Chat/«на базе» слева; имя выбранного движка между ними и меню моделей/«…». Убран поиск чатов и крупный дублирующий заголовок, карточка проекта/загрузки сразу под шапкой.
- Три вкладки для всех четырёх движков: Чаты, Workspace, Настройки. Workspace содержит верхний переключатель Файлы/Терминал, два смонтированных NavigationStack сохраняют состояние редактора, папки и текущие терминальные задачи.
- Корень сервера, папка проектов и абсолютный путь видны в файловом меню даже со старым шлюзом. Для выхода за проект требуется подтверждение владельца. Подписанный запрос статуса перед открытием проверяет `fullServerBrowsing`; если устаревший сервер не сообщает возможность, показывается точная команда `-- restart` с копированием. Обычный запуск может оставить старый процесс. Права Unix, ограничения приватных папок и агентская песочница не обходятся. OpenCode также подтверждает ручное расширение доступа.
- Каталог GPT разделяет установленные пакеты, приложения аккаунта и реально обнаруженные MCP-инструменты. Нативные app/list, app/installed и mcpServerStatus/list; локальный установленный пакет имеет приоритет перед удалённой записью. Авторизацию отдельного пользовательского API не смешиваем с основным аккаунтом ChatGPT. Установка пакета только после явного подтверждения, ограничения interstitial сохраняются.
- Новый основной чат Codex может проверять нативные возможности через read-only opened_native_plugins. Не обещает доступ только по наличию навыка или записи в каталоге. Если CLI старый, есть явная опция OPENED_CODEX_UPDATE=1 с restart, обновление только управляемого npm CLI. Реальная привязка Gmail требует авторизации в соответствующем аккаунте и поддерживаемого инструмента.
- Логи выбирают сохранённые профили по UUID (включая OpenCode • 2), имя берётся из реестра. Отдельные кольца 125 записей, очистка выбранного профиля, старые записи без привязки остаются в общем списке; удалённые/неактивные серверы не пробуждаются для логов. Экспорт без произвольных имён профилей и UUID.
- Серверные тесты: 40 Node, подписанная проверка корня и сохранения pairing после restart, пять сценариев установщика. Проверки Swift через CI. Реальный iPhone и подключённый Gmail ещё не проверены.

## Состояние 0.9.69 (80)

- Настройки разделяют выбранный движок и отдельную карточку с добавлением/остальными профилями. Измерения сохраняются с временем проверки; одноразовая фоновая проверка только для прямых локальных адресов при открытых настройках, для прокси явная проверка с предупреждением о пробуждении. `/presence` не запускает Codex worker. Не утверждаем, что спящий Docker можно проверить без пробуждения.
- На главной: компактный бренд в шапке, имя движка отдельным заголовком, состояние запуска на месте проекта, плавное появление списка из верхней части экрана (не управление физическим Dynamic Island).
- Первое сообщение Codex показывается оптимистично и сверяется с серверной историей. Короткий диалог прижат к верху, длинный следует за концом только при сохранённом режиме follow. Название из нативного осмысленного заголовка либо структурированной метки первого успешного ответа, без отдельного модельного запроса; ошибочный первый ответ оставляет «Новый чат».
- Codex: несколько одновременно включённых провайдеров, независимые ключи/истории/worker на профиль, выбор при создании чата, существующий чат привязан к своему провайдеру, миграция старого профиля. Пустой или удалённый провайдер не подменяется другим.
- Gateway: выход в файловом браузере и прямом ручном терминале за корень workspace после явного подтверждения. ОС-права и ограничения приватных папок/других пользователей сохраняются; песочница агента не изменена.
- XIP: подтверждение прямо в карточке после выбора, security-scoped URL, подготовка iCloud, проверка XAR, версионные имена, чанки 4 МиБ. Swift runtime восстанавливает известные недостающие зависимости из подписанного APT без sudo; при невозможности сообщает конкретную библиотеку. После обновления IPA обязательно обновить/перезапустить серверы по прежней команде запуска.
- В CI добавлены проверки заголовков и обновлены проверки прокрутки. Реальная iPhone-анимация и многогигабайтный импорт требуют проверки на устройстве.

## Состояние 0.9.68 (79)

- В настройках общая карточка подключения и список именованных движков с отдельными учётными данными в Keychain. Поддерживаются несколько серверов одного типа; безопасное наследование старых настроек активного профиля, отдельные локальные области новых профилей. При смене движка/уходе приложения отменяются клиентские сетевые запросы, а не выполняющиеся на сервере задания. Нет фонового опроса неактивных серверов.
- На главной странице компактный Opened Chat / powered by (локализовано), ниже имя движка; виден реальный этап пробуждения, при ошибке повторное подключение. Верхнее меню Codemagic и GitHub единообразно, сборка Codemagic зависит от корректной привязки репозитория.
- Вход в чат: нативный якорь iOS 18+ вместо повторных коррекций прокрутки; старые iOS используют коалесцирование. История процессов сохраняется серийно в фоне; черновики и история сборок изолированы по профилям. Акцентная палитра через environment revision обновляет цвета без сброса вкладок.
- Карточки интеграций получили статические разноцветные блики без живого blur; из xtool можно импортировать собственный Xcode.xip с подтверждением, ограниченными чанками, прогрессом и проверкой размера/SHA-256. Архив не перезаписывается; установка SDK отдельно. Для Xcode.app или darwin.xtoolsdk нужен серверный каталог.
- GPT-плагины только в Codex: установленный список и официальный веб-каталог. OpenCode показывает свои инструменты MCP. В каталоге агента описаны интеграции до подключения, с учётом движка; не обещаем веб-установку серверных компонентов.
- Для новых RPC обновить сервер через команду запуска. В CI добавлены тесты профилей и политики прокрутки; реальную плавность проверять на iPhone.

## Состояние 0.9.48

- **Скролл к реальному якорю.** `ChatScrollState.scrollToBottom` больше не
  использует `contentSize.height - 1`: `ChatBottomAnchor` (`UIViewRepresentable`
  1 pt в конце ленты, `.id("chat-bottom")`) сообщает свой реальный frame через
  `attachBottomAnchor`, и `scrollRectToVisible` идёт к нему. `clampToContent`
  удалён. `ChatContentHeightKey` (preference по высоте VStack) ловит рост
  карточек/Activity без изменения числа сообщений и прижимает ленту к низу,
  если читатель внизу. `onAppear`/смена чата/кнопка «вниз» используют тот же
  путь; `ScrollViewProxy` остаётся fallback до нахождения `UIScrollView`.
- **Экран акцента.** `AccentColorView` переписан: `roleRow` — два вертикальных
  переключаемых сегмента «Основной» / «Дополнительный» с цветными кружками и
  галочкой; у выбранного «Дополнительного» тумблер
  `opencode.accent.secondary.enabled` (в `ThemeStore.secondaryEnabled`,
  входит в MEGA-бэкап как `accentSecondaryEnabled`). При выключении
  `ThemeStore.secondary` возвращает `accent` (сплошной цвет вместо градиента).
  На сегментах и плитках нет `ColorPicker`; свой цвет выбирается в
  `CustomColorSheet` из ячейки «Свой цвет» рядом с палитрами.
  `paletteButton` даёт всем ячейкам одинаковые 54 pt, `listRowBackground`
  сетки прозрачный.
- **«Думаю…».** `AppTheme.working`/`workingWarm` теперь алиасы `accent` и
  `accentSecondary`; `ThinkingGlyph`, `WorkingBubble`, `ProcessPill`,
  `ProcessSummaryView`, голосовой экран и градиенты иконок Exa/API следуют
  теме.
- **Ошибки отмены.** В `AppStore` все `errorMessage = error.localizedDescription`
  заменены на `reportError(error)` (28 мест) + проверки в `loadCatalog` /
  `refreshCatalog`: `CancellationError`, `URLError.cancelled` и
  `NSURLErrorCancelled` игнорируются, `loadMessages` при отмене не идёт дальше
  к permissions/questions. Это убирает случайные глобальные алерты «Ошибка»
  при уходе с экрана/отмене `.task`.
- `project.yml`: 0.9.48, build 59. User-Agent — `OpenedChat/0.9.48`.
- Проверка: только Codemagic; на устройстве — вход в чат без дёрганья,
  кнопка «вниз», чат с Codemagic/Activity-карточкой, экран акцента с
  выключенным вторым цветом, цвет «Думаю…», отсутствие случайных алертов.

## Состояние 0.9.47

- **Длинные сообщения клиента.** `MessageBubble` сворачивает пользовательский
  текст длиннее 1200 символов: показывает первые ~700 символов до последнего
  пробела и кнопку «Показать полностью» / «Свернуть» (`@State expanded`).
  Ответы ассистента не сворачиваются, чтобы не ломать печать и выделение.
- **Конец ленты.** `ChatScrollState` получил `scrollToBottom(animated:)` через
  `UIScrollView.scrollRectToVisible` (прямоугольник 1×1 в конце `contentSize`)
  и `clampToContent()`: UIKit сам ограничивает цель, поэтому лента не уходит
  ниже содержимого. Кнопка «вниз», `onAppear` и смена чата используют этот
  путь, затем через 0.55–0.6 с вызывается `clampToContent()`. Если
  `UIScrollView` ещё не найден, остаётся прежний `ScrollViewProxy` к
  `chat-bottom`. `onChange(messages.count)` тоже прижимается к концу.
- **Ошибки.** Пузырь `message.isError` снова `RoundedRectangle` 20 +
  `.ultraThinMaterial` + оранжевый градиент (0.30→0.16), кромка
  `orange 0.36` и тень `orange 0.18`. Liquid Glass в ошибки не возвращался:
  material дешевле при прокрутке.
- **Карточки сборок по месту.** У `CodemagicBuildRecord` и
  `GitHubWorkflowRunRecord` появился `messageID` (Codable, старые записи
  читаются через `var messageID: String? = nil`). `CodemagicStartBuildCard` и
  `GitHubWorkflowActionCard` принимают id сообщения и передают его в
  `startBuild`/`runWorkflow`; `ChatView.messageRowBody` рисует записи с этим id
  под ответом. Записи без `messageID` (запуск из меню и история до 0.9.47)
  по-прежнему идут в ленту/внизу. Блок «События клиента» из
  `ProcessSummaryView` удалён: история запусков теперь в самом сообщении.
  `messageID` входит в MEGA-бэкап Codemagic/GitHub.
- **Git-счётчик убран.** `GitStatusBar` больше не принимает `directory`,
  `AppStore.gitWorkingChanges` и `git status --porcelain` удалены. Полоса
  показывает файлы и ветку; в `GitHubRepoView` убран бейдж «N изменений»
  (это были открытые PR, а не локальные правки).
- **Экран акцента.** «Первый цвет» (акценты) и «Второй цвет» (градиент) —
  две плитки в `HStack`, слева и справа, каждая с `ColorPicker` без подписи и
  подписью снизу. «Свой цвет» в `LazyVGrid` получил `minHeight: 52`, как у
  пресетов.
- `project.yml`: 0.9.47, build 58. User-Agent — `OpenedChat/0.9.47`.
- Проверка: только Codemagic; на устройстве — сворачивание длинного текста,
  вход в чат и кнопка «вниз», вид ошибок, карточки под сообщением и экран
  акцента.

## Состояние 0.9.46

- **tryjuice.ai.** `Sources/Network/JuiceClient.swift`: `GET /me`
  (`api_key.name/prefix`, `limits.max_active_jobs`), `POST /generations`
  (`prompt`, `count: 1`, `wait: "completed"`, `wait_timeout_ms: 60000`,
  `Idempotency-Key` = id карточки), `GET /generations/{id}`,
  `GET /generations/{id}/html`, `POST /generations/{id}/share`. База —
  `https://api.tryjuice.ai/v1`, авторизация `Bearer ms_live_…`, ошибки
  `{error:{code,message}}`. Статусы: `pending → processing → completed |
  failed | canceled | deleted`; дизайн идёт 1–3 минуты.
- **Хранение.** Ключ — Keychain `juice.api.key` (`JuiceCredentials`), аккаунт и
  лимит — UserDefaults `juice.account.name`, `juice.key.prefix`,
  `juice.max.jobs`, флаг `AppStore.juiceConnected`. MEGA-бэкап — блок `juice`
  (`key/account/prefix/maxJobs`); `AppStore.connectJuice/verifyJuice/
  disconnectJuice/syncJuiceInstructions`.
- **Работа из чата.** Маркер `[[juice: prompt]]` в `AgentActionMarker`
  (`juiceRequests/containsJuice/stripping`). `JuiceStore` (`@MainActor`)
  держит задания в UserDefaults `juice.jobs.v1` по id `message.id-juice-N`,
  чтобы карточка пережила закрытие чата/приложения; `run` создаёт генерацию,
  опрашивает `GET /generations/{id}` каждые 4 с, `retry` перезапускает,
  `html` кеширует HTML в `Caches/JuiceDesigns/<gen>.html`, `share` создаёт
  публичную ссылку. `JuiceDesignCard` показывает статус, превью в `WKWebView`,
  кнопки «Открыть» и «Ссылка»; `ChatView` рендерит карточки после ответа.
- **Инструкция агенту.** Ключ `design-generation` (при подключённом Juice):
  один маркер на дизайн, подробное описание экрана/разделов/русского UI/стиля,
  не вставлять HTML в чат, не утверждать, что дизайн создал агент, не
  использовать маркер без прямой просьбы. Ключ не передаётся агенту.
- **Экран акцента.** `AccentColorView`: «Первый цвет» и «Второй цвет» над
  секцией «Готовая палитра»; пресеты в `LazyVGrid` 2 колонки, «Свой цвет» —
  восьмая ячейка (нижняя правая после «Графита») и открывает
  `CustomColorSheet`; подпись плитки — «Акцент».
- `project.yml`: 0.9.46, build 57. User-Agent — `OpenedChat/0.9.46`.
- **CI.** Codemagic закреплён на `xcode: 26.2` (в декабре 2026 `latest` =
  Xcode 27.2), добавлен шаг `xcodebuild -version`. GitHub Actions переведён на
  `macos-15` с явным выбором `Xcode_26*.app` (образ содержит iOS 26 SDK), но
  macOS-раннеры упираются в биллинг аккаунта: «recent account payments have
  failed or your spending limit needs to be increased». Ключевой путь
  `\.key` по элементу словаря (`filter` → tuple) не компилируется — заменён
  на `.map { $0.key }`. В Xcode 26 `UIApplication.shared.open(_:)` — `async`:
  в `JuiceDesignCard.shareLink()` нужен `await` (без него сборка падает на
  `expression is 'async' but is not marked with 'await'`).
- **Динамические интеграции (идея).** Отдельный экран не нужен для каждого
  REST-сервиса, если добавить манифест (имя, иконка, base URL, тип auth,
  шаблон запроса, JSON-пути ответа) и один `GenericHTTPClient`. Агент сможет
  генерировать такой JSON и иконку; OAuth, multipart, стриминг и вебхуки
  всё равно требуют встроенных адаптеров. MCP-интеграции агент уже может
  подключать на сервере через `opencode.json` без пересборки приложения.

## Состояние 0.9.45

- **Второй цвет градиента.** `ThemeStore` получил `secondaryHex`
  (UserDefaults `opencode.accent.secondary`), `secondary` и `setSecondary/
  resetSecondary`. Если второй цвет не задан, берётся `preset.bright`. Смена
  пресета сбрасывает второй цвет к паре палитры. `AppTheme.accentSecondary`,
  `AppTheme.userBubbleGradient` и `AppTheme.actionGradient` (оба цвета) — в
  `Theme.swift`. Градиент используется в пузыре клиента (`MessageBubble`,
  `OutgoingBubble`), кнопке отправки/голоса, бренд-знаках, `AppBackdrop` и
  превью `AccentColorView`. Второй цвет входит в MEGA-бэкап (`accentSecondary`).
- **Почему настройки закрывались.** `.id(theme.accentID)` на всём `TabView`
  пересоздавал `SettingsView` и его `NavigationStack`. Теперь `.id` нет;
  `ThemeStore.revision` (дебаунс 0.28 с) применяется только к вкладкам «Чаты»,
  «Модели», «Файлы», «Терминал». «Настройки» живут без пересоздания, поэтому
  экран акцента остаётся открытым; `AppBackdrop` сам наблюдает `ThemeStore`.
- **Путь чатов.** `AppRouter.chatsPath: [ProjectRoute]` — `ChatsView` держит
  навигацию там, поэтому пересборка вкладки после смены акцента не закрывает
  открытый чат.
- **Git-счётчик.** `AppStore.gitWorkingChanges(directory:)` запускает
  `git status --porcelain=v1 -uall` через `/api/shell`, опрашивает статус и
  вывод (до 10 с), считает непустые строки и удаляет shell. `GitStatusBar`
  принимает `directory` и показывает локальные изменения; при ошибке/не
  git-репозитории падает обратно на число открытых PR. Чтобы не тормозить
  панель, summary GitHub загружается раньше, счётчик — после.
- **Без дублей.** `sessionChips` удалены из `ChatsView`: они повторяли тот же
  список сессий.
- **Иконка.** Промежуток кольца (эллипс, центр ~(516, 473), внешние радиусы
  203.5×189, толщина 42) заполнен синтезированной дугой с линейной моделью
  цвета кольца; все 9 PNG перегенерированы без альфы.
- `project.yml`: 0.9.45, build 56. User-Agent — `OpenedChat/0.9.45`.

## Состояние 0.9.44

- **Направление Juice-1.** Дизайн получен через платформу tryjuice.ai (модель
  Juice-1, `POST /v1/generations`, HTML лежит вне репозитория в
  `../.juice/`). Ключ не хранится в проекте. Направление: ink `#0A0A0B` /
  тёплая бумага, янтарный акцент `#FF7A18 → #FFA23A`, стеклянные капсулы,
  моно-микроподписи, тёплое свечение и сетка 24pt.
- **Токены.** `Sources/Theme/Theme.swift`: `ink/paper/amberStart/amberEnd/mint/
  coral`, динамические `chatBackground/cardBackground/glassTint/glassStroke/
  controlFill`, `AppTheme.actionGradient`, шрифтовые хелперы `AppFont.ui/mono/
  micro`. Пресет «Янтарь» (`amber`) добавлен первым и стал дефолтом; сохранённый
  выбор пользователя не перетирается.
- **Фон.** `AppBackdrop` в `Sources/Views/GlassChrome.swift`: базовый цвет,
  три янтарных радиальных свечения и Canvas-сетка. Подключён в чате, списке
  чатов, «Моделях», «Файлах» и «Настройках»; у списков
  `.scrollContentBackground(.hidden)`.
- **Чат.** `ChatView.topBar` — стеклянная капсула с круглой кнопкой назад,
  названием, моно-подписью модели с зелёной точкой и кнопкой меню. Пузырь
  пользователя — `JuiceBubbleShape` (радиус 20, хвост 6) с янтарным тинтом;
  ассистент без пузыря, с подписью `opencode / <model>`. Композер — капсула
  28, кнопка отправки — `actionGradient` с янтарной тенью. `ShellBubble` и
  `RunningShellBubble` переведены на `JuiceCardBackground`, моно-строку
  команды, бейдж статуса и тёмную подложку вывода.
- **Список чатов.** `ChatsView` получил `sessionChips` (удалены в 0.9.45 как
  дубль списка), проект-карточку на `JuiceCardBackground`, секционный
  заголовок «ЧАТЫ» моно и квадратные иконки строк.
- **Вкладки.** В `RootView.applyTabBarAppearance()` — стеклянный фон, янтарный
  выбранный пункт, серые остальные; вызывается из `init` и при смене акцента.
- `project.yml`: 0.9.44, build 55. User-Agent — `OpenedChat/0.9.44`. Версия в
  настройках читается из бандла.
- Проверка: только CI; на устройстве — тёмная и светлая темы, лента чатов,
  композер, карточки терминала, чипы сессий, вкладки.

## Состояние 0.9.43

- **Иконка без точки.** Новая фиолетово-синяя картинка (`/tmp/opencode/newest_4436_0.jpg`,
  1254×1254). Квадрат вырезан по x 93–1158, y 80–1141, углы вне скругления
  залиты продолжением краёв (distance transform), точка на кольце и её тень
  удалены полярной интерполяцией вдоль кольца + гармоническим сглаживанием.
  Все 9 PNG в `AppIcon.appiconset` перегенерированы из 1024×1024 без альфы.
- **Терминал.** `Sources/Views/TerminalTabView.swift` — вкладка `tag(3)` между
  «Файлами» (2) и «Настройками» (4). Команды идут через OpenCode shell API:
  `POST /api/shell` (`{command}`, query `location[directory]`) → `{location,data}`,
  `GET /api/shell/:id`, `GET /api/shell/:id/output?cursor=&limit=`,
  `DELETE /api/shell/:id` (удаление и есть остановка). Ответы обёрнуты в
  `{location, data}` — клиент разворачивает `ShellEnvelope`. Вывод листается по
  абсолютному байтовому курсору; экран опрашивает статус и страницы вывода,
  `cd` проверяется через `/api/fs/list` и меняет папку клиентски, папка
  хранится в `openedchat.terminal.directory`.
- **Черновики.** `Sources/Stores/DraftStore.swift`: текст — UserDefaults
  `openedchat.draft.<sessionID>`, вложения — файлы в Application Support/Drafts
  (`manifest.json` + `<uuid>.bin`). `ChatView.init` синхронно читает черновик и
  вложения, поэтому композер заполнен сразу, не после `loadMessages`. При
  отправке `clearDraft` удаляет и текст, и папку вложений; отложенные задачи
  сохранения отменяются. Раньше вложения вообще не сохранялись, а текст
  восстанавливался только после загрузки истории — это и был баг.
- `project.yml`: 0.9.43, build 54. User-Agent — `OpenedChat/0.9.43`.
- Проверка: только CI; на устройстве — иконка, вкладка «Терминал», возврат в
  чат с текстом и файлами в композере, кнопка Feather.

## Состояние 0.9.40

- **Вложения OpenCode 2.5.** `POST /api/session/{id}/prompt` принимает
  `files:[{uri, name?, source?}]`; старый формат `{data, mime, name, source}`
  отклоняется с `Missing key at ["files"][0]["uri"]`. Клиент отправляет
  вложения как `uri: "data:<mime>;base64,…"` + `source:{type:"inline"}`,
  упоминания `@` — как `file:///…` URL. Проверено curl-ом на OpenCode 2.5.1:
  новый формат отвечает 200, старый — 400.
- **Cloudflare Workers AI.** `Sources/Network/CloudflareClient.swift`:
  `GET /client/v4/user/tokens/verify` (fallback — `accounts/{id}/tokens/verify`),
  `POST /client/v4/accounts/{accountID}/ai/run/{model}` с `{"prompt": …}`.
  FLUX и Lucid Origin отвечают JSON `result.image` (base64); клиент также
  понимает бинарный PNG. Модели: `@cf/black-forest-labs/flux-1-schnell`,
  `@cf/leonardo/lucid-origin`. SDXL удалён: Cloudflare пометил
  `@cf/stabilityai/stable-diffusion-xl-base-1.0` устаревшим 20.11.2026, запрос
  отвечает `Model has been deprecated`.
- **Ключи.** Токен — Keychain `cloudflare.api.token`, Account ID — UserDefaults
  `cloudflare.account.id`, модель — `cloudflare.image.model`. В MEGA-бэкап
  добавлен словарь `cloudflare`. Account ID проверяется как 32 hex-символа.
- **Маркер.** `AgentActionMarker.imageRequests(in:)` / `containsImage` /
  `stripping` для `[[image: prompt]]`. `ChatView` рисует `GeneratedImageCard`;
  картинки кешируются в `Caches/CloudflareImages` по SHA256(prompt+model),
  кеш общий для всех моделей, чтобы смена модели не перерисовывала старые
  сообщения. Скачивание — `ActivityView` с файлом «Изображение Cloudflare».
- **Инструкция агенту.** `syncProjectInstructions` пишет ключ
  `image-generation`: использовать маркер только по прямой просьбе, не
  утверждать, что картинку сгенерировал агент.
- **Настройки.** `CloudflareSettingsView` (Интеграции): токен, Account ID,
  выбор модели, пробная генерация, отключение.
- `project.yml`: 0.9.40, build 51. User-Agent — `OpenedChat/0.9.40`.

## Состояние 0.9.42

- **Светлая иконка.** Пузырь перекрашен из фиолетово-синего в белое стекло:
  HSV-маска отделяет пузырь от фотофона, яркость переводится в светло-лавандовую
  шкалу, по силуэту добавляется голубая кромка. Кольцо `</>` и глиф перекрашены
  в акцентный градиент (фиолетовый → голубой); кольцо рисуется геометрической
  антиалиасной шайбой (r 190–262 от центра (400, 347) в координатах вырезанного
  пузыря), потому что исходное белое кольцо при threshold-маске получалось
  рваным. Фон, тень и все размеры AppIcon остались прежними.
- **Перо в кнопке Feather.** Символа `feather` в SF Symbols нет (проверено по
  списку 8295 имён) — `Sources/Views/FeatherGlyph.swift` рисует перо
  `Shape`-ом: заполненная дужка с насечками и стержень, `FeatherImportLabel`
  показывает его рядом с «В Feather». Кнопка заменена в обеих карточках.
- `project.yml`: 0.9.42, build 53. User-Agent — `OpenedChat/0.9.42`.
- Проверка: только CI; на устройстве — вид иконки на домашнем экране и перо
  у кнопки Feather.

## Состояние 0.9.41

- **Иконка.** Исходная картинка из чата — глянцевый фиолетово-синий пузырь
  с белым `</>` на сером фотофоне. Для иконки фон убран по насыщенности/яркости
  (HSV-маска, заливка внутренних дыр, обрезка каймы), пузырь положен на
  диагональный градиент индиго → синий с мягким свечением и тенью. Все PNG
  в `Resources/Assets.xcassets/AppIcon.appiconset` перегенерированы из
  1024×1024 без альфы.
- **Feather.** В исходниках Feather (`Feather/FeatherApp.swift`, `DownloadManager`,
  `AppFileHandler`) подтверждена схема `feather://install/<сырой https-URL>`:
  после `/install/` URL должен начинаться с `https://` без percent-кодирования,
  иначе `validatedScheme` его не примет. Feather показывает своё подтверждение,
  скачивает файл и распаковывает его; корень архива обязан содержать `Payload`.
  `FeatherInstaller.importURL` склеивает строку, а SwiftUI `openURL` с
  completion-ом показывает «Feather не установлен», если схема не открылась.
- **Codemagic.** Кнопка «В Feather» появляется у артефактов `*.ipa`/`*.ipa.zip`
  и передаёт `short_lived_download_url` напрямую — ссылка живёт недолго, её
  нужно использовать сразу.
- **GitHub.** Артефакт скачивается только с токеном, поэтому
  `RedirectResolver` (`Sources/Network/RedirectResolver.swift`) делает запрос
  к `/repos/{repo}/actions/artifacts/{id}/zip`, не идёт по редиректу и отдаёт
  `Location` — временную подписанную Azure-ссылку (~10 минут). В Feather
  уходит только она, токен не покидает приложение. Ошибки 401/403/404
  переводятся в `GitHubError`.
- **GitHub-артефакт = IPA.** Workflow теперь пакует `../OpenedChat.ipa.zip`
  в `build/` (а не внутрь `build/ipa`) и загружает `path: build/ipa/*` с именем
  `OpenedChat.ipa`; корень артефакта — `Payload/`, поэтому скачанный
  `OpenedChat.ipa.zip` после переименования в `.ipa` сразу устанавливается, а
  Feather распаковывает его без вложенного ZIP. Release-шаг использует
  `build/OpenedChat.ipa.zip`.
- `project.yml`: 0.9.41, build 52. User-Agent — `OpenedChat/0.9.41`.
- Проверка: только Codemagic/GitHub CI; на устройстве нужно проверить кнопку
  Feather с обеих карточек и установку IPA.

## Суть

iOS-клиент (SwiftUI) к серверу **OpenCode v2** с собственным спокойным интерфейсом и Liquid Glass.
UI на русском.
Поток: пользователь вводит адрес сервера и пароль `OPENCODE_PASSWORD` либо вставляет ссылку из
`opencode pair` → токен → проекты → чаты → сообщения/модели.
MEGA — зашифрованный облачный архив всех данных приложения (чаты, настройки, GitHub, Codemagic).

## Сборка и проверка

- XcodeGen из `project.yml`; `.xcodeproj` и `Support/Info.plist` не коммитятся.
- Основной путь: Codemagic, workflow `ios-unsigned` → артефакт `build/ipa/OpenedChat.ipa.zip`.
- Резерв/проверка: GitHub Actions `.github/workflows/ios-build.yml` (workflow_dispatch).
- Локально Xcode нет. Проверка компиляции:
  `gh workflow run ios-build.yml --ref <branch>`, затем `gh run watch <id> --exit-status`.
  Каждый запуск также публикует `OpenedChat.ipa.zip` в GitHub Release с тегом `v<версия>`
  (существующий релиз обновляется, asset перезаписывается).
- Синтаксис на Linux: `swiftc -frontend -parse $(find Sources -name '*.swift')`;
  SwiftUI-типы так не проверяются, нужен CI.
- Не забывать: артефакт Codemagic должен оставаться `.ipa.zip`.

## Проверенные факты OpenCode v2

- Pairing: `GET {origin}/auth/connect/{code}` + `Accept: application/json` → `{"token": ...}`.
  Ссылка одноразовая, 5 минут. Адрес из ссылки — origin.
- API-auth: `Authorization: Basic base64("opencode:" + token)`.
- Используемые эндпоинты:
  - `GET /api/info` → version.
  - `GET /api/project` → массив.
  - `GET /api/model`, `/api/model/default`, `/api/provider` → обёртка `{location, data}`;
    модели/провайдеры зависят от `location[directory]`.
  - `GET /api/integration` → 300+ провайдеров; подключение ключом:
    `POST /api/integration/{id}/connect/key {"key": ..., "label": ...}`.
  - `GET /api/credential` → все ключи; `POST /api/credential`
    `{integrationID,label,value:{type:"key",key},activate}`;
    `PATCH /api/credential/{id} {label}`, `DELETE /api/credential/{id}`,
    `POST /api/credential/{id}/activate`.
  - `GET /api/session?project=&limit=&order=desc` → `{data, cursor}`.
  - `POST /api/session {title, location:{directory}, model:{id,providerID}}`.
  - `GET /api/session/{id}/message?limit=200&order=desc`: возвращает **самые новые** 200;
    клиент сортирует по `time.created` по возрастанию. `asc` ломается на длинных чатах.
  - `POST /api/session/{id}/prompt {text, files?}`. Файл:
    `{data: base64, mime, name, source:{type:"inline"}}`, до 20 МБ.
    `retryAfterMs` есть у structured error.
  - Сообщения: `user`, `assistant`, `idle`; content parts: `text`, `reasoning`, `tool`.
    Tool: `name`, `state.status` (`streaming|running|completed|error`), `state.input`,
    `time.created/completed`; `idle.outcome` = `succeeded|failed|interrupted`.
    Ответ завершён при `idle` после prompt, иначе при финальном assistant (`finish`/`time.completed`).
  - `POST /api/session/{id}/model`, PATCH/DELETE session, PATCH project.
  - `GET /api/session/{id}/permission`, `POST .../permission/{rid}/reply {"decision":"once|always|reject"}`.
  - `GET /api/session/{id}/question` → `{data:[{id,sessionID,questions:[{question,header,
    options:[{label,description}],multiple,custom}]}]}`;
    `POST .../question/{rid}/reply {"answers":[[label,...],...]}` и `POST .../question/{rid}/reject`.
  - `POST /api/session/{id}/interrupt`.
  - `POST /api/shell?location[directory]=… {command}` → запуск команды в папке
    (`{location,data:{id,status,…}}`); используется для `mkdir -p`.
  - `GET/PUT/DELETE /api/experimental/session/{id}/instructions/entries[/key]` →
    API-инструкции сессии (`{data:[{key,value}]}`); ключ `^[a-z0-9][a-z0-9._-]*$`.
  - `GET /api/fs/list?location[directory]=…[&path=…]` работает и с `directory=/`,
    пути в ответе root-relative; `GET /api/fs/read/<path>?location[directory]=…`.
  - `GET /api/experimental/session/{id}/export` → `{data:{info,messages}}`.
  - `POST /api/experimental/session/import {info,messages,location}`; 409 = уже существует.
  - Веб-поиск: `GET /api/websearch/provider?location[directory]=…` →
    `{location,data:[{id,name}]}` (exa, firecrawl, parallel, tavily, tinyfish).
    `POST /api/websearch?location[directory]=… {query,providerID?}` →
    `{location,data:{providerID,results:[{url,title?,content?,time:{published}}]}}`;
    ошибка провайдера — 503 `{_tag:"ServiceUnavailableError",message:"Web search request failed: …"}`.
    Exa подключается как обычная интеграция:
    `POST /api/integration/exa/connect/key {key,label?}` (204), затем
    `GET /api/integration/exa` → `connections:[{type:"credential"|"env",…}]`.
    Env-вариант — `EXA_API_KEY` на сервере.
- ATS: arbitrary loads + local networking; иначе HTTP-сервер OpenCode недоступен с телефона.

## Состояние 0.7.0

- Готово: подключение по адресу и паролю (`OPENCODE_PASSWORD`, HTTP Basic `opencode:<пароль>`,
  `normalizeBaseURL` добавляет схему: локальные адреса → http, остальные → https) и onboarding по ссылке
  `opencode pair`; Keychain, проекты→чаты→сообщения, отправка промпта с polling,
  создание/переименование/удаление чатов, переименование проекта, модели/провайдеры,
  выбор модели/дефолтная модель, permission-карточка, остановка генерации.
- Исправлен залипающий loading: baseline — ID сообщений до prompt, завершение по `idle`/финальному assistant,
  двойная проверка финиша, fallback для `finish=tool-calls`, polling не блокирует ввод.
- Прогресс: `SessionProgress` в `Sources/Models/SessionProgress.swift`; inline working bubble,
  динамические фазы, elapsed, шаги reasoning/tool/answer, sheet `ProcessSummaryView`.
  После ответа под финальным сообщением остаётся `ProcessPill`.
- Композер: glass-пилюля, многострочный TextField, отдельная accent-кнопка отправки/stop,
  вложения 20 МБ, drag-and-drop файлов и изображений, `fileImporter`.
- Вложения: `PromptAttachment` → base64 → `files` в prompt; отображение имён файлов в user bubble.
- Несколько API: `CredentialInfo`, `APIProfile`; server credential API + Keychain fallback
  (`StoredAPIProfile`) и переключение через `connect/key`. UI `ProviderAPIsView` / `AddAPIKeyView`.
- Модели: `ModelsView` теперь единственное место для тумблеров провайдеров/моделей, выбора API
  и «Custom key»; `ModelPickerView` группирует по провайдерам и сортирует по имени.
  Скрытые модели остаются серыми и не попадают в выбор. Списки в `UserDefaults`
  (`opencode.disabled.providers`, `opencode.disabled.models`). `ProviderPreferencesView` удалён.
- Custom key: `CustomProviderView` + `AppStore.createCustomProvider` пишут провайдера
  (`package: aisdk:@ai-sdk/openai-compatible`, `settings.apiKey/baseURL`, `models`) в
  `opencode.json` через `GET /api/config` → `POST /api/experimental/fs/write?path=…` →
  `POST /api/location/reload`, затем создают credential и ждут появления моделей.
- Тема: `ThemeStore` (UserDefaults `opencode.accent.preset`) + палитра пресетов; `AppTheme.accent`
  читает текущий пресет. Тумблеры зелёные (`AppTheme.toggleOn`). RootView перестраивает
  ChatsView по `.id(theme.accentID)`.
- Соединение: `ConnectionPulse` — Canvas-осциллограф, цвет зелёный→красный по
  `ConnectionQuality`; `AppStore.startConnectionMonitor()` пингует `/api/info` каждые 5 c.
  Кнопка «Проверить соединение» убрана.
- Чат: новый чат открывается черновиком без сетевого запроса и создаётся при первой отправке;
  `sendPrompt` больше не возвращает тихий nil — есть оптимистичный пузырь, `SendOutcome`,
  ошибка «Не отправлено · Повторить», `ensureModel` с fallback. `ToolState.input` декодируется
  как `JSONValue`, поэтому streaming-инструменты (`input` строкой) не ломают всю историю.
- Отправка не блокируется 900-мс опросом: `setMessages` публикует только изменения,
  `createSession` использует кэш модели без лишнего `fetchDefaultModel`.
- Таймауты API: `APITimeoutMonitor` парсит `retryAfterMs`, `retry_after*`, ISO, Unix, `in/after`,
  `HH:MM:SS`, `at 15:30`; `AppStore` хранит до `Date` в UserDefaults и показывает `APITimeoutBadge`
  рядом с активным API/провайдером.
- Провайдер-поиск в AddProvider всегда виден; выбранный провайдер можно поменять.
- Из главного списка проектов убрано относительное время («секунды»).
- MEGA: `WKWebView` + bundled megajs UMD; вход e-mail/пароль (+2FA), файл `opened-chat-memory.json` (legacy читается).
  Исправлен мост: `evaluateJavaScript` теперь получает `true`, а не Promise async-функции —
  это и давало «JavaScript execution returned a result of an unsupported type».
  Страница грузится через `loadHTMLString` с `baseURL https://mega.nz`, а `megajs.browser.js`
  инлайнится в HTML: с `file://` WKWebView блокировал fetch к `g.api.mega.co.nz`.
  Ошибки MEGA (-9, -26, -6, -4) переводятся в понятные сообщения; пароль не сохраняется.
- `project.yml`: MARKETING_VERSION 0.7.0, build 8; target/scheme/проект переименованы в `OpenedChat`,
  display name — «Opened chat»; bundle id прежний.
- 0.7.0 UI: нижний `TabView` возвращён (`ChatsView`, `ModelsView`, `SettingsView`) и скрывается
  внутри `ChatView` через `.toolbar(.hidden, for: .tabBar)`. Главный экран — чаты выбранной
  сессии, сверху `Menu` выбора проекта/сессии и создания чата; `ProjectsView` заменён на
  `ChatsView`. В чате верхняя кнопка модели убрана, в меню «…» показывается
  `Провайдер | Модель`, в пустом состоянии — модель и провайдер отдельными строками.
- GitHub: `Sources/Network/GitHubClient.swift`, `Sources/Stores/GitHubStore.swift`,
  `Sources/Views/GitHubSettingsView.swift`, `Sources/Views/GitHubRepoView.swift`.
  Токен в Keychain `github.token`, label `github.token.label`, привязка проектов
  `github.project.repos` (ключ — canonical проекта). В настройках — предупреждение
  «ТОЛЬКО ДЛЯ ОПЫТНЫХ ПОЛЬЗОВАТЕЛЕЙ» со ссылками на classic/fine-grained токены и советом
  завести отдельный аккаунт. В чате `GitStatusBar` + sheet с файлами/историей; при 401/403/404
  пишется «Нет разрешения в «label»». «Число изменений» = открытые PR.
- Codemagic: `Sources/Network/CodemagicClient.swift`, `Sources/Stores/CodemagicStore.swift`,
  `Sources/Views/CodemagicSettingsView.swift`; токен `codemagic.token`, App ID/workflow/branch
  в UserDefaults. `POST /api/v3/apps/{id}/builds` с `x-auth-token`, `workflow_id` + `branch`.
  В меню чата — «Собрать в Codemagic»; карточка `BuildBubble` со ссылкой сохраняется
  в UserDefaults по session ID (`codemagic.builds`) и переживает переоткрытие чата.
- Вложения: `readAttachment` теперь читает через security-scoped URL + `NSFileCoordinator`
  (fallback `Data(contentsOf:)`), пустой результат выбора и ошибки показываются alert-ом;
  во время чтения виден статус «Прикрепляю файл…».
- Названия чатов: после первой успешной отправки `AppStore.autoTitleSession` переименовывает
  «Новый чат» в первые ~52 символа сообщения; пустые черновики на сервере не создаются.
- Композер: убран серый фон, настоящая слоистая glass-пилюля (material + градиентные блики,
  внутренняя кромка, тень), поле ниже к безопасной зоне; скрепка и неактивная отправка —
  в серых кружках, активная отправка — белая с чёрной стрелкой; тактильный отклик.
- Навигация чата: фон верхнего бара скрыт (`.toolbarBackground(.hidden)`), кнопка «…» без фона.
- Акцент: отдельный экран `AccentColorView` (пресеты + `ColorPicker`, кастомный hex в UserDefaults
  `opencode.accent.custom`); строка про зелёные тумблеры удалена.
- Иконка: `Resources/Assets.xcassets/AppIcon.appiconset` (сгенерирована PNG, все размеры + 1024);
  `ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon`.
- MEGA: новый файл `opened-chat-memory.json`, чтение сначала нового, затем legacy
  `opencode-chat-memory.json`; тег памяти `OpenedChat` (старый `OpenCodeChat` тоже принимается).

## Состояние 0.8.0

- Терминология: «сессии» в интерфейсе заменены на «проекты»; главный экран — чаты проекта.
- Главный экран: под селектором проекта переключатель «Чаты / Файлы»; навигационный заголовок
  без `refreshable` (он на списке). Меню «…»: обновить, подключить GitHub, подключить Codemagic,
  удалить проект.
- «Удалить проект»: OpenCode не умеет удалять проекты, поэтому удаляются все чаты проекта
  (`DELETE /api/session/{id}`) и снимаются привязки GitHub/Codemagic; сам проект остаётся.
- Строки чатов полностью нажимаемые (`Button` + `contentShape(Rectangle())`), не только текст.
- `ProjectFilesView`: дерево проекта через `GET /api/fs/list?location[directory]=…&path=…`,
  файл — `GET /api/fs/read/<path>?location[directory]=…`; файл можно сохранить (share sheet)
  или отправить агенту — открывается новый чат с `PromptAttachment`.
  `RemoteFileEntry` в `Models.swift`, обёртки `AppStore.listFiles/readProjectFile`.
- Вложения: вместо `.fileImporter` — `AttachmentPickerModifier` (confirmationDialog):
  PhotosPicker, `UIDocumentPickerViewController` (`DocumentPicker`), камера (`CameraPicker`).
  Info.plist: `NSPhotoLibraryUsageDescription`, `NSCameraUsageDescription`.
- Дубликат таймера убран: в `WorkingBubble` остался один живой таймер в правом углу
  (`TimelineView`), в фазе — только текст.
- `ProcessSummaryView`: каждый шаг — `NavigationLink` на `ProcessStepDetailView` (вид, статус,
  время, длительность, детали).
- Codemagic per-project: `CodemagicStore` хранит `[canonical: CodemagicProjectConfig]`
  (`appID/appName/workflowID/branch`), кэш приложений и `workflowsByApp`, `rememberedWorkflows`.
  `CodemagicClient.apps()` листает пагинацию, `workflows(appID:)` — `GET /api/v3/apps/{id}/workflows`.
  `CodemagicSettingsView`: сначала только токен → список приложений → выбор приложения для проекта
  → workflow из списка или вручную → ветка. Создание приложения — ссылка на codemagic.io/apps.
- Workflow ID из переписки: `ChatView.rememberWorkflowIDs` ищет `workflows.<id>`,
  `workflow[_id]: <id>`, YAML-ключ workflow и пишет в `rememberedWorkflows` проекта.
- MEGA v2: `makeMemoryBackupBundle` собирает `chats/<project>/<session>.json`, `github.json`,
  `codemagic.json`, `settings.json`; `MegaCloudController` шифрует каждый файл
  AES-256-GCM (`BackupCrypto`, ключ HKDF-SHA256 из `email:password`) и кладёт в
  `OpenedChat/backups/<id>/...`, `latest.json` и открытый `manifest.json`; `README.txt` поясняет формат.
  Восстановление: `downloadBundle` → `restoreMemory(bundle:)` (чаты импортом, настройки,
  GitHub/Codemagic токены и привязки). Legacy `opened-chat-memory.json` читается.
- Мост MEGA: `savePath`, `loadPath`, `loadPaths`, `resolveFolder` (создание вложенных папок,
  замена через `.tmp` + rename).
- `GitHubSettingsView`: честный текст — токен только для чтения на api.github.com, агенту
  не передаётся; push делает git на сервере (SSH/credential helper).
- `project.yml`: 0.8.0, build 9.
- CI: parse-проверка локально + `ios-build.yml`; сборка зелёная.

## Состояние 0.9.0

- Codemagic: v3 живёт на `https://codemagic.io`, а не `https://api.codemagic.io`
  (там только legacy `/apps`, `/builds`). 404 при валидном токене был именно из-за хоста.
  Ошибки v3 `{status_code, detail, errors:[{message,key,source}]}` декодируются в текст.
- Главное меню «…»: репозиторий GitHub и приложение Codemagic выбираются вложенными меню
  на месте, без перехода в настройки. При отсутствии подключения пункты `.disabled`
  и показывают «GitHub не подключён» / «Codemagic не подключён»; настройка — отдельными
  пунктами ниже.
- Репозиторий для агента: при открытии/создании сессии `AppStore.syncRepoInstruction`
  пишет `PUT /api/experimental/session/{id}/instructions/entries/github-repo` с именем
  репозитория, URL и canonical проекта; при отвязке — `DELETE`. Git-доступ остаётся на сервере.
- Файлы: вкладка `FilesTabView` между «Моделями» и «Настройками» (`RootView`, `AppRouter`).
  Показывает корень сервера и полное дерево всех проектов; открывает папки, сохраняет файл
  через share sheet, может открыть новый чат с файлом (`AppRouter.pendingChat`).
  `DirectoryPickerView` — выбор/создание папки для нового проекта.
- Проекты: API v2.5.0 не умеет создавать/удалять проекты. «Закрыть проект» — клиентское
  состояние `AppStore.closedProjectIDs` (UserDefaults `openedchat.closed.projects`),
  проект и чаты на сервере не трогаются; закрытые возвращаются из меню селектора.
  «Новый проект»: `mkdir -p` через `/api/shell`, затем probe-сессия
  `POST /api/session {location:{directory}}` + её удаление, затем `GET /api/project`;
  имя проекта — имя папки (`Project.displayName`).
- Кнопка «Новый чат» под списком проектов заменена на «Новый проект».
- Чат: markdown-рендер `MarkdownText` (fenced code, заголовки, списки, цитаты, inline-code,
  ссылки синие/подчёркнутые); `WorkingBubble` стал компактной капсулой с числом шагов;
  `ProcessStepDetailView` показывает полный `Step.detail` (input инструмента без обрезки),
  горизонтальный скролл для кода и копирование.
- `ModelPickerView`: строка модели растянута на всю ширину и имеет
  `contentShape(Rectangle())` — нажимается целиком, как строки чатов.
- `project.yml`: 0.9.0, build 10. User-Agent всех клиентов — `OpenedChat/0.9.0`.

## Состояние 0.9.1

- Причина «проект создался, а провайдеров нет»: OpenCode регистрирует проект даже для
  несуществующей папки (`POST /api/session` с `location.directory`), но затем
  `GET /api/provider|model?location[directory]=…` отдаёт 404 `Directory not found`.
  `AppStore.createDirectory` теперь проверяет папку через `GET /api/fs/list` и бросает
  ошибку, а `createProject` проверяет выбранную папку до probe-сессии. Битые проекты
  больше не создаются. Проверено: `GET /api/fs/list` и `GET /api/provider|model` для
  несуществующей папки возвращают 404 `LocationNotFoundError` и проект не регистрируют;
  проект создаёт только `POST /api/session` с `location.directory`, поэтому проверка
  папки до создания сессии обязательна.
- `AppStore.loadCatalog(directory:)` перечитывает providers/models/default для выбранного
  проекта; `ChatsView.loadSelected` вызывает его вместе с сессиями. Это убирает расхождение
  каталога между проектами. Если папка проекта недоступна, показывается ошибка с путём,
  а не пустой список моделей.
- Инструкции агента объединены в `syncProjectInstructions`: `github-repo` и `codemagic`.
  Codemagic-контекст: имя приложения, App ID, workflow, ветка; API-токен не передаётся.
  Инструкции обновляются при выборе repo/app в меню для уже загруженных сессий.
- Файлы: из `FilesTabView` убран список проектов и меню «…»; в тулбаре — создание папки
  в текущем каталоге, после создания сразу переход внутрь.
- Детали процесса: вместо горизонтального `ScrollView` — перенос по ширине и вертикальный
  скролл с ограничением 440 pt.
- Markdown: `.textSelection(.enabled)` на заголовках, списках, цитатах и коде; у блока кода
  своя кнопка копирования; код переносится по ширине (высота до 360 pt).
- `ModelsView`: заголовок провайдера с тумблером стал первой строкой секции, поэтому
  название, API-строка и модели выглядят одной скруглённой карточкой.
- `project.yml`: 0.9.1, build 11.

## Состояние 0.9.2

- Codemagic переделан под работу без ручного выбора приложения. `CodemagicStore` хранит
  `[canonical: CodemagicProjectConnection]` (`repo/appID/appName/branch/workflows/
  selectedWorkflowID`). Токен вводится один раз в `CodemagicSettingsView` и проверяется
  через `GET /api/v3/user/apps`; без GitHub токен и экран неактивны.
- Приложение Codemagic ищется по репозиторию: `GET /api/v3/user/apps` возвращает
  `ApplicationSummary` без repository, поэтому для приложений без URL выполняется
  `GET /api/v3/apps/{id}` и сравнивается нормализованный `data.repository.url`
  (`https://github.com/...`, `git@github.com:...`, `.git`). Если совпадения нет —
  legacy `POST https://api.codemagic.io/apps {repositoryUrl}`.
- Workflow не запрашиваются у API (для `codemagic.yaml` их там нет до сборки): `CodemagicYAML`
  парсит top-level `workflows:` из `codemagic.yaml`, `codemagic.yml`, `.codemagic.yaml`,
  `.codemagic.yml` в ветке GitHub по умолчанию. `GitHubStore.fileContent` читает файл через
  contents API, `GitHubError.notFound` возвращает `nil`.
- Агент предлагает подключение маркером `[[connect-codemagic]]` на отдельной строке.
  `ChatView` вырезает маркер из markdown и показывает `CodemagicSuggestionCard`;
  `CodemagicConnectSheet` объясняет, что сборка идёт в облаке Codemagic, токен остаётся
  на устройстве и агенту недоступен, запросы отправляет Opened chat. После подключения
  `AppStore.syncProjectInstructions(project:)` обновляет инструкции.
- `CodemagicBuildSheet` показывает подключённое приложение, workflow из YAML, обновляет
  список и запускает `POST /api/v3/apps/{app_id}/builds {workflow_id, branch}`.
  Ссылка на сборку по-прежнему сохраняется в `CodemagicBuildRecord` и восстанавливается
  из `codemagic.json`.
- Главное меню «…» больше не содержит Codemagic. Смена GitHub-репозитория сбрасывает
  подключение проекта; отключение GitHub оставляет токен, отключение Codemagic очищает
  подключения. Legacy-ключи `codemagic.project.configs`, `remembered.workflows`, `apps.cache`
  удаляются при disconnect.
- `project.yml`: 0.9.2, build 12. User-Agent всех клиентов — `OpenedChat/0.9.2`.
- Проверка: живой Codemagic API-токен и реальное устройство ещё не прогонялись; компиляцию
  подтверждает только `ios-build.yml`.

## Состояние 0.9.3

- Причина падения MEGA: `folder.upload(name, text)` в bundled megajs получает строку и
  объявляет размер как `text.length` (UTF-16 code units), а шифрующий поток отдаёт UTF-8
  байты. На русском тексте размеры расходятся (`13 !== 19`), и загрузка падает в конце
  ошибкой `Specified data size does not match`.
- Исправление: `Resources/mega-bridge.html` кодирует данные через `TextEncoder` в
  `Uint8Array` перед `upload` (`payloadBytes`), поэтому размер совпадает с числом байт.
  Проверено локально на megajs: строка «Привет, MEGA!» даёт 19 байт вместо 13 code units;
  mock-тест `megaCall("savePath")` подтверждает, что в upload уходит `Uint8Array` длиной 19.
- `MegaCloudController.upload` показывает прогресс «Шифруем и загружаем N из M: путь»;
  `SettingsView` во время работы выводит `mega.statusText`.
- `project.yml`: 0.9.3, build 13. User-Agent всех клиентов — `OpenedChat/0.9.3`.

## Состояние 0.9.4

- Мост «агент ↔ клиент»: маркеры в ответе агента рендерятся карточками в чате.
  `[[connect-codemagic]]` — подключение, `[[start-codemagic-build]]` — Start build,
  `[[run-github-workflow:FILE]]` — Run workflow (без FILE берётся первый активный workflow).
  Маркеры вырезаются из markdown в `MessageBubble`.
- После подключения Codemagic, запуска сборки и сохранения артефакта клиент отправляет
  агенту обычный prompt-сигнал (`AppStore.notifyAgent`) с приложением, workflow, веткой,
  ссылкой и путём. `syncProjectInstructions` дополнен этими маркерами и папкой `builds/`.
- `CodemagicClient.build(id:)` читает `GET /api/v3/builds/{id}` → `status` + `artifacts[]`
  (у артефакта `short_lived_download_url`); `CodemagicBuildBubble` сама опрашивает статус
  каждые 15 с, даёт скачать артефакт через share sheet или сохранить в проект.
- GitHub Actions: `GitHubClient` получил workflows/dispatch/runs/artifacts/download,
  `GitHubStore` — записи запусков (`github.workflow.runs`, входят в бэкап) и разрешение
  run id после dispatch. Для запуска токену нужны Actions: read and write (classic: `workflow`).
- Артефакты сохраняются в `<project>/builds/<timestamp>-<file>` через
  `POST /api/experimental/fs/write` после `mkdir -p`; агенту уходит путь файла.
- В меню «…» добавлен «Запустить GitHub workflow» (`GitHubWorkflowSheet`) рядом с Codemagic.
- `project.yml`: 0.9.4, build 14. User-Agent всех клиентов — `OpenedChat/0.9.4`.
- Проверка: компиляция только через `ios-build.yml`; Codemagic/GitHub Actions на живых
  токенах и устройстве ещё не прогонялись.

## Состояние 0.9.5

- Сигналы агенту («Событие Opened chat: …») больше не показываются в ленте чата:
  `OpenCodeMessage.isAgentEvent` фильтрует их, а `ProcessSummaryView` выводит блок
  «События клиента» (последние 40) с переходом в полный текст через `ProcessStepDetailView`
  (`Step.Kind.event`). Работает и после перезапуска, когда `SessionProgress` уже нет.
- `SessionProgress` для `reasoning` пишет полный `part.text` в `detail`, поэтому экран шага
  показывает само размышление, а не только длительность.
- `MarkdownText` собирает подряд идущие обычные строки в один абзац (`Block.paragraph`),
  а не в отдельные `Text`: выделение и копирование идут по абзацу. В пузыре сообщения есть
  кнопка «Копировать сообщение» (весь `displayText`).
- `UIDesignRequiresCompatibility = true` в `project.yml` возвращал вид iOS до 26
  (в 0.9.7 ключ удалён, снова включается Liquid Glass); иконки вкладок — единые filled-символы.
- `project.yml`: 0.9.5, build 15. User-Agent всех клиентов — `OpenedChat/0.9.5`.
- Проверка: только `ios-build.yml`; на устройстве не прогонялось.

## Состояние 0.9.6

- **Скачивание IPA.** (В 0.9.7 переименование развёрнуто: сервер отдаёт `.ipa.zip`,
  клиент убирает `.zip` и получает `.ipa`.) В 0.9.6 `BuildArtifactFiles.downloadName`
  добавлял `.zip`, если его нет; артефакт Codemagic обязан называться `OpenedChat.ipa.zip`.
- **Карточка сборки.** `CodemagicBuildBubble` и `GitHubRunBubble` выровнены по левому краю
  (были справа под ответами агента). Пока сборка/workflow не завершились, карточка закреплена
  внизу ленты (`runningCodemagicBuilds` / `runningGitHubRuns`); после завершения она встаёт
  в общую ленту по времени создания (`ChatTimelineEntry`).
- **Прогресс скачивания.** `ArtifactDownloader` — `URLSessionDownloadDelegate` с прогрессом;
  в строке артефакта видна линейная полоса и проценты. Таймаут 180 с.
- **Уведомления.** `BuildNotifications` (UNUserNotificationCenter) запрашивает разрешение при
  первом показе карточки и присылает локальное уведомление о завершении сборки/workflow.
  `CodemagicStore.startMonitoring` / `GitHubStore.startMonitoring` опрашивают активные записи
  каждые 20 с, пока приложение живо, поэтому уведомление приходит и с других вкладок.
  Уведомление отправляется только при переходе «активно → завершено»; уже завершённые старые
  сборки при первом запуске молча помечаются, чтобы не спамить. iOS не даёт будить
  приложение push-ем без сервера, поэтому после полного закрытия приложения уведомление
  не гарантируется.
- `project.yml`: 0.9.6, build 16. User-Agent всех клиентов — `OpenedChat/0.9.6`.
- Проверка: только `ios-build.yml`; на устройстве не прогонялось.

## Состояние 0.9.7

- **Имена артефактов.** В `codemagic.yaml` артефакт по-прежнему обязан называться
  `OpenedChat.ipa.zip`: Codemagic не отдаёт голый `.ipa`. Клиент при скачивании убирает
  `.zip` у имён вида `*.ipa.zip` (`OpenedChat.ipa.zip` → `OpenedChat.ipa`), чтобы файл
  был устанавливаемым; остальные артефакты получают `.zip`. То же имя используется при
  сохранении в `<project>/builds/`. Инструкции агенту (`AppStore.syncProjectInstructions`)
  теперь явно требуют называть iOS-артефакт `*.ipa.zip` при правке `codemagic.yaml`.
- **Карточки сборок.** У `CodemagicBuildRecord` и `GitHubWorkflowRunRecord` появился
  `completedAt`. Пока сборка идёт, карточка закреплена внизу ленты; при завершении
  `completedAt` ставится в момент финиша, поэтому карточка остаётся под последним
  сообщением, а затем уходит в историю по времени завершения (`ChatTimelineEntry`).
  Записи старше 2 часов без известного статуса не считаются активными.
- **Liquid Glass.** `UIDesignRequiresCompatibility` удалён из `project.yml`: iOS 26 SDK
  снова рисует системный Liquid Glass (нижняя панель, листы, контролы). Вкладки остаются
  с едиными filled-символами. `ios-build.yml` переведён на `runs-on: macos-26` (Xcode 26):
  сборка старым Xcode 16/iOS 18 SDK включала бы legacy-вид даже на iOS 26.
- **Выделение текста.** На iOS ≤ 26 `Text.textSelection(.enabled)` даёт только меню на
  весь `Text`, без ручек выделения. Поэтому абзацы, заголовки, списки и цитаты в
  `MarkdownText` рендерятся через `SelectableText` (`UITextView`, `isEditable=false`,
  `isSelectable=true`, нулевые инсеты, высота через `sizeThatFits`). Выделять и копировать
  можно произвольный фрагмент. Блоки кода остались `Text` + кнопка копирования.
- **Печать ответа.** `MessageBubble` показывает текст по словам: дельта ответа
  раскрывается чанками по 12 мс (длинные куски — по несколько слов), история появляется
  сразу. Эффект включён для последнего ответа ассистента, пока идёт генерация.
- `project.yml`: 0.9.7, build 17. User-Agent всех клиентов — `OpenedChat/0.9.7`.
- Проверка: только `ios-build.yml`; на устройстве не прогонялось.

## Состояние 0.9.8

- **Вопросы агента.** OpenCode v2 умеет задавать вопросы через `GET
  /api/session/{id}/question` (pending-запросы), `POST .../question/{requestID}/reply
  {"answers": [[label, ...], ...]}` и `POST .../question/{requestID}/reject`.
  `AppStore.pendingQuestions` опрашивается вместе с разрешениями при загрузке чата и во
  время ожидания ответа. Над композером показывается `QuestionCard`: варианты из
  `options`, несколько ответов при `multiple`, свой текст при `custom != false`,
  кнопки «Отправить» и «Пропустить». На старом сервере без маршрута вопросы просто не
  появляются (404 игнорируется).
- **Полка артефактов.** Агент выбирает файлы и имена маркером
  `[[show-artifacts: OpenedChat.ipa.zip => OpenedChat.ipa; !*.dSYM.zip; limit=3]]`.
  `ArtifactDisplayRules` фильтрует артефакты карточек Codemagic и GitHub Actions,
  переименовывает их и применяет это имя при скачивании/сохранении в `builds/`.
  Без маркера показываются все файлы, а `*.ipa.zip` отображается и скачивается как `*.ipa`.
  Маркер вырезается из текста ответа (`AgentActionMarker.stripping`), инструкции агенту
  обновлены в `syncProjectInstructions`.
- **Пузыри сообщений.** Убрана отдельная кнопка копирования, которая растягивала пузырь
  на всю ширину. `SelectableText.sizeThatFits` теперь сжимает короткий текст до его
  ширины (до максимума пузыря), а не занимает всю доступную строку; цвет пользовательского
  текста принудительно белый (раньше `attributedText` сбрасывал `textColor` в чёрный).
- **Меню выделения.** В `SelectableText` добавлен `UITextViewDelegate` с пунктами
  «Выбрать все» и «Спросить агента». Через `EnvironmentValues.askAgentAction` выбранный
  фрагмент попадает в композер в кавычках и поле получает фокус.
- `project.yml`: 0.9.8, build 18. User-Agent всех клиентов — `OpenedChat/0.9.8`.
- Проверка: только `ios-build.yml`; на устройстве не прогонялось.

## Состояние 0.9.9

- **Стеклянные пузыри.** `MessageBubble` собирает фон из `.ultraThinMaterial` и
  полупрозрачного градиента: ответы агента — серый матовый Liquid Glass, сообщения
  пользователя — акцентный цвет поверх материала. Белый текст пользователя сохранён,
  добавлены мягкая кромка и тень; ошибки остаются оранжевыми.
- **Меню выделения на русском.** `SelectableText.Coordinator` больше не показывает
  системные `suggestedActions` (они шли на языке системы) и собирает своё меню:
  «Копировать», «Выбрать все», «Спросить агента». Копирование берёт выделение или весь
  текст.
- **Спросить агента.** Выделенный фрагмент вставляется в композер как `«текст» `;
  если в поле уже есть текст, цитата добавляется с новой строки под ним и поле получает
  фокус.
- `project.yml`: 0.9.9, build 19. User-Agent всех клиентов — `OpenedChat/0.9.9`.
- Проверка: только `ios-build.yml`; на устройстве не прогонялось.

## Состояние 0.9.10

- **Одно выделение на всё сообщение.** `MarkdownText` больше не собирает ответ из
  отдельных `SelectableText`-блоков: абзацы, заголовки, списки, цитаты и код складываются
  в один `NSAttributedString` с paragraph style, а рендерит его один `UITextView`.
  Поэтому выделение и «Выбрать все» работают по всему ответу. У блока кода больше нет
  отдельной шапки с кнопкой копирования; код моноширинный, с лёгким фоном и переносом
  по ширине.
- **Выделение не пропадает.** `SelectableText.updateUIView` не переписывает
  `attributedText`, если строка и атрибуты не изменились, не трогает `font/textColor`
  без необходимости и сохраняет `selectedRange` при дозаписи текста (включая режим
  «выделено всё»). Это важно, пока ответ печатается по словам.
- **Настоящий Liquid Glass.** На iOS 26 пузыри используют
  `.glassEffect(.regular.tint(…), in: RoundedRectangle(cornerRadius: 20))`: ответы агента —
  серый тинт, сообщения пользователя — акцентный. На iOS 16–18 остаётся `.ultraThinMaterial`
  с градиентом. Композер тоже переведён с `Capsule` на `RoundedRectangle(22)`: при росте
  поля до 6 строк кнопки больше не выпирают из скруглений.
- **Компактные карточки действий.** `CodemagicSuggestionCard`,
  `CodemagicStartBuildCard` и `GitHubWorkflowActionCard` ограничены шириной 320 pt,
  а не растягиваются на всю ленту.
- **Имена артефактов.** `BuildArtifactFiles.downloadName` больше не добавляет `.zip`:
  имя Codemagic-артефакта сохраняется как есть (`FakeOS.dylib` → `FakeOS.dylib`),
  только `*.ipa.zip` превращается в `*.ipa`. У GitHub Actions имя уже приходит с `.zip`
  и остаётся архивом.
- `project.yml`: 0.9.10, build 20. User-Agent всех клиентов — `OpenedChat/0.9.10`.
- Проверка: только `ios-build.yml`; на устройстве не прогонялось.

## Состояние 0.9.11

- **Прокрутка.** `MarkdownText.composed` кэширует `NSAttributedString` по ключу
  `accent|hex|text` (NSCache, 160 записей). `SelectableText.sizeThatFits` не измеряет
  дважды длинные сообщения (>160 символов): они всегда занимают ширину пузыря.
  Невидимый слой `MarkdownText(targetText)` остаётся только у сообщения, которое печатается
  сейчас; история рисует один слой. Автопрокрутка при стриме — без анимации, не чаще 0.3 с
  (`lastAutoScroll`).
- **Выделение.** `SelectableText.updateUIView` сначала сравнивает строку и, если новый текст
  продолжает текущий, дописывает только дельту в `textStorage` (дельту берём из входящего
  attributed string, без копирования всего сообщения). Полная замена `attributedText` —
  только когда текст изменился не в хвосте. `textViewDidChangeSelection` возвращает фокус
  текстовому view, пока выделение непустое, поэтому системное меню не закрывается.
- **Клавиатура.** Тап по ленте (`simultaneousGesture(TapGesture)`) и по тексту сообщения
  снимает фокус с композера. Меню «…» и скрепка клавиатуру не трогают.
- **Хром.** `Sources/Views/ToolbarGlass.swift` — `glassHiddenIfAvailable()` прячет
  общий Liquid Glass у `ToolbarItem` на iOS 26 (`.sharedBackgroundVisibility(.hidden)`).
  В `ChatView` своя стрелка назад (`navigationBarBackButtonHidden(true)`);
  `Sources/Views/InteractivePopGesture.swift` возвращает свайп от края. `GitStatusBar`
  без `.ultraThinMaterial`, разделителя и кружка с иконкой.
- **Вложения.** Центральный `confirmationDialog` удалён. Скрепка — `Menu` с «Фото из
  галереи», «Файлы», «Камера»; `AttachmentPickerModifier` теперь только листы и PhotosPicker.
- **MEGA.** Выгрузка собирает `bundle.files` в JSON и шифрует одним `bundle.enc`
  (manifest v3 с полем `bundle`), затем пишет manifest и latest. При чтении поддерживаются
  и новый `bundle.enc`, и старые отдельные `.enc`. У `MegaWebBridge.call` есть таймаут
  на каждый вызов; по таймауту вызов падает, но WebView **не** пересоздаётся, чтобы
  не терять вход. В JS `withTimeout` стоит на login (45 с), upload (100 с) и download (120 с).
  `MegaCloudController` держит пароль только в памяти (`credentials`) и после потери
  сессии (`needsRelogin`) сам логинится перед следующей операцией. Есть `cancel()`
  и кнопка «Отменить» в настройках.
- **Проекты.** `OpenCodeClient.createSession` ждёт 90 с. `AppStore.probeProject` после
  ошибки/таймаута перечитывает `/api/project` и, если проект уже зарегистрирован, не
  показывает ошибку; при `unreachable` — одна повторная попытка через 1 с.
  `loadCatalog` больше не пишет в глобальный `errorMessage`, а в `catalogError`;
  `ChatsView` показывает его строкой с «Повторить». После создания проекта каталог
  грузится до трёх раз с паузами.
- `project.yml`: 0.9.11, build 21. User-Agent всех клиентов — `OpenedChat/0.9.11`.
- Проверка: только `ios-build.yml`; на устройстве не прогонялось.

## Состояние 0.9.12

- **Почему меню пропадало.** Пока в `UITextView` есть выделение, любая правка текста
  или прокрутка ленты закрывает системное меню. Исправление: `SelectableText.updateUIView`
  при непустом `selectedRange` не меняет текст вообще, а складывает новую версию в
  `Coordinator.pending`; `textViewDidChangeSelection` и действия меню («Копировать»,
  «Выбрать все», «Спросить агента») применяют `pending` через `flushPending`
  (с сохранением `selectedRange` и `invalidateIntrinsicContentSize`). `dismantleUIView`
  сбрасывает состояние выделения, чтобы лента не «залипала».
- **Автопрокрутка при выделении.** `SelectableText` сообщает о выделении через
  `EnvironmentValues.selectionStateAction`; `ChatView.isTextSelected` отключает
  `scrollToBottom`/`scrollToWorking`, пока выделение живо.
- **Тап.** `Coordinator.handleTap` снимает клавиатуру только при пустом выделении;
  `becomeFirstResponder` из `textViewDidChangeSelection` удалён (он и давал
  «тап — меню пропало, второй тап — вернулось»).
- **Кружки вернулись.** `ToolbarGlass.swift` и `InteractivePopGesture.swift` удалены,
  `.sharedBackgroundVisibility(.hidden)` больше не применяется. Системная кнопка «назад»
  снова родная (свайп от края работает без хака). `GitStatusBar` остаётся без материала.
  «…» в чате окрашена в `Color.primary` (в тёмной теме белая) вместо акцентного тинта.
- **Соединение.** `AppStore.ping`/`recordLatency` публикуют `connectionQuality` и
  `latencyMilliseconds` только при реальном изменении (латентность — с шагом 50 мс).
  `lastConnectionCheck` удалён: он менялся каждые 5 с и перерисовывал весь UI.
- **Создание проекта.** `AppStore.registerProject` возвращает probe-сессию. Если после
  создания `/api/project` не contains папку (лаг или проект без чатов), проект собирается
  из `probe.projectID` + `probe.location.directory`, добавляется в `projects` и сразу
  открывается — вместо ложного «Сервер OpenCode недоступен». Поиск проекта сравнивает
  нормализованные пути (`normalizedPath`, без хвостового «/»). `refreshProjects` больше
  не пишет в глобальный `errorMessage`.
- `project.yml`: 0.9.12, build 22. User-Agent всех клиентов — `OpenedChat/0.9.12`.
- Проверка: только `ios-build.yml`; на устройстве не прогонялось.

## Состояние 0.9.13

- **Верх чата.** На iOS 26 `.toolbarBackground(.hidden)` не убирает полосу блюра под
  навигационной панелью — это scroll edge effect. `GlassChrome.swift` содержит
  `scrollEdgeEffectHiddenIfAvailable()` (`.scrollEdgeEffectHidden(true, for: .top)` на
  iOS 26), он применён к ленте. Название чата больше не `navigationTitle`, а
  `ToolbarItem(placement: .principal)` с `GlassPillBackground` (капсула Liquid Glass на
  iOS 26, `.ultraThinMaterial` до него). Системный общий фон у этого item скрыт через
  `.glassHiddenIfAvailable()` (`.sharedBackgroundVisibility(.hidden)`), кружки «назад» и
  «…» остаются системными.
- **GitHub.** `GitStatusBar` снова в капсуле `GlassPillBackground` с внешними отступами;
  текст, ветка и шеврон внутри одного пузыря. Отдельного материала на всю ширину нет.
- **Вкладки.** `.toolbar(.hidden, for: .tabBar)` убран из `ChatView`; в `ChatsView` на
  `NavigationStack` стоит `.toolbar(path.isEmpty ? .visible : .hidden, for: .tabBar)`.
  При pop путь пустеет сразу, и панель возвращается вместе с переходом, а не после него.
- **Прокрутка.** `SelectableText` кэширует высоту по ключу
  `ширина|кегль|длина|hash строки` (`NSCache`, 400 записей), поэтому повторная прокрутка
  не измеряет те же сообщения заново. Автопрокрутка и выделение из 0.9.12 не менялись.
- **Печать.** Шаг печати в `MessageBubble.reveal` — 35 мс вместо 12 мс, чанк до 5 слов
  (`tokens.count / 120`). Реже пересобирается markdown и меньше дёргается лента.
- `project.yml`: 0.9.13, build 23. User-Agent всех клиентов — `OpenedChat/0.9.13`.
- Проверка: только `ios-build.yml`; на устройстве не прогонялось.

## Состояние 0.9.14

- **Вопросы агента в OpenCode 2.5.** Эндпоинт `/api/session/{id}/question` удалён:
  проверено на живом сервере `opencode v2.5.0` — он отвечает 404, из-за этого карточка
  вопроса не появлялась, инструмент агента ждал таймаут и агент писал, что диалог не
  открылся. Замена — `/api/session/{id}/form`:
  - `GET /form` → `{data:[{id,sessionID,title,metadata?,fields}]}`;
  - `GET /form/{id}` → то же + `state:{status,answer?}`;
  - `POST /form/{id}/reply {"answer":{key: value}}` → 204;
  - `DELETE /form/{id}?message=…` → 204 (отмена).
  Поля: `{key,type,title?,description?,required?,hidden?,placeholder?,options?,custom?}`,
  `type` = `string|number|integer|boolean|multiselect|external`; у `string` бывают
  `options:[{label,value?,description?}]` и `custom`; ответ — `string|number|boolean|string[]`.
  Модели: `FormOption/FormField/FormRequest/FormsResponse` в `Models.swift`;
  `OpenCodeClient.fetchForms/replyForm/cancelForm`; `AppStore.pendingForms` и
  `replyForm/cancelForm`. `refreshQuestions` сначала читает формы и только при ошибке
  падает на legacy `/question`.
- **Карточка формы.** `FormCard` в `ChatView` показывает заголовок формы, поля и «Отправить»/
  «Пропустить»; поддерживает одиночный выбор, несколько, свой текст, число, да/нет.
  Показывается вместо `QuestionCard`, если есть pending form.
- **Верх чата.** Навбар полностью скрыт (`.toolbar(.hidden, for: .navigationBar)`), вместо
  него `ChatView.topBar`: одна капсула `GlassPillBackground`, внутри стрелка «назад»,
  название по центру и меню «…» (пункты вынесены в `chatMenu`). Свайп от края возвращает
  `InteractivePopGesture.swift` (снова добавлен). GitHub-панель осталась отдельной капсулой.
- **Главный экран.** Путь проекта убран из footer списка чатов и добавлен третьей строкой
  в пузырь `projectSelector` под названием проекта (`.caption2`, `.tertiary`, truncation middle).
- `project.yml`: 0.9.14, build 24. User-Agent всех клиентов — `OpenedChat/0.9.14`.
- Проверка: `ios-build.yml`; форма проверена curl-ом на локальном `opencode v2.5.0`
  (создание, список, ответ, состояние answered); на устройстве не прогонялось.

## Состояние 0.9.19

- **Печать ответа.** Курсор генерации приходит с сервера одним куском раз в 700 мс, поэтому
  первый фрагмент показывается сразу, а каждый следующий `RevealedMarkdown` дорисовывает
  только прирост: шаг считается из остатка (до 32 кадров по 45 мс), поэтому печать
  заметно медленнее и спокойнее. `MarkdownText` получает уже накопленный префикс, пузырь растёт вместе с
  текстом; никакого невидимого слоя на финальную высоту нет. Анимация включается только
  для последнего assistant-сообщения, пока `isBusy`. `hasVisibleMessageContent` не даёт
  рисовать пузырь, пока у assistant нет ни текста, ни файлов: первый поллинг приходит с
  пустым `displayText`, и раньше на этом месте появлялся пустой пузырь до текста. Карточки
  действий при этом остаются. Скролл к низу во время печати идёт с шагом 0.05 с.
  После завершения ответа хвост дорисовывается с той же скоростью, без прыжка в конец.
  Новый streaming-пузырь стартует с первого символа, поэтому первый кусок тоже печатается;
  `TypingHistory` запоминает id уже напечатанных сообщений, чтобы LazyVStack не повторял
  анимацию при возврате к строке, а текст длиннее 3000 символов (чат открыли посреди
  генерации) показывается сразу.
- **Вопросы/формы.** `QuestionCard` и `FormCard` заменены одним `AgentPromptCard`
  (+ `AgentFormDraft`). Legacy `/question` маппится в `FormRequest` (`question-N`, тип
  `string`/`multiselect`), поэтому разметка и логика ответа общие. Карточка:
  заголовок и число вопросов, каждый вопрос отдельным блоком с номером, описанием,
  «обяз.», вариантами и строкой «Свой ответ»; да/нет и числовые поля тоже поддержаны.
  Карточка подстраивается под содержимое: `ViewThatFits` показывает все вопросы целиком,
  пока они помещаются в 78% экрана (46% при открытой клавиатуре), и включает внутреннюю
  прокрутку только для действительно длинных форм. Так два вопроса с вариантами видны
  сразу, без обязательного листания. Внешние поля (`external`) показывают ссылку и отдельную
  отметку «Ознакомился»: OpenCode требует `true` в ответе для любого external, даже если
  `required` не задан.
- **Условия `when` и значения по умолчанию.** `FormCondition` (`key`/`op`/`value:
  JSONValue`) декодируется в `FormField.when`, а `default` — в `FormField.defaultValue`.
  `activeAgentFields` идёт по полям по порядку, применяет условия к уже данным ответам и
  выкидывает неактивные поля. Поэтому обязательное поле, скрытое условием, не блокирует
  отправку и не попадает в payload — как в `validateAnswer` OpenCode. Скрытые (`hidden`)
  поля не рисуются, но их `default` подставляется в условия и в ответ; видимые поля
  стартуют с `default` (вариант, мультивыбор, да/нет, число или текст). Если активное
  поле исчезает, `normalizeActiveField` переводит композер на первое доступное поле.
  `custom` считается разрешённым только при `custom == true` (в схеме OpenCode отсутствие
  `custom` у поля с options — это закрытый список).
- **Вопросы question-tool обязательны.** Форма инструмента `question` приходит с
  `metadata.kind == "question"` и полями `q0…qN` без `required`. `FormRequest.isQuestionTool`
  заставляет `fieldIsRequired` требовать каждый вопрос: иначе после ответа на q0 кнопка
  отправки была активна, клиент уходил без q1, и модель получала `Unanswered`. Теперь
  «Ответить» недоступна, пока не заполнены все вопросы.
- **Старт чата внизу.** В конце ленты есть якорь `chat-bottom`; `scrollToBottom` всегда
  прокручивает к нему, а `onAppear` и смена `activeID` делают это после раскладки. Раньше
  при открытии уже загруженного чата `messages.count` не менялся, и экран оставался вверху.
- **Композер = свой ответ.** Пока открыта карточка, `TextField` в композере привязан к
  `agentDraft.custom[activeField]` (`composerBinding`), placeholder — «Свой ответ: …»,
  стрелка отправляет форму/вопрос. Скрепка заменена на иконку вопроса. Выбор варианта
  очищает свой текст для одиночного поля; у мультивыбора свой текст добавляется к выбранным.
  `activeAgentField` переключается тапом по блоку или строке «Свой ответ». Для числовых
  полей запятая нормализуется в точку (`normalizedNumber`), чтобы русская десятичная
  клавиатура отправляла `3.5`, а не `3,5`.
- **Клавиатура.** В карточке больше нет своих `TextField`, поэтому клавиатура поднимает
  только композер; высота карточки ограничена, верхняя капсула не уезжает.
- **Скролл чата.** `ChatScrollState` + `ChatScrollObserver` (UIViewRepresentable 1×1 внутри
  контента) находят `UIScrollView`, KVO-ят `contentOffset`/`contentSize` и не трогают
  делегат SwiftUI. `isFollowingBottom` меняется только пока пользователь реально тянет или
  скролл замедляется (`isTracking`/`isDragging`/`isDecelerating`), поэтому рост текста не
  считается уходом вверх. Все автоматические `scrollToBottom`/`scrollToWorking` выходят,
  если читатель выше низа или палец на экране; `force` оставлен для открытия чата, смены
  сессии, отправки и кнопки «вниз». Автопрокрутка стала non-animated, чтобы не дёргаться.
  Стрелка вниз (`arrow.down`) показывается при `!isFollowingBottom`, возвращает к
  `chat-bottom` и снова включает follow. Это чинит «телепорт» во время мыслей/печати и
  дёрганье у нижнего края.
- **Уведомления сборок.** `BuildNotifications.notify` пропускает баннер, если приложение
  активно и `ChatPresence.shared.isInChat` (счётчик видимых `ChatView`, onAppear/onDisappear
  с защитой от повторного входа). В фоне уведомления не подавляются. Результат в чате
  остаётся карточкой Codemagic/GitHub.
- **MEGA.** Причина ошибки «MEGA не ответила вовремя» на живом устройстве — не сеть:
  `WKWebView` создавался без окна, WebKit приостанавливал страницу, и `storage.ready`
  не завершался даже через 40 с (JS-таймаут 30 с при этом тоже не срабатывал). Теперь
  `MegaWebBridge` держит 2×2 прозрачный host в ключевом окне (`attachToWindow`), а если
  окна ещё нет — пробует прикрепить при следующем `prepare`. Причина долгого входа —
  `autoload: true` в `megajs`: `storage.ready` ждал
  загрузки всего дерева файлов. Теперь `autoload: false`, логин проверяет пароль и сразу
  возвращает имя; квота аккаунта читается фоном (`Task { refreshAccount() }`) и больше не
  держит «Входим…» (в JS таймаут 15 с, в Swift — 30 с). Дерево грузится лениво через
  `ensureTree()` (`storage.reload()`, таймаут 120 с) в `save/load/savePath/loadPath`;
  `storage.root` до этого отсутствует. Перед первой выгрузкой/загрузкой Swift вызывает
  `prepare` (таймаут 140 с) и показывает «Читаем файлы в MEGA…», поэтому таймауты
  `savePath/loadPath` больше не включают загрузку дерева. Таймаут JS-логина 30 с,
  Swift-вызова — 40 с.
  `megajs.browser.js` соответствует npm `megajs@1.3.10` (файл тот же).
- `project.yml`: 0.9.19, build 30. User-Agent всех клиентов — `OpenedChat/0.9.19`.
- Проверка: только `ios-build.yml`; форма проверена curl-ом на OpenCode 2.5 в 0.9.14.
  Визуально на iPhone не прогонялось: проверить плавность печати и MEGA-вход на живом аккаунте.

## Состояние 0.9.21

- **Откат 0.9.20.** Пользователь сообщил, что после 0.9.20 прокрутка стала фризить сильнее,
  а ответ начал появляться кусками вместо посимвольной печати. Дерево `Sources` возвращено
  к `9152fe8` (v0.9.19) через `git revert -m 1 5dd4019`.
- Что именно сделало хуже (гипотезы, подтверждённые поведением):
  1. Печать «кусками» — это не сам `RevealedMarkdown` (его логика не менялась), а
     автопрокрутка: троттлинг `scrollChatToBottom` был поднят 0.05 → 0.1 с, поэтому текст
     печатался часто, а вьюпорт догонял его реже — визуально рывки.
  2. Пауза печати на время свайпа + порог «у низа» 28 pt + пересчёт follow только после
     остановки приводили к тому, что лента оставалась без автопрокрутки, текст копился за
     краем экрана и потом прыгал. Порог 100 pt и follow на каждом кадре были частью
     плавности, а не только источником «телепорта».
  3. `MarkdownText.CacheKey` с `Hasher.combine(полный текст)` — хеш всей строки на каждый
     lookup; при создании строк при прокрутке это дороже прежнего NSString-ключа.
- Вывод на будущее: не менять ритм печати и частоту автопрокрутки в одной правке с
  оптимизациями рендера; любые изменения скролла проверять отдельными сборками.
- `project.yml`: 0.9.21, build 32. User-Agent всех клиентов — `OpenedChat/0.9.21`.

## Состояние 0.9.22

- **Причина «фризов» с карточками сборок.** Пользователь уточнил: лагает только чат с
  карточками Codemagic/GitHub. Они при пересоздании строки в `LazyVStack` стартовали с
  состояния `info = nil` / `run = nil` («проверяем…»), затем `.task` заново ходил в сеть,
  карточка разрасталась (статус + артефакты), и всё, что ниже, сдвигалось — визуально
  «пол-экрана прыгает вверх», похоже на фриз. Liquid Glass тут ни при чём и не менялся.
- Исправление:
  1. `BuildCardSizeMemory` (NSCache, ключ `codemagic-<id>` / `github-<id>`) хранит последнюю
     измеренную высоту карточки; `BuildCardHeightMemory` резервирует её через
     `frame(minHeight:alignment: .top)` с первого кадра. Высота только растёт, чтобы
     состояние загрузки не сжимало карточку обратно.
  2. `displayedInfo` (CodemagicStore.buildInfos) и `displayedRun` (GitHubStore.runCache)
     рендерят карточку сразу из кэша стора — пересозданная строка больше не показывает
     короткое состояние загрузки. Список артефактов GitHub тоже кэшируется в
     `GitHubStore.artifactCacheByRecord`.
  3. `poll()` не ходит в сеть повторно, если сборка завершена и данные (включая артефакты)
     уже в памяти.
- `project.yml`: 0.9.22, build 33. User-Agent всех клиентов — `OpenedChat/0.9.22`.
- Проверка: `ios-build.yml`; ощущения на устройстве ждём от пользователя.

## Состояние 0.9.23

- **Стрелка «вниз» при инерции.** `ChatScrollState.cancelInertia()` выключает и тут же
  включает `UIScrollView.isScrollEnabled`, если лента ещё тормозит: установка
  `contentOffset` в это время игнорируется. Кнопка вызывает это до `scrollTo`.
- **Плавный возврат.** `scrollToBottom(animated:)` теперь `easeInOut` 0.45 с вместо
  `easeOut` 0.2 с: 0.2 с читались как прыжок в несколько кадров.
- **Кэш размеров.** `SelectableText.heightCache` хранит `CGSize` (`NSValue`) и проверяется
  до `boundingRect`/`sizeThatFits`, ключ — ширина|шрифт|длина|хеш текста; `countLimit`
  1200, `totalCostLimit` 4 МБ. Раньше для коротких сообщений `boundingRect` считался
  до кэша, то есть на каждой перерисовке. Память: десятки-сотни килобайт на записи.
- **Изоляция стрелки.** `chatScroll` снова `@State` (без подписки), стрелка вынесена в
  `ChatScrollToBottomButton` с `@ObservedObject`. Переключение «у низа / не у низа»
  больше не перерисовывает весь чат со всеми `UITextView`.
- **Свайп назад.** `InteractivePopGesture` теперь ищет навигационный контроллер по цепочке
  `parent`, ставит delegate и включает `interactivePopGestureRecognizer` в
  `viewWillAppear`/`viewDidAppear`/`viewDidLayoutSubviews`/`updateUIViewController` и ещё
  раз с задержкой 0.25 с — SwiftUI отключает жест уже после появления экрана.
- `project.yml`: 0.9.23, build 34. User-Agent всех клиентов — `OpenedChat/0.9.23`.
- Проверка: `ios-build.yml`; поведение на устройстве ждёт подтверждения.

## Состояние 0.9.24

- **Стрелка во время инерции (позже переделано в 0.9.25).** `cancelInertia()`
  останавливает deceleration, затем кнопка анимировала `contentOffset` напрямую
  через `UIView.animate`. На устройстве это уводило ленту ниже содержимого в чёрный
  экран (`adjustedContentInset.bottom` в ручном расчёте), поэтому в 0.9.25 возврат
  снова идёт через `ScrollViewProxy` с отложенным вызовом.
- **Красные ошибки при прокрутке.** Пузыри `message.isError` на iOS 26 больше не
  используют `.glassEffect`: тонированная стеклянная поверхность пересэмплирует фон
  на каждом кадре прокрутки. Они переведены на прежний путь
  `.ultraThinMaterial` + оранжевый градиент — вид почти тот же, стоимость ниже.
  Liquid Glass остальных пузырей и хрома не менялся.
- **Кэш маркеров.** `AgentActionMarker.containsAny` и `stripping` запоминают результат
  по тексту (`NSCache`, 256/128 записей). При пересоздании строки длинный ответ или
  ошибка не прогоняют регулярные выражения заново.
- `project.yml`: 0.9.24, build 35. User-Agent всех клиентов — `OpenedChat/0.9.24`.
- Проверка: `ios-build.yml`; плавность и стрелку на устройстве проверяет пользователь.

## Состояние 0.9.25

- **Стрелка «вниз» без перелёта.** Ручной расчёт `contentOffset`
  (`contentSize + adjustedContentInset.bottom - bounds.height`) на SwiftUI-ленте
  давал цель ниже реального конца, и после тапа экран уходил в пустоту. Ручной
  скролл удалён. Кнопка вызывает `chatScroll.cancelInertia()`, сразу включает
  `follow()`, а через 0.03 с — штатный `scrollToBottom(proxy, animated: true,
  force: true)` к маркеру `chat-bottom`. Индикатор прячется мгновенно, цель всегда
  совпадает с содержимым.
- **Разовый подлаг при первом листании вверх.** Две причины убраны:
  1. `ChatScrollToBottomButton` больше не вставляется через `if`/`transition` в момент
     прокрутки. Кнопка всегда в иерархии, меняются только `opacity`, `scaleEffect` и
     `allowsHitTesting`, поэтому материал не создаётся на ходу.
  2. Отложенные стартовые `scrollToBottom(force:)` (0.05/0.25 с после `onAppear` и
     смены `activeID`) проверяют `chatScroll.isUserInteracting` и не дёргают ленту,
     если читатель уже взялся за неё.
- **Код отдельным блоком.** `MarkdownText` больше не складывает всё сообщение в один
  `NSAttributedString`. `parse` отдаёт `[.prose | .code]`; проза идёт в `ProseText`
  (`SelectableText` с прежним `composed`), а каждый фенс — в `CodeBlockView`:
  скруглённая карточка на `secondarySystemBackground`, подпись языка, кнопка
  «Копировать» с галочкой, `Text(verbatim:)` моноширинным 12.5 и горизонтальная
  прокрутка длинных строк. Выделение теперь живёт внутри прозы или внутри блока кода,
  а не сквозь всё сообщение (осознанный размен ради читаемого кода).
- **Красные ошибки.** Как в 0.9.24: `message.isError` на iOS 26 без `.glassEffect`,
  оранжевый градиент поверх `.ultraThinMaterial`.
- `project.yml`: 0.9.25, build 36. User-Agent всех клиентов — `OpenedChat/0.9.25`.
- Проверка: `ios-build.yml`; на устройстве — стрелка, разовый подлаг, код в ответе.

## Состояние 0.9.26

- **Пузыри без Liquid Glass.** `MessageBubble.bubbleBackground` больше не вызывает
  `.glassEffect` даже на iOS 26: ветка `bubbleGlassTint` удалена. Каждая стеклянная
  поверхность пересэмплирует фон на каждом кадре, а чат почти целиком из пузырей;
  Apple в WWDC прямо не рекомендует Liquid Glass в контентной части скролла. Теперь
  всегда `.ultraThinMaterial` + прежний градиент `bubbleTint`, кромка и тень. Glass
  остаётся в `GlassPillBackground` верхней панели, композере и кнопках.
- **Один `displayText` на строку.** `messageRow` читает `message.displayText` один раз
  и передаёт готовый текст в `MessageBubble` (`let text`). `hasVisibleMessageContent`
  удалён: видимость, маркеры, карточки Codemagic/GitHub используют локальные значения.
  `githubWorkflowRequest` больше не считается дважды.
- **Кэш правил артефактов.** `AgentActionMarker.artifactRules` кэширует результат
  (`NSCache<NSString, ArtifactRulesBox>`, 128 записей, включая `nil`), поэтому
  `ChatView.artifactRules` при пересборке body не прогоняет regex по всем сообщениям.
  `containsStartBuild` и `containsGitHubWorkflowRequest` тоже кэшируются (256 записей).
- **Почему не профайлер.** В окружении агента нет Xcode/SwiftUI и устройства: проверка
  только сборкой `ios-build.yml`. Дальнейшие гипотезы (пул `UITextView`, прогрев
  `MarkdownText.composed`) требуют Instruments на устройстве.
- `project.yml`: 0.9.26, build 37. User-Agent всех клиентов — `OpenedChat/0.9.26`.
- Проверка: `ios-build.yml`; плавность на устройстве проверяет пользователь.

## Состояние 0.9.30

- **`@ / !` в меню скрепки.** `ChatView` больше не рисует отдельную кнопку
  `chevron.up`: меню скрепки содержит «Фото», «Файлы», «Камера», разделитель и
  вложенное `Menu("Команды")` с `@`, `/`, `!`. Все три пункта по-прежнему вызывают
  `insertComposerSymbol`, поэтому подсказки `ComposerAssistPanel` и реальные
  `POST /api/session/{id}/command|shell` не менялись.
- **Переключение вкладок с края.** `TabScreenAppearance` вместо fade + `offset(y:10)`
  + `scaleEffect(0.985)` использует `offset(x: shown ? 0 : max(travel,1) * direction)`
  и короткий fade 0.3 с. `RootView` оборачивает `TabView` в `GeometryReader` и
  передаёт `travel = proxy.size.width`, а `tabDirection` (+1 при переходе на вкладку
  с большим индексом, −1 с меньшим) задаётся в `Binding` выбора `TabView`. Входящая
  вкладка въезжает с правого/левого края экрана, как при push чата. Анимация — только
  render-трансформация, `ScrollView` и его `contentOffset` не трогаются.
- **Exa как веб-поиск.** Новый `ExaSettingsView` (Настройки → Интеграции →
  «Веб-поиск Exa») и `AppStore.connectExa/searchWithExa`. Ключ уходит на сервер
  через `connectKey(integrationID:"exa")`, на телефоне не кэшируется (в отличие
  от провайдеров моделей). Статус берётся из
  `GET /api/integration` → `connections` (`credential` или `env EXA_API_KEY`),
  поэтому ключ, заданный на сервере переменной окружения, тоже виден.
  Проверка поиска — `POST /api/websearch {query,providerID:"exa"}`.
- **Ошибки сервера текстом.** `OpenCodeClient.performRaw` сначала пробует
  распарсить `{message,_tag}` и показывает `message` (например,
  «Web search request failed: exa»), иначе — прежний сырой текст.
- `project.yml`: 0.9.30, build 41. User-Agent всех клиентов — `OpenedChat/0.9.30`.
- Проверка: `ios-build.yml`; на устройстве — меню скрепки с «Команды», направление
  и плавность переключения вкладок, подключение/замена/удаление ключа Exa и
  тестовый поиск.

## Состояние 0.9.38

- **Скачивание голосовых.** `ChatSpeechPlayer.exportAudio(text:store:)` синтезирует
  куски (параллельно, как задачи), проверяет, что все ответы — WAV, и склеивает их
  `mergeWAV` (разбор RIFF-чанков `fmt `/`data`, сборка общего заголовка). Файл
  `Голосовое сообщение.wav` кладётся во временную папку и открывается
  `ActivityView`. Если удалённый TTS недоступен, вся фраза синтезируется системным
  голосом в `.caf`.
- **Карточка.** `SpeakMessageCard` получила кнопку `square.and.arrow.down` со
  спиннером, ошибкой и `.sheet(item:)` с `ActivityView`.
- **Голосовой диалог.** `TranscriptOverlay` получил `onDownload`/`isDownloading`;
  для ответа агента есть кнопка скачивания. `VoiceView.downloadSpeech` использует
  тот же `exportAudio`, показывает алерт при ошибке и sheet с файлом.
- `project.yml`: 0.9.38, build 49. User-Agent — `OpenedChat/0.9.38`.
- Проверка: Codemagic; на устройстве — скачивание из карточки и из мини-чата,
  воспроизведение файла в «Файлах».

## Состояние 0.9.37

- **Голосовой экран.** `answerBanner` перенесён над `waveBlock` (подняты кегли:
  заголовок 10 pt, модели `.footnote`/`.caption`), `statusBlock` опущен под
  `conversationBlock`, шрифт `.footnote.weight(.medium)`, индикатор `.mini`.
  Порядок: topBar → баннер → волна → мини-чат → статус → кнопки.
- **Дочитывание.** `cleanForSpeech` больше не обрезает текст на 900 символах
  (порог 6000). Длинный ответ читается полностью.
- **Инструкции голосового режима.** `AppStore.setVoiceMode(_:sessionID:)` пишет
  ключ `voice-mode` при старте диалога и удаляет при `teardown`: отвечать для
  слуха 2–4 предложениями, без списков/кода/markdown, без воды. Ключ `voice`
  теперь явно запрещает `[[speak: …]]` без прямой просьбы.
- `project.yml`: 0.9.37, build 48. User-Agent — `OpenedChat/0.9.37`.
- Проверка: Codemagic `ios-unsigned`; на устройстве — новый порядок экрана,
  полное дочитывание длинного текста, короткие ответы агента в голосе.

## Состояние 0.9.36

- **Непрерывная озвучка.** `SpeechChunkPipeline` (`Sources/Stores/`) держит
  `Task<Data, Error>` по индексам кусков и отдаёт готовое аудио по запросу.
  `VoiceView.speakChunks` и `ChatSpeechPlayer` планируют синтез следующего куска
  до конца текущего (упреждение 2), поэтому паузы между кусками ≤190 символов
  больше не слышны. При ошибке весь остаток читает системный голос, пайплайн
  очищается.
- **Конец ответа без обрыва.** `AppStore.waitForReply`: убран возврат через 8 с
  после `finish == "tool-calls"`. Теперь решение принимается по `idle`, видимому
  тексту ответа (`OpenCodeMessage.hasVisibleAnswer`) и таймауту «нет изменений»
  (240 с для tool-calls, 120 с для пустого финального assistant). Сигнатура
  активности включает текст частей и статус инструментов. После `waitForReply`
  делается финальный `fetchMessages`, чтобы поймать сообщение, пришедшее в
  последний момент.
- **Черновики.** `AppStore.savedDraft/saveDraft/clearDraft` в ключах
  `openedchat.draft.<sessionID>`. `ChatView` пишет текст с задержкой 0.4 с,
  сохраняет при `onDisappear`, очищает при отправке; при открытии пустой строки
  текст восстанавливается, если не открыта форма агента.
- **Волна.** `VoiceView.waveBlock` уменьшен: высота 142 → 104, радиус 22,
  меньшие внутренние отступы.
- `project.yml`: 0.9.36, build 47. User-Agent — `OpenedChat/0.9.36`.
- Проверка: `ios-build.yml` / Codemagic; на устройстве — длинная озвучка без
  пауз, ответ после долгого инструмента, сохранение черновика, размер волны.

## Состояние 0.9.35

- **Deepgram как третий провайдер.** `SpeechProvider.deepgram`; `DeepgramClient`
  (`Sources/Network/DeepgramClient.swift`) ходит на `https://api.deepgram.com`:
  - STT: `POST /v1/listen?model=nova-3&smart_format=true&punctuate=true&language=ru|en|multi`,
    `Authorization: Token`, тело — WAV; ответ `results.channels[0].alternatives[0].transcript`.
    `multi` — многоязычный Nova-3, сам переключает русский/английский внутри записи.
  - TTS: `POST /v2/speak?model=flux-{voice}-{ru|en}&encoding=linear16&sample_rate=24000&container=wav`,
    JSON `{"text": …}`, ответ WAV. 401/403 → «не принял ключ», 429 → лимит,
    4xx/5xx — `err_msg`/`message`.
  - Проверка ключа: `GET /v1/auth/token`.
- **Голоса.** `DeepgramVoice` — 9 русских (`olga`, `natalia`, `polina`, `andrei`,
  `kirill`, `maxim`, `mikhail`, `nikolai`, `vladimir`) и 8 английских (`sienna`,
  `jordan`, `heather`, `cole`, `warren`, `florence`, `ross`, `maeve`).
  `AppStore.deepgramVoice(for:)` выбирает русский голос при кириллице, иначе
  английский; `deepgramRussianVoice`/`deepgramEnglishVoice` настраиваются отдельно.
- **Хранение.** Keychain `deepgram.api.key`; UserDefaults `deepgram.language`,
  `deepgram.tts.mode` (`deepgram|system`), `deepgram.tts.voice.ru|en`. MEGA
  `backupSettings` пишет `deepgramKey/Language/TTSMode/RussianVoice/EnglishVoice`
  в блок `speech`, `applyBackupSettings` восстанавливает. `VoiceSettingsView` +
  `DeepgramSettingsView` (язык, голоса, проверка ключа, пример русской озвучки).
- **TTS-движок.** `AppStore.voiceSpeech`/`voiceTTSEnabled`/`voiceTTSRequiresEnglish`/
  `voiceUsesRemoteTTS`; `VoiceView.speechEngine` разрешает Deepgram для кириллицы,
  а Groq/Speechmatics — только для текста без кириллицы. `speakChunks` получил
  `.deepgram`. При ошибке TTS остаток читает системный голос.
- **Голосовые от агента.** Маркер `[[speak: текст]]` (новый `AgentActionMarker.speakRequests`,
  вырезается из пузыря вместе с остальными маркерами). `SpeakMessageCard` в
  `AgentActionCards.swift` и общий `ChatSpeechPlayer` делят текст на куски ≤190
  символов, синтезируют через выбранный сервис (Deepgram — по-русски) и играют
  `AVAudioPlayer`; при ошибке — системный голос. `AppStore.syncProjectInstructions`
  пишет инструкцию `voice`, когда активный провайдер настроен: агент вставляет
  маркер по просьбе «озвучь текст», ключ ему не передаётся.
- `project.yml`: 0.9.35, build 46. User-Agent — `OpenedChat/0.9.35`.
- Проверка: `ios-build.yml`; на устройстве — русская озвучка Deepgram, авто-язык
  Nova-3, карточка голосового сообщения и просьба «озвучь текст» в обычном чате.

## Состояние 0.9.34

- **Баннер диалога.** `VoiceView.answerBanner` уменьшен и перенесён под
  `conversationBlock` (мини-чат): строка «ВАМ ОТВЕЧАЕТ» 9 pt, затем речевая
  модель (`AppStore.voiceSpeechModelTitle`: Whisper/`Enhanced · Русский`/`Melia 1`)
  и её провайдер `.caption2` серым, ниже «с агентом» + текущая текстовая модель
  сессии и провайдер (тоже `.caption2`). Раньше при Speechmatics показывалась
  только текстовая модель.
- **Долгое нажатие в мини-чате.** `TranscriptBubble` (новый private-структ в
  `VoiceView.swift`) даёт `onLongPressGesture` с pressed-анимацией (opacity 0.82,
  scale 0.97) и тактильным откликом. Полный текст открывается в `TranscriptOverlay`:
  полноэкранный `.ultraThinMaterial`, карточка с заголовком «Ваша речь»/«Ответ
  агента», кнопкой закрытия, `ScrollView` и `.textSelection(.enabled)`. Закрытие —
  тап по фону или крестик; `.zIndex(20)` поверх контента.
- **Speechmatics TTS.** В документации Speechmatics TTS — preview
  `POST https://preview.tts.speechmatics.com/generate/{voice}?output_format=wav_16000`,
  `Authorization: Bearer`, JSON `{"text": ...}`, ответ WAV 16 кГц. Голоса только
  английские: `sarah` (UK ж), `theo` (UK м), `megan` (US ж), `jack` (US м),
  русского TTS у сервиса нет (FAQ: «We support English»). Поэтому
  `SpeechmaticsClient.speech(key:voice:text:)`, `AppStore.speechmaticsSpeech`, а в
  `VoiceView.speechEngine` — только для текста без кириллицы, иначе системный
  голос. Ключи: `speechmatics.tts.mode` (`speechmatics|system`, по умолчанию
  `speechmatics`), `speechmatics.tts.voice` (`sarah`). Сохраняются в MEGA-блоке
  `speech` вместе с языком/моделью/регионом.
- **Выбор провайдера без верхнего списка.** `VoiceSettingsView` теперь только
  показывает два сервиса (`NavigationLink` в Groq/Speechmatics), активный отмечен
  `checkmark.circle.fill` и бейджем «в диалоге». Переключение — секция
  «Голосовой диалог» внутри `GroqSettingsView`/`SpeechmaticsSettingsView`
  (`store.speechProvider = …`). Секция «Озвучка» из общего экрана удалена:
  Groq настраивается в `GroqSettingsView.audioSection`, Speechmatics — в
  `SpeechmaticsSettingsView.ttsSection` (сегмент Speechmatics/Системный + голос).
- **TTS-движок.** `VoiceView.speak` выбирает `speechEngine` по выбранному
  провайдеру и `AppStore.voiceSpeaksText`; `speakChunks(_:index:engine:)`
  объединяет Groq и Speechmatics, при ошибке остаток читает системный голос.
  `shouldUseGroqTTS`/`speakGroqChunks` удалены.
- `project.yml`: 0.9.34, build 45. User-Agent — `OpenedChat/0.9.34`.
- Проверка: `ios-build.yml`; на устройстве — долгое нажатие в мини-чате,
  английская озвучка Speechmatics и русский системный голос, переключение
  сервиса из его карточки.

## Состояние 0.9.33

- **Настройки «Речь и голос».** Новый экран `VoiceSettingsView` (строка в
  `SettingsView` между сервером и «Интеграциями»): выбор провайдера
  распознавания `SpeechProvider` (`.groq` / `.speechmatics`), статусы ключей и
  переходы в `GroqSettingsView` / `SpeechmaticsSettingsView`. Groq убран из
  секции «Интеграции». Выбор хранится в UserDefaults `speech.provider`.
- **Speechmatics как STT.** `SpeechmaticsClient` (`Sources/Network/`) работает с
  Batch API: `POST https://{eu1|us1|au1}.asr.api.speechmatics.com/v2/jobs/?wait=60&format=txt`,
  multipart `config` (JSON) + `data_file` (wav PCM 16 кГц). Config:
  `{"type":"transcription","transcription_config":{"language":"ru|en|multi","model":"enhanced|standard|melia-1"}}`.
  Для `language=multi` клиент всегда ставит `model=melia-1`. Ответ с `txt`
  используется сразу; если `status=created`, клиент опрашивает
  `GET /jobs/{id}/transcript?format=txt&wait=20` (404 = ещё не готов) до ~75 с.
  Проверка ключа — `GET /jobs/?limit=1` с Bearer. Ошибки 401/403 → «не принял
  ключ», 429 → «слишком много запросов», остальные — `detail/message/error`.
- **Хранение Speechmatics.** Keychain `speechmatics.api.key`; настройки —
  `speechmatics.language`, `speechmatics.model`, `speechmatics.region`.
  Серверный credential не создаётся: аудио идёт с iPhone напрямую, OpenCode его
  не получает. MEGA `backupSettings` пишет блок `speech` (провайдер + ключ +
  язык/модель/регион), `applyBackupSettings` восстанавливает.
- **Голосовой цикл с провайдером.** `AppStore.voiceTranscribe(fileURL:)`
  выбирает `groqTranscribe` или `speechmaticsTranscribe`; `voiceProviderConfigured`
  проверяет ключ выбранного сервиса. Если провайдер — Speechmatics, сессия не
  переключается на Groq-модель: отвечает текущая модель чата. Groq-модель
  включается только при `speechProvider == .groq`; при выходе возвращается
  прежняя. Orpheus используется только при наличии ключа Groq и режиме
  `.groq`, иначе системный голос.
- **Пауза вместо пустой отправки.** `VoiceView.hasSpeechInTurn` ставится в true
  после 5 кадров речи в VAD. Пока речи не было, главная кнопка показывает
  `pause.fill` и вызывает `pauseListening()` (останавливает запись, фаза
  `.paused`); после речи — `finishListening()`. По таймауту 35 с без речи также
  пауза. Подпись под кнопкой удалена, `statusDetail` показывает только текст
  ошибки; осталась короткая строка состояния.
- `SpeechmaticsSettingsView`: ключ, статус, язык (ru/en/multi), модель
  Enhanced/Standard (для multi — Melia 1), регион EU/US/AU, проверка ключа,
  удаление. Ссылки — portal.speechmatics.com и docs.speechmatics.com.
- `project.yml`: 0.9.33, build 44. User-Agent всех клиентов — `OpenedChat/0.9.33`.
- Проверка: `ios-build.yml`; на устройстве — задержка пакетного Speechmatics
  (1–3 с), пауза до начала речи, переключение провайдера и русский системный
  голос.

## Состояние 0.9.32

- **Groq как интеграция.** `GroqClient` (`Sources/Network/GroqClient.swift`)
  ходит напрямую на `https://api.groq.com/openai/v1`: `GET /models`,
  `POST /audio/transcriptions` (multipart, файл `voice.wav`),
  `POST /audio/speech` (`response_format: wav`). Авторизация
  `Authorization: Bearer <ключ>`. Ошибки 401/403 → «Groq не принял ключ»,
  остальные — текст из `error.message`/`message`, без логирования ключа и тела.
  Проверено на локальном сервере: фейковый ключ принимается
  `POST /api/integration/groq/connect/key` (204), затем `GET /api/provider`
  показывает `groq`, а `GET /api/model` — `openai/gpt-oss-120b`,
  `openai/gpt-oss-20b`, `qwen/qwen3.8-27b`, `allam-2-7b` и др.
  `DELETE /api/credential/{id}` убирает серверный ключ.
- **Хранение.** Ключ — Keychain `groq.api.key`; выбранные модели/режим/голос —
  UserDefaults `groq.text.model`, `groq.transcription.model`, `groq.tts.mode`,
  `groq.tts.model`, `groq.tts.voice`. MEGA `backupSettings` переносит и ключ, и
  предпочтения. Локальный ключ нужен потому, что Whisper/Orpheus вызываются с
  iPhone напрямую; текстовая модель работает через сервер.
- **Каталог моделей.** `GroqModels.swift`: `isText`/`isTranscription`/`isSpeech`,
  display names, статический fallback `GroqCatalog` (если сеть недоступна).
  `AppStore.applyGroqDefaults` выбирает `openai/gpt-oss-120b` и
  `whisper-large-v3-turbo`, сохраняя прежний выбор, если модель ещё существует.
- **Текстовая модель в диалоге.** Перед разговором `VoiceView.ensureGroqModel`
  вызывает `AppStore.setSessionModel` → `POST /api/session/{id}/model` с
  выбранной Groq-моделью; прежняя модель запоминается и возвращается после
  закрытия (ждём окончания `busySessions`). `setSessionModel` не требует
  `ModelInfo`, в отличие от старого `switchModel`.
- **Голосовой цикл.** `VoiceView` + `VoiceAudioEngine`:
  `AVAudioRecorder` (WAV PCM 16 кГц, metering) → VAD по `averagePower` (порог
  ~0.16 + адаптивный шум, 5 кадров речи / 9 кадров тишины, максимум 35 с) →
  Whisper → `AppStore.sendPrompt` в текущей сессии → озвучка → авто-прослушивание.
  Таймер 0.06 с обновляет уровни; волна — `Canvas` в `TimelineView` 30 fps,
  левая половина зеркальная (агент), правая — пользователь.
- **Озвучка.** Режим `.system` рендерит `AVSpeechUtterance` в CAF через
  `AVSpeechSynthesizer.write` и играет `AVAudioPlayer` (это даёт metering).
  Режим `.groq` делит текст на куски ≤190 символов (лимит Orpheus 200) и вызывает
  `/audio/speech`; для текста с кириллицей автоматически используется системный
  голос, потому что Orpheus — только английский/арабский. При ошибке Orpheus
  остаток читает системный голос.
- **Перебивание и пауза.** Кнопка во время речи останавливает плеер и сразу
  начинает запись; отдельная кнопка «Остановить» во время распознавания/ответа
  вызывает `AppStore.interrupt`. Если есть `pendingPermissions`/`Questions`/
  `Forms`, после ответа голос говорит «Нужен ваш ответ в чате» и встаёт в
  `.needsAttention`.
- **Вход.** В `ChatView` пустой композер показывает кнопку `waveform` вместо
  неактивной стрелки. Черновик сначала создаётся на сервере тем же
  `createSession`, что и первая отправка, затем открывается `fullScreenCover`.
  Без ключа открывается `GroqSettingsView`, после подключения диалог стартует
  автоматически. `NSMicrophoneUsageDescription` добавлен в `project.yml`.
- `project.yml`: 0.9.32, build 43. User-Agent всех клиентов — `OpenedChat/0.9.32`.
- Проверка: `ios-build.yml`; на устройстве — тактильность диалога (порог VAD,
  пауза после ответа), качество русского системного голоса и переключение модели.

## Состояние 0.9.31

- **Почему Exa «не доходила» до агента.** Ключ сам по себе создаёт credential, и
  встроенный `websearch` умеет им пользоваться, но провайдер поиска не был выбран:
  в `opencode.json` не было `websearch.provider`. Встроенный поиск шёл через
  провайдер по умолчанию и отдавал заметно меньше, чем прямой `api.exa.ai/search`
  с `contents.highlights`. Проверено на локальном сервере: после записи
  `websearch: {provider: "exa"}` вызов `POST /api/websearch` без `providerID`
  уходит именно в Exa (503 `Web search request failed: exa` на фейковом ключе).
- **Что делает connect.** `AppStore.configureExaAgentTools` после успешного
  `connect/key` пишет в глобальный `opencode.json` (`GET /api/config` → первый
  `type == "document"`; тот же путь, что у custom provider):
  `websearch.provider = exa` и `mcp.openedchat-exa = {type:"remote",
  url:"https://mcp.exa.ai/mcp?tools=web_search_exa,web_fetch_exa",
  headers:{"x-api-key": ключ}}`. Затем `POST /api/location/reload` и ожидание
  `GET /api/mcp` (до 3 с) со статусом `connected`. Ключ остаётся на сервере;
  на телефоне не сохраняется. Проверено на `127.0.0.1:4200`: файл конфига +
  reload дают подключённый `openedchat-exa` во всех локациях (MCP handshake
  проходит даже с фейковым ключом, ошибаются только вызовы инструментов).
- **Инструкция сессии.** Пока MCP подключён, `syncProjectInstructions` пишет
  ключ `websearch`: предпочитать `web_search_exa`/`web_fetch_exa`, запросы
  естественным языком, несколько параллельных запросов, встроенный `websearch`
  только как fallback. При отключении ключ инструкции удаляется.
- **Экран Exa.** Секция «Для агента» показывает, подключён ли MCP, список
  инструментов и кнопку обновления (`reloadAPIProfiles`), плюс пояснение, что
  новые инструменты появляются в новой сессии.
- **Анимация вкладок.** Полноэкранный слайд из 0.9.30 убран: `GeometryReader`
  удалён, `TabScreenAppearance` больше не принимает `travel`. Входящая вкладка
  делает короткий сдвиг на 26 pt в сторону направления и fade за 0.2 с
  `easeOut`. Меньше площадь перерисовки Liquid Glass — нет рывков; прокрутка
  чата не затрагивается.
- `project.yml`: 0.9.31, build 42. User-Agent всех клиентов — `OpenedChat/0.9.31`.
- Проверка: `ios-build.yml`; на устройстве — плавность вкладок и то, что агент
  в новом чате вызывает `web_search_exa`/`web_fetch_exa`.

## Состояние 0.9.29

- **Меню `@ / !` без вложенности.** Пункт `/ — команды` больше не Menu с
  подсписком: он вставляет `/` в строку (`insertComposerSymbol`), а команды
  показываются в `ComposerAssistPanel` над композером. Это убирает лаговую
  анимацию раскрытия подменю.
- **Анимация подсказок.** `ComposerAssistPanel` получил `.transition(.composerPanel)`:
  fade + offset 16→0 + scale 0.985→1 при появлении и 8→0 при исчезновении,
  0.28 с. Анимируется только render-слой; inset композера меняется один раз, не
  покадрово. `.animation(value: activeComposerKind)` привязан к символу
  (`@`/`/`/`!`), поэтому ввод запроса не запускает анимацию на каждый символ.
  Фон панели — `AppTheme.cardBackground.opacity(0.97)`, а не
  `ultraThinMaterial`: живой blur над анимируемой/прокручиваемой лентой
  пересчитывался каждый кадр и выглядел как лаги.
- **Команды не эхом в чате.** `performSend` добавляет `OutgoingMessage` только для
  `.prompt`. Для `.command` и `.shell` пузыря пользователя нет: сервер создаёт
  свои synthetic/assistant/shell-сообщения, а прогресс показывает `WorkingBubble`.
  Раньше `/review` висел справа как текст пользователя, пока агент работал.
- **Любой `/имя` — команда.** `submission(for:)` больше не сверяется со списком
  `commands`: достаточно `/` + имя из букв/цифр/`-`/`_` без слэшей. Неизвестная
  команда даёт ошибку `POST /api/session/{id}/command`, а не уходит промптом (иначе
  агент отвечал на текст «/…», что и выглядело как реакция на сообщение клиента).
- **Shell-карточки.** `ShellBubble`/`RunningShellBubble` принимают `directory` из
  `ChatView` и показывают папку выполнения. Ненулевой код: «Ошибка · код N»
  (`shellExitCode` декодируется из `exit`). Примеры в подсказке заменены на
  `pwd`, `ls -la`, `git status`, `git diff --stat`, `git log --oneline -5`;
  текст поясняет, что `!` — терминал, а не GitHub, и что вложенный репозиторий
  требует `cd папка && …`.
- `project.yml`: 0.9.29, build 40. User-Agent — `OpenedChat/0.9.29`.
- Проверка: `ios-build.yml`; на устройстве — плоский пункт `/`, анимация подсказок,
  отсутствие пузыря команды, карточки shell с папкой и кодом.

## Состояние 0.9.28

- **Композер как часть стеклянного chrome.** `GlassRoundedBackground` повторяет
  рецепт `GlassPillBackground`: на iOS 26 — `.glassEffect(.regular, in:)`, ниже —
  `.ultraThinMaterial` + тонкая кромка. Старый градиент/тень `liquidGlassComposer`
  удалён. Кнопки «назад» и «…» используют `ChromeCircleBackground` (тот же серый
  кружок, что у скрепки и кнопок Send).
- **Меню `@` / `/` / `!`.** Кнопка `chevron.up` рядом со скрепкой открывает Menu.
  `insertComposerSymbol` добавляет символ в конец строки, `completeComposer`
  заменяет незавершённый trailing-токен выбранным значением. `ComposerTrigger`
  (новый файл `ComposerAssist.swift`) распознаёт только последний токен, так что
  почта и пути внутри текста подсказки не открывают.
- **Подсказки.** `ComposerAssistPanel` над композером: `/` фильтрует команды из
  `GET /api/command` (`store.fetchCommands`), `@` ищет файлы через `GET /api/fs/find`
  (`store.searchFiles`, debounce 220 мс, limit 20), `!` показывает примеры и
  предупреждение, что строка выполнится в папке проекта. Запросы не пишут в
  `@Published`, поэтому лента не пересобирается.
- **Отправка.** `submission(for:)` в `ChatView` разбирает текст: `!cmd` →
  `AppStore.runShell` (`POST /api/session/{id}/shell`), `/name args` →
  `CommandInvocation` в `AppStore.sendPrompt`, остальное — обычный промпт.
  Команда/шелл не отправляют текст как промпт: сервер не парсит эти префиксы.
  Ответ команды ждёт общий `waitForReply`; шелл после HTTP-ответа забирает
  сообщения и повторяет запрос через 0.35 с, потому что shell-сообщение может
  появиться на кадр позже.
- **Shell в ленте.** `OpenCodeMessage` получил `command/status/output`;
  `isVisible` пропускает `type == "shell"`. `ShellBubble` показывает `$ команда`,
  статус (Готово/Таймаут/Прервано), вывод (до 40 строк, копирование) и
  `RunningShellBubble` — индикатор выполнения. Это render-only, без polling.
- **Вложения `@`.** Выбранные файлы запоминаются в `pickedMentions`; при отправке
  `mentionReferences(in:)` строит `PromptFileReference` (абсолютный путь на
  сервере), а клиент отправляет их в `files: [{uri, name}]`. Случайный `@текст`
  без выбора из подсказок остаётся текстом и ничего не прикрепляет.
- `project.yml`: 0.9.28, build 39. User-Agent всех клиентов — `OpenedChat/0.9.28`.
- Проверка: `ios-build.yml`; на устройстве — прозрачность композера, кружки,
  подсказки `@`/`/`/`!`, выполнение команд и shell-вывод.

## Состояние 0.9.27

- **Карточки сборок без собственного polling.** `CodemagicBuildBubble` и
  `GitHubRunBubble` больше не держат `@State info/run/artifacts` и не запускают
  `poll()` из `.task`. Раньше `LazyVStack` при прокрутке постоянно пересоздавал
  строки, каждая новая карточка сразу шла в сеть и писала в `@Published` стор,
  а любая публикация пересобирала весь чат — отсюда подлагивания именно на
  карточках. Теперь карточка читает `CodemagicStore.buildInfos` /
  `GitHubStore.runCache` и просит `ensureInfo(buildID:)` / `ensureRun(for:)`:
  запрос один на сборку, повторные вызовы coalesce-ятся, ошибки запоминаются,
  чтобы пересоздание строки не долбило сеть. Активные сборки обновляет
  `startMonitoring()` (раз в 20 с). Кнопка «Обновить» — `reloadInfo`/`reloadRun`.
- **Артефакты GitHub.** Список терминального run грузится один раз и кэшируется;
  `rememberArtifacts` теперь бампает `artifactsRevision` (`@Published`), чтобы
  карточка увидела кэш без собственного `@State`.
- **Подсветка кода.** `CodeSyntaxHighlighter` (новый файл) строит
  `AttributedString` с цветами для комментариев, строк, чисел, ключевых слов,
  типов и вызовов; профили языков (swift, python, js/ts, go, rust, c-family,
  ruby, sql, json, yaml, shell, html/xml, generic), результат кэшируется
  `NSCache` (64 записи по «язык|код»). `CodeBlockView` рендерит
  `Text(highlighted(...))`; шрифт 12.5 monospaced задаётся в атрибутах.
  Регэксп — numbered groups, чтобы не зависеть от named-group API.
- **Анимация вкладок.** `RootView` оборачивает содержимое каждой вкладки в
  `TabScreenAppearance`: при активации opacity 0→1, offset 10→0, scale
  0.985→1 за 0.28 с `easeOut`. Это только render-трансформация, offset/scale
  не трогают layout и scroll offset чата. `shown=false` фиксируется до
  `withAnimation` в следующем цикле run loop, иначе SwiftUI склеивает оба
  значения и анимации нет.
- `project.yml`: 0.9.27, build 38. User-Agent всех клиентов — `OpenedChat/0.9.27`.
- Проверка: `ios-build.yml`; на устройстве — плавность на карточках, подсветка
  и анимация вкладок.

## Дальше

1. Собрать Codemagic IPA и проверить на устройстве drag-and-drop, API-меню, таймауты и MEGA на живом аккаунте.
2. Заменить polling прогресса на SSE `/api/event` — меньше запросов, плавнее фазы.
3. Если нужен выбор агента OpenCode (не модели): есть `GET /api/agent`,
   `POST /api/session/{id}/agent {agent}`; сейчас «агенты» в настройках — это модели.
4. Локальный fallback API (старый сервер без `/api/credential`) не умеет удалять активный ключ на сервере:
   после удаления надо выбрать другой ключ. На новых серверах DELETE работает.
5. MEGA — официальный SDK, если неофициальный megajs начнёт ломаться.
6. Google Drive / офлайн-кэш.

## Правила

- Не добавлять комментарии в код без просьбы.
- Не логировать и не коммитить токены/пароли.
