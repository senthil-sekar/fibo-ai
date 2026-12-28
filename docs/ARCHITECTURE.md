# Fibo Architecture & Technical Guide

Technical reference for Fibo's on-device assistant pipeline, presentation layer, privacy model, repository layout, and development workflows. For the user-facing overview, see [README.md](../README.md).

## Assistant pipeline (v2 Harness)

All specialists route through a single `LLMService.activeProvider` abstraction ([Fibo/Services/LLMService.swift](../Fibo/Services/LLMService.swift), [Fibo/Services/LLMProvider.swift](../Fibo/Services/LLMProvider.swift)):

| Backend (`AIBackend`) | Runtime | Notes |
|---|---|---|
| **Apple Intelligence** *(default)* | `FoundationModelsProvider` (iOS 26+ / macOS 26+) | Zero download, zero extra app RAM, `@Generable` / `@Guide` guided generation for typed extraction, delta streaming. Automatically falls back to MLX on older OS / unsupported devices. |
| **On-Device MLX** | `LocalLLMProvider` (`mlx-swift-lm`) | Fully offline open-weight models. Recommended default: **`mlx-community/Qwen3-4B-4bit`** (~2.3 GB); fast option: `Llama-3.2-1B-Instruct-4bit` (~0.7 GB). |
| **Cloud API (BYO Key)** | `CloudLLMProvider` (opt-in) | OpenAI, Anthropic, Google Gemini, OpenRouter, or custom HTTPS/loopback OpenAI-compatible SSE streaming via `NetworkAccess.shared.bytes(for:)`. Keys stored strictly in Keychain; blocked automatically when **Strict Local** is enabled. |

```mermaid
flowchart TD
    Chat["Conversation, voice, and file capture"] --> Lead["AssistantOrchestrator"]
    Lead -->|"Tapped ACT: button"| Exec["ActionExecutionAgent"]
    Lead --> Private["PrivateSourceAgent: local records, files, Gmail, Drive"]
    Lead --> Web["PublicResearchAgent (when needed & allowed)"]
    Lead --> Plan["LocalActionAgent / ChatActionSession"]
    Lead --> AnswerAgent["AnswerAgent (RAGService)"]
    Private --> AnswerAgent
    Web --> AnswerAgent
    Exec --> Native["Local Task / Calendar Review / Read-Only Lookup / Draft"]
    AnswerAgent --> Present["Response Presentation Layer"]
    Native --> Present
    Present --> FollowUp["FollowUpAgent (ACT: / ASK: / RETRY:)"]
    Plan --> Review["Clarification or confirmation before local writes"]
    Review --> Execute["Validated Swift action"]
    Execute --> Present
```

