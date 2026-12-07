# OpenCode Chat

Мобильный iOS-клиент к вашему серверу OpenCode с собственным интерфейсом в стиле мобильного ChatGPT.

Приложение не импортирует модели по обычной ссылке: при первом запуске оно просит ссылку подключения из `opencode pair`
(вида `http://host:port/auth/connect/…`), обменивает одноразовый код на токен и дальше работает с API OpenCode:

- `/api/info` — версия сервера;
- `/api/project` — проекты;
- `/api/session` — чаты (sessions) внутри проектов, создание/переименование/удаление;
- `/api/session/{id}/message` — история сообщений;
- `/api/session/{id}/prompt` — отправка сообщения агенту;
- `/api/model`, `/api/provider` — модели и провайдеры сервера;
- `/api/integration/{id}/connect/key` — подключение провайдера по API-ключу (стандартный флоу OpenCode).

Авторизация — HTTP Basic: `opencode:<токен из ссылки>`. Токен хранится в Keychain, адрес сервера — в UserDefaults.

## Что уже есть (0.2.0)

- экран подключения по ссылке `opencode pair` (одноразовой, 5 минут);
- список проектов OpenCode и чатов внутри проекта;
- создание/переименование/удаление чатов, переименование проекта;
- чтение истории и отправка сообщений с ожиданием ответа агента;
- экран моделей и провайдеров с поиском; подключение провайдера по API-ключу;
- заготовка облачной памяти MEGA (UI + протокол `CloudSyncService`);
- адаптивная светлая/тёмная тема, скруглённые пузыри, material-композер.

## Стек

SwiftUI, iOS 16+, проект генерируется через [XcodeGen](https://github.com/yonaskolb/XcodeGen) из `project.yml`.
`.xcodeproj` в репозитории не хранится.

Совместимость: OpenCode v2 (команда `opencode pair`, API `/api/...`). Проверено на OpenCode 2.4.5.
Старый v1 (`opencode web`) использует другой API и не поддерживается.

## Сборка через Codemagic

1. В Codemagic добавь приложение и подключи этот GitHub-репозиторий.
2. Codemagic подхватит `codemagic.yaml` и workflow `ios-unsigned`.
3. Запусти сборку.

Workflow собирает **неподписанный** IPA и кладёт в артефакты файл `build/ipa/OpenCodeChat.ipa.zip`
(см. `artifacts` в `codemagic.yaml`). Скачай его и переименуй в `.ipa` — подходит для Sideloadly/AltStore
(подпись своим Apple ID при установке).

### Резервный вариант: GitHub Actions

В репозитории есть `.github/workflows/ios-build.yml` — запускается вручную (workflow_dispatch), собирает тот же
неподписанный `.ipa.zip` и прикладывает его артефактом `OpenCodeChat-ipa`. Этим workflow проверялась компиляция проекта.

## Локальная сборка (Mac)

```bash
brew install xcodegen
xcodegen generate
open OpenCodeChat.xcodeproj
```

## Важно

- Сервер OpenCode должен быть доступен с телефона (локальная сеть или туннель). Для HTTP-подключений в `Info.plist`
  включён ATS-исключение; позже его можно сузить.
- `opencode pair` выдаёт одноразовую ссылку, которая живёт 5 минут. Если она истекла — получи новую.
- Реальные интеграции MEGA/Google Drive и офлайн-кэш — следующие шаги.
