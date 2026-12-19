# Saathi

Saathi is a winter voice companion for older adults in Srinagar. It supports English, Hindi and Hinglish. Tap the microphone once to start a conversation, then ask follow-up questions as Saathi returns to listening after each reply. The interface also supports typing, captions and replay.

Ask about the weather to see a card with temperature, feels-like temperature, wind and timestamps. Saathi can also guide you to hospital appointment pages, grocery services, district weather advisories and the published power schedule. Appointments and purchases are completed with the provider. Live outage and restoration times require a verified feed.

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
| Voice and session | Use device recognition, select the reply language, play approved audio, return to listening and handle stop or end. |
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

Open [the local preview](http://127.0.0.1:8766/). Chrome voice input uses an installed recognition language. An Android debug build can reach the local backend through `adb reverse tcp:8766 tcp:8766`. Typed input requires no microphone access.

For optional spoken replies, set `SARVAM_API_KEY` in the server environment and add `--sarvam-replies 5` to allow up to five synthesis attempts for that server run. Hosted playback requires curl 8.4 or later.

Weather cards show [Open-Meteo](https://open-meteo.com/en/docs) model estimates for Srinagar. The Manrope and Noto Sans Devanagari fonts ship with their respective SIL Open Font License notices.