### Core components
- **`AssistantOrchestrator` ([Fibo/Services/AssistantOrchestrator.swift](../Fibo/Services/AssistantOrchestrator.swift)):** Coordinates one bounded turn across `PrivateSourceAgent`, `LocalActionAgent`, `PublicResearchAgent`, `AnswerAgent`, `FollowUpAgent`, `ActionExecutionAgent`, and `ConversationMemoryAgent`. Keeps private-source turns and attachments out of public search.
- **`ActionExecutionAgent`:** Runs when the user explicitly taps a model-proposed action chip. Reuses the single on-device model to pick one bounded JSON tool (`create_task`, `create_calendar_event`, `lookup_gmail`, `lookup_drive`, `lookup_web`, `draft_message`, `answer_with_context`, or `clarify`) with no delete or external-send capabilities. When originating from a Gmail reply (and Strict Local is off), it fetches matching emails via `GmailReadRequest(matchingTerms:limit:)` before planning so exact dates, IDs, amounts, and contact details are available.
- **`InboxBriefingRenderer` & `SummarizedEmailStore` ([Fibo/Services/RAGService.swift](../Fibo/Services/RAGService.swift)):** Default inbox overviews query `in:inbox category:primary newer_than:7d`, skip previously summarized Gmail message IDs (30-day TTL, max 200 IDs, zero email content stored; bypass with *"re-summarize my emails"* or *"including promotions"*), run one focused extraction per email (`@Generable` `GeneratedEmailBrief` on Apple Intelligence, compact JSON + `EmailDigest` fallback otherwise), and render `## Action needed`, `## Bills and dates`, `## Important updates`, and `## Actions to take` deterministically in Swift using real sender/subject metadata.
- **`FollowUpAgent`:** Proposes grounded `ACT:` / `ASK:` / `RETRY:` chips after replies (`maxOutputTokens: 160`), extracts clickable action bullets from explicit action-list headings via `inlineActions(from:)`, filters out-of-scope suggestions via `isInAppAction(_:)` (blocking OS/browser/default-engine/privacy-policy actions), and blocks `RETRY:` on non-error replies.
- **`ChatActionSession` ([Fibo/Assistant/ChatActions.swift](../Fibo/Assistant/ChatActions.swift)):** Handles typed local commands and reminders with explicit preview/confirmation before writes, duplicate-write prevention, deterministic title-less schedule intake (`RelativeReminder.scheduleOnly(_:)`), and tappable future-time chips (`Today at 5 PM`, `Tomorrow at 9 AM`, `Cancel`) on expired reminder prompts.
- **`NativeActionService` & `NativeActionReviewView` ([Fibo/Assistant/NativeActions.swift](../Fibo/Assistant/NativeActions.swift)):** Saves local tasks immediately and presents a user-reviewed EventKit sheet (`defaultToEvent` / `defaultDurationMinutes`) before writing to Apple Calendar or Reminders.
- **`ConversationMemoryAgent`:** Maintains a rolling on-device summary of older conversation turns alongside the recent message window.
- **`RAGService` & `ConversationRouter` ([Fibo/Services/RAGService.swift](../Fibo/Services/RAGService.swift), [Fibo/Services/ConversationRouter.swift](../Fibo/Services/ConversationRouter.swift)):** Routes live rate/price/local queries (`gold rate`, `gold price`, `exchange rate`, `in my area`, etc.) to live web search, suppresses verbatim question echoes in `streamResponse`, builds balanced context blocks (`From: ... | Subject: "..."`), and handles zero-RAM intent planning and Drive escalation when local records miss.

## Response presentation layer

Implemented as a zero-RAM, deterministic SwiftUI renderer in [Fibo/Views/Chat/ChatView.swift](../Fibo/Views/Chat/ChatView.swift)—no second LLM formatting pass and no extra latency or hallucination risk.

- **`ChatMarkdownParser.sanitizeForDisplay(_:)` & `deduplicateBlocks(_:)`:** Strips echoed internal context scaffolding (including placeholder `Sender — short subject` headings), converts fenced and unfenced `{"type":"table",...}` JSON payloads into native tables, suppresses invalid/placeholder `fibo-chart` / UI JSON blocks so raw JSON never renders as code, and removes duplicate tables or key-value sections repeating the same row labels as a table.
- **Structured blocks & scrolling:** Headings (`###`), standalone bold headings, dividers (`---`), aligned `**Label:** Value` rows showing full text without `Show more` truncation, tappable inline `[1]` citation links (`fibo-source://`), and `ChatTableBlockView` (wrapped full-width layout for ≤3 columns; horizontal scrolling with visible indicators for 4+ columns).
- **Card grouping:** Structured replies render elevated section cards wrapped in `MaxHeightScrollPanel(maxHeight: 360)` so compact cards expand normally and large panels scroll vertically; plain small-talk replies stay in a compact bubble.
- **Native charts (`ChatChartSpec` + `ChatChartBlockView`):** Parses `fibo-chart` / `chart` / `fibo-graph` / `graph` fenced JSON blocks (tolerating trailing commas, rejecting placeholder labels like `"Example Value"`), and infers grounded charts directly from numeric Markdown tables (`ChatChartSpec.inferred(fromTable:rows:)`, skipping IDs, order numbers, SKUs, phone numbers, and plain years). Supports interactive **Bar / Line / Pie** switching.
- **Plain-text copy (`ChatMarkdownParser.plainText(from:)`):** Strips Markdown/scaffolding, exports tables as tab-separated rows, and renders `fibo-chart` blocks as readable bullets.

## Tech stack

