# AGENTS.md — OpenCode Chat

Память проекта для будущих сессий. Читай это первым, чтобы не тратить токены на повторное исследование.

## Суть

iOS-клиент (SwiftUI) к серверу **OpenCode v2** с собственным интерфейсом в стиле ChatGPT.
Репозиторий: `pososisi/opencode-chat-ios` (private). UI на русском.
Поток: пользователь вставляет ссылку из `opencode pair` → токен → проекты → чаты → сообщения/модели.
MEGA — облачный архив памяти (экспорт/импорт сессий OpenCode).

## Сборка и проверка

- XcodeGen из `project.yml`; `.xcodeproj` и `Support/Info.plist` не коммитятся.
- Основной путь: Codemagic, workflow `ios-unsigned` → артефакт `build/ipa/OpenCodeChat.ipa.zip`.
- Резерв/проверка: GitHub Actions `.github/workflows/ios-build.yml` (workflow_dispatch).
- Локально Xcode/Swift нет. Проверка компиляции:
  `gh workflow run ios-build.yml --ref main`, затем `gh run watch <id> --exit-status`.
- Не забывать: артефакт Codemagic должен оставаться `.ipa.zip`.

## Проверенные факты OpenCode v2 (2.4.5)

- Pairing: `GET {origin}/auth/connect/{code}` + `Accept: application/json` → `{"token": ...}`.
  Ссылка одноразовая, 5 минут. Адрес из ссылки — origin.
- API-auth: `Authorization: Basic base64("opencode:" + token)`.
- Используемые эндпоинты:
  - `GET /api/info` → version.
  - `GET /api/project` → массив.
  - `GET /api/model`, `/api/model/default`, `/api/provider` → обёртка `{location, data}`;
    модели/провайдеры зависят от `location[directory]`.
  - `GET /api/integration` → 300+ провайдеров; подключение ключом:
    `POST /api/integration/{id}/connect/key {"key": ...}`.
  - `GET /api/session?project=&limit=&order=desc` → `{data, cursor}`.
  - `POST /api/session {title, location:{directory}, model:{id,providerID}}`.
  - `GET /api/session/{id}/message?limit=200&order=asc`:
    user: `text` сверху; assistant: `content:[{type,text}]`, `error:{message}`, `time.created/completed` в мс.
  - `POST /api/session/{id}/prompt {text}` (ответ игнорируем, ждём опросом).
  - `POST /api/session/{id}/model`, PATCH/DELETE session, PATCH project.
  - `GET /api/session/{id}/permission`, `POST .../permission/{rid}/reply {"decision":"once|always|reject"}`.
  - `POST /api/session/{id}/interrupt`.
  - `GET /api/experimental/session/{id}/export` → `{data:{info,messages}}`.
  - `POST /api/experimental/session/import {info,messages,location}`; 409 = уже существует.
- ATS: arbitrary loads + local networking; иначе HTTP-сервер OpenCode недоступен с телефона.

## Состояние 0.3.0

- Готово: onboarding по ссылке, Keychain, проекты→чаты→сообщения, отправка промпта с polling,
  создание/переименование/удаление чатов, переименование проекта, модели/провайдеры, добавление провайдера ключом,
  выбор модели/дефолтная модель, permission-карточка, остановка генерации.
- MEGA: `WKWebView` + bundled megajs UMD (`Resources/megajs.browser.js`, `mega-bridge.html`).
  Вход e-mail/пароль (+2FA), файл `opencode-chat-memory.json`.
  Сохранение = экспорт всех сессий OpenCode → JSON → MEGA. Восстановление = download → import сессий.
  megajs неофициальный; пароль не сохраняется.
- Удалён старый toggle `cloudEnabled`.

## Дальше

1. Прогнать сборку и проверить на устройстве (Codemagic IPA).
2. Заменить polling на SSE-события; меньше запросов.
3. Вложения/файлы, вывод инструментов, fork/archive чатов, Google Drive.
4. Проверить MEGA на реальном аккаунте (2FA, квоты, большие архивы).
5. Рассмотреть официальный MEGA SDK вместо megajs, если понадобится стабильность.

## Правила

- Не добавлять комментарии в код без просьбы.
- Не логировать и не коммитить токены/пароли.
- Токен GitHub, который пользователь дал в чате, широкий — напоминать отозвать и выдать fine-grained.
