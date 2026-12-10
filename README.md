<p align="center">
  <img src="Fibo/Assets.xcassets/AppIcon.appiconset/AppIcon.png" alt="Fibo Loop app icon" width="128" height="128"/>
</p>

<h1 align="center">Fibo</h1>

A local-first iOS personal assistant for journal entries, personal memory, documents, goals, and tasks. AI inference and retrieval can run entirely on your device. Strict Local mode is enabled by default and blocks cloud inference and connected-service requests; model downloads and user-selected export destinations are separate explicit actions.

## Features

- **Today**: Confirmed deadlines, next steps, goal progress, and a freshness timestamp
- **Personal memory**: Confirm, edit, and forget source-linked facts and preferences
- **Library and capture**: Quick text/voice notes, Files import, protected share inbox, PDF/image OCR
- **Saved outputs and workflows**: Editable summaries, checklists, reply drafts, and reusable source-based prompts
- **Reviewed actions**: Confirm exact fields and destination before creating a calendar event or reminder
- **Recovery**: Authenticated encrypted backup/restore with a portable recovery key; credentials are excluded
- 📝 **Personal Journal**: Write daily entries with categories, tags, and mood tracking
- 👤 **Profile Builder**: Record your skills, education, work experience, certifications, and more
- 🤖 **AI Chat**: Ask questions about your life, and get answers based on your journal
- 🎤 **Voice Support**: Speak your thoughts and have AI responses read aloud — dictation is always on-device, in both AI modes
- 📧 **Email Integration**: Connect Gmail, sync messages, and ask the AI about them in Chat (configurable in-app)
- 🔍 **RAG-Powered**: Retrieval-Augmented Generation — on-device embedding and vector search surface relevant context before the model answers
- 🔒 **Privacy controls**: Strict Local defaults on; optional connected services and cloud AI require explicit choices. Cloud AI sends questions, retrieved text, and recent conversation history. App lock and notification previews protect local access.
- 📱 **Runs standalone**: No Mac, no Docker, no server — the whole pipeline fits on the iPhone itself

## Screenshots

Captured from the running app in an isolated iOS Simulator using sample data. AI Chat shows the model-setup state; on-device generation requires a supported physical device. Click a screenshot to view it at full resolution.

<table>
  <tr>
    <td align="center"><a href="docs/screenshots/sandbox-2026-12-09/01-today.png"><img src="docs/screenshots/sandbox-2026-12-09/01-today.png" alt="Fibo Today screen" width="160"/></a><br/>Today</td>
    <td align="center"><a href="docs/screenshots/sandbox-2026-12-09/02-library.png"><img src="docs/screenshots/sandbox-2026-12-09/02-library.png" alt="Fibo Library screen" width="160"/></a><br/>Library</td>
    <td align="center"><a href="docs/screenshots/sandbox-2026-12-09/03-memory.png"><img src="docs/screenshots/sandbox-2026-12-09/03-memory.png" alt="Fibo Personal memory screen" width="160"/></a><br/>Personal memory</td>
    <td align="center"><a href="docs/screenshots/sandbox-2026-12-09/04-goal.png"><img src="docs/screenshots/sandbox-2026-12-09/04-goal.png" alt="Fibo Goals and tasks screen" width="160"/></a><br/>Goals and tasks</td>
    <td align="center"><a href="docs/screenshots/sandbox-2026-12-09/05-saved-output.png"><img src="docs/screenshots/sandbox-2026-12-09/05-saved-output.png" alt="Fibo Saved outputs screen" width="160"/></a><br/>Saved outputs</td>
  </tr>
  <tr>
    <td align="center"><a href="docs/screenshots/sandbox-2026-12-09/06-journal.png"><img src="docs/screenshots/sandbox-2026-12-09/06-journal.png" alt="Fibo Journal screen" width="160"/></a><br/>Journal</td>
    <td align="center"><a href="docs/screenshots/sandbox-2026-12-09/07-ai-chat.png"><img src="docs/screenshots/sandbox-2026-12-09/07-ai-chat.png" alt="Fibo AI Chat screen" width="160"/></a><br/>AI Chat</td>
    <td align="center"><a href="docs/screenshots/sandbox-2026-12-09/08-profile.png"><img src="docs/screenshots/sandbox-2026-12-09/08-profile.png" alt="Fibo Profile screen" width="160"/></a><br/>Profile</td>
    <td align="center"><a href="docs/screenshots/sandbox-2026-12-09/09-settings.png"><img src="docs/screenshots/sandbox-2026-12-09/09-settings.png" alt="Fibo Privacy settings screen" width="160"/></a><br/>Privacy settings</td>
    <td align="center"><a href="docs/screenshots/sandbox-2026-12-09/10-models.png"><img src="docs/screenshots/sandbox-2026-12-09/10-models.png" alt="Fibo On-device models screen" width="160"/></a><br/>On-device models</td>
  </tr>
