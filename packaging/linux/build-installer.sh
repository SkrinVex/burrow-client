#!/usr/bin/env bash
# Один файл с уже собранным пакетом. Второй экземпляр bundle не нужен.
set -euo pipefail
version=${1:?версия}
out=${2:-dist}
[[ $version =~ ^[0-9]+[.][0-9]+[.][0-9]+$ ]]
deb="$out/Burrow-$version-linux-amd64.deb"
installer="$out/Burrow-$version-linux-x64.run"
[[ $(dpkg-deb -f "$deb" Version) == "$version" ]]
[[ $(dpkg-deb -f "$deb" Architecture) == amd64 ]]
ar t "$deb" | grep -Fx data.tar.xz >/dev/null
sha=$(sha256sum < "$deb" | cut -d' ' -f1)
{
  sed -e "s/@VERSION@/$version/g" -e "s/@SHA256@/$sha/g" "$(dirname "$0")/installer.sh"
  printf '\n__BURROW_PAYLOAD__\n'
  cat "$deb"
} > "$installer"
chmod 755 "$installer"
