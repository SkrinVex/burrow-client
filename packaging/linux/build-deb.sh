#!/usr/bin/env bash
# Пакет .deb из готовой сборки: bash packaging/linux/build-deb.sh 0.1.42 [папка_bundle] [куда]
# Всё, что нужно голосовым (GStreamer с AAC, ffmpeg, parecord), apt поставит сам по Depends.
set -euo pipefail
VERSION="${1:?версия}"
BUNDLE="${2:-build/linux/x64/release/bundle}"
OUT="${3:-dist}"
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(mktemp -d)"
trap 'rm -rf "$ROOT"' EXIT
chmod 755 "$ROOT"

install -d "$ROOT/opt/burrow" "$ROOT/usr/bin" "$ROOT/usr/share/applications" \
  "$ROOT/usr/share/icons/hicolor/256x256/apps" "$ROOT/DEBIAN"
cp -a "$BUNDLE"/. "$ROOT/opt/burrow/"
ln -s /opt/burrow/burrow "$ROOT/usr/bin/burrow"
install -m644 "$HERE/com.skrinvex.burrow.desktop" "$ROOT/usr/share/applications/"
install -m644 "$BUNDLE/data/flutter_assets/assets/brand/icon-256.png" \
  "$ROOT/usr/share/icons/hicolor/256x256/apps/com.skrinvex.burrow.png"

SIZE=$(du -sk "$ROOT" --exclude=DEBIAN | cut -f1)
# Не устанавливаем пакет поверх рабочей версии, если системная glibc слишком старая.
GLIBC=$(readelf -V "$BUNDLE/burrow" "$BUNDLE"/lib/*.so | grep -oE 'GLIBC_[0-9.]+' | sort -Vu | tail -1)
cat > "$ROOT/DEBIAN/control" <<CONTROL
Package: burrow
Version: $VERSION
Architecture: amd64
Maintainer: SkrinVex <120197437+SkrinVex@users.noreply.github.com>
Installed-Size: $SIZE
Section: net
Priority: optional
Homepage: https://github.com/SkrinVex
Depends: libc6 (>= ${GLIBC#GLIBC_}), desktop-file-utils, xdg-utils, libgtk-3-0 | libgtk-3-0t64, libsecret-1-0, libgstreamer1.0-0, libgstreamer-plugins-base1.0-0, gstreamer1.0-plugins-base, gstreamer1.0-plugins-good, gstreamer1.0-libav, ffmpeg, pulseaudio-utils
Recommends: gnome-keyring | kwalletmanager, gstreamer1.0-pulseaudio | gstreamer1.0-pipewire
Description: Burrow — мессенджер для своего сервера
 Клиент Burrow: чаты, группы, файлы, голосовые сообщения и уведомления.
 Вход на любой сервер Burrow, несколько аккаунтов сразу.
CONTROL
cat > "$ROOT/DEBIAN/postinst" <<'POST'
#!/bin/sh
set -e
command -v update-desktop-database >/dev/null && update-desktop-database -q /usr/share/applications || true
command -v gtk-update-icon-cache >/dev/null && gtk-update-icon-cache -q -t -f /usr/share/icons/hicolor || true
POST
cp "$ROOT/DEBIAN/postinst" "$ROOT/DEBIAN/postrm"
chmod 755 "$ROOT/DEBIAN/postinst" "$ROOT/DEBIAN/postrm"

mkdir -p "$OUT"
dpkg-deb --root-owner-group --build -Zxz "$ROOT" "$OUT/Burrow-$VERSION-linux-amd64.deb"
