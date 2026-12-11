#!/usr/bin/env bash
# Android SDK в ~/android-sdk (кэш между сборками). Недостающие платформы и NDK
# Gradle докачает сам — лицензии здесь принимаются заранее.
set -euo pipefail
SDK="$HOME/android-sdk"
TOOLS="$SDK/cmdline-tools/latest/bin"
if [ ! -x "$TOOLS/sdkmanager" ]; then
  mkdir -p "$SDK/cmdline-tools"
  curl -fsSL -o /tmp/cmdline-tools.zip https://dl.google.com/android/repository/commandlinetools-linux-13114758_latest.zip
  unzip -q /tmp/cmdline-tools.zip -d "$SDK/cmdline-tools"
  mv "$SDK/cmdline-tools/cmdline-tools" "$SDK/cmdline-tools/latest"
  rm /tmp/cmdline-tools.zip
fi
yes | "$TOOLS/sdkmanager" --sdk_root="$SDK" --licenses >/dev/null || true
"$TOOLS/sdkmanager" --sdk_root="$SDK" "platform-tools" "build-tools;36.0.0" >/dev/null
{
  echo "ANDROID_HOME=$SDK"
  echo "ANDROID_SDK_ROOT=$SDK"
} >> "$GITHUB_ENV"
flutter config --android-sdk "$SDK" >/dev/null