</table>

## AI Modes

Pick a mode in **Profile → Settings → AI Mode**. There is no self-hosted backend and never
will be — Fibo doesn't host infrastructure for you. Retrieval (embedding + vector search)
always happens on-device in both modes; only generation differs:

| Mode | Retrieval | Generation | Leaves the device? |
|---|---|---|---|
| **Strict Local (default)** | On-device hybrid keyword/vector search | On-device MLX | No connector/cloud-AI requests; explicit model downloads and chosen exports are separate |
| **Connected services + On-Device AI** | On-device hybrid search | On-device MLX | Authorized Google source traffic and user-confirmed synced-account actions |
| **OpenAI (BYOK)** | `NLEmbedding` + `LocalVectorStore`, on-device | OpenAI API, called directly from the phone with your key | Question, retrieved personal text, and recent chat history to OpenAI |

BYOK exists for people who want faster or more capable responses and are comfortable trading
some privacy for it. Disable Strict Local in Settings and separately select OpenAI mode. The app never silently switches to cloud inference.

### On-Device mode

Everything runs on the phone:

- **Embeddings** — Apple's built-in `NLEmbedding.sentenceEmbedding`. No download, no network.
- **Vector search** — `LocalVectorStore`, a JSON-backed store with `vDSP` cosine similarity.
- **Generation** — [MLX](https://github.com/ml-explore/mlx-swift-lm) running a 4-bit quantized model on the GPU.
- **Dictation** — forced to on-device speech recognition, so audio is never uploaded.

Download models in-app from **Settings → AI Mode → Browse Models**. Curated options,
shown below. Device support and model quality require physical-device verification; start with a small model and run the generation readiness check:

| Model | Size | Tier |
|---|---|---|
| Llama 3.2 1B | ~0.7 GB | Fast |
| Gemma 3 1B | ~0.8 GB | Fast |
| **Llama 3.2 3B** | ~1.8 GB | **Balanced — recommended** |
| Qwen 2.5 3B | ~1.9 GB | Balanced |
| Phi 3.5 Mini | ~2.2 GB | Balanced |
| Gemma 3 4B | ~2.5 GB | Balanced |
| Mistral 7B | ~4.1 GB | Quality |

**One-time Xcode setup to enable on-device generation** — two packages, both via
**File → Add Package Dependencies…**:

1. `https://github.com/ml-explore/mlx-swift-lm` (Up to Next Major, from `3.31.3`)
   → add **MLXLLM**, **MLXLMCommon**, and **MLXHuggingFace** to the Fibo target
2. `https://github.com/huggingface/swift-transformers` (Up to Next Major, from `1.3.4`)
   → add **Tokenizers** to the Fibo target

The second package is easy to miss: mlx-swift-lm's tokenizer loader expands to code
that calls into `swift-transformers` directly, but mlx-swift-lm doesn't declare it as
a package dependency — Xcode won't pull it in for you.

**⚠️ Both MLX and NLEmbedding need a physical device — the Simulator can't run either.**
MLX requires a Metal `MTLGPUFamily` the Simulator doesn't provide; trying anyway fails
with `failed assertion 'Dispatch Threads with Non-Uniform Threadgroup Size is not
supported on this device'`. Separately, `NLEmbedding.sentenceEmbedding` — the retrieval
embedding used in *both* AI modes — can return `nil` in the Simulator even though
the exact same code works on real hardware; Fibo falls back to keyword retrieval when embeddings are unavailable;
MLX generation still needs supported hardware. Options:
- Run on a physical iPhone (A17 Pro or newer for good MLX performance; any iOS 17+
  device works for NLEmbedding/BYOK)
- Add the **"Mac (Designed for iPad)"** destination in Xcode and run there instead —
  Apple Silicon Macs have a full Metal GPU and NLEmbedding works there too
- Everything that doesn't touch embedding or MLX generation (journal/profile editing,
  email/Drive account management, BYOK key entry, and keyword retrieval) works in the Simulator;
  verify semantic embeddings and on-device generation on real hardware

