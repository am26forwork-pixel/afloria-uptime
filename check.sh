#!/usr/bin/env bash
#
# External uptime check for https://afloria.su.
#
# Runs from GitHub Actions so it keeps working when the whole server or its
# network is down. Alerts go to Telegram exactly once per outage, with hourly
# reminders, and a recovery message when the site is back.
#
set -Eeuo pipefail

SITE_URL="${SITE_URL:-https://afloria.su/api/health}"
TELEGRAM_BOT_TOKEN="${TELEGRAM_BOT_TOKEN:?TELEGRAM_BOT_TOKEN is required}"
TELEGRAM_CHAT_ID="${TELEGRAM_CHAT_ID:?TELEGRAM_CHAT_ID is required}"
GH_TOKEN="${GH_TOKEN:?GH_TOKEN is required}"
REPO="${REPO:?REPO is required}"
REMINDER_MINUTES="${REMINDER_MINUTES:-60}"
LABEL="${LABEL:-outage}"

attempts="${ATTEMPTS:-3}"
retry_delay="${RETRY_DELAY_SECONDS:-10}"

run_url="${GITHUB_SERVER_URL:-https://github.com}/${REPO}/actions/runs/${GITHUB_RUN_ID:-0}"

now_msk() {
  TZ=Europe/Moscow date '+%d.%m.%Y %H:%M MSK'
}

send_telegram() {
  local text="$1"
  local response
  response="$(curl -sS --max-time 15 \
    -X POST "https://api.telegram.org/bot${TELEGRAM_BOT_TOKEN}/sendMessage" \
    --data-urlencode "chat_id=${TELEGRAM_CHAT_ID}" \
    --data-urlencode "text=${text}" \
    --data-urlencode "disable_web_page_preview=true" 2>&1)" || true

  if grep -q '"ok":true' <<<"$response"; then
    return 0
  fi
  echo "Telegram delivery failed: ${response:0:300}" >&2
  return 1
}

ensure_label() {
  gh label create "$LABEL" -R "$REPO" --color B60205 \
    --description "Site is unreachable" --force >/dev/null 2>&1 || true
}

open_issues() {
  gh issue list -R "$REPO" --label "$LABEL" --state open \
    --json number,createdAt,updatedAt --limit 10 2>/dev/null || echo '[]'
}

# --- Check the site (up to 3 attempts to ignore transient blips) ---
http_code=""
body=""
healthy=0
for attempt in $(seq 1 "$attempts"); do
  http_code="$(curl -sS --max-time 15 -o /tmp/health.body -w '%{http_code}' "$SITE_URL" 2>/dev/null || true)"
  body="$(cat /tmp/health.body 2>/dev/null || true)"
  if [[ "$http_code" == "200" ]] && grep -q '"ok":true' <<<"$body"; then
    healthy=1
    break
  fi
  if (( attempt < attempts )); then
    sleep "$retry_delay"
  fi
done

ensure_label

issue_json="$(open_issues)"
issue_count="$(jq 'length' <<<"$issue_json")"
issue_number="$(jq -r '.[0].number // empty' <<<"$issue_json")"
issue_created="$(jq -r '.[0].createdAt // empty' <<<"$issue_json")"
issue_updated="$(jq -r '.[0].updatedAt // empty' <<<"$issue_json")"

if (( healthy == 1 )); then
  if [[ -n "$issue_number" ]]; then
    duration=""
    if [[ -n "$issue_created" ]] && start_epoch="$(date -d "$issue_created" +%s 2>/dev/null)"; then
      minutes=$(( ($(date +%s) - start_epoch) / 60 ))
      duration="Простой: ${minutes} мин."
    fi
    text="✅ Afloria снова доступна
URL: ${SITE_URL}
${duration}
Время: $(now_msk)"

    status=0
    send_telegram "$text" || status=1
    gh issue close "$issue_number" -R "$REPO" \
      --comment "$(printf '%s\n\n%s' "$text" "$run_url")" >/dev/null 2>&1 || true
    exit "$status"
  fi

  echo "OK: ${SITE_URL} http=${http_code}"
  exit 0
fi

if [[ -n "$issue_number" ]]; then
  # Outage is already known. Send a reminder at most once per REMINDER_MINUTES.
  if [[ -n "$issue_updated" ]] && updated_epoch="$(date -d "$issue_updated" +%s 2>/dev/null)"; then
    age_minutes=$(( ($(date +%s) - updated_epoch) / 60 ))
    if (( age_minutes < REMINDER_MINUTES )); then
      echo "Still down, reminder sent ${age_minutes} min ago"
      exit 1
    fi
  fi

  text="🚨 Afloria всё ещё недоступна
URL: ${SITE_URL}
HTTP: ${http_code:-нет ответа}
Ответ: ${body:0:200}
Время: $(now_msk)"
  status=0
  send_telegram "$text" || status=1
  gh issue comment "$issue_number" -R "$REPO" \
    --body "$(printf '%s\n\n%s' "$text" "$run_url")" >/dev/null 2>&1 || true
  exit "$status"
fi

# First failure of a new outage.
text="🚨 Afloria недоступна
URL: ${SITE_URL}
HTTP: ${http_code:-нет ответа}
Ответ: ${body:0:200}
Время: $(now_msk)"
if ! send_telegram "$text"; then
  # No issue is created, so the next run retries and nothing is lost.
  exit 1
fi

gh issue create -R "$REPO" --label "$LABEL" \
  --title "Afloria недоступна" \
  --body "$(printf '%s\n\n%s' "$text" "$run_url")" >/dev/null 2>&1 || true
exit 1
