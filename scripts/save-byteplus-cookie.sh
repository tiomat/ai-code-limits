#!/bin/zsh
# Сохраняет Cookie-заголовок консоли BytePlus в конфиг AI Code Limits
# и сразу проверяет его вызовом API квот Coding Plan.
#
# Использование (одно из):
#   ./scripts/save-byteplus-cookie.sh                 # берёт Cookie из буфера обмена (pbpaste)
#   ./scripts/save-byteplus-cookie.sh 'digest=…; csrfToken=…'
#   pbpaste | ./scripts/save-byteplus-cookie.sh
#
# Где взять Cookie: ai.byteplus.com (залогинен) → DevTools → Network → любой запрос
# к console.byteplus.com → Request Headers → скопировать значение `Cookie:` целиком.
# Обязателен `csrfToken` — без него консоль отвечает InvalidCSRFToken.
set -euo pipefail

config_dir="${XDG_CONFIG_HOME:-$HOME/.config}/ai-code-limits"
target="$config_dir/byteplus-cookie"
region="${BYTEPLUS_ARK_REGION:-ap-southeast-1}"
url="https://console.byteplus.com/api/top/ark/${region}/2024-01-01/GetCodingPlanUsage"

if [[ $# -ge 1 ]]; then
  raw="$1"
elif [[ -t 0 ]]; then
  raw="$(pbpaste)"
else
  raw="$(cat)"
fi

# Снимаем префикс "Cookie:" и лишние переводы строк: файл — одна строка заголовка.
header="$(print -r -- "$raw" | tr -d '\r\n' | sed -E 's/^[[:space:]]*[Cc]ookie:[[:space:]]*//; s/^[[:space:]]+//; s/[[:space:]]+$//')"
if [[ -z "$header" || "$header" != *=* ]]; then
  print -u2 "Пусто или не похоже на Cookie-заголовок (нужно 'name=value; name=value')."
  exit 64
fi

csrf="$(print -r -- "$header" | tr ';' '\n' | sed -nE 's/^[[:space:]]*([Cc][Ss][Rr][Ff][Tt][Oo][Kk][Ee][Nn])=([^[:space:]]*).*$/\2/p' | head -1)"
if [[ -z "$csrf" ]]; then
  print -u2 "В cookie нет csrfToken — консоль ответит InvalidCSRFToken."
  print -u2 "Скопируйте заголовок Cookie целиком (DevTools → Network → console.byteplus.com)."
  exit 65
fi

work="$(mktemp "${TMPDIR:-/tmp}/byteplus-cookie.XXXXXX")"
trap 'rm -f "$work"' EXIT
http_status="$(curl -sS -o "$work" -w '%{http_code}' --max-time 30 \
  -X POST "$url" \
  -H 'Content-Type: application/json' \
  -H 'Accept: application/json, text/plain, */*' \
  -H 'Origin: https://console.byteplus.com' \
  -H 'Referer: https://ai.byteplus.com/' \
  -H "Cookie: $header" \
  -H "X-Csrf-Token: $csrf" \
  --data '{}')"

if [[ "$http_status" != "200" ]] || ! grep -q '"QuotaUsage"' "$work"; then
  print -u2 "Консоль не приняла cookie (HTTP $http_status). Ответ без секретов:"
  jq -r '.ResponseMetadata.Error | "  \(.Code): \(.Message)"' "$work" 2>/dev/null \
    || head -c 300 "$work"
  print -u2 ""
  print -u2 "Зайдите заново на ai.byteplus.com и скопируйте Cookie свежим."
  exit 66
fi

mkdir -p "$config_dir"
chmod 700 "$config_dir"
print -r -- "$header" >"$target"
chmod 600 "$target"

print "Сохранено: $target (region $region)"
print "Квоты Coding Plan:"
jq -r '.Result.QuotaUsage[]? | "  \(.Level): \(.Percent)% использовано, сброс \(.ResetTimestamp)"' "$work"
