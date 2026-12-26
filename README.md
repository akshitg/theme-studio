# Theme Studio — AI + Personal Upload iOS Theme Builder

Create cohesive iOS themes (**Lock Screen & Home Screen wallpapers**, **16-app custom icon packs**, **matching WidgetKit widgets**, and **≤ 29.5s iOS 26 ringtones & alert chimes**) using:

1. **Prompt-Only AI Mode** — Gemini + Google Search grounding + optional YouTube mood metadata → native image generation (`gemini-nano-banana-3`) + original royalty-free **Lyria** audio (`lyria-3.5` / `lyria-4`).
2. **Upload-Only Personal Mode (100% On-Device)** — Import your own photos, audio files, or videos (with automatic audio extraction), trim ringtones to `≤ 29.5s` via `AVFoundation`, auto-derive blurred Home Screen pairings & palettes via `CoreImage`, and install icons via `.mobileconfig`.
3. **Hybrid Mode** — Upload a Lock Screen photo and/or audio clip **plus** a text prompt; Gemini reads your uploaded media and generates only the missing slots so everything looks and sounds unified.

> **Copyright & Privacy Guardrail:** Any theme containing user-uploaded media is automatically marked `contains_user_media = true` and `is_shareable = false` so personal media remains strictly private to the user's device. YouTube integration uses YouTube Data API v3 metadata purely as style/mood inspiration—never ripping or downloading audio.

---

## Hybrid Quota & Billing (Managed Credits + BYOK)

* **Free Upload-Only Mode (`upload_free`):** Costs **0 credits** (runs 100% on-device on iOS, and 0 credits on the backend).
* **Managed Credits + StoreKit 2 (`managed`):** New users receive **3 starter AI credits** (identified via `X-User-ID`), with StoreKit 2 credit packs (`com.themestudio.credits.10`, `com.themestudio.credits.30`, `com.themestudio.pro.monthly`) redeemed idempotently via `POST /api/v1/account/credits/redeem`. Returns `HTTP 402` when depleted and opens the in-app **Quota & Key** sheet.
* **Bring Your Own Gemini API Key (`byok`):** Power users can paste their own Google AI Studio key in **Settings → Quota & Key**. The key is stored strictly in the device-only **iOS Keychain** (`KeychainStore.swift`), verified via `POST /api/v1/account/verify-key`, and sent ephemerally per request via `X-Gemini-API-Key`—**never logged or written to disk** on the backend, and costing **0 managed credits**.

---

## Project Layout

```text
theme-studio/
├── backend/                          # Python FastAPI orchestrator & media pipeline
│   ├── app/
│   │   ├── main.py                   # REST + SSE endpoints (Prompt, Upload, Hybrid, Slot Swap)
│   │   ├── models.py                 # Shared ThemeManifest Pydantic schema + privacy validator
│   │   ├── catalog.py                # 16 core iOS apps + URL schemes
│   │   └── services/
│   │       ├── orchestrator.py       # Gemini + Google Search grounding + parallel slot builder
│   │       ├── wallpapers.py         # Gemini image gen, palette extraction, clock contrast check
│   │       ├── icons.py              # Cohesive 4x4 sprite-sheet slicer + user texture compositing
│   │       ├── audio.py              # Lyria (v1beta) + FFmpeg <= 29.5s fade & M4A encoder
│   │       ├── mobileconfig.py       # Apple .mobileconfig Web Clip XML profile builder
│   │       └── youtube.py            # YouTube Data API v3 inspiration metadata lookup
│   └── tests/test_api.py             # End-to-end pytest suite
│
└── ios/                              # SwiftUI iOS App (iOS 26+ primary, iOS 18 fallback)
    ├── project.yml                   # XcodeGen spec (Main App + WidgetKit + Share Extension)
    ├── ThemeStudio/
    │   ├── Models/ThemeManifest.swift
    │   ├── MediaEngine/
    │   │   ├── AudioTrimmer.swift    # AVFoundation waveform, video-to-audio, <= 29.5s M4A trim
    │   │   ├── ImageProcessor.swift  # CoreImage crop, Home blur, palette extraction, icon render
    │   │   ├── RingtoneExporter.swift # iOS 26 Share Sheet ("Use as Ringtone") + Photos saver
    │   │   └── LocalThemeStore.swift # Shared App Group persistence + WidgetKit reload
    │   ├── ProfileInstaller/MobileConfigInstaller.swift
    │   ├── Services/ThemeAPIClient.swift
    │   └── Views/                    # ThemeComposerView, AudioTrimmerView, ThemePreviewView, Library
    ├── ThemeStudioWidgets/           # WidgetKit themed clock & date widget
    └── ThemeStudioShareExtension/    # Import media straight from Photos, Files & Voice Memos
```

