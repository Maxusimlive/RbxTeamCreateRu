# RbxTeamCreateRu

> Альтернатива **Team Create** для **Roblox Studio** на базе собственного WebSocket-сервера и Luau-плагина (`HttpService:CreateWebStreamClient`).

[![Node.js](https://img.shields.io/badge/Node.js-18%2B-339933?logo=node.js&logoColor=white)](https://nodejs.org/)
[![Roblox Studio](https://img.shields.io/badge/Roblox%20Studio-WebSocket%20Plugin-00A2FF?logo=roblox&logoColor=white)](https://create.roblox.com/)

---

## Возможности

- **Синхронизация в реальном времени:** создание, удаление, перемещение и изменение свойств объектов (`Part`, `Model`, `Folder`, `Script`, `LocalScript`, `ModuleScript`, UI, атрибуты и теги).
- **Точная идентификация (`SyncId`):** каждому объекту присваивается уникальный `GUID`, поэтому переименование и смена `Parent` не ломают синхронизацию.
- **Без фризов и лагов:**
  - **Батчинг и дедупликация** исходящих правок раз в `50 мс`.
  - **Time-Budgeting (`4 мс/кадр`)** в `RunService.Heartbeat` для плавного применения входящих изменений.
  - **Чанковое скачивание сцены** (по 60 объектов в чанке) с прогресс-баром в UI.
- **Подсветка выделения коллег:** видно, какие объекты сейчас выделены у других участников (`Highlight` с цветом каждого пользователя).
- **Undo / Redo:** интеграция с `ChangeHistoryService`.
- **Комнаты с паролем:** поддержка нескольких независимых комнат на одном сервере.

---

## Структура

```text
RbxTeamCreateRu/
├── plugin/                  # Плагин для Roblox Studio
│   ├── init.server.lua      # UI-панель, подключение, прогресс загрузки
│   ├── Network.lua          # WebSocket-клиент (CreateWebStreamClient)
│   ├── Serializer.lua       # Сериализация инстансов, свойств и SyncId
│   └── SyncEngine.lua       # Батчинг, очередь 4мс/кадр, чанки, Highlight
├── server/                  # WebSocket-сервер ретрансляции
│   ├── index.js             # Сервер комнат и ретрансляции
│   ├── package.json
│   └── test.js              # Автотесты сервера
└── README.md
```

---

## Быстрый старт

### 1. Запуск сервера

Требуется **Node.js 18+**.

```bash
cd server
npm install
npm start
```

По умолчанию сервер запускается на `ws://0.0.0.0:8080` (healthcheck: `GET /health`).

#### Как подключить друзей:
- **Локально / по VPN:** запустите сервер на своём ПК и дайте друзьям свой IP из **Radmin VPN** или **Tailscale** (`ws://<ваш-ip>:8080`).
- **Через туннель:** используйте **Cloudflare Tunnel** или **ngrok**.
- **На VPS:** поднимите сервер за Nginx/Caddy с SSL (`wss://your-domain.com`).

Проверка тестов сервера:
```bash
cd server
npm test
```

---

### 2. Установка плагина в Roblox Studio

1. Откройте папку плагинов Roblox Studio:
   - **Windows:** `%LOCALAPPDATA%\Roblox\Plugins\`
   - **macOS:** `~/Documents/Roblox/Plugins/`
2. Скопируйте папку `plugin/` внутрь `Plugins/` (можно переименовать её в `RbxTeamCreateRu`).
3. Перезапустите Roblox Studio.
4. На вкладке **Plugins** нажмите **RbxTeamCreateRu**.
5. Введите адрес сервера, ID комнаты, пароль (если нужен) и свой ник, затем нажмите **Подключиться**.
6. При первом запросе разрешите плагину доступ к адресу сервера в окне **Plugin Management**.
   > Для локального несохранённого плейса при необходимости включите `HttpService` в Command Bar:
   > `game:GetService("HttpService").HttpEnabled = true`
7. Если вы подключились к уже начатой сцене, нажмите **Скачать сцену** — карта загрузится чанками без зависаний.
