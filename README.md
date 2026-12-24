<p align="center">
  <img src="Fibo/Assets.xcassets/AppIcon.appiconset/AppIcon.png" alt="Fibo app icon" width="120" height="120"/>
</p>

<h1 align="center">Fibo</h1>
<p align="center"><strong>A friendly personal assistant. A memory that stays with you.</strong></p>
<p align="center">Local-first AI · Personal memory · Journaling · Documents · Tasks &amp; reminders</p>

Fibo helps you remember what matters, organize your day, and turn answers into action—with AI running directly on your device. No account, no ads, and no backend server required.

**Fibo by Senthil Sekar** · Built with SwiftUI, SwiftData, and MLX.

[Meet Fibo](#meet-fibo) · [Features](#features) · [Demo](#see-fibo-in-action) · [Get started](#get-started) · [Privacy](#privacy) · [Docs](#documentation) · [License](#license)

## Meet Fibo

Pick a lightweight, code-drawn vector companion in **Settings → Appearance → Fibo Avatar**. Each applies a matching color palette (with 10 palettes available independently) and animates locally with zero bundled image assets.

<table>
  <tr>
    <td align="center"><img src="docs/avatars/drift.png" alt="Drift" width="84" height="84"/><br/><strong>Drift</strong> (default)<br/>Violet</td>
    <td align="center"><img src="docs/avatars/sprout.png" alt="Sprout" width="84" height="84"/><br/><strong>Sprout</strong><br/>Forest</td>
    <td align="center"><img src="docs/avatars/ember.png" alt="Ember" width="84" height="84"/><br/><strong>Ember</strong><br/>Amber</td>
    <td align="center"><img src="docs/avatars/nimbus.png" alt="Nimbus" width="84" height="84"/><br/><strong>Nimbus</strong><br/>Sky</td>
  </tr>
  <tr>
    <td align="center"><img src="docs/avatars/ripple.png" alt="Ripple" width="84" height="84"/><br/><strong>Ripple</strong><br/>Teal</td>
    <td align="center"><img src="docs/avatars/pebble.png" alt="Pebble" width="84" height="84"/><br/><strong>Pebble</strong><br/>Indigo</td>
    <td align="center"><img src="docs/avatars/pip.png" alt="Pip" width="84" height="84"/><br/><strong>Pip</strong><br/>Berry</td>
    <td align="center"><em>Zero extra image RAM across all 7 companions.</em></td>
  </tr>
</table>

## Features

Fibo is organized around three simple tabs—**AI Chat**, **Today**, and **Library**:

- **Local-first AI chat:** Continuous conversation with rolling on-device memory, thumbs-up/down style feedback, source citations (`[1]`), voice dictation, read-aloud, and one-tap **Copy text**.
- **Rich, structured answers:** Clean section cards, aligned key-value rows, scrollable Markdown tables, and interactive **Bar / Line / Pie** charts rendered natively with Swift Charts (including automatic charts from numeric tables).
- **Clickable, model-driven actions:** Tap suggested actions directly beneath replies to save tasks/reminders, open pre-filled Apple Calendar review, draft messages, or fetch order/shipment details from Gmail/Drive/web.
- **Reminders, tasks, and Today:** Natural phrasing like *“Remind me tomorrow at 9 AM to …”* previews and confirms before saving; recurring routines and deadlines live in **Today**.
- **Memories, journal, and Library:** Capture memories, goals, journals, skills, and drafts—and attach up to 4 PDFs, Word docs (`.docx`/`.doc`), RTF, text, Markdown, CSV, or images (on-device OCR).
- **Optional Gmail, Drive, and web search:** On-demand read-only Gmail/Drive lookups, plus keyless Wikipedia/DuckDuckGo reference search or Tavily live web search when enabled.
- **First-time Setup & Usage Guide:** Built-in 5-screen walkthrough (replayable anytime via **Settings → About → Setup & Usage Guide**) with skippable optional steps and a direct model-setup shortcut.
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
3. Run the **Fibo** scheme, walk through the **Setup & Usage Guide**, and download a model over Wi-Fi from **Browse Models** (**Llama 3.2 1B** ~700 MB to start, or **Llama 3.2 3B** ~1.8 GB recommended).

For Mac wrapper deployment, Simulator vs. hardware details, OAuth setup, tests, and the optional MCP server, see **[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)**.

## Privacy

- **AI always runs on your device.** Chats, memories, journals, and imported files stay in local storage.
- **Strict Local mode** blocks web search, Google connections, and synced-calendar writes (explicit model downloads remain allowed).
- **Optional connections are read-only:** Gmail and Google Drive never send mail or edit files, and credentials stay in Keychain.
- Read the full [Privacy Policy](docs/privacy-policy.md).

## Documentation

| Document | Contents |
|---|---|
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | Assistant pipeline, presentation layer, tech stack, storage/safety limits, repo layout, build & test guide |
| [docs/ENABLING_EMAIL_FEATURES.md](docs/ENABLING_EMAIL_FEATURES.md) | Enabling optional Gmail & Google Drive features |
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
