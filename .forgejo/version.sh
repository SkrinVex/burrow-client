#!/usr/bin/env bash
# Версия сборки на Forgejo: 0.2.N. Номер для Android — 1000+N: он должен быть больше,
# чем у сборок с GitHub (0.1.N), иначе телефон не поставит новую версию поверх старой.
set -euo pipefail
N="${GITHUB_RUN_NUMBER:?}"
{
  echo "VERSION=0.2.$N"
  echo "BUILD_NUMBER=$((1000 + N))"
} >> "$GITHUB_ENV"
echo "Версия 0.2.$N (сборка $((1000 + N)))"
