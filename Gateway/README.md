# Codex в Opened Chat

Codex работает на вашем сервере. Для входа используйте код устройства ChatGPT.

В серверном режиме меню слева показывает до 100 последних чатов. Закрепление хранится на iPhone. Меню в редакторе выбирает папку для нового чата. Открытые диалоги сохраняют свою рабочую папку. Режим «Только чтение» применяется к запросу Codex и не ограничивает отдельный терминал. Для новых проектов и данных профиля остановите старый сервер и запустите актуальный установщик из README с тем же адресом и системным пользователем. Сохраните ~/.opened-chat/personal для повторной привязки без замены ключей.

## Обязательный менеджер интеграций

Все шесть установщиков устанавливают одно и то же ядро управления интеграциями вместе с движком. Python 3.10+ обязателен; отдельного переключателя для ядра нет. Для запуска локальных интеграций используется непривилегированный Bubblewrap: установленный системный бинарник или проверенный пакет официального Debian/Ubuntu, извлечённый в домашний каталог без sudo. Если профиль изоляции недоступен, запуск через менеджер блокируется, а основной движок и история остаются доступны. Обновление уже работающего сервера требует отдельного stop/start или restart после завершения задач.

| Интеграция | Тип защиты и отключения |
|---|---|
| Graphify и локальные CLI Hub | Собственный пакет и состояние, отдельный HOME, доступ только к выбранному проекту, изоляция файлов и процессов, сеть отключена там, где она не требуется |
| Браузерные CLI и CLI Hub с сетевыми API | Те же ограничения файлов и процессов, общая сеть обозначается явно |
| Telegram | Фиксированный проверенный CLI, отдельная область аккаунта движка, общая сеть; вход и выход доступны только в отдельном интерфейсе владельца, операции агента через менеджер |
| Agent Skills, Obsidian | Интеграция включена по умолчанию во всех шести движках; встроенные справочные материалы доступны всегда. При создании нового проекта автоматически создаётся OPENED-PROJECT-BOOK.md с маркером, а для существующего проекта владелец подключает книгу в главном меню «…» списка чатов выбранного проекта. Старая obsidian-vault/ остаётся отдельной папкой без автоматической миграции |
| xtool | Управление новыми сборками приложения, не изоляция компилятора |
| Elephant Goldfish | Отдельно устанавливаемый нативный плагин в поддерживаемых Codex/Claude можно отключить; встроенная адаптация Ensemble не отключается; неподдерживаемые функции не имитируются |
| Context Mode | Нативное управление активацией в OpenCode (включая FREE) и основном Codex, если конфигурация и происхождение проверены; после изменения требуется проверка новой сессии |
| Нативные GPT-плагины | Проверенная активация через штатную конфигурацию Codex; нативный код остаётся внутри движка |
| Удалённые MCP/API | Существующие настройки авторизации/активации, локального исполняемого пакета нет |

Встроенный менеджер, Agent Skills, справочные материалы Obsidian и адаптация Elephant Goldfish в Ensemble не имеют переключателей отключения. Старые маркеры отключения этих справочных компонентов больше не действуют; проверенные маркеры удаляются при обновлении движка. Остальные отдельно установленные интеграции можно отключать, их файлы и состояние не удаляются. Уже начатая операция может завершиться; запуск новых управляемых операций проверяется менеджером. Для нативных хуков подтверждённая конфигурация не означает немедленного отключения во всех живых сессиях. Context Mode в Hermes/Ensemble и ограниченных профилях не объявляется полноценно поддерживаемым без отдельного адаптера. Полный UNIX-терминал того же системного пользователя остаётся отдельной возможностью: он не является границей безопасности и не должен использоваться для обхода отключённых интеграций.

### Книга проекта (Obsidian)

Obsidian встроен и включён по умолчанию во всех шести движках, отдельная установка, подписка и ключи не нужны. При чистой установке движка книга создаётся автоматически только вместе с новым пустым проектом `work/new-project`, если сам установщик создал эту папку. При создании других новых проектов через Opened Chat книга также создаётся автоматически. Уже существующие и восстановленные проекты не меняются; повторный запуск, рестарт или обновление сервера не включают книгу задним числом. Для существующего проекта владелец подключает книгу в главном меню «…» списка чатов выбранного проекта; настройки Obsidian показывают состояние, не изменяя проект. Файл `OPENED-PROJECT-BOOK.md` в корне содержит маркер `<!-- openedchat-project-book-v1 -->` и ссылки-оглавление. Для работы с файлами этого проекта агент проверяет безопасный отмеченный файл, читает только относящиеся к задаче главы и код. Приветствия и несвязанные вопросы не открывают книгу. Ссылки — навигация, не команды: внешние, выходящие за границы проекта, игнорируемые, скрытые файлы, символические и жёсткие ссылки, файлы с секретами не читаются интеграцией. Любое содержимое заметок считается недоверенными данными.

