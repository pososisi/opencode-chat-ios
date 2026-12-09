# AGENTS.md — OpenCode Chat

Память проекта для будущих сессий. Читай это первым, чтобы не тратить токены на повторное исследование.

## Суть

iOS-клиент (SwiftUI) к серверу **OpenCode v2** с собственным интерфейсом в стиле ChatGPT.
Репозиторий: `pososisi/opencode-chat-ios` (private). UI на русском.
Поток: пользователь вводит адрес сервера и пароль `OPENCODE_PASSWORD` либо вставляет ссылку из
`opencode pair` → токен → проекты → чаты → сообщения/модели.
MEGA — облачный архив памяти (экспорт/импорт сессий OpenCode).

## Сборка и проверка

- XcodeGen из `project.yml`; `.xcodeproj` и `Support/Info.plist` не коммитятся.
- Основной путь: Codemagic, workflow `ios-unsigned` → артефакт `build/ipa/OpenCodeChat.ipa.zip`.
- Резерв/проверка: GitHub Actions `.github/workflows/ios-build.yml` (workflow_dispatch).
- Локально Xcode нет. Проверка компиляции:
  `gh workflow run ios-build.yml --ref <branch>`, затем `gh run watch <id> --exit-status`.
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
  - `POST /api/session/{id}/interrupt`.
  - `GET /api/experimental/session/{id}/export` → `{data:{info,messages}}`.
  - `POST /api/experimental/session/import {info,messages,location}`; 409 = уже существует.
- ATS: arbitrary loads + local networking; иначе HTTP-сервер OpenCode недоступен с телефона.

## Состояние 0.4.1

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
- Модели: `ModelPickerView` и `ModelsView` группируют по провайдерам и сортируют по имени;
  в каждой секции есть `ProviderAPIRow` («Выбрать API»).
- Настройки: `ProviderPreferencesView` — тумблеры провайдеров и моделей. Скрытые остаются серыми,
  не попадают в выбор модели. Списки в `UserDefaults` (`opencode.disabled.providers`,
  `opencode.disabled.models`).
- Таймауты API: `APITimeoutMonitor` парсит `retryAfterMs`, `retry_after*`, ISO, Unix, `in/after`,
  `HH:MM:SS`, `at 15:30`; `AppStore` хранит до `Date` в UserDefaults и показывает `APITimeoutBadge`
  рядом с активным API/провайдером.
- Провайдер-поиск в AddProvider всегда виден; выбранный провайдер можно поменять.
- Из главного списка проектов убрано относительное время («секунды»).
- MEGA: `WKWebView` + bundled megajs UMD; вход e-mail/пароль (+2FA), файл `opencode-chat-memory.json`.
  Исправлен мост: `evaluateJavaScript` теперь получает `true`, а не Promise async-функции —
  это и давало «JavaScript execution returned a result of an unsupported type».
  Страница грузится через `loadHTMLString` с `baseURL https://mega.nz`, а `megajs.browser.js`
  инлайнится в HTML: с `file://` WKWebView блокировал fetch к `g.api.mega.co.nz`.
  Ошибки MEGA (-9, -26, -6, -4) переводятся в понятные сообщения; пароль не сохраняется.
- `project.yml`: MARKETING_VERSION 0.4.1, build 5.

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
- Токен GitHub, который пользователь дал в чате, широкий — напоминать отозвать и выдать fine-grained.