---

## Quickstart — Backend API

### 1. Configure Environment
```bash
cd backend
cp .env.example .env
# Optional: Add GEMINI_API_KEY (and YOUTUBE_API_KEY) in .env for live AI generation.
# Without keys, the backend runs in local studio demo mode with procedural wallpapers, icons & stereo audio.
```

### 2. Run Locally
```bash
./.venv/bin/uvicorn app.main:app --reload --port 8000
```
Open interactive API docs at `http://localhost:8000/docs`.

### 3. Run End-to-End Tests
```bash
PYTHONPATH=. ./.venv/bin/pytest -v tests
```

---

## Testing on Your iPhone Without a Mac

### Option A — Installable iPhone Web App (PWA) *(Fastest, No Apple Developer Fee)*
The FastAPI backend serves a full mobile-first iPhone PWA at `/` (with `manifest.webmanifest`, `sw.js`, and `apple-touch-icon.png`) that supports prompts, photo/video/audio uploads, BYOK Gemini keys, Lock/Home Screen downloads, one-tap `.mobileconfig` icon pack installation, and iOS 26 `≤ 29.5s` `.m4a` ringtones:
1. Deploy `backend/` using the included `backend/Dockerfile` to **Google Cloud Run**, **Render**, **Railway**, or **Fly.io** (port `8080`). Asset and `.mobileconfig` URLs automatically adapt to your HTTPS host via reverse-proxy headers.
2. Open your live HTTPS URL in **Safari on your iPhone** and tap **Share → Add to Home Screen**.

### Option B — Cloud macOS Native `.ipa` Builds (GitHub Actions)
Push this repository to GitHub and run the **Build iOS App in the Cloud** workflow (`.github/workflows/ios-build.yml`):
* **Free Apple ID (`unsigned_ipa` mode — default, zero secrets needed):** Compiles `ThemeStudio-unsigned.ipa` on GitHub's `macos-latest` runner. Download the artifact on Windows/Linux and sideload onto your iPhone with **Sideloadly** or **AltServer**.
* **Paid Apple Developer Account (`testflight` mode):** Add your Apple signing & App Store Connect API secrets (`APPLE_CERT_BASE64`, `APPLE_CERT_PASSWORD`, `APPLE_PROVISIONING_PROFILE_BASE64`, `APPLE_TEAM_ID`, `ASC_API_KEY_ID`, `ASC_API_ISSUER_ID`, `ASC_API_KEY_BASE64`) and trigger `build_mode = testflight` to push straight to **TestFlight**.

---

## Quickstart — Native iOS App (macOS + Xcode)

1. Install [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).
2. Generate and open the Xcode project:
   ```bash
   cd ios
   xcodegen generate
   open ThemeStudio.xcodeproj
   ```
3. Set your Apple Developer Team in Xcode Signing & Capabilities for all 3 targets (`ThemeStudio`, `ThemeStudioWidgets`, `ThemeStudioShareExtension`) and update `group.com.themestudio.shared` to match your bundle prefix.
4. Run on an iPhone running **iOS 26+** to test native `Share → Use as Ringtone`, `.mobileconfig` batch icon installation, and `WidgetKit` live theme syncing.
