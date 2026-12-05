# AI Code Limits

Нативное macOS-приложение в строке меню: показывает остатки лимитов **ModelArk Coding Plan**, **OpenCode Go** и **Qwen Token Plan**.

В строке меню `A 80·95  G 90·96·100  Q 100` означает:

- `A` — 5 часов, неделя и месяц ModelArk Coding Plan;
- `G` — 5 часов, неделя и месяц OpenCode Go;
- `Q` — окна Qwen Token Plan (сейчас у Individual это месяц);
- числа — процент оставшегося лимита.

В меню есть шкалы, время сброса и отдельные ошибки по каждому сервису. Обновление — раз в две минуты.

Строка окна компактная, в одну линию: название — остаток — (для месяцев) дневной бюджет — сброс, под ней тонкая шкала. Значки: 📅 `≤3.0%/день` — сколько процентов месячной квоты можно тратить в день, `⟳ 11 д.` — сколько осталось до сброса.

Дневной бюджет считается только для месячных окон: `остаток% / рабочие дни (пн–пт) до даты обновления`, округление вниз до 0,1%, чтобы не перерасходовать к сбросу. Если рабочих дней до сброса не осталось (сброс в выходные), делим на календарные дни. Количество рабочих дней для проверки формулы и точное время сброса — в подсказке при наведении на строку.

Цвет учитывает длительность окна, а не только процент: исчерпанный 5-часовой лимит — временный rate-limit, он лишь приглушается (серый) и не красит весь сервис; неделя при остатке ≤10% — оранжевый; месяц (реальный бюджет подписки) — оранжевый при ≤20% и приглушённый красный при ≤10%. Буква провайдера окрашивается по «бюджетным» окнам (не 5h), каждое число — по своему окну. Красный и оранжевый приглушены и адаптированы к светлой/тёмной теме, чтобы читаться в строке меню.

## Авторизация

Отдельный вход не нужен: приложение использует авторизацию CLI и браузерную сессию.

- **ModelArk Coding Plan:** отдельного входа не нужно — читается cookie сессии консоли BytePlus. Квоты (5 часов / неделя / месяц) отдаёт только консольный API `POST https://console.byteplus.com/api/top/ark/<region>/2024-01-01/GetCodingPlanUsage` вместе с заголовком `X-Csrf-Token` (значение cookie `csrfToken`); публичный OpenAPI того же действия требует подписи AK/SK, а инференс-ключ `ark-...` консоль не принимает. Приложение берёт Cookie-заголовок из `BYTEPLUS_COOKIE` или файла `~/.config/ai-code-limits/byteplus-cookie` (одна строка, можно с префиксом `Cookie:`); регион по умолчанию `ap-southeast-1`, переопределяется `BYTEPLUS_ARK_REGION`. Способы получить заголовок:
  - скрипт `scripts/save-byteplus-cookie.sh` — скопируйте Cookie в буфер обмена и запустите его: сохранит файл (0600) и сразу проверит сессию вызовом API квот;
  - скрипт `scripts/byteplus-cookie.js` (код для browse/Playwright: проверяет сессию вызовом API и вытаскивает HttpOnly-cookie);
  - вручную: DevTools → Network → любой запрос к `console.byteplus.com` → Request Headers → скопировать значение `Cookie:` целиком в файл. В cookie обязан быть `csrfToken`, иначе консоль ответит `InvalidCSRFToken`.
- **OpenCode Go:** `/connect` в OpenCode. Приложение берёт ключ Go из хранилища OpenCode (`~/.local/share/opencode/opencode.db`) и вызывает `GET https://opencode.ai/zen/go/v1/usage`; ключ используется в памяти и не копируется в файлы приложения. Нужны OpenCode CLI и подключённая подписка Go. Показываются окна «5h», «Week» и «Month».
- **Qwen Token Plan:** у Token Plan **нет usage API по API-ключу** — ключ `sk-sp-` даёт доступ только к моделям. Остаток Credits читается через консольный шлюз `home.qwencloud.com` с cookie браузерной сессии (тот же контракт, что у дашборда). Приложение берёт Cookie-заголовок из `QWEN_CLOUD_COOKIE` или файла `~/.config/ai-code-limits/qwen-cloud-cookie` (одна строка, можно с префиксом `Cookie:`). Ключевой тикет `login_qwencloud_ticket` — HttpOnly и живёт ~30 дней, поэтому `document.cookie` из консоли не подходит. Способы получить заголовок:
  - скрипт `scripts/qwen-cookie.js` (код для browse/Playwright, вытаскивает и HttpOnly-cookie);
  - вручную: DevTools → Network → любой запрос к `home.qwencloud.com` → Request Headers → скопировать значение `Cookie:` целиком в файл.

  Показываются окна «5h», «Week», «Month» (какие вернёт API; у Individual сейчас только «Month») и тариф. Приложение не отправляет промпты и не расходует Credits.

Приложение запрашивает только usage API, не отправляет промпты и не расходует квоту. Это неофициальный проект, не связанный с BytePlus/ModelArk, OpenCode или QwenCloud; форматы API могут измениться.

## Сборка и установка

Нужны macOS 14+, Swift и установленный `opencode`.

```bash
./scripts/build-app.sh --install
```

Собирает `dist/AI Code Limits.app`, заменяет `/Applications/AI Code Limits.app` и запускает её. Без `--install` — только сборка. При установке убирается старое приложение `Coding Limits.app` (прежнее имя проекта).

## С телефона

Приложение при каждом обновлении (раз в 2 минуты) пишет ту же сводку в `~/.machine/limits/limits.json` — без cookie и токенов, только проценты, окна и время сброса. Рядом лежит статическая страница из `web/`; её ставит `scripts/install-web.sh`, а `build-app.sh --install` вызывает его сам.

Отдаёт страницу Caddy из `~/dev/machine` по адресу `https://limits.mac.lan` (vhost `limits.mac.lan` в `config/caddy/Caddyfile`). Доступ закрыт сниппетом `lan_allow`, как у `opencode.mac.lan` и `pi.mac.lan`: только Mac, iPhone по Wi-Fi и `opi` для VPN. На iPhone откройте адрес в Safari → «Поделиться» → «На экран Домой» — страница установится как PWA.

Отдельного сервера нет: Caddy отдаёт статику, приложение — только JSON-файл. Если приложение на Mac не запущено, страница покажет последние данные и предупреждение об их устаревании.

Каталог можно переопределить переменной `AI_CODE_LIMITS_WEB_DIR` — например, для проверки без установки:

```bash
dir="${TMPDIR:-/tmp}/limits"
AI_CODE_LIMITS_WEB_DIR="$dir" ./.build/release/AICodeLimitsMenuBar --write-web
python3 -m http.server --bind 127.0.0.1 --directory "$dir" 8000
```

## Проверка и диагностика

```bash
swift build
./.build/release/AICodeLimitsMenuBar --snapshot
./.build/release/AICodeLimitsMenuBar --json
./.build/release/AICodeLimitsMenuBar --raw
```

`--snapshot` печатает разобранные окна, `--json` — тот же снимок в формате страницы, `--raw` — ответы API. `--write-web` пишет `limits.json` в каталог страницы и печатает путь. Токены и cookie в вывод не попадают.
