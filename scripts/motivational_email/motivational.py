"""Send a weekday motivational quote email."""

from __future__ import annotations

import datetime
import os
import random
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

import common  # noqa: E402

JOB_DIR = Path(__file__).resolve().parent
SHORT_QUOTES_FILE = JOB_DIR / "kratke_motivacne_citaty.txt"
QUOTES_FILE = JOB_DIR / "motivacne_citaty.txt"


def read_quotes(path: Path) -> list[str]:
    with path.open("r", encoding="utf-8") as fh:
        lines = [line.strip() for line in fh if line.strip()]
    if not lines:
        raise ValueError(f"No quotes found in {path.name}")
    return lines


def main() -> int:
    common.load_env()
    force = "--force" in sys.argv[1:]
    current_date = datetime.datetime.now()

    if not force and current_date.weekday() not in (0, 1, 2, 3, 4):
        print(f"{common.timestamp()} SKIP weekend")
        return 0

    recipients = common.parse_recipients(common.require_env("MOTIVATIONAL_TO"))
    subject = os.environ.get("MOTIVATIONAL_SUBJECT", "💚 Motivačný email 💚").strip()

    short_quotes = read_quotes(SHORT_QUOTES_FILE)
    quotes_list = read_quotes(QUOTES_FILE)

    short_quote = random.choice(short_quotes)
    daily_quote = random.choice(quotes_list)
    day_of_year = current_date.timetuple().tm_yday
    sent_str = current_date.strftime("%Y-%m-%d %H:%M:%S")
    body = f"{short_quote}\n\n{daily_quote}\n\nOdoslané: {sent_str} / {day_of_year}. :)"

    try:
        common.send_smtp_email(subject=subject, body=body, recipients=recipients)
    except Exception as exc:
        smtp_pass = os.environ.get("SMTP_PASSWORD", "")
        safe_err = common.sanitize_text(str(exc), (smtp_pass,))
        print(f"{common.timestamp()} ERROR sending motivational email: {type(exc).__name__}: {safe_err}", file=sys.stderr)
        return 1

    print(f"{common.timestamp()} OK motivational email sent ({len(recipients)} recipients)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