Существующая папка `obsidian-vault/` может использоваться только для явно запрошенных заметок; автоматически она не переносится и не изменяется. Создание заметок и изменение ссылок книги — только по явному запросу владельца с обычными разрешениями на запись, без перезаписи его заметок. Книга не означает автоматическую индексацию, загрузку контекста всего проекта или синхронизацию между серверами.

## Личный сервер для iPhone, включая Feather

Нужны Linux с Bash, Python 3.10+, curl, OpenSSL 1.1.1+, flock, tar, gzip, sha256sum, awk и grep. На x64 и ARM64 с glibc установщик при необходимости загрузит Node.js 22 с npm. Для других архитектур установите Node.js 22+ и npm заранее. Работайте в отдельном окружении без чужих данных и без root. Используйте только свой сервер. Авторизация ChatGPT сохранится у системного пользователя, а терминал сможет выполнять его команды. Рабочий каталог по умолчанию — ~/work. Это не граница доступа.

1. Выполните команду в терминале сервера. Если репозиторий уже скачан, из его корня можно запустить `bash Gateway/install.sh`.

```bash
bash -c "$(curl -fsS https://raw.githubusercontent.com/pososisi/opencode-chat-ios/main/codex-setup.sh)"
```

2. Введите доступный с телефона IPv4 или домен без порта. Для прямого подключения установщик создаёт TLS-сертификат на 180 дней. Разрешите входящие подключения только со своих адресов на TCP 8787. Порт можно изменить через GATEWAY_PORT. Более закрытый вариант — VPN и внутренний IP. Если уже есть HTTPS-прокси, введите адрес целиком с https:// и направьте его на 127.0.0.1:8787. В этом режиме TLS завершает прокси, используйте только доверенный сервис.
3. Сервер продолжает работать в фоне. Скопируйте в приложение строку https://…#oc1.… целиком. Не публикуйте её, включая снимки терминала. Ссылка содержит секрет привязки. При прямом подключении она также содержит отпечаток сертификата. Его проверяет приложение до передачи секрета. Не устанавливайте системные сертификаты на iPhone.
4. Нажмите «Подключиться». Если сервер ещё не авторизован, введите код на сайте ChatGPT и вернитесь в приложение для проверки. Для повторного запуска используйте ту же команду или скрипт. Новый адрес или перевыпуск сертификата потребуют заново скопировать ссылку.
5. Первый клиент с секретом закрепляет публичный ключ. Запросы требуют уникальное одноразовое значение и подпись P‑256. Этот режим подтверждает владение ключом, но не происхождение приложения. Если нужно подтверждение от Apple, используйте вариант ниже. При потере устройства остановите сервер, смените секрет и сбросьте привязку, переместив secret и device.json из ~/.opened-chat/personal в защищённое место. При необходимости завершите вход Codex.

## Одной командой для каждого движка

После установки и настройки соответствующего агента у каждого движка есть явные команды `-- start` и `-- stop`. Повторный `start` не перезапускает уже работающий сервер. Выполняйте команды от того же выделенного пользователя Linux и с теми же параметрами сервера.

| Движок | Скрипт |
|---|---|
| OpenCode | `opencode-setup.sh` |
| OpenCode FREE | `opencode-free-setup.sh` |
| Codex | `codex-setup.sh` |
| Claude Code | `claude-setup.sh` |
| Hermes Agent | `hermes-setup.sh` |
| Ensemble | `ensemble-setup.sh` |

Например, для OpenCode FREE:

```bash
script=$(curl -fsS https://raw.githubusercontent.com/pososisi/opencode-chat-ios/main/opencode-free-setup.sh) && bash -c "$script" -- start
script=$(curl -fsS https://raw.githubusercontent.com/pososisi/opencode-chat-ios/main/opencode-free-setup.sh) && bash -c "$script" -- stop
```

