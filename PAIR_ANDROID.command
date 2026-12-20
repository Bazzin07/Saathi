#!/bin/zsh
# Run on the development Mac with one USB-authorized Android phone.
set -eu
export PATH="$HOME/flutter/bin:/opt/homebrew/bin:$HOME/Library/Android/sdk/platform-tools:$PATH"
cd "${0:A:h}"
[[ "$(adb get-state)" == device ]] || { echo "Connect and authorize one Android phone."; exit 1; }
(cd mobile && flutter build apk --debug --no-pub -t lib/main.dart --target-platform android-arm64 --dart-define=SAATHI_WAKE_DIAGNOSTIC=true)
apk=mobile/build/app/outputs/flutter-apk/app-debug.apk
python3 - "$apk" <<'PYTHON'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1]) as archive:
    kernel = archive.read('assets/flutter_assets/kernel_blob.bin')
    if b'A35Check' in kernel or b'Paired Android companion smoke' in kernel:
        sys.exit('Integration runner detected. Refusing to install.')
PYTHON
adb install --no-streaming -r "$apk"
expected="$(shasum -a 256 "$apk" | cut -d' ' -f1)"
actual="$(adb shell 'p=$(pm path com.saathi.winter.saathi_mobile | head -1 | cut -c9-); sha256sum "$p"' | cut -d' ' -f1)"
[[ "$actual" == "$expected" ]] || { echo 'Could not verify the installed APK.'; exit 1; }
echo 'Installed and verified the regular Android build.'
host="${SAATHI_WIFI_IP:-$(ipconfig getifaddr en0)}"
[[ -n "$host" ]] || { echo "Connect the Mac to private Wi-Fi."; exit 1; }
curl --noproxy '*' -fsS --max-time 3 http://127.0.0.1:11434/api/tags >/dev/null || { echo "Start Ollama on this Mac."; exit 1; }
ollama show "${SAATHI_OLLAMA_MODEL:-llama3.2:latest}" >/dev/null
if ! curl --noproxy '*' -fsS --max-time 3 http://127.0.0.1:8888/ >/dev/null 2>&1; then
  SAATHI_SEARXNG_SECRET="$(openssl rand -hex 32)" docker compose -f backend/search/compose.yml up -d || echo "Directory fallback is unavailable. Starting chat and weather."
fi
if lsof -nP -iTCP:8794 -sTCP:LISTEN >/dev/null; then
  echo 'Stop the previous pairing process before restarting Saathi.'
  exit 1
fi
echo 'Keep this window and Ollama running while using the app.'
exec node backend/companion/gateway.mjs "$host" --open
