<p align="center">
  <img src="Fibo/Assets.xcassets/AppIcon.appiconset/AppIcon.png" alt="Fibo Loop app icon" width="128" height="128"/>
</p>

<h1 align="center">Fibo</h1>
<p align="center"><strong>A friendly personal assistant. A memory that stays with you.</strong></p>
<p align="center">Local-first AI · Personal memory · Journaling · Documents · Goals and tasks</p>

Fibo helps you capture your thoughts, remember what matters, and turn conversation into action—without requiring a hosted backend. With an on-device model downloaded and **Strict Local** enabled, inference, retrieval, and personal data processing stay on your device.

Start with a conversation. Add a skill, record a journal entry, ask about a document, or plan your next task. Fibo previews proposed changes before saving them, and you can inspect the sources behind grounded answers.

**Fibo by Senthil Sekar** · Built with SwiftUI, SwiftData, and MLX.

[Meet Fibo](#meet-fibo) · [Features](#what-fibo-can-do) · [Demo](#see-fibo-in-action) · [Get started](#get-started) · [Privacy](#privacy-and-ai-modes) · [How it works](#how-it-works) · [Development](#development) · [License](#license)

## Meet Fibo

Fibo is a personal AI assistant for the things you want to remember and get done. Choose a companion that feels right to you. Every avatar is the same Fibo underneath, with the same tools and the same conversation.

<table>
  <tr>
    <td align="center"><img src="docs/avatars/drift.png" alt="Drift" width="96" height="96"/><br/><strong>Drift</strong> (default)<br/>A lavender jellyfish</td>
    <td align="center"><img src="Fibo/Assets.xcassets/FiboAvatarSpirit.imageset/avatar_spirit.jpg" alt="Spirit" width="96" height="96"/><br/><strong>Spirit</strong><br/>A scarf-wearing companion</td>
    <td align="center"><img src="Fibo/Assets.xcassets/FiboAvatarKitsune.imageset/avatar_kitsune.jpg" alt="Kitsune" width="96" height="96"/><br/><strong>Kitsune</strong><br/>An indigo guardian fox</td>
    <td align="center"><img src="Fibo/Assets.xcassets/FiboAvatarNano.imageset/avatar_nano.jpg" alt="Nano" width="96" height="96"/><br/><strong>Nano</strong><br/>A tiny robot with a violet halo</td>
  </tr>
  <tr>
    <td align="center"><img src="Fibo/Assets.xcassets/FiboAvatarSage.imageset/avatar_sage.jpg" alt="Sage" width="96" height="96"/><br/><strong>Sage</strong><br/>An origami owl with round glasses</td>
    <td align="center"><img src="docs/avatars/sprout.png" alt="Sprout" width="96" height="96"/><br/><strong>Sprout</strong><br/>A mint-green seedling</td>
    <td align="center"><img src="docs/avatars/ember.png" alt="Ember" width="96" height="96"/><br/><strong>Ember</strong><br/>A coral hatchling dragon</td>
  </tr>
</table>

Fibo starts with **Drift** and the **Violet** palette. Choose a different companion in **Settings → Appearance → Fibo Avatar** to apply its matching palette. You can still pick any of the 10 options under **Color palette** without changing your avatar. These preferences are saved on your device and don’t change your system’s light or dark mode.

## What Fibo can do

Start in **Chat** to think something through, ask about your files, or capture a thought. Open **Today** to see what’s due and what you have planned, or **Library** to revisit your saved memories, journal entries, files, and drafts.

| Feature | What you get |
|---|---|
| **Conversation-first assistance** | One saved, continuous conversation that opens at the latest messages. Create, find, update, and remove supported local records through chat, with confirmation before writes. |
| **Personal memory & feedback** | Save facts and response-style preferences, inspect their sources, correct or forget them, and use thumbs-up/down on replies to save local style adjustments and regenerate answers. |
| **Journal and profile** | Capture entries with categories, tags, and mood; keep skills, education, experience, projects, and achievements together. |
| **Documents and capture** | Import files, extract text from images and scanned PDFs locally, and ask questions using selected attachments as sources. |
| **Today, reminders, and tasks** | Ask Fibo to schedule a local reminder, confirm the time in Chat, and review scheduled items, deadlines, and goal progress in Today. |
| **Optional Gmail and Google Drive** | Search connected accounts on demand. Ask for your latest Gmail message to see its subject, sender, and received time without using the language model. No mailbox or Drive library needs to be downloaded first. |
| **Saved outputs and workflows** | Keep editable summaries, checklists, and reply drafts; reuse source-based prompts. |
| **Voice** | Dictate a longer draft without losing earlier text when recognition restarts; listen to replies aloud. Dictation requires on-device recognition support. |
| **Optional web lookup** | When Strict Local is off, Fibo automatically builds a concise search query from your chat message if local sources aren't enough—using free keyless Wikipedia and DuckDuckGo Instant Answer lookups, or Tavily with your free key for live web search. |
| **Reviewed native actions** | Review exact fields and destination before exporting a calendar event or reminder. |
| **Privacy and recovery** | Strict Local controls, app lock, notification-preview controls, and encrypted backup/restore with a portable recovery key. |

General questions don't search personal records. Follow-ups stay with the latest topic, and casual questions about Fibo get conversational replies.

### Ask naturally, review before saving

Try:

- “Add Swift to my skills.”
- “Journal: I enjoyed a quiet walk today.”
- “Remember that I prefer morning meetings.”
- “Remind me tomorrow to water the plants.”
- “Create a task called Proposal with details Write the outline.”
- “List my skills.”
- “What's due tomorrow?”
- “Mark Proposal complete.”

Fibo previews a proposed write. Say **“yes”** or **“save it”** to confirm, or **“cancel”** to discard it. Ambiguous targets need clarification; restarting the app discards unconfirmed actions. Repeating a confirmation does not repeat the write.

Common actions, such as asking for a reminder today or tomorrow, work without a downloaded model. If the time is missing, Fibo asks for it before showing a preview. For more flexible wording, the selected model proposes an operation and validated Swift code performs it after confirmation. Chat does not automatically send email, connect accounts, or import files. Exports to Apple Calendar or Reminders have a separate review screen.

### Bring your files into the conversation

Use **+ → Choose files** or **Photo Library** in Chat to select up to **four attachments**:

| Input | Local processing |
|---|---|
| Images and scanned PDFs | On-device text recognition with Vision |
| PDFs | Text extraction with PDFKit, with OCR for pages lacking text |
| Word `.docx` and Word 97–2003 `.doc` | Local text extraction |
| RTF, text, Markdown, and CSV | Local text extraction |

Imported files are saved in Library. Selected attachments stay available to the conversation until removed, and that selection is restored on relaunch. Answers about large files use selected excerpts rather than the entire document and can include source citations.

Limits: **25 MB per file**, **100 pages per PDF**, and **8 MB of decompressed Word XML**. Image support is **text recognition**, not general scene or object understanding. PowerPoint files are not supported by local file capture.

## See Fibo in action

These demos use sample data in a separate iOS Simulator. The reminder shown works without a downloaded model: Fibo asks for a time, shows a preview, and lists the confirmed reminder in Today. Live model generation requires a supported iPhone or Apple silicon Mac.

<table>
  <tr>
    <td align="center"><a href="docs/screenshots/demo-2026-12-15/chat-reminder.gif"><img src="docs/screenshots/demo-2026-12-15/chat-reminder.gif" alt="Fibo’s animated companion, a reminder preview in Chat, and the saved reminder in Today" width="280"/></a><br/><strong>Ask for a reminder in Chat</strong></td>
    <td align="center"><a href="docs/screenshots/demo-2026-12-15/library-memory.gif"><img src="docs/screenshots/demo-2026-12-15/library-memory.gif" alt="Fibo Library shows a newly saved meeting preference and opens its memory details" width="280"/></a><br/><strong>Save a memory in Library</strong></td>
  </tr>
  <tr>
    <td align="center"><a href="docs/screenshots/demo-2026-12-15/today.png"><img src="docs/screenshots/demo-2026-12-15/today.png" alt="Today overview in Strict Local mode with a plant-watering reminder scheduled for 6 PM" width="280"/></a><br/><strong>Review your day</strong></td>
    <td align="center"><a href="docs/screenshots/demo-2026-12-15/models.png"><img src="docs/screenshots/demo-2026-12-15/models.png" alt="On-device model catalog with downloadable MLX models" width="280"/></a><br/><strong>Choose an on-device model</strong></td>
  </tr>
</table>

Prefer still images? See the [reminder preview](docs/screenshots/demo-2026-12-15/reminder-preview.png) and [saved memory](docs/screenshots/demo-2026-12-15/saved-memory.png).

## Get started

### 1. Build the app

You need **Xcode 26+** and an **iOS 17.6+** target. For local model generation, use a supported physical iPhone or an **Apple silicon Mac**. A17 Pro or newer is recommended for iPhone testing; model size and available memory matter.

```bash
git clone https://github.com/senthil-sekar/fibo-ai.git
cd fibo-ai
open Fibo.xcodeproj
```

In Xcode:

1. Let Swift Package Manager resolve the dependencies already declared in the project. No manual package additions are needed.
2. Select your development team for **Fibo** and **FiboShare**. Configure bundle identifiers and provisioning for your team.
3. Enable the `group.com.fibo.personalai` App Group for both targets. If you change the group identifier, update both entitlements and the shared-container configuration together.
4. Select the **Fibo** scheme and your device, then build and run.

For Mac testing, choose **My Mac (Designed for iPhone/iPad)**. This runs the compatible iOS app with a real Metal GPU, not a native macOS interface. The Mac has its own app data and model storage, separate from your iPhone and Simulator.

No Python, Docker, or backend server is required to run Fibo.

### 2. Set up local AI

1. Complete onboarding and keep **Strict Local** enabled.
2. Open the **Settings** gear in Chat, then choose **Browse Models** under **On-Device Model**. You can also use the setup shortcut in Today.
3. Download a model, select **Use**, and run the **generation readiness check**.
4. Return to Chat and start a conversation, or add a journal entry and ask about it.

**Llama 3.2 1B (~700 MB)** is a small starting point for checking setup. The catalog marks **Llama 3.2 3B (~1.8 GB)** as its balanced recommendation. Other catalog options include Gemma, Qwen, Phi, and Mistral; download sizes are approximate, and availability and suitability depend on the model and device.

Model downloads need internet access. After downloading, local generation works offline. Larger models require more memory and may be terminated by iOS; a catalog entry is not a guarantee that a model will run reliably on every device.

### Simulator versus real hardware

| Environment | Use it for |
|---|---|
| **iOS Simulator** | UI flows, local record editing, import, keyword retrieval, and automated tests. Not MLX generation. |
| **Supported iPhone** | On-device model inference, dictation, biometric access, and real-device behavior. |
| **Apple silicon Mac destination** | Local model download and inference testing with a real GPU. Validate iPhone-specific behavior separately. |

MLX generation needs Metal capabilities the Simulator does not provide. Sentence embeddings can also be unavailable there; Fibo falls back to keyword retrieval. Simulator tests do not establish real-device model speed, memory use, or thermal behavior.

## Privacy and AI modes

**Strict Local is enabled by default.** Model generation always runs on your device. Turning off Strict Local enables optional network lookups, not cloud inference.

Content-safety instructions and request-level checks decline explicit sexual content and harmful instructions while allowing non-graphic educational topics. These guardrails are not a guarantee of perfect moderation, especially with small local models.

| Configuration | Generation | Network use |
|---|---|---|
| **Strict Local + on-device model** | MLX on-device | Blocks web search and connected-service requests. An explicit model download is still allowed. |
| **Connected services + on-device model** | MLX on-device | Authorized Gmail/Drive traffic and reviewed actions to permitted account destinations. |

Additional controls:

- Personal records use local SwiftData storage; retrieval uses a rebuildable local index.
- Gmail credentials and the Tavily key are stored in Keychain. The current Drive connector stores its tokens in local app preferences.
- Dictation requires on-device speech recognition and does not fall back to server transcription. Language and device support vary.
- Local file protection, app lock, and notification-preview settings help protect access.
- Encrypted backup/restore excludes credentials and uses a portable recovery key. Keep that key safe.
- Forgetting can clear derived chat history and generated outputs that might repeat deleted information; review the deletion prompt.
- Strict Local is not a guarantee about OS backups or destinations you explicitly choose for exports. Backup exclusion is requested, but device-level backup behavior remains outside the app's complete control.

### Optional Gmail and Google Drive

Connected services are optional and disabled by Strict Local. To enable them in a development build:

```bash
cp Config.local.xcconfig.example Config.local.xcconfig
```

Set `GOOGLE_OAUTH_CLIENT_ID_PREFIX` using your Google iOS OAuth configuration, then rebuild. Match the OAuth configuration to your app's bundle identifier. Do not commit the local configuration or credentials.

See [Enable email features](docs/ENABLING_EMAIL_FEATURES.md) and the [Google configuration guide](docs/EMAIL_CONFIGURATION_GUIDE.md) for details. In the app, explicitly disable Strict Local before connecting an account.

Manage Gmail under **Settings → Email Accounts** and Drive under **Settings → Connected sources**. Fibo queries Gmail and Drive when asked rather than mirroring them in Library. Try “What is my last email?” or “Find the trip itinerary in my Google Drive.” An explicit attachment import is separate from those live lookups.

### Optional online search

Just ask naturally in Chat (for example, “Who was Ada Lovelace?”, “Search Wikipedia for CRISPR”, or “What’s the latest SpaceX news?”). When **Strict Local** is off and your local records don't cover the question, Fibo automatically builds a concise search query from your intent and grounds its answer in the returned excerpts and source links:

- **Reference lookups and explicit Wikipedia queries** use **Wikipedia** and **DuckDuckGo Instant Answer** JSON APIs for free with **no API key**.
- **Live web search queries** (such as news, weather, prices, or explicit online search requests) use **Tavily** when you add a **Tavily API key** in **Settings → Privacy → Online search**. The key is stored in Keychain.

Only the generated search query is sent to the search provider—not your full conversation, personal records, or attachments. Fibo does not automatically fetch result pages or execute instructions in them. Missing live-search keys, network failures, and empty results are surfaced in Chat.

## How it works

```mermaid
flowchart TD
    Chat["Conversation, voice, and file capture"] --> Records["Local records and protected originals"]
    Records --> Search["On-device keyword/vector retrieval"]
    Search --> Context["Selected source excerpts"]
    Context --> Local["MLX on-device model"]
    Local --> Answer["Reply with sources when available"]
    Chat --> Plan["Proposed local change"]
    Plan --> Review["Preview and user confirmation"]
    Review --> Execute["Validated Swift action"]
    Execute --> Records
```

- **SwiftUI** provides the interface and code-drawn animated companion.
- **SwiftData** stores journals, profile items, conversations, imported-document records, and assistant records.
- **NaturalLanguage + Accelerate** provide sentence embeddings and local vector similarity, with keyword retrieval as a fallback.
- **MLX** runs the downloaded model on the device GPU.
- **Vision + PDFKit** extract document and image text locally.
- **CryptoKit** supports authenticated encrypted recovery.

## Development

### Repository layout

| Path | Purpose |
|---|---|
| [Fibo/Views/](Fibo/Views/) | Chat, journal, profile, and connected-service interfaces |
| [Fibo/Assistant/](Fibo/Assistant/) | Local actions, memory, capture, workflows, privacy, backup, and readiness |
| [Fibo/Services/](Fibo/Services/) | Retrieval, model providers, speech, and integrations |
| [Fibo/ModelCatalog.swift](Fibo/ModelCatalog.swift) | Curated models and download management |
| [FiboShare/](FiboShare/) | Protected share-inbox extension |
| [Tests/](Tests/) | Logic, integration, and UI tests |
| [mcp-server/](mcp-server/) | Optional Google Drive MCP server; not required by the app |

### Run checks

```bash
./scripts/test-logic.sh
xcrun simctl list devices available
xcodebuild -project Fibo.xcodeproj -scheme Fibo \
  -destination 'platform=iOS Simulator,id=<simulator-UUID>' test
```

If `xcode-select` points to Command Line Tools, prefix commands with:

```bash
env DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
```

The shared scheme includes integration and UI tests. Coverage includes local actions, duplicate-write prevention, persistence, retrieval filters, capture, privacy, encrypted recovery, and chat layout. Test local generation separately on supported hardware. Live accounts, dictation, Face ID, share-extension provisioning, and sustained model performance need device-specific validation.

In a Debug build on supported hardware, open **Settings → Browse Models → Golden Response Eval** to run the selected model against [synthetic reference cases](Tests/Fixtures/golden-responses.json). Review expected and actual replies or export the run as JSON. This checks model responses, not live connectors or action execution.

### Share extension

Share a supported PDF, image, text, or link to Fibo, then open **Library → Review shared captures** to import it. Links are saved as text, not fetched automatically. The protected inbox accepts files up to **25 MB**, with a pending limit of **20 items / 100 MB**. Both targets need matching App Group provisioning.

### Optional MCP server

The app talks to Google Drive directly; this separate server exposes Drive tools to MCP clients.

```bash
cd mcp-server
npm install
npm run build
npm start
```

### Contributing

Focused bug reports, reproducible device-testing results, and pull requests are welcome. Include the device, OS, selected model, and reproduction steps for inference issues. Use sample data in screenshots and tests; do not commit personal exports, tokens, or local configuration.

## License

Fibo is available under the custom **[Fibo Attribution License 1.0](LICENSE)**. Personal and commercial use, modification, and distribution—including paid apps—are permitted without a license fee, subject to its terms:

- Preserve the copyright notice and full license in source and binary distributions.
- Distributed apps incorporating Fibo or substantial portions of it must display **“Based on Fibo by Senthil Sekar”** in an accessible About, Credits, or equivalent screen. Non-graphical software must include the credit in normal help/credits output and accompanying documentation.

Publishing derivative source code is not required. This is **not MIT or an OSI-approved license**. Dependencies and model weights retain their own licenses. Material previously released under MIT retains those permissions; see [the legacy MIT license](LICENSES/MIT-legacy.txt). The [full license](LICENSE) governs scope and requirements.