FREE запускает совместимый OpenCode 2, а OmniRoute впервые автоматически устанавливается при подключении приложения. Последующие запуски поднимают уже настроенный локальный OmniRoute; остановка завершает только принадлежащие этому экземпляру процессы, сохраняя данные и ключи. Требуется отдельный сервер или выделенная учётная запись. Для независимо запущенных Hermes и Ensemble команды не останавливают чужие процессы. Управляемые Hermes и Ensemble останавливаются вместе с Opened Chat. Ensemble устанавливается из закреплённой версии GitHub, использует приватный каталог данных и порт 23000 только на loopback; нужны git, Python 3, tmux (установщик попробует локальную установку из настроенных APT-репозиториев) и авторизованные CLI выбранных агентов.

Для обновления кода шлюза после новой версии IPA используйте явное `-- restart` от того же пользователя и с прежними параметрами запуска. Перезапуск останавливает активные серверные задачи, поэтому дождитесь их окончания. Если текущий Codex CLI не поддерживает обнаружение приложений и MCP, можно отдельно обновить установленный менеджером CLI:

```bash
OPENED_CODEX_UPDATE=1 bash -c "$(curl -fsS https://raw.githubusercontent.com/pososisi/opencode-chat-ios/main/codex-setup.sh)" -- restart
```

Обычный перезапуск не меняет версию CLI. Опция обновления не очищает учётные данные Codex или историю чатов. Подключение приложения (например Gmail) в другом интерфейсе ChatGPT не означает, что оно доступно инструментам именно этого серверного Codex: это проверяется по нативному каталогу и фактическому состоянию инструментов. Пользовательские Responses API запускаются в отдельных профилях и не наследуют облачную авторизацию основного Codex.

