# Recall Aloud

**Talk through your Anki deck.** Recall Aloud reads your Anki cards out loud, listens to your spoken answer, grades it, and saves the result back to Anki as a real review. Built for studying hands-free: driving, walking, the gym.

## How it works

1. It reads the question aloud (cloze gaps are read as "blank").
2. It listens to your answer and grades it, forgiving speech-to-text slips ("nalaxone", "twenty four" for 24, "the aorta") but strict on the word that matters ("vitamin C" fails for "Vitamin K").
3. **Right:** "Correct", next card. **Wrong:** it reads the answer, plays the card's linked YouTube / Khan Academy lesson as audio (from its timestamp), or gives a one- or two-sentence AI explanation, then asks the card again a few minutes later.
4. With the Anki add-on, every answer is saved to Anki as a review (Good / Again), using Anki's own schedule of due cards.

Voice commands: **"repeat"**, **"skip"**, **"I don't know"**, **"new card"**. Driving mode: one big button, earbud / steering-wheel buttons (play/pause answers, next skips, previous repeats).

## Tutorial and sample deck

New users are offered a 1-minute narrated tutorial (and **Play tutorial** in the header replays it any time). It runs on the sample deck, 18 easy common-sense cards ("What animal says moo?"), and moves on by itself as you answer a card, miss one on purpose, and so on. **Try the sample deck** loads the same cards.

## Voices

Settings → **Voice**. Everything is free; there is no paid voice service.

- **Natural voices (recommended on computers):** 13 voices from the open-source [Kokoro-82M](https://huggingface.co/hexgrad/Kokoro-82M) model (Apache-2.0), run on the device in a background worker through [kokoro-js](https://www.npmjs.com/package/kokoro-js). The model downloads once and is then cached by the browser. While you answer, the app pre-makes the next lines ("Correct." and the answer) so there is no wait. Slower on phones.
- **iPhone voices (recommended in the iPhone app):** the phone's own voices. Download *Enhanced* or *Premium* ones in iOS Settings → Accessibility → Spoken Content → Voices.
- **Browser voices** on a computer, or **Claude's voices** on the Claude-hosted page.

If natural voices can't load (offline, blocked network), the app says so and uses the default voice.

## What's in this repo

| Path | What it is |
|---|---|
| `index.html` | The whole web app (single file). **This is the source of truth.** Vercel serves it. |
| `vendor/` | JSZip, sql.js (asm build) and fzstd, used to read `.apkg` files offline. The page falls back to CDNs if these are missing. |
| `anki-addon/recall_aloud/` | Anki desktop add-on. Tools → Recall Aloud opens the app in your browser, wired to your collection (due cards, real reviews, add cards, import shared decks). Localhost only, token-protected. |
| `ios/` | Xcode project for the iPhone app: a native shell around the same web app, with iOS speech recognition, iOS voices, background audio, and lock-screen / CarPlay-style remote controls. |
| `scripts/sync-web.sh` | Copies `index.html` (and `vendor/`) into the add-on and the iOS app. Run after every edit to `index.html`. |
| `scripts/build-addon.sh` | Builds `dist/recall_aloud.ankiaddon`. |
| `tests/` | jsdom tests for the session flow, grading, features and offline `.apkg` import (`npm install && npm test`). |

## Web (Vercel)

Import the repo in Vercel with the defaults (no framework, no build command, root directory `/`). `.vercelignore` keeps the add-on, iOS project and tests off the site. Voice input needs https, which Vercel provides. Best in Chrome; on iPhone use the app below for full hands-free mode.

## Anki add-on

```bash
./scripts/build-addon.sh
```
Then in Anki: **Tools → Add-ons → Install from file…** → `dist/recall_aloud.ankiaddon`, restart Anki, and use **Tools → Recall Aloud (voice review)**. Needs Anki 2.1.50+ (tested against the Anki 26.09 library).

## iPhone app (Xcode)

1. Open `ios/RecallAloud.xcodeproj` (Xcode 16 or newer).
2. Xcode → Settings → Accounts: add your Apple ID (a free one works).
3. Select the **RecallAloud** target → *Signing & Capabilities* → pick your **Team** (your name, "Personal Team"). If Xcode says the bundle id is taken, change `com.sluong05.RecallAloud` to something unique.
4. Plug in the iPhone, unlock it, tap **Trust**, pick it as the run destination at the top of Xcode, and press Run (⌘R).
5. First time only, on the iPhone: turn on Settings → Privacy & Security → **Developer Mode** (it restarts), and trust your profile in Settings → General → **VPN & Device Management**.
6. iOS asks for microphone and speech-recognition permission the first time you answer.

With a free Apple ID the app stops opening after 7 days; plug in and press Run again to renew it. A paid developer account makes it last a year.

The app bundles `ios/RecallAloud/Web/` (copied by `scripts/sync-web.sh`). Import decks with the in-app file picker, or open an `.apkg` / `.colpkg` from Files, AirDrop or the share sheet and choose **Recall Aloud**. AnkiMobile doesn't let other apps read or write its cards, so on iPhone results are not written back to Anki; use the desktop add-on for that.

## Limits worth knowing

- Grading is word matching, not meaning. Use the right/wrong buttons (or Lenient grading) when it misjudges.
- Image-only cards are skipped.
- AI explanations need either the Claude-hosted page or an Anthropic API key in Settings (stored only in that browser).

## License

Recall Aloud is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, either version 3 of the License, or (at your option) any later version. See [LICENSE](LICENSE).

The iPhone app links sherpa-onnx, which includes espeak-ng (GPL-3.0), so the app as a whole is distributed under the GPL. Bundled third-party code keeps its own license: sherpa-onnx (Apache-2.0), ONNX Runtime (MIT), JSZip (MIT), sql.js (MIT), fzstd (MIT) and the Atkinson Hyperlegible font (SIL OFL 1.1, see `vendor/OFL-AtkinsonHyperlegible.txt`). The downloadable voices have their own licenses, listed in the app under Settings → About and licenses.

Recall Aloud is an independent project and is not affiliated with, endorsed by, or connected to Anki or Ankitects Pty Ltd.
