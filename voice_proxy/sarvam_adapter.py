"""Shared request bounds and PCM validation for hosted playback."""
import io
import struct
import wave
from dataclasses import dataclass, field

_RATE = 16000
_MAX_RESPONSE = 1_300_000
_TIMEOUT_SECONDS = 6


@dataclass(frozen=True)
class Post:
    url: str
    headers: dict = field(repr=False)
    body: bytes = field(repr=False)
    timeout_seconds: int = _TIMEOUT_SECONDS
    max_response_bytes: int = _MAX_RESPONSE


def _clean_wave(data, max_seconds):
    """Bound duration, check for truncation and strip ancillary WAV metadata."""
    frames = _RATE * max_seconds
    if not isinstance(data, bytes) or len(data) > 2 * frames + 4096:
        raise ValueError
    try:
        with wave.open(io.BytesIO(data), "rb") as clip:
            n = clip.getnframes()
            if (clip.getparams()[:3] != (1, 2, _RATE) or
                    not 0 < n <= frames or clip.getcomptype() != "NONE"):
                raise ValueError
            samples = clip.readframes(n + 1)
            if len(samples) != 2 * n:
                raise ValueError
    except (EOFError, wave.Error, struct.error, OSError, RuntimeError, OverflowError):
        raise ValueError from None
    out = io.BytesIO()
    with wave.open(out, "wb") as clean:
        clean.setparams((1, 2, _RATE, n, "NONE", "not compressed"))
        clean.writeframes(samples)
    return out.getvalue()
