# Saathi

Saathi is a voice-first winter companion for older adults across India. The Android and web preview supports English, Hindi and Hinglish replies, with captions, replay and typed conversation. Tap the microphone once and keep asking follow-up questions while your device’s recognition is available.

The current weather preview covers Srinagar. It shows temperature, feels-like temperature, wind and timestamps. The app also links to the government appointment portal, the SKIMS outpatient schedule, grocery services, district weather advisories and a published power schedule. Providers handle bookings and purchases today. Location-aware hospital discovery, in-app booking, family alerts and wider weather coverage are planned.

## Architecture

```mermaid
flowchart LR
    U["Voice or text"] --> F["Flutter conversation UI"]
    F --> V["Voice session controller"]
    V --> R["Local request router"]
    R --> W["Weather handler"]
    R --> P["Appointment and shopping handlers"]
    R --> C["Winter companion handler"]
    W --> B["Python loopback backend"]
    B --> M["Open-Meteo"]
    W --> F
    P --> H["Official provider pages"]
    C --> F
    V --> B
    B --> S["Sarvam Bulbul"]
    S --> B
    B --> A["Web Audio or Android player"]
    A --> F
```

### Multi-agent system

The conversation controller coordinates specialized handlers through deterministic routing. Each handler owns a specific task and can return a reply, an inline result or a provider handoff. All handlers participate in the same conversation. The current preview uses local intent rules and localized reply templates.

| Handler | Responsibility |
| --- | --- |
| Voice and session | Use device recognition, select the reply language, play approved audio, rearm the microphone and keep the conversation open when capture needs recovery. |
| Weather | Fetch and validate current Srinagar model estimates. Tie the spoken values and card to the same snapshot. |
| Appointments | Guide users to the government appointment portal or the SKIMS outpatient schedule. |
| Shopping | Open grocery services where the user can check availability and place an order. |
| Winter companion | Provide a winter checklist and links to district advisories and published power schedules. |

The Flutter client renders the conversation and keeps the visible exchange in memory. The Python backend serves the web app and handles Open-Meteo and optional Sarvam playback. It resolves Srinagar’s coordinates through geocoding. Speech requests carry a locale and an approved reply ID, with a snapshot ID for live weather. Microphone recognition stays on the device. The sphere follows listening and playback activity, and decorative motion respects the device’s reduced-motion preference.

## Run locally

Use Flutter 3.44 or later with Dart 3.12.2 or later, and Python 3.10 or later.

```sh
cd mobile
flutter pub get
flutter build web --no-web-resources-cdn --no-wasm-dry-run
cd ..
python3 -m backend.local --port 8766 --web-root mobile/build/web
```

Open [the local preview](http://127.0.0.1:8766/). Chrome voice input uses an installed recognition language. On Android, open **Voice settings → Set up Hindi voice** or **Set up English voice** to request an offline language pack. Automatic switching requires Android 14 or later, an on-device recognizer that supports switching, and both Indian English and Hindi packs. If voice pauses, keep typing or choose **Resume voice** in the same chat. An Android debug build can reach the local backend through `adb reverse tcp:8766 tcp:8766`. Typed input requires no microphone access.

For optional spoken replies, set `SARVAM_API_KEY` in the server environment and add `--sarvam-replies 5` to allow up to five synthesis attempts for that server run. Hosted playback requires curl 8.4 or later.

Weather cards show [Open-Meteo](https://open-meteo.com/en/docs) model estimates for Srinagar. The Manrope and Noto Sans Devanagari fonts ship with their respective SIL Open Font License notices.
