# Afloria uptime

External uptime check for **https://afloria.su**, independent of the Hoster
server. Runs in GitHub Actions every 5 minutes.

## What it does

- Requests `https://afloria.su/api/health` (site + PostgreSQL in one response).
- Retries 3 times with a 10 second pause to ignore short network blips.
- On an outage: sends one Telegram alert and opens an `outage` issue.
- While the outage continues: hour-time reminders only (based on the last
  issue comment), so there is no message every 5 minutes.
- On recovery: sends a recovery message with downtime length and closes the
  issue.

## Why issues

The open `outage` issue is the state store. GitHub Actions runs are stateless,
and the issue keeps a single alert per outage without an external database.

## Secrets

| Name | Type | Value |
| --- | --- | --- |
| `TELEGRAM_BOT_TOKEN` | secret | bot token |
| `TELEGRAM_ALERT_CHAT_ID` | secret | chat that receives alerts |

## Setup

```bash
gh secret set TELEGRAM_BOT_TOKEN --repo am26forwork-pixel/afloria-uptime
gh secret set TELEGRAM_ALERT_CHAT_ID --repo am26forwork-pixel/afloria-uptime
```

## Notes

- GitHub schedules can be delayed by 5–15 minutes under load, and scheduled
  workflows are disabled after 60 days without repository activity. If alerts
  stop, run `gh workflow enable Uptime` (or push any commit).
- This check only covers the public site. Server-internal checks (disk, memory,
  SSL, backups, containers) run on the server itself via `afloria-monitor.timer`.
