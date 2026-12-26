"""Send a daily 24-hour weather forecast and moon phase email."""

from __future__ import annotations

import datetime
import os
import secrets
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

import common  # noqa: E402
from enviro import w_name  # noqa: E402

OWM_FORECAST_URL = "https://api.openweathermap.org/data/2.5/forecast"
HTTP_TIMEOUT = 15
DAYINFO_SCRIPT = common.SCRIPTS_DIR / "day_info" / "dayinfo.sh"
MOONPHASE_SCRIPT = common.SCRIPTS_DIR / "moon_phase" / "moonphase.sh"

# (city, latitude, longitude)
LIST_OF_DESTINATIONS = [
    ("Humenné", 48.931, 21.896),
    ("Košice", 48.718, 21.246),
    ("Svätý Jur", 48.256, 17.212),
    ("Hrušov", 48.159, 19.095),
    ("Miková", 49.303, 21.820),
    ("Bratislava", 48.142, 17.109),
]


def unix_epoch_to_string(unix_epoch: int) -> str:
    return datetime.datetime.fromtimestamp(unix_epoch).strftime("%d.%m./%H:%M:%S")


def get_day_info() -> str:
    try:
        return subprocess.check_output(
            [str(DAYINFO_SCRIPT)],
            text=True,
            timeout=15,
        ).strip()
    except Exception as exc:
        print(f"{common.timestamp()} WARN dayinfo failed: {type(exc).__name__}: {exc}", file=sys.stderr)
        return ""


def get_moon_info() -> str:
    try:
        return subprocess.check_output(
            [str(MOONPHASE_SCRIPT)],
            text=True,
            timeout=10,
        ).strip()
    except Exception as exc:
        print(f"{common.timestamp()} WARN moonphase failed: {type(exc).__name__}: {exc}", file=sys.stderr)
        return ""


def main() -> int:
    common.load_env()
    owm_api_key = common.require_env("OWM_API_KEY_FORECAST", "OWM_API_KEY")
    recipients = common.parse_recipients(common.require_env("RAIN_ALERT_TO"))
    subject = os.environ.get("RAIN_ALERT_SUBJECT", "🖖 Predpoveď počasia 🍀").strip()
    contact_email = os.environ.get("RAIN_ALERT_CONTACT_EMAIL", "").strip()
    signature = os.environ.get("RAIN_ALERT_SIGNATURE", "PyBot :)").strip()

    day_info = get_day_info()
    moon_info = get_moon_info()
    parts = ["Praje sa prekrásne dobré ránko :) \n\n"]
    if day_info:
        parts.append(f"{day_info}\n\n")
    if moon_info:
        parts.append(f"{moon_info}\n")
    parts.extend([
        "--------------------------------\n\n",
        "Predpoveď na najbližších 24 hodín.\n\n",
    ])

    session = common.create_http_session()

    for city, lat, lon in LIST_OF_DESTINATIONS:
        params = {
            "lat": lat,
            "lon": lon,
            "appid": owm_api_key,
            "units": "metric",
            "lang": "sk",
            "cnt": 10,
        }
        try:
            response = session.get(OWM_FORECAST_URL, params=params, timeout=HTTP_TIMEOUT)
            response.raise_for_status()
            w_data = response.json()
        except Exception as exc:
            safe_err = common.sanitize_text(str(exc), (owm_api_key,))
            print(f"{common.timestamp()} ERROR forecast for {city}: {type(exc).__name__}: {safe_err}", file=sys.stderr)
            return 1

        parts.append(f"Pre oblasť: {city} ({lat}, {lon})\n\n")
        for entry in w_data.get("list", [])[:9]:
            rain_hour_epoch = entry["dt"]
            weather = entry["weather"][0]
            weather_id = weather["id"]
            weather_desc = w_name.get(str(weather_id), weather.get("description", ""))
            temp = entry["main"]["temp"]
            prefix = "☂ " if weather_id < 700 else "  "
            parts.append(
                f"{prefix}{unix_epoch_to_string(rain_hour_epoch)} "
                f"-> {temp:.2f} °C, {weather_desc}\n"
            )
        parts.append("\n\n------------------------------------------\n\n")

    parts.append(f"\n\nS pozdravom {signature}")
    if contact_email:
        parts.append(
            "\n\nPoznámka: V prípade, že vás tento email otravuje, môžete si trhnúť nohou, "
            f"alebo sa obrátiť na {contact_email}"
        )
    parts.append(f"\n\n\n{secrets.token_hex(16)}")

    body = "".join(parts)

    try:
        common.send_smtp_email(subject=subject, body=body, recipients=recipients)
    except Exception as exc:
        smtp_pass = os.environ.get("SMTP_PASSWORD", "")
        safe_err = common.sanitize_text(str(exc), (smtp_pass,))
        print(f"{common.timestamp()} ERROR sending rain alert email: {type(exc).__name__}: {safe_err}", file=sys.stderr)
        return 1

    print(f"{common.timestamp()} OK rain alert email sent ({len(recipients)} recipients)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
