#!/bin/zsh
# Кладёт статику страницы лимитов туда, откуда её отдаёт Caddy
# (https://limits.mac.lan). limits.json пишет само приложение при каждом
# обновлении, поэтому этот скрипт его не трогает.
set -euo pipefail

root="${0:A:h:h}"
destination="${AI_CODE_LIMITS_WEB_DIR:-$HOME/.machine/limits}"

mkdir -p "$destination"
for file in index.html manifest.webmanifest icon-180.png icon-192.png icon-512.png; do
  cp "$root/web/$file" "$destination/$file"
  chmod 644 "$destination/$file"
done
chmod 755 "$destination"
echo "$destination"