**Memory:** iOS kills apps that use too much RAM ([jetsam](https://developer.apple.com/documentation/xcode/identifying-high-memory-use-with-jetsam-event-reports)).
The larger catalog models (Gemma 3 4B, Mistral 7B) may need the
[Increased Memory Limit entitlement](https://developer.apple.com/documentation/bundleresources/entitlements/com_apple_developer_kernel_increased-memory-limit)
(Xcode → target → Signing & Capabilities → **+ Capability** → "Increased Memory Limit")
to avoid termination on devices where RAM would otherwise allow it. Not required for the
Fast-tier models (~0.7–0.8 GB).

Requires **Xcode 26+** (mlx-swift-lm is swift-tools-version 6.2) and iOS 17+. An A17 Pro
or newer device is recommended — inference runs on the GPU via Metal. Until both packages
are linked, the app builds and runs normally and On-Device mode reports that generation
isn't available yet.

> Google Drive documents: Fibo indexes PDFs, Google Docs, and text files on-device using
> PDFKit. `.docx` / `.pptx` aren't supported — there's no backend to parse them.

## Architecture

```mermaid
graph TB
    subgraph iOS["Fibo — iOS App (SwiftUI + SwiftData)"]
        UI["User Interface<br/>Journal • Chat • Profile • Email • Drive"]

        subgraph Retrieval["On-Device Retrieval — always, both AI modes"]
            Embed["EmbeddingService<br/>NLEmbedding, on-device"]
            Store["LocalVectorStore<br/>JSON + vDSP cosine similarity"]
        end

        subgraph Generation["Generation — chosen in Settings → AI Mode"]
            MLX["MLX<br/>on-device LLM (GPU)"]
            OpenAIProvider["OpenAIDirectProvider<br/>BYOK"]
        end

        SwiftData["SwiftData<br/>journal, profile, email, accounts"]

        UI --> SwiftData
        UI --> Embed
        Embed --> Store
        Store --> MLX
        Store --> OpenAIProvider
    end

    subgraph CloudOptional["Cloud — only when you opt in"]
        OpenAIAPI["api.openai.com<br/>(BYOK mode only)"]
        Gmail["Gmail API<br/>(OAuth, read-only)"]
        Drive["Google Drive API<br/>(OAuth, read-only)"]
    end

    OpenAIProvider -.->|"HTTPS, your API key"| OpenAIAPI
    UI -.->|"optional"| Gmail
    UI -.->|"optional"| Drive

    style iOS fill:#e1f5ff,stroke:#01579b,stroke-width:3px
    style Retrieval fill:#e8f5e9,stroke:#2e7d32,stroke-width:2px
    style Generation fill:#fce4ec,stroke:#c2185b,stroke-width:2px
    style CloudOptional fill:#fff3e0,stroke:#e65100,stroke-width:2px
```

There is no backend and no server Fibo hosts for you. Everything under "iOS App" runs
inside the app process on the phone. Network access is explicit: (1) OpenAI's API requires connected services and BYOK mode, and receives your question, retrieved personal text, and recent chat history; (2) Hugging Face model downloads start only when you tap Download and are also available in Strict Local mode; (3) Google OAuth/Gmail/Drive requires connected services and an account you authorize.

### RAG Pipeline Flow

```mermaid
sequenceDiagram
    participant User
    participant iOS as iOS App
    participant Embed as NLEmbedding
    participant Store as LocalVectorStore
    participant Gen as MLX or OpenAI

    Note over User,Gen: 1. Indexing (journal entry, email, or document)
    User->>iOS: Write Journal Entry
    iOS->>Embed: Generate Embedding (on-device)
    Embed->>Store: Store Vector + Metadata
    Store-->>iOS: Indexed

    Note over User,Gen: 2. Query
    User->>iOS: Ask Question
    iOS->>Embed: Generate Query Embedding (on-device)
    Embed->>Store: Cosine Similarity Search
    Store-->>iOS: Top-K Results (with context)
    iOS->>Gen: Prompt + Context
    Note right of Gen: MLX — on-device GPU.<br/>OpenAI — HTTPS to api.openai.com, BYOK mode only.
    Gen-->>iOS: Generated Response
    iOS-->>User: Display Answer
```

### Data Flow Architecture

```mermaid
flowchart LR
    subgraph Input["📥 Data Input"]
        J[Journal Entry]
        P[Profile Item]
        E[Email Message]
        D[Drive Document]
        Q[User Query]
    end

    subgraph Processing["⚙️ On-Device Processing"]
        T[Text Cleaning /<br/>Chunking]
        V["NLEmbedding<br/>~512-dim"]
    end

    subgraph Storage["💾 On-Device Storage"]
        SD["SwiftData<br/>journal, profile, email, accounts"]
        LVS["LocalVectorStore<br/>JSON + vDSP"]
    end

    subgraph Retrieval["🔍 Retrieval"]
        S[Cosine Similarity Search]
        R[Top-K Ranking]
    end

    subgraph Generation["🤖 Generation"]
        C[Context Building]
        L["MLX (on-device) or<br/>OpenAI API (BYOK)"]
        A[Answer]
    end

    J --> T
    P --> T
    E --> T
    D --> T
    T --> V
    V --> LVS
    T --> SD

    Q --> V
    V --> S
    S --> LVS
    LVS --> R
    R --> C
    C --> L
    L --> A

    style Input fill:#e3f2fd,stroke:#1565c0
    style Processing fill:#f3e5f5,stroke:#6a1b9a
    style Storage fill:#fff3e0,stroke:#ef6c00
    style Retrieval fill:#e8f5e9,stroke:#2e7d32
    style Generation fill:#fce4ec,stroke:#c2185b
```

## Prerequisites

- **Xcode 15+**, iOS 17+ deployment target
- **Xcode 26+** and a physical iPhone (A17 Pro+ recommended) if you want On-Device generation —
  see [On-Device mode](#on-device-mode) for why
- Nothing else. No Python, no Docker, no server to run — the app builds and runs standalone

## Quick Start

```bash
git clone <repo-url>
cd Fibo
open Fibo.xcodeproj
```

Then in Xcode: select a device or simulator, and build & run (⌘R).

**First launch:** the app defaults to **On-Device** mode. Go to **Profile → Settings → AI Mode
→ Browse Models** to download a model (Llama 3.2 3B is the recommended default) — see
[On-Device mode](#on-device-mode) above for the one-time Xcode package setup that enables
generation. Prefer **OpenAI (BYOK)** instead? Disable Strict Local, switch AI Mode, and paste your API key; no
Xcode setup needed for that path.

**Optional — Gmail/Drive integration:** Enable connected services by disabling Strict Local in Settings, then connect an account. Developer configuration:
```bash
cp Config.local.xcconfig.example Config.local.xcconfig
# then set GOOGLE_OAUTH_CLIENT_ID_PREFIX — see docs/ENABLING_EMAIL_FEATURES.md
```
Skip this and the app runs fine with those integrations disabled.

## Project Structure

```
Fibo/
├── Fibo/                    # iOS App — this is the whole product
│   ├── FiboApp.swift        # App entry point
│   ├── ContentView.swift         # Main content view
│   ├── Models/                   # SwiftData models
│   │   ├── JournalEntry.swift
│   │   ├── ProfileItem.swift
│   │   └── ChatMessage.swift
│   ├── Views/                    # SwiftUI views
│   │   ├── Journal/
│   │   ├── Chat/
│   │   └── Profile/
│   │       ├── ProfileView.swift        # Includes SettingsView (AI Mode)
│   │       └── ModelBrowserView.swift   # Download/select on-device models
│   ├── Services/
│   │   ├── EmbeddingService.swift       # On-device embeddings (NLEmbedding)
│   │   ├── VectorDBService.swift        # Wraps LocalVectorStore: embed + upsert/search
│   │   ├── LocalVectorStore.swift       # On-device vectors + vDSP search
│   │   ├── LLMProvider.swift            # OpenAI (BYOK) / MLX (on-device) providers
│   │   ├── ModelCatalog.swift           # Model catalog + Hugging Face downloader
│   │   ├── LLMService.swift             # Resolves the active provider from AI Mode
│   │   └── RAGService.swift             # Retrieval + generation orchestration
│   └── Utilities/
│       └── Configuration.swift
│
└── mcp-server/                   # Standalone MCP server (Google Drive tools)
    └── src/index.ts              # Not used by the iOS app — DriveService.swift talks to
                                   # Google Drive directly. This exposes the same capability
                                   # as MCP tools for use from an MCP client (e.g. Claude
                                   # Desktop) instead.
```

## Configuration

### iOS App Settings

Navigate to Profile → Settings in the app to configure:

- **AI Mode**: On-Device / OpenAI (BYOK) — see [AI Modes](#ai-modes) above
- **OpenAI API Key**: Stored in the iOS Keychain, never in UserDefaults (BYOK mode)
- **Browse Models**: Download and select on-device MLX models (On-Device mode)
- **Auto-sync**: Automatically sync new entries to AI
- **Sync All Now / Clear AI Data**: Re-index or wipe the search index (journal entries themselves are untouched)
- **Email Accounts**: Connect Gmail with one tap
  - Users just click "Connect Gmail Account" and authorize
  - Emails are automatically synced and indexed on-device for Chat context
  - No manual configuration needed by users

**Developer Setup (One-time):**
The Google OAuth client ID is a build setting, not something hardcoded in source — see
[docs/ENABLING_EMAIL_FEATURES.md](docs/ENABLING_EMAIL_FEATURES.md) for the 5-minute version, or
[docs/EMAIL_CONFIGURATION_GUIDE.md](docs/EMAIL_CONFIGURATION_GUIDE.md) for the full walkthrough:
1. [Google Cloud Console](https://console.cloud.google.com/apis/credentials) → create project →
   enable Gmail API → create an iOS OAuth Client ID
2. `cp Config.local.xcconfig.example Config.local.xcconfig` and set `GOOGLE_OAUTH_CLIENT_ID`
   there (gitignored — never committed)
3. Users can then connect their Gmail accounts seamlessly, no source changes needed

## Usage Examples

### Adding Journal Entries

1. Tap the **+** button in the Journal tab
2. Write your entry (or use voice input)
3. Select a category and add tags
4. Optionally track your mood
5. Save - the entry will be automatically synced to AI

### Asking Questions

Try questions like:
- "What are my top skills?"
- "Summarize my career journey"
- "What were my goals this year?"
- "Am I qualified for a senior developer role?"
- "What patterns do you see in my journal?"

### Building Your Profile

Add comprehensive profile items:
- **Skills**: Programming languages, tools, soft skills
- **Education**: Degrees, certifications, bootcamps
- **Experience**: Jobs, roles, responsibilities
- **Projects**: Personal and professional projects
- **Achievements**: Awards, milestones, accomplishments

## Development

### Running Tests

```bash
./scripts/test-logic.sh
xcrun simctl list devices available
xcodebuild -project Fibo.xcodeproj -scheme Fibo \
  -destination 'platform=iOS Simulator,id=<simulator-UUID>' test
```

The shared scheme includes integration tests and UI scenarios for memory/capture, task persistence across restart, and privacy/backup controls. Integration coverage includes strict-local network rejection, encrypted recovery, idempotent restore, forgetting across old archives, retrieval filters, OCR, capture deduplication, and duplicate-action prevention. Simulator checks do not certify MLX performance, dictation, Face ID, real account access, or thermal behavior.

If `xcode-select` points at CommandLineTools, prefix development commands with `env DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`.

### Share extension setup

The app embeds `FiboShare`. Enable the `group.com.fibo.personalai` App Group for **both** targets in your signing team's capabilities/provisioning profiles. Share a PDF, image, text, or link into the protected inbox, then open **Library → Review shared captures** to import it. Links are saved as text; pages are not fetched. Files are limited to 25 MB; the pending inbox holds at most 20 items / 100 MB. Device-local file protection applies; no network service is used by the extension.

### Running the MCP Server

Optional — the iOS app doesn't use this; it exposes the same Google Drive capability as
`DriveService.swift` for use from an MCP client instead.

```bash
cd mcp-server
npm install
npm run build   # tsc — this is what CI runs
npm start        # or: npm run dev  (tsx watch)
```

## Privacy & Security

- No self-hosted backend, no server Fibo operates — there's nothing to trust beyond
  the app itself, Apple's frameworks, and whichever cloud API you explicitly opt into
- API keys are stored securely in iOS Keychain and never logged
- Email OAuth tokens use device-bound, when-unlocked Keychain accessibility
- Dictation always uses on-device speech recognition, in both AI modes — Fibo refuses
  to fall back to Apple's servers rather than silently uploading audio

What leaves the device depends on the AI mode:

- **Strict Local** — connector and cloud-inference requests are rejected, and synced-account calendar/reminder writes are blocked. Model setup and deliberate export/share destinations are separate. OS backup exclusion is requested but is not an absolute guarantee about every device backup.
- **OpenAI (BYOK)** — your question, retrieved context, and recent chat history are sent to OpenAI to generate
  each answer. Retrieval itself (embedding, search) still runs on-device — only that one
  generation call leaves the phone, and only because you chose BYOK.

## Documentation

For detailed guides, see the `docs/` folder:

- **[QUICK_START.md](QUICK_START.md)** - Quick reference for common tasks and troubleshooting
- **[EMAIL_CONFIGURATION_GUIDE.md](docs/EMAIL_CONFIGURATION_GUIDE.md)** - Step-by-step Gmail integration setup
- **[ENABLING_EMAIL_FEATURES.md](docs/ENABLING_EMAIL_FEATURES.md)** - How to enable email features (5 minutes)

## Roadmap

The current implementation connects Today, Library, memory, capture, saved outputs, planning, approved actions, local privacy controls, and backup/restore. Remaining validation includes physical-device model performance, voice and Face ID behavior, live account actions, share-extension provisioning, and beta feedback.

## License

Fibo uses the custom **[Fibo Attribution License 1.0](LICENSE)**. You may use,
modify, and distribute it for personal or commercial purposes without a license
fee, including in paid apps, provided you:

- Preserve the copyright notice and full license in source and binary distributions.
- Display **“Based on Fibo by Senthil Sekar”** in derivative apps' About, Credits,
  or equivalent screen, accessible through the normal app interface. Software
  without a graphical interface must include the credit in help or credits output
  and accompanying documentation.

Publishing derivative source code is not required. This is a custom license,
not standard MIT or an OSI-approved license. Dependencies and model weights keep
their own licenses. Versions and material previously released under MIT retain
those permissions; the original text is preserved in
[LICENSES/MIT-legacy.txt](LICENSES/MIT-legacy.txt). See [LICENSE](LICENSE) for the
full terms and scope.

## Contributing

Contributions are welcome! Please read our contributing guidelines and submit pull requests.

---

Built with ❤️ using SwiftUI, SwiftData, and MLX