| Layer | Frameworks / tech |
|---|---|
| UI & companions | SwiftUI + code-drawn `Canvas` vector avatars (`FiboCreature`, zero raster asset RAM) |
| Data visualization | Swift Charts (`BarMark`, `LineMark`, `AreaMark`, `SectorMark`) |
| Persistence | SwiftData (local store, `cloudKitDatabase: .none`) |
| Retrieval | NaturalLanguage sentence embeddings + Accelerate vector similarity, keyword fallback |
| Inference | MLX (`mlx-swift-lm` + `swift-transformers`) with `increased-memory-limit` entitlement and bounded Metal buffer cache |
| Document & image OCR | Vision + PDFKit + local `.docx`/`.doc`/RTF/text/Markdown/CSV extractors |
| Diagnostics | Local-only MetricKit crash/exit summaries + stage/memory breadcrumbs (`DiagnosticsService`) |
| Security & recovery | Keychain credentials, CryptoKit authenticated encrypted backups, `DataProtection`, Face ID/passcode app lock |
| Calendar & reminders | EventKit (reviewed writes) + UserNotifications (local schedules) |

## Privacy, safety, and limits

- **Strict Local mode** (`PrivacyPolicy.strictLocalKey`): When enabled, blocks web search, Google OAuth refresh, Gmail/Drive traffic, and synced-calendar writes. Explicit model downloads remain allowed.
- **Credentials & backups:** Gmail, Drive, and Tavily keys are stored in Keychain and excluded from encrypted backups. Backup/restore uses a portable recovery key.
- **On-device speech:** Dictation requires on-device speech recognition with no server fallback.
- **Forgetting:** Deleting/forgetting a memory can clear derived chat history and generated outputs that may repeat it.
- **Content safety:** Prompt instructions and `AssistantSafety.refusal(for:)` checks block explicit sexual content and harmful instructions while permitting non-graphic educational topics.
- **Optional online search:** Reference lookups use keyless Wikipedia and DuckDuckGo Instant Answer APIs; live web search uses Tavily with a user-supplied Keychain API key. Only the generated search query leaves the device.
- **File capture limits:** **25 MB per file**, **100 pages per PDF**, **8 MB decompressed Word XML**. Image support is OCR text recognition only (no general vision/scene understanding). PowerPoint files are not supported.
- **Share extension (`FiboShare/`):** Protected App Group inbox (`group.com.fibo.personalai`) accepting PDF, image, text, or links (saved as text, not fetched) up to **25 MB per file** and **20 items / 100 MB pending**.

## First-time setup guide

Implemented in [Fibo/ContentView.swift](../Fibo/ContentView.swift) (`SetupGuidePage` + `OnboardingView`), shared between first-time onboarding and **Settings → About → Setup & Usage Guide** (`isReplay: true`):

1. `Your Privacy Comes First` *(Required)* — summary of local-first storage, optional services, and Keychain credentials, a **Read Full Privacy Policy** sheet (`PrivacyPolicyView`), and a required consent toggle (`PrivacyPolicyConsent`). Skip controls stay hidden and **Agree & Continue** stays disabled until accepted.
2. `Welcome to Fibo` *(Optional)* — companion/palette picker and overview.
3. `Choose Your AI` *(Required for AI chat)* — 3-engine picker (**Apple Intelligence** default on iOS 26+, **On-Device MLX** with `ModelBrowserView` / `Qwen 3 4B`, or **Cloud API (BYO Key)** with `AIProviderSettingsView`) and live `RAGService.shared.isReady` status.
4. `Privacy & Sources` *(Optional)* — **Strict Local mode** toggle (with confirmation before enabling connected services) and optional Gmail/Drive/web/lock notes.
5. `Capture Your Life` *(Optional)* — **AI Chat**, **Today**, **Library**, attachments, and reminders guide.
6. `Ask Anything` *(Optional)* — example prompts, clickable actions, tables/charts, sources, voice, and copy.

## Repository layout

