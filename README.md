<p align="center">
  <img src="branding/fibo-logo.png" alt="Fibo app icon" width="120" height="120"/>
</p>

<h1 align="center">Fibo</h1>
<p align="center"><strong>A friendly personal assistant. A memory that stays with you.</strong></p>
<p align="center">Local-first AI · Apple Intelligence · MLX · Optional BYO Cloud API · Memory · Journaling · Tasks</p>

Fibo helps you remember what matters, organize your day, and turn answers into action—defaulting to **Apple Intelligence** on iOS 26+ (zero download), with **On-Device MLX** and opt-in **BYO Cloud API** keys available anytime. No account, no ads, and no backend server required.

**Fibo by Senthil Sekar** · Built with SwiftUI, SwiftData, FoundationModels, and MLX.

[Meet Fibo](#meet-fibo) · [Features](#features) · [Demo](#see-fibo-in-action) · [Get started](#get-started) · [Privacy](#privacy) · [Docs](#documentation) · [License](#license)

## Meet Fibo

Pick from **19** lightweight, code-drawn vector companions in **Settings → Appearance → Fibo Avatar** (or on the dedicated **Choose Your Companion** onboarding screen). Each applies a matching color palette (with 10 palettes available independently) and animates locally with zero bundled image assets.

### Signature & Minimal
<table>
  <tr>
    <td align="center"><img src="docs/avatars/fibo.png" alt="Fibo" width="84" height="84"/><br/><strong>Fibo</strong> (default)<br/>Indigo</td>
    <td align="center"><img src="docs/avatars/nova.png" alt="Nova" width="84" height="84"/><br/><strong>Nova</strong><br/>Forest</td>
    <td align="center"><img src="docs/avatars/nimbus.png" alt="Nimbus" width="84" height="84"/><br/><strong>Nimbus</strong><br/>Sky</td>
    <td align="center"><img src="docs/avatars/ripple.png" alt="Ripple" width="84" height="84"/><br/><strong>Ripple</strong><br/>Teal</td>
  </tr>
</table>

### Bold & Structured
<table>
  <tr>
    <td align="center"><img src="docs/avatars/atlas.png" alt="Atlas" width="84" height="84"/><br/><strong>Atlas</strong><br/>Slate</td>
    <td align="center"><img src="docs/avatars/axel.png" alt="Axel" width="84" height="84"/><br/><strong>Axel</strong><br/>Amber</td>
    <td align="center"><img src="docs/avatars/orion.png" alt="Orion" width="84" height="84"/><br/><strong>Orion</strong><br/>Ocean</td>
    <td align="center"><img src="docs/avatars/koko.png" alt="Koko" width="84" height="84"/><br/><strong>Koko</strong><br/>Slate</td>
  </tr>
  <tr>
    <td align="center"><img src="docs/avatars/ember.png" alt="Ember" width="84" height="84"/><br/><strong>Ember</strong><br/>Amber</td>
    <td align="center"><img src="docs/avatars/pebble.png" alt="Pebble" width="84" height="84"/><br/><strong>Pebble</strong><br/>Indigo</td>
    <td align="center"></td>
    <td align="center"></td>
  </tr>
</table>

### Warm & Expressive
<table>
  <tr>
    <td align="center"><img src="docs/avatars/iris.png" alt="Iris" width="84" height="84"/><br/><strong>Iris</strong><br/>Violet</td>
    <td align="center"><img src="docs/avatars/velvet.png" alt="Velvet" width="84" height="84"/><br/><strong>Velvet</strong><br/>Ruby</td>
    <td align="center"><img src="docs/avatars/drift.png" alt="Drift" width="84" height="84"/><br/><strong>Drift</strong><br/>Violet</td>
    <td align="center"><img src="docs/avatars/sprout.png" alt="Sprout" width="84" height="84"/><br/><strong>Sprout</strong><br/>Forest</td>
  </tr>
  <tr>
    <td align="center"><img src="docs/avatars/pip.png" alt="Pip" width="84" height="84"/><br/><strong>Pip</strong><br/>Berry</td>
    <td align="center"><img src="docs/avatars/mochi.png" alt="Mochi" width="84" height="84"/><br/><strong>Mochi</strong><br/>Ruby</td>
    <td align="center"><img src="docs/avatars/boba.png" alt="Boba" width="84" height="84"/><br/><strong>Boba</strong><br/>Amber</td>
    <td align="center"><img src="docs/avatars/luma.png" alt="Luma" width="84" height="84"/><br/><strong>Luma</strong><br/>Amber</td>
  </tr>
  <tr>
    <td align="center"><img src="docs/avatars/coral.png" alt="Coral" width="84" height="84"/><br/><strong>Coral</strong><br/>Ocean</td>
    <td align="center"></td>
    <td align="center"></td>
    <td align="center"></td>
  </tr>
</table>

## Features

Fibo is organized around three simple tabs—**AI Chat**, **Today**, and **Library**:

- **Flexible AI engines:** Choose **Apple Intelligence** *(default on iOS 26+, zero download, `@Generable` guided generation)*, **On-Device MLX** (`Qwen 3 4B` ~2.3 GB recommended, `Llama 3.2 1B` ~700 MB fast option), or an opt-in **BYO Cloud API** key (OpenAI, Anthropic, Google Gemini, OpenRouter, or custom OpenAI-compatible endpoint — blocked automatically in Strict Local mode).
- **Rich, structured answers:** Markdown formats as replies stream. Inbox briefings run typed single-email extraction over recent Primary inbox emails (idempotent so summarized emails aren't repeated) and render deterministically in Swift. Completed replies feature wrapped tables, interactive **Bar / Line / Pie** charts, max-height scroll panels (no `Show more` truncation), and raw UI JSON suppression.
- **Clickable, scoped actions:** Tap grounded in-app actions directly beneath replies to save tasks/reminders, open pre-filled Apple Calendar review, draft messages, or fetch order/shipment details from Gmail/web. Out-of-scope suggestions (like changing OS defaults) are filtered out.
- **Reminders, tasks, and Today:** Natural phrasing like *“Remind me tomorrow at 9 AM to …”* or *“Set a reminder for today at 4 PM”* guides missing details deterministically and confirms before saving; recurring routines and deadlines live in **Today**.
- **Memories, journal, and Library:** Capture memories, goals, journals, skills, and drafts—and attach up to 4 PDFs, Word docs (`.docx`/`.doc`), RTF, text, Markdown, CSV, or images (on-device OCR) for fast offline fuzzy & semantic search.
- **Optional Gmail and web search:** On-demand read-only Gmail lookups, plus keyless Wikipedia/DuckDuckGo reference search or Tavily live web search for real-time rates/prices/news when enabled.
- **First-time Setup & Usage Guide:** Built-in 7-screen walkthrough (replayable anytime via **Settings → About → Setup & Usage Guide**) starting with a required **Privacy & Terms agreement**, followed by Welcome, a dedicated **Choose Your Companion** preview screen, **AI Engine selector**, and skippable optional steps.
- **Privacy & recovery:** **Strict Local** mode, Face ID/passcode app lock, encrypted backup/restore with a portable recovery key, and local-only diagnostics (**Settings → Support → Diagnostics**).

## See Fibo in action

<p align="center">
  <a href="docs/screenshots/fibo-in-action.gif"><img src="docs/screenshots/fibo-in-action.gif" alt="Fibo feature tour: 7 vector companions, 5-screen setup guide, smart summary cards with clickable actions and copy, tables and interactive Bar/Pie/Line charts, reminders and Today, Library and OCR file capture, and privacy, search, voice, and diagnostics" width="820"/></a>
</p>

<p align="center"><sub>8-part tour: Companions · Setup Guide · Smart Cards &amp; Actions · Tables &amp; Charts (Bar/Pie/Line) · Today &amp; Reminders · Library &amp; OCR · Privacy, Search, Voice &amp; Diagnostics.</sub></p>

## Get started

1. Clone and open in **Xcode 26+** (iOS 17.6+, physical iPhone or Apple silicon Mac for local AI inference):
   ```bash
   git clone https://github.com/senthil-sekar/fibo-ai.git
   cd fibo-ai && open Fibo.xcodeproj
   ```
2. Select your development team and enable the `group.com.fibo.personalai` App Group on **Fibo** and **FiboShare**.
3. Run the **Fibo** scheme, agree to the **Privacy Policy**, and choose your AI engine:
   - **Apple Intelligence** *(default on iOS 26+, instant & zero download)*
   - **On-Device MLX** (**Qwen 3 4B** ~2.3 GB recommended, or **Llama 3.2 1B** ~700 MB fast option)
   - **Cloud API (BYO Key)** *(optional OpenAI, Anthropic, Gemini, OpenRouter, or custom endpoint — requires Strict Local off)*

For Mac wrapper deployment, Simulator vs. hardware details, OAuth setup, tests, and the optional MCP server, see **[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)**.

## Privacy

- **Your data stays on your device.** Chats, memories, journals, and imported files live in local SwiftData storage with no Fibo backend or ads.
- **Strict Local mode** blocks web search, Google connections, BYO Cloud API calls, and synced-calendar writes (explicit model downloads remain allowed).
- **Credentials stay in Keychain:** Optional Gmail OAuth tokens, Tavily keys, and BYO Cloud API keys are never synced, backed up, or logged.
- First-time installers must explicitly agree to the [Privacy Policy](docs/privacy-policy.md), Terms, and AI Disclaimer before entering the app.

## Documentation

| Document | Contents |
|---|---|
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | Assistant pipeline, presentation layer, tech stack, storage/safety limits, repo layout, build & test guide |
| [docs/ENABLING_EMAIL_FEATURES.md](docs/ENABLING_EMAIL_FEATURES.md) | Enabling optional Gmail features |
| [docs/EMAIL_CONFIGURATION_GUIDE.md](docs/EMAIL_CONFIGURATION_GUIDE.md) | Google iOS OAuth configuration |
| [docs/privacy-policy.md](docs/privacy-policy.md) | In-app & public privacy policy |
| [docs/support.html](docs/support.html) | Support & troubleshooting FAQ |

## Contributing

Bug reports, device-testing notes, and pull requests are welcome. Use sample data in screenshots and tests—never commit personal exports, tokens, or `Config.local.xcconfig`.

## License

Licensed under the **[Fibo Attribution License 1.0](LICENSE)** (**not MIT or OSI-approved**). Personal and commercial use, modification, and distribution—including paid apps—are permitted without a license fee provided you:

- Preserve the copyright notice and full license in source and binary distributions.
- Display **“Based on Fibo by Senthil Sekar”** in an accessible About, Credits, or equivalent screen (or help/credits output and docs for non-graphical software).

Publishing derivative source code is not required. Dependencies and model weights retain their own licenses; material previously released under MIT retains [those permissions](LICENSES/MIT-legacy.txt).
