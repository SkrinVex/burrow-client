#!/usr/bin/env bash
# Выложить файлы сборки: в пакеты Forgejo (generic/burrow/ВЕРСИЯ) и в релиз vВЕРСИЯ.
# Пакеты работают всегда; релиз — если Forgejo разрешает его в этом репозитории
# (у зеркала релизы бывают запрещены — тогда только пакеты).
set -euo pipefail
: "${RELEASE_TOKEN:?Нет секрета RELEASE_TOKEN — выкладывать нечем}"
API="$GITHUB_SERVER_URL/api"
OWNER="${GITHUB_REPOSITORY%%/*}"
AUTH="Authorization: token $RELEASE_TOKEN"

for f in "$@"; do
  name=$(basename "$f")
  code=$(curl -sS -o /dev/null -w '%{http_code}' -X PUT -H "$AUTH" --upload-file "$f" \
    "$API/packages/$OWNER/generic/burrow/$VERSION/$name")
  case "$code" in
    201) echo "пакет: $name" ;;
    409) echo "пакет: $name уже есть" ;;
    *) echo "пакет: $name — ошибка $code"; exit 1 ;;
  esac
done
echo "Файлы: $GITHUB_SERVER_URL/$OWNER/-/packages/generic/burrow/$VERSION"

release_id() {
  curl -sS -H "$AUTH" "$API/v1/repos/$GITHUB_REPOSITORY/releases/tags/v$VERSION" \
    | python3 -c 'import sys,json; print(json.load(sys.stdin).get("id",""))' 2>/dev/null || true
}
id=$(release_id)
if [ -z "$id" ]; then
  body=$(python3 -c 'import json,os; print(json.dumps({"tag_name":"v"+os.environ["VERSION"],"target_commitish":os.environ["GITHUB_SHA"],"name":"Burrow "+os.environ["VERSION"],"body":"Сборка из коммита "+os.environ["GITHUB_SHA"]+". Android: Burrow-"+os.environ["VERSION"]+".apk (для старых 32-битных — -armv7.apk). Linux: bash Burrow-"+os.environ["VERSION"]+"-linux-x64.run, .deb или .tar.gz."}))')
  curl -sS -o /dev/null -X POST -H "$AUTH" -H "Content-Type: application/json" -d "$body" \
    "$API/v1/repos/$GITHUB_REPOSITORY/releases" || true
  # Параллельная сборка могла создать релиз одновременно — берём тот, что есть.
  id=$(release_id)
fi
if [ -z "$id" ]; then
  echo "Релиз создать не удалось (у зеркала это бывает запрещено) — файлы только в пакетах"
  exit 0
fi
for f in "$@"; do
  curl -sS -o /dev/null -w "релиз: $(basename "$f") — %{http_code}\n" -X POST -H "$AUTH" \
    -F "attachment=@$f" "$API/v1/repos/$GITHUB_REPOSITORY/releases/$id/assets?name=$(basename "$f")" || true
done
