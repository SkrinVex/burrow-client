#!/usr/bin/env bash
# Шаблон самораспаковывающегося установщика. Сборка в build-installer.sh.
set -euo pipefail
version='@VERSION@'
digest='@SHA256@'

fail() { echo "Burrow: $*" >&2; exit 1; }

choose_manager() {
  local id
  for id in "$@"; do
    case "$id" in
      debian|ubuntu|linuxmint) manager=apt-get; return ;;
      arch|manjaro|endeavouros) manager=pacman; return ;;
      fedora) manager=dnf; return ;;
      opensuse-tumbleweed) manager=zypper; return ;;
    esac
  done
  fail "Дистрибутив не поддерживается. Воспользуйтесь сборкой tar.gz из релиза."
}

# Устанавливаем только системные зависимости с повышением прав. В Debian
# штатный пакетный менеджер также отвечает за обновление и удаление клиента.
dependencies() {
  local -a packages=(gtk3 libsecret gnome-keyring desktop-file-utils xdg-utils binutils)
  case "$manager" in
    apt-get) sudo apt-get install "$deb" ;;
    pacman)
      sudo pacman -S --needed "${packages[@]}" xz gstreamer gst-plugins-base gst-plugins-good gst-libav ffmpeg libpulse ;;
    dnf)
      command -v ffmpeg >/dev/null || packages+=(ffmpeg-free)
      sudo dnf install "${packages[@]}" xz gstreamer1-plugins-base gstreamer1-plugins-good gstreamer1-plugin-libav pulseaudio-utils ;;
    zypper)
      sudo zypper install gtk3-tools libgtk-3-0 libsecret-1-0 gnome-keyring desktop-file-utils xdg-utils binutils xz \
        gstreamer-plugins-base gstreamer-plugins-good gstreamer-plugins-libav ffmpeg pulseaudio-utils ;;
  esac
}

extract_deb() {
  local offset
  offset=$(awk '/^__BURROW_PAYLOAD__$/ {print NR+1;exit}' "$1")
  [[ -n $offset ]] || fail "Нет данных установки"
  tail -n "+$offset" "$1" > "$deb"
  [[ $(sha256sum < "$deb" | cut -d' ' -f1) == "$digest" ]] || fail "Файл повреждён. Скачайте установщик заново."
}

install_user() {
  local base="$HOME/.local/opt/burrow" bin="$HOME/.local/bin" share="${XDG_DATA_HOME:-$HOME/.local/share}"
  local name=com.skrinvex.burrow
  local app="$share/applications/$name.desktop" link="$bin/burrow"
  local icon="$share/icons/hicolor/256x256/apps/$name.png"
  local target="$base/current/burrow"
  [[ ! -e $link || $(readlink "$link" || true) == "$target" ]] || fail "Файл $link уже существует"
  mkdir -p "$base" "$bin" "$share/applications" "$(dirname "$icon")"
  stage=$(mktemp -d "$base/release.XXXXXXXX")
  ar p "$deb" data.tar.xz | tar -xJ -C "$stage" --strip-components=3 ./opt/burrow
  [[ -x $stage/burrow ]] || fail "Не найден клиент"
  if ! LC_ALL=C ldd "$stage/burrow" > "$tmp/libs" 2>&1 || grep -q 'not found' "$tmp/libs"; then
    cat "$tmp/libs" >&2
    fail "Не хватает библиотек или версия системы слишком старая."
  fi
  ar p "$deb" data.tar.xz | tar -xJO "./usr/share/applications/$name.desktop" > "$tmp/app"
  # Абсолютный путь работает и в графических сессиях без ~/.local/bin в PATH.
  [[ $target != *['"$`%\']* && $target != *$'\n'* ]] || fail "Недопустимые символы в пути"
  local prev
  prev=$(readlink "$base/current" || true)
  ln -s "$stage" "$stage/next"
  mv -Tf "$stage/next" "$base/current"
  stage=''
  ln -sfnT "$target" "$link"
  install -m644 "$base/current/data/flutter_assets/assets/brand/icon-256.png" "$icon"
  while IFS= read -r line; do
    if [[ $line == Exec=* ]]; then printf 'Exec="%s" %%U\n' "$target"; else printf '%s\n' "$line"; fi
  done < "$tmp/app" > "$app"
  update-desktop-database -q "$share/applications" || echo "Обновите меню приложений после входа."
  if [[ ${prev%/*} == "$base" && ${prev##*/} =~ ^release\.[a-zA-Z0-9]{8}$ ]]; then
    rm -rf -- "$prev"
  fi
}

main() {
  case "${1:-}" in
    --help) echo 'Установка: bash Burrow-…-linux-x64.run. Проверка файла без установки: --verify'; return ;;
    --verify|'') ;;
    *) fail "Неизвестный параметр $1" ;;
  esac
  tmp=$(mktemp -d)
  stage=''
  trap 'rm -rf -- "$tmp"; if [[ -n $stage ]]; then rm -rf -- "$stage"; fi' EXIT
  deb="$tmp/burrow.deb"
  extract_deb "$0"
  echo "Burrow $version, Linux x64. Проверка целостности пройдена."
  if [[ ${1:-} == --verify ]]; then return; fi
  [[ $(uname -m) == x86_64 ]] || fail "Требуется Linux x86_64"
  (( EUID != 0 )) || fail "Запустите от обычного пользователя, без sudo."
  [[ -r /etc/os-release ]] || fail "Дистрибутив неизвестен"
  . /etc/os-release
  read -ra family <<< "${ID_LIKE:-}"
  choose_manager "$ID" "${family[@]}"
  command -v sudo >/dev/null && command -v "$manager" >/dev/null || fail "Требуются sudo и $manager"
  if [[ $manager == apt-get ]]; then
    echo "Установка системного пакета Burrow и зависимостей через apt."
  else
    echo "Установка Burrow в ~/.local, зависимостей через $manager."
  fi
  read -r -p 'Закройте Burrow, включая трей. Продолжить? [д/N] ' answer
  case "$answer" in д|Д|y|Y) ;; *) echo "Установка отменена."; return ;; esac
  dependencies
  if [[ $manager != apt-get ]]; then install_user; fi
  echo "Burrow $version установлен. Запустите приложение из меню."
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
  main "$@"
  exit 0
fi