| Path | Purpose |
|---|---|
| [Fibo/Views/](../Fibo/Views/) | Chat, journal, profile, settings, Drive, email, and vector companions |
| [Fibo/Assistant/](../Fibo/Assistant/) | Local actions, memory, capture, workflows, privacy, backups, EventKit, and readiness |
| [Fibo/Services/](../Fibo/Services/) | Orchestrator, RAG, router, MLX provider, vector store, speech, web search, email/Drive, diagnostics |
| [Fibo/Models/](../Fibo/Models/) | SwiftData models (`ChatMessage`, `Conversation`, `JournalEntry`, `ProfileItem`, `EmailAccount`, `EmailMessage`, `DriveDocument`) |
| [Fibo/ModelCatalog.swift](../Fibo/ModelCatalog.swift) | Curated model catalog and download manager |
| [FiboShare/](../FiboShare/) | Protected share-inbox extension |
| [Tests/](../Tests/) | Foundation logic tests, XCTest integration tests, XCUITests, and golden-response fixtures |
| [mcp-server/](../mcp-server/) | Optional Google Drive MCP server (not required by the app) |
| [docs/](../docs/) | Architecture, OAuth guides, privacy/support pages, avatars, screenshots |

## Build, test, and deployment

### Prerequisites
- **Xcode 26+**, target **iOS 17.6+**.
- Physical iPhone (A17 Pro+ recommended) or **Apple silicon Mac** for MLX inference.
- App Group `group.com.fibo.personalai` enabled for **Fibo** and **FiboShare**.

### Simulator vs real hardware

| Environment | Best for |
|---|---|
| **iOS Simulator** | UI flows, SwiftData editing, import, keyword retrieval, unit/UI tests (no MLX GPU inference; sentence embeddings may fall back to keywords) |
| **Supported iPhone** | MLX inference, dictation, Face ID, share extension, real memory/thermal behavior |
| **Apple silicon Mac** | Local model downloads and real-GPU inference testing via **My Mac (Designed for iPhone/iPad)** (separate app data/models from iPhone) |

### Optional Gmail & Google Drive setup

```bash
cp Config.local.xcconfig.example Config.local.xcconfig
```

Set `GOOGLE_OAUTH_CLIENT_ID_PREFIX` to match your Google iOS OAuth config and bundle ID, then rebuild. Never commit `Config.local.xcconfig` or credentials. See [ENABLING_EMAIL_FEATURES.md](ENABLING_EMAIL_FEATURES.md) and [EMAIL_CONFIGURATION_GUIDE.md](EMAIL_CONFIGURATION_GUIDE.md).

### Running checks

```bash
export PATH="/Applications/Xcode.app/Contents/Developer/usr/bin:$PATH" DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
./scripts/test-logic.sh
xcrun simctl list devices available
xcodebuild test -project Fibo.xcodeproj -scheme Fibo \
  -destination 'platform=iOS Simulator,id=<simulator-UUID>' -only-testing:FiboTests
```

On supported hardware in Debug builds, open **Settings → Browse Models → Golden Response Eval** to run the selected model against [golden-responses.json](../Tests/Fixtures/golden-responses.json).

### Local Mac app deployment (`FiboMac.app`)

macOS rejects launching `Debug-iphoneos/Fibo.app` directly (`incorrect executable format`), so wrap it into `FiboMac.app`:

```bash
export PATH="/Applications/Xcode.app/Contents/Developer/usr/bin:$PATH" DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
# Requires DEVELOPMENT_TEAM set in Config.local.xcconfig (git-ignored) or passed via DEVELOPMENT_TEAM=<TEAM_ID>
xcodebuild build -project Fibo.xcodeproj -scheme Fibo -configuration Debug \
  -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath .build/mac \
  CODE_SIGN_STYLE=Automatic -allowProvisioningUpdates
pkill -f "Wrapper/Fibo.app/Fibo" || true
sleep 1
rm -rf .build/mac/Build/Products/Debug-iphoneos/FiboMac.app
mkdir -p .build/mac/Build/Products/Debug-iphoneos/FiboMac.app/Wrapper
cp -a .build/mac/Build/Products/Debug-iphoneos/Fibo.app .build/mac/Build/Products/Debug-iphoneos/FiboMac.app/Wrapper/Fibo.app
ln -s Wrapper/Fibo.app .build/mac/Build/Products/Debug-iphoneos/FiboMac.app/WrappedBundle
open .build/mac/Build/Products/Debug-iphoneos/FiboMac.app
```

### Optional MCP server

```bash
cd mcp-server
npm install && npm run build && npm start
```