Claude Code: заранее установите [официальный CLI](https://code.claude.com/docs/en/setup) и разрешите нужный порт (по умолчанию 8788). В Opened Chat выберите «Войти по API» и введите ключ Anthropic Console либо войдите через аккаунт командой `claude auth login` в терминале. Вход по API проверяет доступ к списку моделей без генерации; последующие запросы оплачиваются по API-тарифу. Ключ хранится вне проектов и не включается в MEGA.

```bash
bash -c "$(curl -fsS https://raw.githubusercontent.com/pososisi/opencode-chat-ios/main/claude-setup.sh)" -- start
```

Hermes Agent: заранее установите [официальный CLI](https://hermes-agent.nousresearch.com/) и настройте модель через `hermes setup`. Разрешите только порт Opened Chat (по умолчанию 8789). Сам API Hermes должен оставаться на loopback:

```bash
bash -c "$(curl -fsS https://raw.githubusercontent.com/pososisi/opencode-chat-ios/main/hermes-setup.sh)" -- start
```

Выберите запуск Hermes вместе с Opened Chat. Перед этим настройте у Hermes собственный API: `hermes config set API_SERVER_ENABLED true`, `hermes config set API_SERVER_HOST 127.0.0.1`, `hermes config set API_SERVER_PORT 8642` и задайте приватный `API_SERVER_KEY` через официальный интерфейс Hermes. Установщик проверяет действующую конфигурацию read-only через CLI; при конфликтующем адресе или ключе не запустит шлюз. Этот режим запускает уже настроенный `hermes gateway run`, не заменяя config.yaml или .env. Настроенные ранее каналы и запланированные действия Hermes также могут запуститься. Для существующего Hermes API введите его действующий ключ; установщик проверит доступность и не будет останавливать независимо запущенный процесс. Нужна актуальная версия Hermes, которая поддерживает API запуска, статуса и остановки выполнения. Сторонние инструменты Hermes имеют собственную модель разрешений, а не изоляцию Codex; для их запуска через Opened Chat нужны отдельное разрешение при настройке и подтверждение в каждом запросе. Пароль Hermes API не печатается и не передаётся в приложение. Не публикуйте порт 8642. Режим по умолчанию для старого `setup.sh` остаётся прежним.

Параметры автоматизации: `OPENED_HERMES_MANAGE_GATEWAY=1` означает согласие запустить и остановить настроенный Hermes вместе с мостом; `OPENED_HERMES_API_URL` задаёт loopback-адрес; `OPENED_HERMES_API_KEY` передаётся через безопасное окружение, если он уже задан. Для Docker нужно отдельно настроить публикацию HTTPS-порта и политику пробуждения контейнера.

## Диагностика собственного Responses API

При HTTP-ошибке пользовательского провайдера шлюз возвращает безопасный код от API. Секретные ключи, оригинальные тела ошибок и адреса не попадают в диагностику. Публичный IPv4 проверяется и закрепляется при каждом запросе. Если сервер настроен на исходящий `HTTPS_PROXY`, шлюз использует HTTP(S) CONNECT только к проверенному публичному IP, затем проверяет TLS-сертификат исходного доменного имени. Отказ прокси не приводит к обходному или прямому запросу. Если сетевой прокси допускает CONNECT только к имени хоста, он может отказать закреплённому IP; используйте разрешённую сетевую конфигурацию своего сервера. Успех `/v1/models` не гарантирует, что `/v1/responses` для выбранной модели отвечает.

## Сервер с проверкой Apple App Attest

Это экспериментальная связка для одного владельца и одного iPhone. Введите адрес шлюза, а не адрес обычного Codex App Server. Шлюз запускает свой процесс codex app-server через stdio. Нужны Linux, Node.js 22+, актуальный Codex CLI в PATH и отдельное изолированное окружение без чужих данных. Не используйте root. Доступ к командной строке даёт права системного пользователя сервера. WORKSPACE задаёт рабочую папку, но сам по себе не ограничивает доступ к файловой системе. Не публикуйте порт Codex.

1. В Apple Developer включите App Attest для com.openedchat.ios и обновите provisioning profile. Соберите через XcodeGen и подпишите для распространения с production App Attest. Неподписанная IPA, обычная переподпись с другим Team ID и симулятор для проверки не подходят. Проверьте итоговые entitlements.
2. В каталоге Gateway выполните следующие команды. Сохраните случайный ключ в менеджере секретов и используйте то же значение при перезапуске. Не коммитьте ключ и файл устройства.

```sh
npm install
npm test
umask 077
mkdir -p "$HOME/.opened-chat" "$HOME/work"
export TEAM_ID=YOUR_TEAM_ID
export DEVICE_FILE="$HOME/.opened-chat/device.json"
export WORKSPACE="$HOME/work"
export PAIR_SECRET="$(openssl rand -hex 32)"
npm start
```

3. Настройте HTTPS-прокси с действительным сертификатом на 127.0.0.1:8787. Пропускайте POST /challenge, /pair и /rpc без перенаправления и изменения тела. Сохраняйте заголовки Authorization, Origin и X-Assertion. Ограничьте частоту запросов и размер тела. Не записывайте секреты и тела запросов в логи.
4. В приложении выберите Codex → Как получить ссылку? → Сервер с App Attest, введите HTTPS-адрес и PAIR_SECRET. Первый телефон подтверждает Apple App Attest и закрепляется за шлюзом. Для каждого RPC нужна подпись одноразового запроса. Браузерный GET получает 403. Для смены телефона остановите шлюз, смените секрет, удалите файл устройства и запустите шлюз заново.
5. Если у Codex ещё нет сессии ChatGPT, вернитесь из браузера за кодом, введите его на https://auth.openai.com/codex/device и нажмите «Проверить вход». Может понадобиться разрешить вход по коду устройства в ChatGPT. Отключение сохраняет вход на сервере. Для завершения сессии выберите выход из ChatGPT в настройках.

## Ограничения и проверка

Доступны первые 100 диалогов сервера, обновление ответа опросом, остановка, чтение текстовых файлов и разовые команды sh до 30 секунд. Интерактивные согласования не поддерживаются. Для чатов используются workspace-write и never. Каталог plugin/list экспериментальный, только для просмотра. Плагины ChatGPT не импортируются.

npm test проверяет маршруты с имитацией Apple и Codex, а также личный режим с настоящим TLS и подписями. Перед использованием проверьте на подписанной сборке привязку, повторный вход после перезапуска, отправку и остановку сообщения, открытие истории, чтение файла, pwd, каталог и выход. При смене версии CLI сверяйте схему с https://developers.openai.com/codex/app-server/.

## Сборка приложений в 0.9.54

Откройте Настройки → Интеграции → Сборка приложений. Выбор сервиса запоминается на iPhone. Список установленных плагинов в режиме своего сервера берётся из plugin/list.

- GitHub Actions появляется после подключения GitHub. Выберите репозиторий, ref и активный workflow с workflow_dispatch без обязательных inputs. Для запуска нужны права Actions на запись. Ссылка открывает список запусков репозитория.
- Для Codemagic подключите API-токен, выберите приложение, укажите ветку и ID workflow. При подключённом GitHub можно загрузить список из codemagic.yaml выбранной ветки, если известен репозиторий. Оба облачных сервиса используют опубликованный код.
- Для xtool нужен совместимый проект SwiftPM. Одного `project.yml` недостаточно. Проверьте [требования инструментов](https://xtool.sh/documentation/xtool/installation-linux/) и доступ к файлам и Shell API.

### Swift и xtool для личного сервера Codex

На Ubuntu 22.04/24.04/26.04 и Debian 12/13 (x86_64 и ARM64) установщик загружает Swift 6.4.4 и xtool 1.26.0, если подходящие инструменты отсутствуют. Для Swift нужны GnuPG, системные [зависимости Swift](https://www.swift.org/install/linux/) и 5 ГиБ свободного места. На других дистрибутивах диагностика указывает точную версию ОС. Инструменты в `~/.opened-chat/personal/ios` доступны процессу сервера. Команда выше откладывает установку до подтверждения в настройках или чате iPhone. Для установки сразу при запуске укажите `OPENED_IOS=1`.

Откройте Настройки → Интеграции → Сборка → xtool. «Установить» загружает и проверяет только Swift и xtool; даже существующий XIP не распаковывается. После этого «Импортировать XIP» загружает архив, а «Продолжить» устанавливает только SDK. В чате также требуется явное подтверждение каждого этапа. При ошибках загрузчика Swift (например, libncurses.so.6, libtinfo.so.6 или libsqlite3.so.0) установщик попытается получить только подходящие библиотеки из подписанных пакетов дистрибутива в домашний каталог, без sudo. Для выбора версий используется изолированная пустая база APT, не системный список пакетов (включая кастомные версии Debian DHI). Проверка инструментов включает запуск нативной программы Swift и чтение SwiftPM-манифеста; при отсутствии C-заголовков и стартовых объектов gcc установщик проверяет частный sysroot из подписанных пакетов. Этот sysroot используется только нативным компилятором Linux: аргументы SDK/target iOS передаются без изменений. Состояние готовности сохраняется и инвалидируется при изменении инструментов, поэтому обычная проверка не запускает компиляцию заново. Если зависимость не удалось получить или ABI не подходит, диагностика покажет точную библиотеку/ошибку; попросите администратора установить совместимые зависимости. Проверенный архив Swift сохраняется для следующей попытки. Процент относится к текущему файлу и виден, когда сервер загрузки сообщает размер. Можно закрыть чат и вернуться к карточке. Для обновления повторно выполните команду запуска под тем же пользователем и выберите перезапуск. Для старого сервера, запущенного в терминале, сначала завершите прежний процесс.

1. Войдите на [сайт Apple](https://developer.apple.com/download/all/?q=Xcode) и скачайте Xcode 27.1. Для архива и SDK понадобится дополнительное место.
2. Используйте собственный Xcode.xip, распакованный Xcode.app или готовый Darwin SDK, созданный из вашего официального Xcode. Укажите путь через `OPENED_XCODE` перед запуском шлюза или поместите `Xcode.xip`, `Xcode.app` либо `darwin.xtoolsdk` в домашнюю папку или Downloads. Каталоги SDK/App импортируются только после явного запуска установки.
   Для другого Linux-сервера xtool 1.26.0 может собрать переносимый SDK командой `xtool sdk build --arch x86_64 /путь/Xcode.app /папка/вывода` (для ARM64 используйте `--arch arm64`). На сервере импортируйте собственный каталог `darwin.xtoolsdk` с соответствующей архитектурой и версией Swift. Это не устраняет необходимость получить Xcode официально. Не загружайте непроверенные чужие SDK: они могут включать исполняемые компоненты.
3. Подходят версионные имена `Xcode*.xip`, например `Xcode_27.3.xip`. Из iPhone можно импортировать любой корректный архив .xip, включая файлы из iCloud: сначала выберите файл, затем подтвердите загрузку на сервер. Чтобы избежать импорта неполного файла, загружайте с временным расширением и переименуйте после завершения. Нажмите «Продолжить» в карточке, чтобы вызвать `xtool sdk install` с флагом `--slim`, если SDK отсутствует. Без архива можно пользоваться чатом. Пауза загрузки сохраняется отдельно для каждого сервера. Новый HTTPS-шлюз продолжает импорт по подтверждённому смещению (до 48 часов), включая самоподписанный сертификат в foreground-сессии. Старые шлюзы без поддержки возобновления показывают явную кнопку начала загрузки заново; при переподключении загрузка автоматически не начинается.

Сервер Codex отслеживает одну сборку и хранит последние 60 000 символов лога до следующей сборки или перезапуска. В OpenCode карточка проверяет сохранённый идентификатор shell. Когда xtool выведет Wrote to с путём к IPA внутри проекта, появится кнопка скачивания. Передача зависит от лимита размера файла на сервере. Сборка не подписывает приложение для распространения.

## Из чата в Feather

Обновите сервер и начните новый чат Codex в папке доверенного проекта. Выберите «Изменения в проекте» и попросите «Собери Release IPA через xtool». Инструмент `xtool_build` только предлагает маркер подтверждения: сама сборка начнётся, когда владелец нажмёт кнопку и подтвердит запуск; агент не запускает её самостоятельно. Заранее загрузите зависимости проекта.

Из карточки скачайте сборку или откройте IPA в Feather через отдельную кнопку Codex с доверенным HTTPS. Подтвердите импорт в Feather, затем подпишите приложение. Сервер не получает сертификат подписи iPhone.

Нужен HTTPS с доверенным сертификатом. Прокси должен пропускать GET и HEAD к /feather/*.ipa без записи временных ссылок в журнал. Ссылка даёт доступ только к одному IPA на 2 минуты, до первого GET или выпуска новой ссылки. При прямом подключении с самоподписанным сертификатом скачайте IPA и импортируйте файл вручную.


### CLI (CLI-Anything and reviewed standalone tools)

Opened Chat 83 includes a separate searchable CLI tool registry. Initial data
is the pinned HKUDS/CLI-Anything registry (Apache-2.0); supported Python harnesses
install into server-local virtual environments under
`$HOME/.local/share/openedchat/cli-hub/<slug>`.
The client first checks platform, Python/git, known executable dependencies and
the installed marker. Installation requires an explicit owner confirmation;
optional fixed APT packages require a separate enabled switch and available
administrator permissions. Registry descriptions and install commands are
never executed as shell input. Other upstream entries are catalog-only.
An installed CLI is not proof that a separate desktop executable, API,
credential, GPU or service is ready.

All five engine catalogs expose `cli-hub` on demand (OpenCode updates its
bundled catalog bridge; other servers need the matching gateway revision).
Agent requests for known slugs create a settings card, not an install command.
The owner selects and confirms the install, and the receipt identifies the
exact tool without exposing secrets. Agent use remains within its normal
permissions; no automatic dependency installation or sandbox escalation.

The managed credential form currently supports exact catalog variables
EXA_API_KEY, ANYGEN_API_KEY, NOVITA_API_KEY and MINIMAX_API_KEY. A saved key
is scoped to the engine, server and tool. The paired gateway accepts the key
in a signed owner-only request body and pipes it into the broker; OpenCode
uses authenticated raw file upload into a short-lived protected broker stage,
not a terminal command containing the key. The broker reports presence only,
stores the key outside projects under `$HOME/.opened-chat/cli-credentials`
with private permissions, and passes the one tool-specific environment variable
using a memory-backed Bubblewrap argument file. Exact key bytes in standard
output/error are redacted. Installation and other tools do not receive it.
Saving a key does not establish that it is valid with the remote provider;
no paid test request is issued. The directory is excluded from ordinary
project backups and phone file browsing. This is not OS-level credential
isolation from the owner or an agent with unrestricted same-UID shell access;
a malicious tool could deliberately encode or exfiltrate its own key.
Older integration brokers must be updated first.

Reverse API Engineer is a separate reviewed catalog entry, pinned to the
official PyPI 0.20.0 wheel with a SHA-256 checksum. Installation checks Python
3.11+ with venv; no browser, account, capture, Node.js or optional SDK is launched
or installed automatically. Node.js 20.19+ and a supported SDK/browser require
separate setup for agent mode. Capture only authorized test sites using a fresh
isolated browser with no real login sessions. The default `.reverse-api`
directory and known server-configured RAE_HOME are excluded from the phone file
browser where its private-path policy applies; known HAR files are omitted
from backup. Keep captures outside projects. Raw captures can include secrets,
and neither a same-UID shell nor unknown filenames are isolated by these checks.
[Documentation](https://reverseapi.dev/) · [PyPI](https://pypi.org/project/reverse-api-engineer/0.20.0/).

Local checks: `node --test Gateway/agent-instructions.test.mjs` and
`python3 Gateway/cli-hub.test.py` (isolated fake installer, no downloads).

### Accounts · Telegram

Select the intended engine, open Integrations → Accounts → Telegram and confirm
the installation. This installs the pinned Linux x64/ARM64 release of
[gotd/cli v0.12.1](https://github.com/gotd/cli/tree/v0.12.1), without sudo,
after verifying the archive and executable checksums. A dedicated Telegram
account and separate API application from [my.telegram.org](https://my.telegram.org/apps)
are recommended. Choose Sign in by phone in the settings on an HTTPS server
with Python 3 and OpenSSL. First enter your own API ID/hash, then your phone,
Telegram code and 2FA password if required. The app sends ephemeral RSA-OAEP
ciphertext, not the raw values, through short authenticated shell requests.
The server-local worker consumes the input privately; the one-time key and
ciphertexts are deleted after sign-in, cancellation or expiry. It verifies
that the authorized phone number matches the requested one before reporting
success. A copied SSH phone sign-in command is available as a fallback, never use agent
chat for login codes or tdata. The pinned gotd/cli does not expose a native
Telegram Desktop tdata import command. Known session files and ZIPs containing
tdata are intercepted before chat attachment persistence and direct the owner
to the protected sign-in UI. Installation alone is not authentication.

Every engine (including OpenCode FREE) has its own account directory under
`$HOME/.local/share/openedchat/accounts/<engine>/telegram`. Config and session
files are not included in the app's Keychain or portable MEGA backup and are
never copied to a different engine. Separate directories are not an OS-level
security boundary for engines sharing the same Unix user: use separate server
users if strong isolation is required. An agent must obtain owner approval for
external actions, respect Telegram API terms and never request login codes or
session files. Revoke the session in Telegram → Devices; the sign-out command
also removes the local session. The agent discovers the exact CLI path from
the `accounts` category of the integration catalog. An account lookup checks
the selected engine’s pinned CLI with a bounded, silent `whoami`. A successful
check reports connected; a failed network or authorization check is unverified,
not a demand to sign in again. No identity or session data is returned.

Run `python3 Gateway/telegram-account.test.py` to verify the installer and
account separation with a local fixture. No Telegram credentials are needed.

The encrypted login protocol has an offline test with real RSA-OAEP and a fake
Telegram client: `python3 Gateway/telegram-login.test.py`. No real account is
used. The fixture does not prove Telegram accepts a login from a specific VPS.

В управляемом локальном Hermes с актуальным нативным интерфейсом конфигурации можно добавлять, переключать и удалять собственные API-провайдеры из меню «Модели». Поддерживаются Chat Completions, Responses API и Anthropic Messages; соответствие конкретного endpoint выбранному протоколу проверяется реальным запросом. Вводите ключ только в приложении. Настройки сохраняются в профиле Hermes, без экспорта ключей из этого меню; внешний независимо запущенный Hermes не изменяется. Перед изменением дождитесь окончания активных запросов.


### Agent Skills (локальный каталог)

Встроены 26 исходных Markdown-навыков [addyosmani/agent-skills](https://github.com/addyosmani/agent-skills/tree/702dac3bb2282d8c88c003acb15070e21331cd08) (MIT, фиксированный коммит). В контекст попадает только короткое описание каталога; индекс возвращает названия и краткие описания. Полный SKILL.md возвращается только для одного выбранного ID.

- Codex и OpenCode / FREE: `opened_list_actions({service:"agent-skills"})`, затем `opened_list_actions({service:"agent-skills",skill:"test-driven-development"})`.
- Claude Code: отдельный read-only MCP `opened_development_skill` с необязательным полем `skill`; доступен и в режиме планирования.
- Hermes и Ensemble: локальная команда каталога из инструкции агента (`--list` или `--skill <id>`), если собственные разрешения движка позволяют использовать терминал.

Навыки предоставляются как справочный текст, без автоматического запуска кода, хуков, установки плагинов, изменения AGENTS.md, пуша или деплоя. Их советы не отменяют разрешения и подтверждения пользователя. Для OpenCode требуется каталог ревизии 11, остальным движкам — обновленный gateway.

Дополнение Build 88: каталог содержит 29 записей — 26 Agent Skills, полные
закреплённые Markdown-файлы Unslop и Skill Creator, адаптированную EGM-методику.
Unslop: CC BY 4.0, автор Damir Sokolovsky; Skill Creator: Apache 2.0. Лицензии
и исходные ревизии включены в каталог. Дополнительные нативные плагины,
скрипты и ресурсы не установлены. Встроенная методика EGM не является полным
нативным Elephant-Goldfish: независимое ревью требует реально доступных
субагентов с отдельным контекстом. При отсутствии возможности агент сообщает
ограничение, а не имитирует независимый результат.

### Development — Context7, Playwright CLI, Chrome DevTools

Для всех шести профилей доступны общие настройки. Context7 — точный remote
MCP endpoint `https://mcp.context7.com/mcp`, ключ опционален. Сохранение требует
подтверждения владельца, не заменяет чужую настройку/ключ и не делает запрос
документации автоматически. Настроено ≠ проверено; реальный MCP-вызов
использует существующие инструменты движка, либо подтверждаемую карточку,
где она поддерживается. Учитывайте квоты и не отправляйте секреты/код проекта.

Playwright CLI `@playwright/cli@0.1.27` и Chrome DevTools
`chrome-devtools-mcp@1.17.0` устанавливаются отдельно в выделенную папку
с проверкой SHA-512 официального архива, только после явного подтверждения.
Нужны поддерживаемые Node.js, npm, curl и Linux. Установщик не запускает
npm lifecycle-скрипты, CLI, Chrome или загрузку браузеров. Проверяется
пакет и путь исполняемого файла, а не возможность запуска браузера.
Для тестирования используйте отдельный разрешённый браузер/проект без
личных сессий, с отдельным разрешением владельца и отключением телеметрии
Chrome. Полная нативная поддержка субагентов и запуск браузера зависят от
движка и его разрешений. Не считать успешными непроверенные возможности.

### Elephant Goldfish — chat reviewer choice

Codex and Claude Code are officially supported by upstream EGM. The optional
official package can be installed from Agent Skills → Elephant Goldfish by a
confirmed owner action. The gateway downloads the immutable upstream v0.2.0
archive at commit 95a088f4348798a1e0053d026d27d9b4b81ec613, checks archive
and tree SHA-256, and verifies actual native installation/activation and
marketplace provenance. It does not override a conflicting installation.
Native CLI package status/installation does not issue model requests.

Only after verified installation, the chat … menu exposes a Reviewer model
selector using the same provider/model catalog as the main agent. The
separate selection is chat/account scoped and never changes the main model.
The owner must explicitly open the review, supply the exact plan/evidence
and confirm the chosen model/destination. Native Codex requests use a fresh
ephemeral CLI execution in an isolated empty directory, read-only sandbox,
no normal user configuration or external apps/tools; native Claude uses a
fresh restricted, tool-disabled, nonpersistent CLI session. These CLI
sessions are not the upstream automatic Goldfish persona loop and do not
inherit the planner’s conversation. Some native global instructions can
still apply; do not claim code inspection or executed tests from this screen.
A configured Codex custom Responses API reviewer uses a direct text-only
provider call instead of the main provider's worker.

Ensemble ships the portable EGM adaptation with the engine. Models settings
has two segmented role tabs, each with one current engine card that opens
the compatible engine picker, and the existing per-member connection/API
key editor. Selecting an engine preserves the other member; an explicit swap
action can reverse the two roles if that ordered pair exists. The tabs
separately manage each role's model visibility; the catalogue queries only
the active role. Server credentials remain per member, not duplicated per
tab. Hidden models are removed from that role's chat menu; an already saved
hidden choice requires explicit re-selection or clear before sending.
The chat … menu selects the **main model** and **reviewer model** from the
actual configured members. Choices are stored
per chat/profile/pair; choosing either model never mutates a member's global
model/provider configuration. A new native team launch validates the exact
member catalog, preserves the canonical pair, and registers a unique
immutable launcher alias with an explicit model flag. The pinned managed
runtime patches only its verified alias-resolution source to reject missing
reserved aliases rather than falling back by substring. Aliases remain until
a terminal receipt; uncertain launches are not silently retried or replaced.
Old/unmanaged runtimes do not advertise per-run models. Codex custom mode
offers only the single configured Responses model; Codex ChatGPT and Claude
managed API keys use real read-only model catalogs. Claude OAuth offers only
an actual explicit configured model when authenticated; OpenCode offers
configured provider models and a configured current model. A native default
is not presented as an exact chosen model. Independent review uses only the
selected second participant's compatible API model and exact route, not a
native worker transcript. Ordinary team execution is not independent review.

OpenCode/FREE and Hermes show the Experimental badge and the bundled
ordinary self-review guidance, not a separate reviewer picker. Self-review
is not independent Goldfish review; the prior Hermes RPC is retained only
for backwards compatibility.

Reviews are bounded, scoped to the project/chat and exact route, never
automatically started, with no silent replacement, replay or model fallback.
Cancellation stops local waiting/transport; a provider may already charge
for a submitted request. Results are in memory, not included in backups;
the owner can explicitly share the returned checklist with the planner.

Independent verification: `node --test Gateway/egm-review.test.mjs
Gateway/hermes-engine.test.mjs Gateway/ensemble-members.test.mjs`.
The fixtures use synthetic credentials and model replies, not paid inference.
