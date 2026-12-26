"""Fetch Slovak name day and public holiday info from ktomameniny.sk."""

from __future__ import annotations

import datetime
import json
import re
import sys
import time
import urllib.error
import urllib.request
from typing import Any

API_URL = "https://ktomameniny.sk/api/today"
HTTP_TIMEOUT = 8
MAX_ATTEMPTS = 2
RETRY_DELAY_SECONDS = 1.5
USER_AGENT = "small-py-jobs/1.0"
MAX_RESPONSE_BYTES = 65536

WEEKDAYS_SK = (
    "pondelok",
    "utorok",
    "streda",
    "štvrtok",
    "piatok",
    "sobota",
    "nedeľa",
)

_WHITESPACE_RE = re.compile(r"\s+")


def _timestamp() -> str:
    return datetime.datetime.now().strftime("%Y-%m-%d %H:%M:%S")


def sanitize_field(value: Any, max_len: int = 120) -> str:
    """Keep a single-line, control-char-free string from untrusted API JSON."""
    if not isinstance(value, str):
        return ""
    cleaned = "".join(ch if ord(ch) >= 32 else " " for ch in value)
    cleaned = _WHITESPACE_RE.sub(" ", cleaned).strip()
    if len(cleaned) > max_len:
        cleaned = cleaned[:max_len].rstrip()
    return cleaned


def fetch_today_api(url: str = API_URL) -> dict[str, Any] | None:
    """Fetch JSON from ktomameniny.sk with short timeout and one retry."""
    req = urllib.request.Request(
        url,
        headers={
            "Accept": "application/json",
            "User-Agent": USER_AGENT,
        },
    )
    last_err: Exception | None = None
    for attempt in range(1, MAX_ATTEMPTS + 1):
        try:
            with urllib.request.urlopen(req, timeout=HTTP_TIMEOUT) as resp:
                raw = resp.read(MAX_RESPONSE_BYTES + 1)
                if len(raw) > MAX_RESPONSE_BYTES:
                    raise ValueError("API response exceeds size limit")
                data = json.loads(raw.decode("utf-8"))
                if not isinstance(data, dict):
                    raise ValueError("API response is not a JSON object")
                return data
        except urllib.error.HTTPError as exc:
            last_err = exc
            if exc.code < 500:
                break
        except (urllib.error.URLError, TimeoutError, ValueError, json.JSONDecodeError) as exc:
            last_err = exc
        if attempt < MAX_ATTEMPTS:
            time.sleep(RETRY_DELAY_SECONDS)

    if last_err is not None:
        print(
            f"{_timestamp()} WARN day_info API unavailable: {type(last_err).__name__}: {last_err}",
            file=sys.stderr,
        )
    return None


def _default_day_line(today: datetime.date) -> str:
    wd = today.weekday()
    if wd == 5:
        return "Je to bežná sobota."
    if wd == 6:
        return "Je to bežná nedeľa."
    return "Je to bežný pracovný deň."


def format_day_info(today: datetime.date, api_data: dict[str, Any] | None) -> str:
    """Format Slovak day-of-week, name day, and holiday info lines."""
    weekday_sk = WEEKDAYS_SK[today.weekday()]
    lines = [f"Dnes je {weekday_sk} {today.strftime('%d.%m.%Y')}."]

    usable_data = api_data
    if usable_data is not None:
        api_date = sanitize_field(usable_data.get("date"), max_len=20)
        expected_date = today.strftime("%Y-%m-%d")
        if api_date and api_date != expected_date:
            print(
                f"{_timestamp()} WARN day_info API date mismatch: got {api_date}, expected {expected_date}",
                file=sys.stderr,
            )
            usable_data = None

    if usable_data is None:
        lines.append(_default_day_line(today))
        return "\n".join(lines)

    raw_names = usable_data.get("names")
    names: list[str] = []
    if isinstance(raw_names, list):
        for item in raw_names:
            cleaned = sanitize_field(item, max_len=80)
            if cleaned:
                names.append(cleaned)
    elif isinstance(usable_data.get("namesText"), str):
        for part in usable_data["namesText"].split(","):
            cleaned = sanitize_field(part, max_len=80)
            if cleaned:
                names.append(cleaned)

    if not names:
        lines.append("Dnes nikto nemá meniny.")
    elif len(names) == 1:
        lines.append(f"Meniny má {names[0]}.")
    else:
        lines.append(f"Meniny majú {', '.join(names)}.")

    holiday = usable_data.get("holiday")
    holiday_name = sanitize_field(holiday.get("name"), max_len=120) if isinstance(holiday, dict) else ""
    if holiday_name:
        if bool(holiday.get("dayOff")):
            lines.append(f'Je štátny sviatok: "{holiday_name}".')
        else:
            lines.append(f'Je štátny sviatok (pracovný deň): "{holiday_name}".')
    else:
        lines.append(_default_day_line(today))

    return "\n".join(lines)


def main() -> int:
    today = datetime.date.today()
    api_data = fetch_today_api()
    print(format_day_info(today, api_data))
    return 0


if __name__ == "__main__":
    sys.exit(main())
