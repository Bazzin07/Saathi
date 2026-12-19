"""Bounded, server-side HTTPS transport for Sarvam playback."""

import os
import re
import subprocess

from voice_proxy.sarvam_adapter import Post

SPEECH_URLS = {
    "https://api.sarvam.ai/text-to-speech",
}
_CURL_ENV = {"PATH": "/usr/bin:/bin", "LC_ALL": "C"}


def _curl_command(request, header_fd):
    if request.url not in SPEECH_URLS:
        raise ValueError("Unsupported speech endpoint")
    return [
        "/usr/bin/curl", "--disable", "--silent", "--proto", "=https",
        "--noproxy", "*", "--max-redirs", "0",
        "--max-time", str(request.timeout_seconds),
        "--max-filesize", str(request.max_response_bytes),
        "--header", f"@/dev/fd/{header_fd}",
        "--request", "POST", "--data-binary", "@-",
        "--write-out", "%{http_code}", request.url,
    ]


def _check_curl():
    result = subprocess.run(
        ["/usr/bin/curl", "--disable", "--version"],
        capture_output=True, timeout=2, check=True, env=_CURL_ENV,
    )
    match = re.match(rb"curl (\d+)\.(\d+)", result.stdout)
    # From 8.4 onward, --max-filesize also bounds downloads of unknown size.
    if not match or tuple(map(int, match.groups())) < (8, 4):
        raise RuntimeError("curl 8.4 or later required")


def post_speech(request: Post):
    """The key travels via a pipe. Audio and responses stay in memory."""
    if request.url not in SPEECH_URLS:
        raise ValueError("Unsupported speech endpoint")
    _check_curl()
    headers = []
    for name in ("Content-Type", "api-subscription-key"):
        value = request.headers[name]
        if not value or len(value) > 512 or not value.isascii() or not value.isprintable():
            raise ValueError("Invalid speech request headers")
        headers.append(f"{name}: {value}\n")

    read_fd, write_fd = os.pipe()
    try:
        try:
            os.write(write_fd, "".join(headers).encode("ascii"))
        finally:
            os.close(write_fd)
        command = _curl_command(request, read_fd)
        try:
            result = subprocess.run(
                command, input=request.body, stdout=subprocess.PIPE,
                stderr=subprocess.DEVNULL, pass_fds=(read_fd,),
                timeout=request.timeout_seconds + 0.5,
                # Avoid inheriting credentials, proxy and TLS override settings.
                env=_CURL_ENV,
            )
        except subprocess.TimeoutExpired:
            raise TimeoutError from None
    finally:
        os.close(read_fd)

    if result.returncode == 28:
        raise TimeoutError
    if result.returncode != 0:
        raise RuntimeError("Speech transport failed")
    data, status = result.stdout[:-3], result.stdout[-3:]
    if len(data) > request.max_response_bytes or len(status) != 3 or not status.isdigit():
        raise ValueError("Invalid speech HTTP response")
    return int(status), data
