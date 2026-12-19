"""Operator-enabled Bulbul synthesis for a closed catalog of public replies."""

import base64
import json
from threading import Lock

from .sarvam_adapter import Post, _clean_wave
from .sarvam_transport import post_speech
from .reply_text import REPLIES

_VOICES = {
    "english": ("en-IN", "simran_en_customer"),
    "hindi": ("hi-IN", "simran_hi_recovery"),
    "hinglish": ("hi-IN", "simran_enhi_customer"),
}


class BulbulReplies:
    def __init__(self, key, attempts, *, post=post_speech, weather_reply=None):
        if not (isinstance(key, str) and 0 < len(key) <= 512 and
                key.isascii() and key.isprintable() and key.strip() == key):
            raise ValueError("Invalid provider configuration")
        if type(attempts) is not int or not 1 <= attempts <= 50:
            raise ValueError("Invalid reply allowance")
        self._key = key
        self._remaining = attempts
        self._post = post
        self._weather_reply = weather_reply
        self._lock = Lock()

    def synthesize(self, payload):
        if not isinstance(payload, dict):
            return 400, b""
        reply, language = payload.get("reply"), payload.get("language")
        if not isinstance(reply, str) or not isinstance(language, str) or language not in _VOICES:
            return 400, b""
        if reply == "currentWeather":
            if set(payload) != {"reply", "language", "snapshot"}:
                return 400, b""
            snapshot = payload["snapshot"]
            if not isinstance(snapshot, str) or not (snapshot.isascii() and snapshot.isdecimal() and len(snapshot) == 13):
                return 400, b""
            text = self._weather_reply(snapshot, language) if self._weather_reply else None
            if not text:
                return 404, b""
        else:
            if set(payload) != {"reply", "language"} or reply not in REPLIES:
                return 400, b""
            text = REPLIES[reply][language]
        locale, speaker = _VOICES[language]
        request = Post(
            "https://api.sarvam.ai/text-to-speech",
            {"Content-Type": "application/json", "api-subscription-key": self._key},
            json.dumps({
                "model": "bulbul:v4-flash",
                "text": text,
                "language_code": locale,
                "speaker": speaker,
                "pace": 0.92,
                "output_audio_codec": "wav",
                "speech_sample_rate": 16000,
            }).encode(),
        )
        with self._lock:
            if self._remaining <= 0:
                return 503, b""
            self._remaining -= 1
        try:
            status, raw = self._post(request)
            if status in (401, 402, 403, 429):
                with self._lock:
                    self._remaining = 0
            if status != 200 or not isinstance(raw, bytes) or len(raw) > request.max_response_bytes:
                return 503, b""
            clips = json.loads(raw)["audios"]
            if not isinstance(clips, list) or len(clips) != 1:
                return 502, b""
            return 200, _clean_wave(base64.b64decode(clips[0], validate=True), 30)
        except Exception:
            # Provider error strings can include request material.
            return 502, b""
