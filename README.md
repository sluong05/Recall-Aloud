# Recall Aloud

**Talk through your Anki deck.** Recall Aloud reads your Anki cards out loud, listens to your spoken answer, grades it, and saves the result back to Anki as a real review. Built for studying hands-free: driving, walking, the gym.

## How it works

1. It reads the question aloud (cloze gaps are read as "blank").
2. It listens to your answer and grades it, forgiving speech-to-text slips ("nalaxone", "twenty four" for 24, "the aorta") but strict on the word that matters ("vitamin C" fails for "Vitamin K").
3. **Right:** "Correct", next card. **Wrong:** it reads the answer, plays the card's linked YouTube / Khan Academy lesson as audio (from its timestamp), or gives a one- or two-sentence AI explanation, then asks the card again a few minutes later.
4. With the Anki add-on, every answer is saved to Anki as a review (Good / Again), using Anki's own schedule of due cards.

Voice commands: **"repeat"**, **"skip"**, **"I don't know"**, **"new card"**. Driving mode: one big button, earbud / steering-wheel buttons (play/pause answers, next skips, previous repeats).

## Voices

Settings → **Voice** lets each person pick how cards are read:

- **Built-in voices:** the browser's voices on a computer, the iPhone's voices in the app (download *Enhanced* ones in iOS Settings → Accessibility → Spoken Content → Voices), or Claude's voices on the Claude-hosted page.
- **ElevenLabs voices**, two ways:
  - **Your own key:** paste an ElevenLabs API key in Settings. It stays in that browser and pays from that account.
  - **Server key (Vercel):** set `ELEVENLABS_API_KEY` in the Vercel project's environment variables. Everyone on the site then gets ElevenLabs voices with no key of their own, paid from yours. The key never reaches the browser; `api/tts.js` only accepts requests from the site's own pages and caps each line at 600 characters.

Speech uses `eleven_flash_v2_5` (ElevenLabs' fastest model). Lines are cached, so "repeat" and stock phrases don't spend credits twice. If ElevenLabs fails, the app says so and keeps going with the default voice.

## What's in this repo

| Path | What it is |
|---|---|
| `index.html` | The whole web app (single file). **This is the source of truth.** Vercel serves it. |
| `api/` | Vercel serverless functions that proxy ElevenLabs (`/api/voices`, `/api/tts`) when `ELEVENLABS_API_KEY` is set. |
| `vendor/` | JSZip, sql.js (asm build) and fzstd, used to read `.apkg` files offline. The page falls back to CDNs if these are missing. |
| `anki-addon/recall_aloud/` | Anki desktop add-on. Tools → Recall Aloud opens the app in your browser, wired to your collection (due cards, real reviews, add cards, import shared decks). Localhost only, token-protected. |
| `ios/` | Xcode project for the iPhone app: a native shell around the same web app, with iOS speech recognition, iOS voices, background audio, and lock-screen / CarPlay-style remote controls. |
| `scripts/sync-web.sh` | Copies `index.html` (and `vendor/`) into the add-on and the iOS app. Run after every edit to `index.html`. |
| `scripts/build-addon.sh` | Builds `dist/recall_aloud.ankiaddon`. |
| `tests/` | jsdom tests for the session flow, grading, features and offline `.apkg` import (`npm install && npm test`). |

## Web (Vercel)

Import the repo in Vercel with the defaults (no framework, no build command, root directory `/`). Optionally add the `ELEVENLABS_API_KEY` environment variable for shared ElevenLabs voices (see Voices). `.vercelignore` keeps the add-on, iOS project and tests off the site. Voice input needs https, which Vercel provides. Best in Chrome; on iPhone use the app below for full hands-free mode.

## Anki add-on

```bash
./scripts/build-addon.sh
```
Then in Anki: **Tools → Add-ons → Install from file…** → `dist/recall_aloud.ankiaddon`, restart Anki, and use **Tools → Recall Aloud (voice review)**. Needs Anki 2.1.50+ (tested against the Anki 26.09 library).

## iPhone app (Xcode)

1. Open `ios/RecallAloud.xcodeproj` (Xcode 16 or newer).
2. Select the **RecallAloud** target → *Signing & Capabilities* → pick your **Team** (change the bundle id `com.sluong05.RecallAloud` if needed).
3. Run on your iPhone. iOS will ask for microphone and speech-recognition permission the first time you answer.

The app bundles `ios/RecallAloud/Web/` (copied by `scripts/sync-web.sh`). Decks are imported from `.apkg` files (Files app, AirDrop, iCloud). AnkiMobile doesn't let other apps read or write its cards, so on iPhone results are not written back to Anki; use the desktop add-on for that.

## Limits worth knowing

- Grading is word matching, not meaning. Use the right/wrong buttons (or Lenient grading) when it misjudges.
- Image-only cards are skipped.
- AI explanations need either the Claude-hosted page or an Anthropic API key in Settings (stored only in that browser).
