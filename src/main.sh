#!/usr/bin/env bash
set -euo pipefail

PROJECT="${INPUT_PROJECT_PATH:-.}"
LOG="${INPUT_LOG_FILE:-pipery.jsonl}"
PACKAGE_NAME="${INPUT_PACKAGE_NAME:-}"
TRACK="${INPUT_TRACK:-internal}"
STATUS="${INPUT_RELEASE_STATUS:-completed}"
SERVICE_JSON_FILE=""
case "$LOG" in
  /*) ;;
  *) LOG="$PWD/$LOG" ;;
esac
mkdir -p "$(dirname "$LOG")"

log_event() {
  printf '{"event":"%s","status":"%s","detail":"%s"}\n' "$1" "$2" "${3:-}" >> "$LOG"
}

cleanup() {
  [ -n "$SERVICE_JSON_FILE" ] && rm -f "$SERVICE_JSON_FILE"
  true
}
trap cleanup EXIT

artifact_path() {
  if [ -n "${INPUT_ARTIFACT_PATH:-}" ]; then
    printf '%s\n' "$INPUT_ARTIFACT_PATH"
  else
    find . -path "*/build/outputs/*" \( -name "*.aab" -o -name "*.apk" \) -print | sort | tail -1
  fi
}

write_service_account() {
  SERVICE_JSON_FILE="$(mktemp)"
  if [ -n "${INPUT_SERVICE_ACCOUNT_JSON_B64:-}" ]; then
    if ! printf '%s' "$INPUT_SERVICE_ACCOUNT_JSON_B64" | base64 --decode > "$SERVICE_JSON_FILE" 2>/dev/null; then
      printf '%s' "$INPUT_SERVICE_ACCOUNT_JSON_B64" | base64 -D > "$SERVICE_JSON_FILE"
    fi
  elif [ -n "${INPUT_SERVICE_ACCOUNT_JSON:-}" ]; then
    printf '%s' "$INPUT_SERVICE_ACCOUNT_JSON" > "$SERVICE_JSON_FILE"
  elif [ -n "${GOOGLE_APPLICATION_CREDENTIALS:-}" ] && [ -f "$GOOGLE_APPLICATION_CREDENTIALS" ]; then
    SERVICE_JSON_FILE="$GOOGLE_APPLICATION_CREDENTIALS"
  else
    echo "service_account_json, service_account_json_b64, or GOOGLE_APPLICATION_CREDENTIALS is required." >&2
    exit 1
  fi
}

if [ ! -d "$PROJECT" ]; then
  echo "Project path does not exist: $PROJECT" >&2
  exit 1
fi
if [ -z "$PACKAGE_NAME" ]; then
  echo "package_name is required." >&2
  exit 1
fi

: > "$LOG"
cd "$PROJECT"
log_event start success "googleplay-cd"

if [ "${INPUT_SKIP_UPLOAD:-false}" = "true" ]; then
  log_event upload skipped "skip_upload"
  exit 0
fi

write_service_account

if [ -n "${INPUT_GRADLE_PUBLISH_TASK:-}" ]; then
  GRADLE_CMD="gradle"
  [ -f "gradlew" ] && GRADLE_CMD="./gradlew"
  GOOGLE_APPLICATION_CREDENTIALS="$SERVICE_JSON_FILE" "$GRADLE_CMD" "$INPUT_GRADLE_PUBLISH_TASK"
  log_event upload success "gradle:${INPUT_GRADLE_PUBLISH_TASK}"
elif command -v fastlane >/dev/null 2>&1; then
  ARTIFACT="$(artifact_path)"
  if [ -z "$ARTIFACT" ] || [ ! -f "$ARTIFACT" ]; then
    echo "No .aab or .apk artifact found." >&2
    exit 1
  fi
  if [ "${ARTIFACT##*.}" = "aab" ]; then
    fastlane supply --json_key "$SERVICE_JSON_FILE" --package_name "$PACKAGE_NAME" --track "$TRACK" --release_status "$STATUS" --aab "$ARTIFACT"
  else
    fastlane supply --json_key "$SERVICE_JSON_FILE" --package_name "$PACKAGE_NAME" --track "$TRACK" --release_status "$STATUS" --apk "$ARTIFACT"
  fi
  log_event upload success "$TRACK"
else
  echo "fastlane is required unless gradle_publish_task is set." >&2
  exit 1
fi

log_event pipeline success "googleplay-cd"
