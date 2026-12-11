#!/usr/bin/env bash
# Flutter нужной версии в ~/flutter-sdk (папку сохраняет кэш между сборками).
set -euo pipefail
DIR="$HOME/flutter-sdk"
if [ ! -x "$DIR/bin/flutter" ] || ! grep -q "\"frameworkVersion\": \"$FLUTTER_VERSION\"" "$DIR/bin/cache/flutter.version.json" 2>/dev/null; then
  rm -rf "$DIR"
  curl -fsSL "https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_${FLUTTER_VERSION}-stable.tar.xz" \
    | tar -xJ -C "$HOME"
  mv "$HOME/flutter" "$DIR"
fi
# Папка из архива принадлежит другому пользователю — git внутри Flutter должен ей доверять.
git config --global --add safe.directory '*'
echo "$DIR/bin" >> "$GITHUB_PATH"
"$DIR/bin/flutter" --disable-analytics >/dev/null
"$DIR/bin/flutter" --version
