# Picasa — scan, restore & preserve old photos (iOS)

A native SwiftUI iPhone app (iOS 17+) for turning shoeboxes of printed photos into a restored, organised, cloud-backed family archive.

## Features
- **Rapid Capture** — lay prints down one after another; the camera detects each new print, waits for it to settle, captures, crops and straightens automatically. Hundreds of photos in minutes. Batches land in a "Scan session" album.
- **Glare-free scan** — several shots aligned with Vision and merged so reflections disappear.
- **Single scan** with review: rotate, drag the corners, retake or keep. Bulk import from the Photos library with auto crop.
- **AI restore** (OpenAI image editing): Total restore, restore + colour.
- **Colorize, scratch removal, face enhance, 4× upscale** (Replicate: DDColor, Bringing-Old-Photos-Back-to-Life, CodeFormer, Real-ESRGAN), with on-device Core Image fallbacks (denoise, sharpen, descratch, auto-adjust, palettes).
- **Animate** a photo into a short video (Replicate image-to-video).
- Before/after slider, full version history and revert.
- **Albums, people tagging** (face-cropped avatars), and **stories** for each photo, with AI "Suggest" captions.
- **Cloud library**: every photo and album is backed up to Supabase automatically; restore on a new phone with a recovery code.
- **One-tap album download**: share an album link; anyone who opens it gets the whole album as a ZIP (with a Stories.txt).

## Architecture
| Part | Where |
| --- | --- |
| iOS app (SwiftUI, SwiftData, AVFoundation, Vision, Core Image) | `Picasa/` |
| Unit tests | `PicasaTests/` |
| Xcode project spec (XcodeGen) | `project.yml` |
| AI + cloud API (Supabase Edge Function) | `supabase/functions/picasa-api` |
| Public album ZIP download | `supabase/functions/picasa-share` |
| CI: tests, unsigned .ipa, backend smoke test | `.github/workflows/ios.yml` |

API keys (OpenAI, Replicate) live only as Supabase function secrets; the app ships only the public anon key. AI calls are rate-limited per device (80/day).

## Build
CI does everything on GitHub's macOS runners. Locally on a Mac: `brew install xcodegen && xcodegen generate && open Picasa.xcodeproj`.

## Install with Sideloadly
1. Download `Picasa-ipa` from the latest green run of the **iOS build & test** workflow and unzip it to get `Picasa.ipa`.
2. Open Sideloadly, plug in your iPhone, drag `Picasa.ipa` in, enter your Apple ID and press **Start**.
3. On the iPhone: Settings → General → VPN & Device Management → trust your Apple ID. On iOS 16+ also turn on Settings → Privacy & Security → Developer Mode.
4. With a free Apple ID the app must be re-signed every 7 days (Sideloadly can do this automatically).
