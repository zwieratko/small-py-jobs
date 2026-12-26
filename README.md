# small-py-jobs

Small scheduled Python and shell jobs developed locally and deployed atomically to an OpenBSD host without cloning the repository on the server.

## Jobs

| Job | Schedule | Description |
| --- | --- | --- |
| `scripts/owm2zwerimex/` | Every 15 min (`*/15 * * * *`) | Fetches current OpenWeatherMap data for configured coordinates and pushes measurements to the collector endpoint. |
| `scripts/motivational_email/` | Weekdays 05:00 (`0 5 * * 1-5`) | Sends a daily motivational quote email via SMTP. |
| `scripts/rain_alert/` | Daily 06:00 (`0 6 * * *`) | Sends a 24-hour OpenWeatherMap forecast for selected Slovak cities together with Slovak name day/holiday info and moon phase. |
| `scripts/day_info/` | Called by `rain_alert` | Standalone script (`dayinfo.sh`) printing Slovak weekday, name day, and public holiday info via `ktomameniny.sk` with graceful offline fallback. |
| `scripts/moon_phase/` | Called by `rain_alert` | POSIX `sh` + `awk` moon phase calculator (`moonphase.sh`). |
| `scripts/log_rotate.sh` | 1st of month 00:02 (`2 0 1 * *`) | Monthly log rotation: keeps current month (`run.log`) and previous month (`run-YYYY-MM.log`) uncompressed, gzips older months (`run-YYYY-MM.log.gz`). |

## Configuration (Kept Outside Git)

Sensitive values and host targets are never committed to this repository:

1. Copy `.deploy.env.example` to `.deploy.env` (gitignored) and set `OPENBSD_HOST` and `REMOTE_BASE`.
2. Copy `config.example.env` to `secrets.env` (gitignored, `chmod 600`) and fill in API keys, SMTP credentials, and recipient addresses.

`deploy.sh` uploads `secrets.env` to `<REMOTE_BASE>/.env` with mode `0600`, and `scripts/common.py` loads it automatically at runtime while sanitizing URLs/secrets in any error output.

## Deployment

`deploy.sh` performs local and remote syntax validation, SHA-256 and permission verification, timestamped backups (`~/.local/backups/small-py-jobs/<timestamp>`), atomic file replacement, and optional `crontab` synchronization — all without requiring root/`doas` on OpenBSD.

```sh
# Read-only preview (files, permissions, crontab diff; secret contents stay hidden)
./deploy.sh --diff

# Apply changes atomically with backup and verification
./deploy.sh --apply

# Optional flags
./deploy.sh --diff user@host
./deploy.sh --apply --no-cron
./deploy.sh --diff --no-secrets
```
