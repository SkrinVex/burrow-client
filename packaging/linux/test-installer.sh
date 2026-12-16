#!/usr/bin/env bash
# Проверяем реальный артефакт. Никаких системных изменений и запросов sudo.
set -euo pipefail
installer=${1:?путь к .run}
source "$(dirname "$0")/installer.sh"
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
export HOME="$tmp/home with spaces"
export XDG_DATA_HOME="$HOME/.local/share"
deb="$tmp/burrow.deb"
bash "$installer" --verify
cp "$installer" "$tmp/broken.run"
echo broken >> "$tmp/broken.run"
if bash "$tmp/broken.run" --verify >/dev/null 2>&1; then exit 1; fi

# Пакетный менеджер получит только ожидаемые аргументы.
sudo() { echo "$*"; }
choose_manager linuxmint ubuntu debian
[[ $(dependencies) == "apt-get install $deb" ]]
choose_manager manjaro arch
[[ $(dependencies) == 'pacman -S --needed '*libpulse ]]
choose_manager fedora
[[ $(dependencies) == 'dnf install '*pulseaudio-utils ]]
choose_manager opensuse-tumbleweed
[[ $(dependencies) == 'zypper install '*pulseaudio-utils ]]
if (choose_manager unknown) 2>/dev/null; then exit 1; fi

# Подменяем ldd только вне CI, где нет графических библиотек.
if [[ ${CI:-} != true ]]; then ldd() { return 0; }; fi
update-desktop-database() { return 0; }
digest=$(sed -n "s/^digest='\([a-f0-9]*\)'$/\1/p; /^__BURROW_PAYLOAD__$/q" "$installer")
extract_deb "$installer"
install_user
first=$(readlink "$HOME/.local/opt/burrow/current")
[[ -x $HOME/.local/bin/burrow && -s $XDG_DATA_HOME/icons/hicolor/256x256/apps/com.skrinvex.burrow.png ]]
grep -Fx "Exec=\"$HOME/.local/opt/burrow/current/burrow\" %U" "$XDG_DATA_HOME/applications/com.skrinvex.burrow.desktop"
install_user
[[ -x $HOME/.local/bin/burrow && ! -e $first ]]
echo 'Установка и обновление проверены.'
