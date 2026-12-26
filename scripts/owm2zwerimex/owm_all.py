"""Fetch current weather from OpenWeatherMap and push measurements to collector."""

from __future__ import annotations

import datetime
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

import common  # noqa: E402

OWM_ENDPOINT_CURRENT = "https://api.openweathermap.org/data/2.5/weather"
HTTP_TIMEOUT = 15

# (latitude, longitude, device_id)
COORD_LIST = [
    (48.930987, 21.896811, "Humenne_001"),
    (48.9096533, 22.1615558, "Motrogon_001"),
    (49.1443242, 22.3301458, "Ruske_sedlo_001"),
]


def main() -> int:
    common.load_env()
    owm_api_key = common.require_env("OWM_API_KEY_COLLECTOR", "OWM_API_KEY")
    target_url = common.require_env("ZWERIMEX_URL")
    collector_api_key = common.require_env("ZWERIMEX_API_KEY")
    secrets_to_mask = (owm_api_key, collector_api_key)

    session = common.create_http_session()
    summaries: list[str] = []
    errors = 0

    for lat, lon, device_id in COORD_LIST:
        try:
            owm_params = {
                "lat": lat,
                "lon": lon,
                "appid": owm_api_key,
                "units": "metric",
                "lang": "sk",
            }
            owm_resp = session.get(OWM_ENDPOINT_CURRENT, params=owm_params, timeout=HTTP_TIMEOUT)
            owm_resp.raise_for_status()
            owm_data = owm_resp.json()

            main_data = owm_data.get("main", {})
            my_temp = main_data.get("temp")
            my_hum = main_data.get("humidity")
            my_pres_0 = main_data.get("grnd_level")
            my_pres_h = main_data.get("pressure")
            my_clouds = owm_data.get("clouds", {}).get("all")

            target_params = {
                "api_key": collector_api_key,
                "device_id": device_id,
                "timestamp": datetime.datetime.now().timestamp(),
                "field01": my_temp,
                "field02": my_hum,
                "field03": my_pres_0,
                "field04": my_pres_h,
                "field05": my_clouds,
            }
            send_resp = session.get(target_url, params=target_params, timeout=HTTP_TIMEOUT)
            send_resp.raise_for_status()

            temp_str = f"{my_temp:.1f}C" if isinstance(my_temp, (int, float)) else "n/a"
            summaries.append(f"{device_id}={temp_str}")
        except Exception as exc:
            errors += 1
            safe_err = common.sanitize_text(str(exc), secrets_to_mask)
            print(f"{common.timestamp()} ERROR {device_id}: {type(exc).__name__}: {safe_err}", file=sys.stderr)

    ok_count = len(summaries)
    total = len(COORD_LIST)
    if ok_count > 0:
        print(f"{common.timestamp()} OK sent {ok_count}/{total} ({', '.join(summaries)})")
    else:
        print(f"{common.timestamp()} FAIL sent 0/{total}", file=sys.stderr)

    return 0 if errors == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
