"""Modelled current conditions for Saathi's public Srinagar preview."""
from functools import lru_cache
import http.client
import json
import math
from datetime import datetime, timedelta, timezone
from threading import Lock
from urllib.parse import urlencode

IST = timezone(timedelta(hours=5, minutes=30))
FIELDS = {
    "temperature_2m": "°C", "apparent_temperature": "°C",
    "weather_code": "wmo code", "wind_speed_10m": "km/h",
}
_CONDITIONS = {
    0: ("Clear", "आसमान साफ़"),
    **dict.fromkeys([1, 2], ("Partly cloudy", "हल्के बादल")),
    **dict.fromkeys([3], ("Overcast", "बादल छाए हैं")),
    **dict.fromkeys([45, 48], ("Fog", "कोहरा")),
    **dict.fromkeys([51, 53, 55], ("Drizzle", "बूंदाबांदी")),
    **dict.fromkeys([56, 57, 66, 67], ("Freezing precipitation", "जमने वाली बारिश")),
    **dict.fromkeys([61, 63, 65, 80, 81, 82], ("Rain", "बारिश")),
    **dict.fromkeys([71, 73, 75, 77, 85, 86], ("Snow", "बर्फ़बारी")),
    **dict.fromkeys([95, 96, 99], ("Thunderstorm", "गरज के साथ तूफ़ान")),
}


def _get_json(host, path):
    connection = http.client.HTTPSConnection(host, timeout=2.5)
    try:
        connection.request("GET", path, headers={"Accept": "application/json"})
        response = connection.getresponse()
        if response.status != 200:
            raise ValueError("Weather unavailable")
        raw = response.read(8193)
        if len(raw) > 8192:
            raise ValueError("Weather response too large")
        return json.loads(raw)
    finally:
        connection.close()


@lru_cache(maxsize=1)
def _coordinates():
    query = urlencode({"name": "Srinagar", "countryCode": "IN", "count": 6})
    payload = _get_json("geocoding-api.open-meteo.com", "/v1/search?" + query)
    if not isinstance(payload, dict) or not isinstance(payload.get("results"), list):
        raise ValueError("Invalid location response")
    candidates = [
        item for item in payload.get("results", [])
        if isinstance(item, dict) and item.get("name") == "Srinagar"
        and item.get("country_code") == "IN"
        and item.get("admin1") == "Jammu and Kashmir"
        and item.get("timezone") == "Asia/Kolkata"
    ]
    if len(candidates) != 1:
        raise ValueError("The configured city could not be resolved")
    city = candidates[0]
    return _reading(city["latitude"], -90, 90, 5), _reading(city["longitude"], -180, 180, 5)


def _download():
    lat, lon = _coordinates()
    query = urlencode({
        "latitude": lat, "longitude": lon, "timezone": "Asia/Kolkata",
        "current": ",".join(FIELDS),
    })
    return _get_json("api.open-meteo.com", "/v1/forecast?" + query)


def _reading(value, minimum, maximum, precision=1):
    if type(value) not in (int, float) or not math.isfinite(value) or not minimum <= value <= maximum:
        raise ValueError("Invalid reading")
    return round(value, precision)


def _fresh(at, now):
    return now - timedelta(minutes=45) <= at <= now + timedelta(minutes=5)


class CurrentWeather:
    def __init__(self, download=_download, clock=lambda: datetime.now(IST)):
        self._download = download
        self._clock = clock
        self._lock = Lock()
        self._snaps = {}
        self._latest = None

    def get(self):
        with self._lock:
            now = self._clock()
            if self._latest and now - self._latest[0] < timedelta(minutes=2):
                return self._latest[1]
            try:
                payload = self._download()
                current = payload["current"]
                units = payload["current_units"]
                if (not isinstance(current, dict) or not isinstance(units, dict)
                        or payload["utc_offset_seconds"] != 19800
                        or current["interval"] != 900
                        or any(units.get(k) != v for k, v in FIELDS.items())):
                    raise ValueError("Unexpected weather units")
                at = datetime.strptime(current["time"], "%Y-%m-%dT%H:%M").replace(tzinfo=IST)
                code = current["weather_code"]
                if type(code) is not int or not _fresh(at, now):
                    raise ValueError("Stale or invalid weather")
                en, hi = _CONDITIONS[code]
                temp = _reading(current["temperature_2m"], -80, 65)
                feels = _reading(current["apparent_temperature"], -110, 90)
                wind = _reading(current["wind_speed_10m"], 0, 400)
            except (ValueError, KeyError, TypeError, OverflowError, OSError, http.client.HTTPException):
                self._latest = (now, None)
                return None
            # The ID is only a local lookup key. Include a revision for a changed
            # estimate at the same valid time.
            snapshot_id = str(int(now.timestamp() * 1000))
            data = {
                "id": snapshot_id, "valid_at": at.isoformat(timespec="minutes"),
                "checked_at": now.isoformat(timespec="seconds"), "temperature_c": temp,
                "feels_like_c": feels, "wind_kmh": wind, "code": code,
                "english": en, "hindi": hi,
            }
            self._snaps = {k: v for k, v in self._snaps.items() if _fresh(v[0], now)}
            self._snaps[snapshot_id] = (at, data)
            self._latest = (now, data)
            return data

    def spoken_reply(self, snapshot_id, language):
        with self._lock:
            snapshot = self._snaps.get(snapshot_id)
            if snapshot is None or not _fresh(snapshot[0], self._clock()):
                return None
            _, data = snapshot
            temp = f"{data['temperature_c']:g}"
            feels = f"{data['feels_like_c']:g}"
            if language == "english":
                return (f"Open-Meteo estimates {temp} degrees Celsius in Srinagar. "
                        f"{data['english']}. It feels like {feels} degrees.")
            return (f"Open-Meteo के अनुमान में श्रीनगर में तापमान {temp} डिग्री सेल्सियस है। "
                    f"{data['hindi']}। महसूस होने वाला तापमान {feels} डिग्री है।")
