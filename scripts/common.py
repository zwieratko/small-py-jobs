"""Shared utilities for small-py-jobs scripts (stdlib + requests only)."""

from __future__ import annotations

import datetime
import os
import re
import smtplib
import sys
from email.mime.text import MIMEText
from pathlib import Path
from typing import TYPE_CHECKING, Iterable

if TYPE_CHECKING:
    import requests

SCRIPTS_DIR = Path(__file__).resolve().parent
_QUERY_RE = re.compile(r"\?[^\s'\"<>)\]]+")


def timestamp() -> str:
    return datetime.datetime.now().strftime("%Y-%m-%d %H:%M:%S")


def load_env(env_path: Path | None = None) -> Path | None:
    """Load key=value pairs from .env without overriding existing env vars."""
    candidates: list[Path] = []
    if env_path is not None:
        candidates.append(env_path)
    elif os.environ.get("SMALL_PY_JOBS_ENV"):
        candidates.append(Path(os.environ["SMALL_PY_JOBS_ENV"]))
    else:
        candidates.append(SCRIPTS_DIR / ".env")
        candidates.append(SCRIPTS_DIR.parent / "secrets.env")

    chosen = next((p for p in candidates if p.is_file()), None)
    if chosen is None:
        return None

    with chosen.open("r", encoding="utf-8") as fh:
        for raw_line in fh:
            line = raw_line.strip()
            if not line or line.startswith("#"):
                continue
            if line.startswith("export "):
                line = line[len("export "):].lstrip()
            if "=" not in line:
                continue
            key, value = line.split("=", 1)
            key = key.strip()
            value = value.strip()
            if len(value) >= 2 and value[0] == value[-1] and value[0] in ("'", '"'):
                value = value[1:-1]
            if key:
                os.environ.setdefault(key, value)
    return chosen


def require_env(*names: str) -> str:
    """Return the first non-empty environment variable from names or exit."""
    for name in names:
        val = os.environ.get(name, "").strip()
        if val:
            return val
    joined = " or ".join(names)
    print(f"{timestamp()} ERROR missing required environment variable: {joined}", file=sys.stderr)
    sys.exit(1)


def parse_recipients(raw: str) -> list[str]:
    recipients = [addr.strip() for addr in raw.split(",") if addr.strip()]
    if not recipients:
        print(f"{timestamp()} ERROR recipient list is empty", file=sys.stderr)
        sys.exit(1)
    return recipients


def sanitize_text(text: str, secrets_to_mask: Iterable[str] = ()) -> str:
    """Redact URL query strings and explicit secret substrings before logging."""
    cleaned = _QUERY_RE.sub("?<redacted>", str(text))
    for secret in secrets_to_mask:
        if secret:
            cleaned = cleaned.replace(secret, "***")
    return cleaned


def create_http_session(
    total_retries: int = 3,
    backoff_factor: float = 1.5,
) -> requests.Session:
    """Create a requests.Session with retries for transient network/TLS/5xx errors."""
    import requests
    from requests.adapters import HTTPAdapter
    from urllib3.util.retry import Retry

    retry = Retry(
        total=total_retries,
        connect=total_retries,
        read=total_retries,
        status=total_retries,
        backoff_factor=backoff_factor,
        status_forcelist=(429, 500, 502, 503, 504),
        allowed_methods=frozenset(["GET"]),
        raise_on_status=False,
    )
    adapter = HTTPAdapter(max_retries=retry)
    session = requests.Session()
    session.mount("https://", adapter)
    session.mount("http://", adapter)
    return session


def send_smtp_email(
    subject: str,
    body: str,
    recipients: list[str],
    timeout: int = 30,
) -> None:
    """Send a UTF-8 plain text email using SMTP STARTTLS settings from env."""
    smtp_host = require_env("SMTP_HOST")
    smtp_port = int(os.environ.get("SMTP_PORT", "587").strip() or "587")
    smtp_user = require_env("SMTP_USER")
    smtp_password = require_env("SMTP_PASSWORD")

    msg = MIMEText(body, "plain", "utf-8")
    msg["Subject"] = subject
    msg["From"] = smtp_user
    msg["To"] = ", ".join(recipients)

    with smtplib.SMTP(smtp_host, port=smtp_port, timeout=timeout) as connection:
        connection.starttls()
        connection.login(user=smtp_user, password=smtp_password)
        connection.send_message(msg, from_addr=smtp_user, to_addrs=recipients)
