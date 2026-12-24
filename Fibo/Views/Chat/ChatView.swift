//
//  ChatView.swift
//  Fibo
//
//  AI Chat interface with RAG
//

import Charts
import SwiftData
import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct ChatView: View {
    @Environment(\.fiboPalette) private var palette
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("localModelPath") private var selectedModelPath = ""
    @AppStorage(PrivacyPolicy.strictLocalKey) private var strictLocalMode = PrivacyPolicy.strictLocalDefault

    @State private var currentConversation: Conversation?
    @State private var messages: [ChatMessage] = []
    @State private var inputText = ""
    @State private var isLoading = false
    private struct SourcePresentation: Identifiable {
        let id = UUID()
        let contexts: [ChatContext]
    }
    @State private var sourcePresentation: SourcePresentation?
    private struct NativeActionPresentation: Identifiable {
        let id = UUID()
        let task: AssistantRecord
        let defaultToEvent: Bool
        let durationMinutes: Int
    }
    @State private var nativeActionPresentation: NativeActionPresentation?

    @StateObject private var ragService = RAGService.shared
    @StateObject private var speechRecognition = SpeechRecognitionService.shared
    @StateObject private var textToSpeech = TextToSpeechService.shared
    @FocusState private var isInputFocused: Bool
    @State private var isMacInputFocused = false
    @State private var showingVoicePermissionAlert = false
    @State private var isStartingVoiceInput = false
    @State private var voiceDraftPrefix: String?
    @State private var isChatVisible = false
    @State private var streamingText = ""
    @State private var responseTask: Task<Void, Never>?
    @State private var activeResponseRunID: UUID?
    @State private var followUpGeneration: (reply: UUID, run: UUID)?
    @StateObject private var actions = ChatActionSession()
    @State private var actionNotice: String?
    @State private var showingFileImporter = false
    @State private var showingPhotoPicker = false
    @State private var selectedPhotos: [PhotosPickerItem] = []
    @State private var attachments: [DriveDocument] = []
    @State private var isImportingAttachments = false
    @State private var isReadingSources = false
    @State private var isSearchingWeb = false
    @State private var showingSettings = false
    @State private var companionFeedback: FiboCompanionState?
    @State private var companionFeedbackTask: Task<Void, Never>?
    @State private var feedbackTargetMessage: ChatMessage?
    @State private var feedbackPreviousHelpful: (id: UUID, wasHelpful: Bool?)?

    private var companionState: FiboCompanionState {
        FiboCompanionState.resolve(
            listening: speechRecognition.isRecording,
            searching: isSearchingWeb,
            reading: isImportingAttachments || isReadingSources,
            thinking: isStartingVoiceInput || (isLoading && streamingText.isEmpty),
            replying: isLoading && !streamingText.isEmpty,
            speaking: textToSpeech.isSpeaking,
            saving: actions.activity == .saving,
            waiting: actions.activity == .waiting,
            feedback: companionFeedback,
            modelReady: ragService.isReady)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if messages.isEmpty {
                    emptyStateView.overlay(alignment: .topTrailing) { settingsButton }
                } else {
                    ZStack(alignment: .trailing) {
                        chatHeader.frame(maxWidth: .infinity)
                        settingsButton
                    }
                    messageListView
                }

                if !ragService.isReady {
                    modelStatusBanner
                }

                inputBarView

            }
            .navigationTitle("Fibo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showingSettings) {
                SettingsView()
            }
            .onAppear { isChatVisible = true; ragService.refreshReadiness(); restoreConversation() }
            .task(id: replyAwaitingFollowUps?.id) {
                if let reply = replyAwaitingFollowUps { await generateFollowUps(for: reply) }
            }
            .task(id: memoryCompactionTrigger) {
                if memoryCompactionTrigger != nil { await compactConversationMemory() }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { ragService.refreshReadiness() }
            }
            .task(id: canRetryModelFiles) {
                // After activation or unlock, protected file access may not be ready for the first check.
                for delay in [Duration.milliseconds(250), .milliseconds(750), .seconds(2), .seconds(4)] {
                    guard canRetryModelFiles else { return }
                    do { try await Task.sleep(for: delay) }
                    catch { return }
                    guard !Task.isCancelled, canRetryModelFiles else { return }
                    ragService.refreshReadiness()
                }
            }
            .onChange(of: selectedModelPath) { _, _ in ragService.refreshReadiness() }
            .onChange(of: strictLocalMode) { _, _ in ragService.refreshReadiness() }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)) { _ in
                ragService.refreshReadiness()
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                Task { await LocalModelRuntime.handleMemoryWarning() }
            }
            .onChange(of: attachments.map(\.fileId)) { _, ids in
                currentConversation?.activeAttachmentIDs = ids
                do { try modelContext.save() }
                catch { reportCompanionError("I couldn't save the attachment selection. Please try again.") }
            }
            .onDisappear {
                companionFeedbackTask?.cancel()
                companionFeedback = nil
                isChatVisible = false
                if voiceDraftPrefix != nil { speechRecognition.stopRecording(finalize: false) }
                voiceDraftPrefix = nil
            }
            .onChange(of: speechRecognition.errorMessage) { _, message in
                if voiceDraftPrefix != nil, let message { reportCompanionError(message) }
            }
            .onReceive(NotificationCenter.default.publisher(for: .fiboRecallInvalidated)) { _ in
                responseTask?.cancel()
                voiceDraftPrefix = nil
                speechRecognition.stopRecording(finalize: false)
                actions.reset()
                attachments = []
                currentConversation = nil
                messages = []
                streamingText = ""
                sourcePresentation = nil
                nativeActionPresentation = nil
                isLoading = false
                isReadingSources = false
                isSearchingWeb = false
                isMacInputFocused = false
            }
            .sheet(item: $sourcePresentation) { presentation in
                ContextView(contexts: presentation.contexts)
                    .presentationDetents([.medium, .large])
            }
            .sheet(item: $nativeActionPresentation) { presentation in
                NativeActionReviewView(
                    task: presentation.task,
                    defaultToEvent: presentation.defaultToEvent,
                    defaultDurationMinutes: presentation.durationMinutes)
            }
            .fileImporter(isPresented: $showingFileImporter, allowedContentTypes: DocumentCapture.supportedTypes, allowsMultipleSelection: true) { result in
                switch result {
                case .success(let urls): importAttachments(urls)
                case .failure(let error): reportCompanionError(error.localizedDescription)
                }
            }
            .photosPicker(isPresented: $showingPhotoPicker, selection: $selectedPhotos, maxSelectionCount: max(1, 4 - attachments.count), matching: .images)
            .onChange(of: selectedPhotos) { _, items in
                guard !items.isEmpty else { return }
                Task {
                    clearCompanionFeedback()
                    isImportingAttachments = true
                    defer { isImportingAttachments = false; selectedPhotos = [] }
                    guard attachments.count + items.count <= 4 else { reportCompanionError("Attach up to four files per message."); return }
                    for (index, item) in items.enumerated() {
                        do {
                            guard let data = try await item.loadTransferable(type: Data.self) else { throw AssistantError.unsupported }
                            let type = item.supportedContentTypes.first(where: { $0.conforms(to: .image) }) ?? .png
                            let doc = try await DocumentCapture.store(data: data, name: "Photo \(index + 1).\(type.preferredFilenameExtension ?? "png")", mimeType: type.preferredMIMEType ?? "image/png", in: modelContext)
                            if !attachments.contains(where: { $0.fileId == doc.fileId }) { attachments.append(doc) }
                        } catch { reportCompanionError(error.localizedDescription) }
                    }
                }
            }
            .alert("Fibo", isPresented: Binding(
                get: { actionNotice != nil }, set: { if !$0 { actionNotice = nil } }
            )) { Button("OK") { actionNotice = nil } } message: { Text(actionNotice ?? "") }
            .confirmationDialog(
                "What should Fibo adjust?",
                isPresented: Binding(
                    get: { feedbackTargetMessage != nil },
                    set: { if !$0 { dismissFeedbackDialogRestoringIfCancelled() } }
                ),
                titleVisibility: .visible
            ) {
                if let target = feedbackTargetMessage {
                    let options: [ResponseFeedbackOption] = isReminderRequest(for: target)
                        ? [.tryAgain] : ResponseFeedbackOption.allCases
                    ForEach(options) { option in
                        Button(option.buttonTitle) {
                            feedbackTargetMessage = nil
                            feedbackPreviousHelpful = nil
                            applyFeedbackAdjustment(option, to: target)
                        }
                    }
                    if target.isHelpful == false {
                        Button("Clear feedback", role: .destructive) {
                            feedbackTargetMessage = nil
                            feedbackPreviousHelpful = nil
                            do { try AssistantStore.clearFeedback(for: target, in: modelContext) }
                            catch { reportCompanionError("Couldn't clear feedback.") }
                        }
                    }
                    Button("Cancel", role: .cancel) { dismissFeedbackDialogRestoringIfCancelled() }
                }
            } message: {
                if let target = feedbackTargetMessage, isReminderRequest(for: target) {
                    Text("Retrying reviews the reminder without scheduling it.")
                } else {
                    Text("Choosing a style option saves a local response preference in Memories and regenerates this reply.")
                }
            }
        }
    }

    private var settingsButton: some View {
        Button {
            showingSettings = true
        } label: {
            Image(systemName: "gearshape")
                .font(.body.weight(.medium))
                .foregroundStyle(.secondary)
                .frame(width: 34, height: 34)
                .background(Color(uiColor: .secondarySystemBackground), in: Circle())
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.07), lineWidth: 1))
        }
        .accessibilityLabel("Settings")
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    // The capsule has its own row; the surrounding space remains transparent.
    private var chatHeader: some View {
        HStack(spacing: 7) {
            FiboCompanion(state: companionState, isActive: isChatVisible && scenePhase == .active)
            Text("Fibo")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("FiboChatTitle")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 5)
        .background(Color(uiColor: .secondarySystemBackground), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.07), lineWidth: 1))
        .shadow(color: .black.opacity(0.06), radius: 7, y: 2)
        .padding(.vertical, 10)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("FiboChatHeader")
    }

    // MARK: - Empty State
    private var emptyStateView: some View {
        ScrollView {
            VStack(spacing: 30) {
                Spacer(minLength: 24)

                FiboCompanion(
                    state: companionState,
                    isActive: isChatVisible && scenePhase == .active,
                    diameter: 76)

                VStack(spacing: 8) {
                    Text("Your Personal AI")
                        .font(.title2)
                        .fontWeight(.bold)

                    Text(
                        "Tell me what you'd like to do: add a skill, write a journal entry, remember something or plan a task. Review and confirm changes right here in chat."
                    )
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 40)
                }

                // Suggested Questions
                VStack(alignment: .leading, spacing: 12) {
                    Text("Try asking:")
                        .font(.headline)
                        .padding(.horizontal)

                    LazyVGrid(
                        columns: [
                            GridItem(.flexible()),
                            GridItem(.flexible()),
                        ], spacing: 12
                    ) {
                        ForEach(SuggestedQuestion.defaults.prefix(6)) { question in
                            SuggestedQuestionCard(question: question) {
                                inputText = question.question
                                sendMessage()
                            }
                        }
                    }
                    .padding(.horizontal)
                }

                Spacer(minLength: 100)
            }
        }
        .contentMargins(.top, 16, for: .scrollContent)
        .accessibilityIdentifier("ChatContent")
        .clipped()
    }

    // MARK: - Message List
    private var messageListView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 16) {
                    let visible = messages.filter { !$0.isDetachedFromStore }
                    ForEach(Array(visible.enumerated()), id: \.element.id) { index, message in
                        MessageBubble(
                            message: message,
                            isHelpful: message.isHelpful,
                            isGreetingReply: message.isAssistant && index > 0 && visible[index - 1].isUser
                                && ConversationRouter.isGreeting(visible[index - 1].content),
                            isFeedbackDisabled: isLoading,
                            onShowContext: {
                                let contexts = AssistantStore.references(for: message)
                                if !contexts.isEmpty {
                                    sourcePresentation = SourcePresentation(contexts: contexts)
                                }
                            },
                            onFeedback: { isHelpful in
                                provideFeedback(message: message, isHelpful: isHelpful)
                            }
                        )
                        .id(message.id)
                    }

                    if !isLoading, let last = messages.last(where: { !$0.isDetachedFromStore }), last.isAssistant {
                        followUpOptions(for: last)
                            .id("followUpOptions")
                    }

                    if isLoading && streamingText.isEmpty {
                        HStack {
                            TypingIndicator(isActive: isChatVisible && scenePhase == .active)
                            Spacer(minLength: 0)
                        }
                        .accessibilityIdentifier("FiboWorkingIndicator")
                        .id("loading")
                    }

                    if !streamingText.isEmpty {
                        // Keep the preview lightweight. The saved bubble formats
                        // Markdown and shows reply actions once generation ends.
                        HStack(alignment: .top) {
                            Text(verbatim: streamingText)
                                .padding(12)
                                .background(Color(.systemGray6), in: RoundedRectangle(cornerRadius: 16))
                            Spacer(minLength: 60)
                        }
                        .id("streaming")
                    }
                }
                .padding()
            }
            .accessibilityIdentifier("ChatContent")
            .clipped()
            .defaultScrollAnchor(.bottom)
            .onAppear { scrollToLatestReply(using: proxy) }
            .onChange(of: messages.count) { _, _ in
                withAnimation { scrollToLatestReply(using: proxy) }
            }
            .onChange(of: isLoading) { _, loading in
                if loading {
                    withAnimation {
                        proxy.scrollTo("loading", anchor: .bottom)
                    }
                } else {
                    withAnimation { scrollToLatestReply(using: proxy) }
                }
            }
            .onChange(of: streamingText) { _, text in
                guard !text.isEmpty else { return }
                proxy.scrollTo("streaming", anchor: .bottom)
            }
        }
    }

    private func scrollToLatestReply(using proxy: ScrollViewProxy) {
        guard let last = messages.last(where: { !$0.isDetachedFromStore }) else { return }
        if last.isAssistant && !isLoading {
            proxy.scrollTo("followUpOptions", anchor: .bottom)
        } else {
            proxy.scrollTo(last.id, anchor: .bottom)
        }
    }

    private var lastUserMessage: String? {
        messages.last(where: { !$0.isDetachedFromStore && $0.isUser })?.content
    }

    private var memoryCompactionTrigger: UUID? {
        guard !isLoading, isChatVisible, scenePhase == .active, !showingSettings, ragService.isReady,
              replyAwaitingFollowUps == nil, followUpGeneration == nil,
              let conversation = currentConversation, messages.last?.isAssistant == true,
              ConversationMemoryAgent.hasPendingBatch(in: conversation, messages: messages)
        else { return nil }
        return messages.last?.id
    }

    private func compactConversationMemory() async {
        guard let conversation = currentConversation else { return }
        let provider = LocalLLMProvider(modelPath: Configuration.LocalModel.path)
        do {
            try await ConversationMemoryAgent.compact(conversation: conversation, messages: messages, in: modelContext) { prompt, input in
                try await provider.complete(systemPrompt: prompt, userMessage: input, history: [],
                                            maxOutputTokens: 300, temperature: 0)
            }
        } catch {
            // Chat stays usable if compaction is cancelled or the model cannot run.
        }
    }

    private var conversationStarters: [ChatFollowUp]? {
        guard !ragService.isReady, let prompt = lastUserMessage else { return nil }
        if ConversationRouter.isGreeting(prompt) { return ChatFollowUp.greetingStarters }
        if ConversationRouter.isCapabilitiesQuestion(prompt) { return ChatFollowUp.capabilityStarters }
        return nil
    }

    /// Replay only recognized read requests. The model decides whether
    /// retrying is useful and writes the label; this only grants capability.
    private var canReplayFollowUp: Bool {
        let prompts = messages.reversed().lazy.filter { !$0.isDetachedFromStore && $0.isUser }.prefix(2)
        guard let question = prompts.first?.content else { return false }
        return GmailReadRequest(question, previous: prompts.dropFirst().first?.content) != nil
            || DriveReadRequest(question) != nil
    }

    private var replyAwaitingFollowUps: ChatMessage? {
        guard !isLoading, isChatVisible, scenePhase == .active, !showingSettings, ragService.isReady,
              actions.suggestedReplies == nil, conversationStarters == nil,
              let last = messages.last(where: { !$0.isDetachedFromStore }), last.isAssistant,
              !skipsSuggestedFollowUps(last),
              !last.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        // Replace old, untyped connector suggestions once with model predictions.
        guard let saved = last.suggestedFollowUps else { return last }
        return canReplayFollowUp && saved.contains(where: { !ChatFollowUp.isPrediction($0) }) ? last : nil
    }

    private func skipsSuggestedFollowUps(_ reply: ChatMessage) -> Bool {
        // The starter asks for input, including in older conversations that stored generated suggestions.
        if reply.content == ConversationRouter.draftIntakeReply { return true }
        guard let prompt = lastUserMessage else { return false }
        if ConversationRouter.isGreeting(prompt) || ConversationRouter.isCapabilitiesQuestion(prompt) {
            return false
        }
        let trimmed = reply.content.trimmingCharacters(in: .whitespacesAndNewlines)
        return ConversationRouter.isDraftStarter(prompt)
            || ConversationRouter.isWakeScheduleQuestion(prompt)
            || ConversationRouter.isDayPlanRequest(prompt)
            || ConversationRouter.isSimpleMathQuery(prompt)
            || trimmed.count <= 40
    }

    private func canRetryConnectorReply(_ reply: ChatMessage) -> Bool {
        canReplayFollowUp && FollowUpAgent.isBlockedConnectorReply(reply.content)
    }

    private func generateFollowUps(for reply: ChatMessage) async {
        let modelPath = Configuration.LocalModel.path
        let answer = reply.content.components(separatedBy: "\n\n**Web sources**\n").first ?? reply.content
        let question = lastUserMessage ?? ""
        let id = reply.id
        let revision = AssistantStore.recallRevision
        let run = UUID()
        followUpGeneration = (id, run)
        DiagnosticsService.shared.recordBreadcrumb("followups-start", modelPath: modelPath)
        defer {
            DiagnosticsService.shared.recordBreadcrumb("followups-end", modelPath: modelPath)
            if followUpGeneration?.run == run { followUpGeneration = nil }
        }
        let recent = messages.dropLast(2).suffix(4)
            .filter { !$0.isDetachedFromStore }
            .map { (role: $0.role, content: $0.content) }
        let suggestions = await AssistantOrchestrator.suggestFollowUps(
            question: question, answer: answer, modelPath: modelPath, recent: recent,
            canRetry: canRetryConnectorReply(reply))
        guard !Task.isCancelled, revision == AssistantStore.recallRevision,
              followUpGeneration?.run == run, replyAwaitingFollowUps?.id == id else { return }
        reply.suggestedFollowUps = suggestions.map(\.storedValue)
        try? modelContext.save()
    }

    private func followUpOptions(for message: ChatMessage) -> some View {
        let actionReplies = actions.suggestedReplies
        let starters = actionReplies == nil ? conversationStarters : nil
        let suggestions: [ChatFollowUp]
        if let actionReplies {
            suggestions = actionReplies
        } else if let starters {
            suggestions = starters.filter { ragService.isReady || ConversationRouter.directReply(for: $0.prompt) != nil }
        } else {
            let answer = message.content.components(separatedBy: "\n\n**Web sources**\n").first ?? message.content
            suggestions = FollowUpAgent.displayActions(
                saved: message.suggestedFollowUps,
                question: previousUserPrompt(before: message) ?? "",
                answer: answer,
                canRetry: canRetryConnectorReply(message))
        }

        let header: String = {
            if starters != nil { return "Try asking" }
            if actionReplies == nil && suggestions.contains(where: \.isAction) { return "Actions — tap to run" }
            return "Suggested next steps"
        }()

        return VStack(alignment: .leading, spacing: 8) {
            if skipsSuggestedFollowUps(message) {
                EmptyView()
            } else if !suggestions.isEmpty {
                Text(header).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                ForEach(suggestions) { suggestion in
                    Button {
                        if suggestion.retriesPreviousRequest {
                            regenerateResponse(for: message, adjustment: nil)
                        } else {
                            sendMessage(
                                suggestion: suggestion,
                                answersPreviousReply: actionReplies == nil && starters == nil && !suggestion.isAction,
                                actionSourceMessage: suggestion.isAction ? message : nil)
                        }
                    } label: {
                        let icon = suggestion.retriesPreviousRequest ? "arrow.clockwise" : (suggestion.isAction ? "sparkles" : "arrow.turn.down.right")
                        Label(suggestion.label, systemImage: icon)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .accessibilityIdentifier("ChatFollowUp-\(suggestion.label)")
                }
                .disabled(isImportingAttachments || speechRecognition.isRecording)
            } else if !ragService.isReady {
                Button("Set up on-device AI", systemImage: "gearshape") { showingSettings = true }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
            } else if followUpGeneration?.reply == message.id {
                ProgressView("Preparing follow-ups…").font(.caption)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func previousUserPrompt(before message: ChatMessage) -> String? {
        guard let idx = messages.firstIndex(where: { $0.id == message.id }) else { return lastUserMessage }
        return messages[..<idx].last(where: { !$0.isDetachedFromStore && $0.isUser })?.content ?? lastUserMessage
    }

    // MARK: - Input Bar
    private var inputBarView: some View {
        VStack(spacing: 0) {
            Divider()

            if isImportingAttachments { ProgressView("Reading attachments on this device…").padding(8) }
            if !attachments.isEmpty {
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(attachments) { document in
                            HStack(spacing: 6) {
                                Label(document.name, systemImage: "doc.fill").lineLimit(1)
                                Button { attachments.removeAll { $0.fileId == document.fileId } } label: { Image(systemName: "xmark.circle.fill") }
                                    .accessibilityLabel("Remove attachment \(document.name)")
                            }.font(.caption).padding(8).background(palette.accent.opacity(0.1), in: Capsule())
                        }
                    }.padding(.horizontal)
                }
                Text("Files stay attached until removed and are saved in Library. Images use text recognition; long files use excerpts.")
                    .font(.caption2).foregroundStyle(.secondary).padding(.horizontal)
            }
            if speechRecognition.isRecording {
                Text("Listening · \(inputText.count) characters kept in your draft")
                    .font(.caption).foregroundStyle(.secondary).padding(6)
            }

            HStack(alignment: .bottom, spacing: 12) {
                Menu {
                    Button("Choose files", systemImage: "folder") { showingFileImporter = true }
                        .disabled(attachments.count >= 4)
                    Button("Photo Library", systemImage: "photo") { showingPhotoPicker = true }
                        .disabled(attachments.count >= 4)
                } label: {
                    Image(systemName: "plus")
                        .font(.title2)
                        .frame(width: 36, height: 44)
                }
                .accessibilityLabel("Attach files")
                .disabled(isLoading || isImportingAttachments)
                // Microphone button for voice input
                Button {
                    toggleVoiceInput()
                } label: {
                    Image(systemName: speechRecognition.isRecording ? "mic.fill" : "mic")
                        .font(.system(size: 24))
                        .foregroundStyle(speechRecognition.isRecording ? .red : palette.accent)
                        .frame(width: 44, height: 44)
                        .background(
                            speechRecognition.isRecording ? Color.red.opacity(0.1) : palette.accent.opacity(0.1)
                        )
                        .clipShape(Circle())
                }
                .accessibilityLabel(speechRecognition.isRecording ? "Stop dictation" : "Start dictation")
                .accessibilityValue(speechRecognition.isRecording ? "Recording" : "Not recording")
                .disabled(isLoading || !ragService.isReady || isStartingVoiceInput)

                Group {
                    if ProcessInfo.processInfo.isiOSAppOnMac {
                        MacChatInput(text: $inputText, isFocused: $isMacInputFocused)
                    } else {
                        TextField("Ask me anything...", text: $inputText, axis: .vertical)
                            .textFieldStyle(.plain)
                            .lineLimit(1...5)
                            .focused($isInputFocused)
                    }
                }
                    .padding(12)
                    .background(Color(.systemGray6))
                    .clipShape(RoundedRectangle(cornerRadius: 20))
                    .onChange(of: speechRecognition.recognizedText) { _, newText in
                        if let prefix = voiceDraftPrefix, !newText.isEmpty {
                            inputText = prefix + newText
                        }
                    }

                if (isLoading && activeResponseRunID != nil && actions.activity != .saving) || followUpGeneration != nil {
                    Button(action: stopGeneration) {
                        Image(systemName: "stop.circle.fill")
                            .font(.system(size: 36))
                            .foregroundStyle(palette.accent)
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Stop generating")
                } else {
                    Button {
                        sendMessage()
                    } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 36))
                            .foregroundStyle(inputText.isEmpty && attachments.isEmpty ? .gray : palette.accent)
                    }
                    .disabled((inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && attachments.isEmpty)
                        || isLoading || followUpGeneration != nil || isImportingAttachments || !(ragService.isReady || actions.handlesLocalReminder(inputText)
                            || GmailReadRequest(inputText, previous: lastUserMessage)?.canAnswerWithoutModel == true || ConversationRouter.isWakeScheduleQuestion(inputText)
                            || ConversationRouter.isDayPlanRequest(inputText)
                            || ConversationRouter.directReply(for: inputText) != nil))
                }
            }
            .padding()
        }
        .background(.ultraThinMaterial)
        .alert("Microphone Access Required", isPresented: $showingVoicePermissionAlert) {
            Button("Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Allow microphone and speech recognition access in Settings to use voice input.")
        }
    }

    // MARK: - Functions
    private func stopGeneration() {
        if let followUp = followUpGeneration {
            // Changing the task identity cancels SwiftUI's suggestion task and prevents a restart.
            if let reply = messages.last, !reply.isDetachedFromStore, reply.id == followUp.reply {
                reply.suggestedFollowUps = []
                try? modelContext.save()
            }
            followUpGeneration = nil
        } else {
            responseTask?.cancel()
            streamingText = ""
        }
    }

    private func sendMessage(
        suggestion: ChatFollowUp? = nil,
        answersPreviousReply: Bool = false,
        actionSourceMessage: ChatMessage? = nil
    ) {
        let text = suggestion?.prompt ?? inputText
        let hasText = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard !isLoading, followUpGeneration == nil, !isImportingAttachments, hasText || !attachments.isEmpty else { return }
        let userMessage = hasText ? text : "Summarize the attached files."
        let actionContext: ActionSourceContext? = actionSourceMessage.map { source in
            ActionSourceContext(
                reply: source.content,
                contexts: AssistantStore.references(for: source),
                originalUserPrompt: previousUserPrompt(before: source))
        }
        let isLocalReminder = actionContext == nil && actions.handlesLocalReminder(userMessage)
        let isDirectEmailLookup = actionContext == nil && GmailReadRequest(userMessage, previous: lastUserMessage)?.canAnswerWithoutModel == true
        let isPendingActionReply = suggestion != nil && !answersPreviousReply && actions.suggestedReplies != nil
        guard ragService.isReady || isLocalReminder || isDirectEmailLookup || isPendingActionReply
                || ConversationRouter.isWakeScheduleQuestion(userMessage)
                || ConversationRouter.isDayPlanRequest(userMessage)
                || ConversationRouter.directReply(for: userMessage) != nil else { return }
        clearCompanionFeedback()
        voiceDraftPrefix = nil
        speechRecognition.stopRecording(finalize: false)
        if currentConversation == nil { restoreConversation() }
        guard currentConversation != nil else { return }

        let sentAttachments = suggestion != nil || isLocalReminder || isDirectEmailLookup ? [] : attachments
        if suggestion == nil { inputText = "" }
        isInputFocused = false
        isMacInputFocused = false

        // Conversation history (prior turns) before we append the new message.
        let conversationSummary = ConversationMemoryAgent.summary(for: currentConversation, before: messages[...])
        let history: [(role: String, content: String)] =
            messages
            .suffix(ConversationMemoryAgent.recentLimit)
            .map { (role: $0.role, content: $0.content) }

        // Add user message
        let userChatMessage = ChatMessage(
            content: userMessage,
            role: MessageRole.user.rawValue,
            conversationId: currentConversation!.id
        )
        modelContext.insert(userChatMessage)
        userChatMessage.contextData = try? JSONEncoder().encode(sentAttachments.map {
            ChatContext(documentId: $0.fileId, documentType: "document", title: $0.name, snippet: "Attached file", relevanceScore: 1, date: $0.modifiedTime)
        })
        messages.append(userChatMessage)

        do { try modelContext.save() }
        catch {
            modelContext.delete(userChatMessage)
            messages.removeAll { $0.id == userChatMessage.id }
            if suggestion == nil { inputText = userMessage }
            reportCompanionError("I couldn't save your message. Please try again.")
            return
        }

        if !sentAttachments.isEmpty || isDirectEmailLookup { actions.reset() }
        let conversationID = currentConversation!.id
        streamAssistantReply(
            for: userMessage,
            conversationID: conversationID,
            history: history,
            attachmentIDs: sentAttachments.map(\.fileId),
            isLocalReminder: isLocalReminder,
            answersPreviousReply: answersPreviousReply,
            conversationSummary: conversationSummary,
            actionContext: actionContext)
    }

    private func streamAssistantReply(
        for userMessage: String,
        conversationID: UUID,
        history: [(role: String, content: String)],
        attachmentIDs: [String],
        isLocalReminder: Bool = false,
        styleAdjustment: String? = nil,
        allowChatActions: Bool = true,
        answersPreviousReply: Bool = false,
        conversationSummary: String? = nil,
        actionContext: ActionSourceContext? = nil,
        replacing targetMessage: ChatMessage? = nil,
        insertIndex: Int? = nil
    ) {
        // Stream the assistant response.
        isLoading = true
        streamingText = ""

        let recallRevision = AssistantStore.recallRevision
        followUpGeneration = nil
        responseTask?.cancel()
        let runID = UUID()
        activeResponseRunID = runID
        responseTask = Task {
            defer {
                if activeResponseRunID == runID {
                    streamingText = ""
                    isReadingSources = false
                    isSearchingWeb = false
                    isLoading = false
                    activeResponseRunID = nil
                    responseTask = nil
                }
            }
            var collected: [ChatContext] = []
            var accumulated = ""
            var pendingNativeAction: NativeActionPresentation?
            var nextPreviewUpdate = ContinuousClock.now
            do {
                try Task.checkCancellation()
                #if DEBUG && targetEnvironment(simulator)
                if ProcessInfo.processInfo.arguments.contains("--test-stop-generation"), userMessage == "Hi" {
                    streamingText = "Partial test response"
                    try await Task.sleep(for: .seconds(15))
                }
                #endif
                let orchestrator = AssistantOrchestrator(rag: ragService, actions: actions, context: modelContext)
                let outcome = try await orchestrator.respond(
                    to: userMessage, history: history, attachmentIDs: attachmentIDs,
                    isLocalReminder: isLocalReminder, styleAdjustment: styleAdjustment,
                    allowChatActions: allowChatActions, answersPreviousReply: answersPreviousReply,
                    conversationSummary: conversationSummary,
                    actionContext: actionContext
                ) { event in
                    guard activeResponseRunID == runID else { return }
                    switch event {
                    case .researching(let active): isSearchingWeb = active
                    case .readingSources(let active): isReadingSources = active
                    case .sources(let contexts): collected = contexts
                    case .reply(let text): accumulated = text
                    case .actionPerformed: showCompanionFeedback(.success)
                    case .openNativeAction(let task, let defaultToEvent, let durationMinutes):
                        pendingNativeAction = NativeActionPresentation(
                            task: task, defaultToEvent: defaultToEvent, durationMinutes: durationMinutes)
                    case .token(let delta):
                        accumulated += delta
                        let now = ContinuousClock.now
                        if now >= nextPreviewUpdate {
                            streamingText = accumulated
                            nextPreviewUpdate = now.advanced(by: .milliseconds(80))
                        }
                    }
                }
                if case .recallCleared(let notice) = outcome {
                    actionNotice = notice
                    return
                }
            } catch {
                isSearchingWeb = false
                if error is CancellationError || Task.isCancelled {
                    if let targetMessage, !targetMessage.isDetachedFromStore,
                       !messages.contains(where: { $0.id == targetMessage.id }) {
                        let targetIndex = min(insertIndex ?? messages.count, messages.count)
                        messages.insert(targetMessage, at: targetIndex)
                    }
                    return
                }
                showCompanionFeedback(.attention)
                if accumulated.isEmpty {
                    accumulated = "Sorry — \(error.localizedDescription)"
                }
            }

            guard !Task.isCancelled, recallRevision == AssistantStore.recallRevision else {
                if let targetMessage, !targetMessage.isDetachedFromStore,
                   !messages.contains(where: { $0.id == targetMessage.id }) {
                    let targetIndex = min(insertIndex ?? messages.count, messages.count)
                    messages.insert(targetMessage, at: targetIndex)
                }
                return
            }
            let contextData = try? JSONEncoder().encode(collected)
            let contextDates = collected.map(\.date)
            if let targetMessage, !targetMessage.isDetachedFromStore {
                if let conversation = currentConversation, let cursor = conversation.summaryThroughMessageID,
                   cursor == targetMessage.id || messages.firstIndex(where: { $0.id == cursor })
                    .map({ (insertIndex ?? messages.count) <= $0 }) == true {
                    conversation.summary = nil
                    conversation.summaryThroughMessageID = nil
                }
                targetMessage.content = accumulated
                targetMessage.contextIds = collected.map { $0.documentId }
                targetMessage.contextSnippets = collected.map { $0.snippet }
                targetMessage.contextTitles = collected.map { $0.title }
                targetMessage.contextTypes = collected.map { $0.documentType }
                targetMessage.contextScores = collected.map { $0.relevanceScore }
                targetMessage.contextData = contextData
                targetMessage.contextDates = contextDates
                targetMessage.isReminderReply = isLocalReminder ? true : nil
                targetMessage.suggestedFollowUps = nil
                targetMessage.isHelpful = nil
                targetMessage.feedback = nil
                if !messages.contains(where: { $0.id == targetMessage.id }) {
                    let targetIndex = min(insertIndex ?? messages.count, messages.count)
                    messages.insert(targetMessage, at: targetIndex)
                }
            } else {
                let assistantMessage = ChatMessage(
                    content: accumulated,
                    role: MessageRole.assistant.rawValue,
                    conversationId: conversationID,
                    contextIds: collected.map { $0.documentId },
                    contextSnippets: collected.map { $0.snippet },
                    contextTitles: collected.map { $0.title },
                    contextTypes: collected.map { $0.documentType },
                    contextScores: collected.map { $0.relevanceScore }
                )
                assistantMessage.contextData = contextData
                assistantMessage.contextDates = contextDates
                assistantMessage.isReminderReply = isLocalReminder ? true : nil
                modelContext.insert(assistantMessage)
                messages.append(assistantMessage)
            }

            streamingText = ""
            isReadingSources = false
            isSearchingWeb = false
            isLoading = false
            currentConversation?.updatedAt = Date()
            try? modelContext.save()
            if let pendingNativeAction {
                nativeActionPresentation = pendingNativeAction
            }
        }
    }

    // MARK: - Model Loading Banner
    private var modelStatusBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(readinessTitle).font(.subheadline).fontWeight(.semibold)
                Text(notReadyMessage).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                if ragService.localModelAssessment != .notSelected && ragService.localModelAssessment != .available {
                    Button("Retry model check") { ragService.refreshReadiness() }.font(.caption)
                }
            }
            Spacer()
        }
        .padding(12)
        .background(.ultraThinMaterial)
    }

    private var notReadyMessage: String {
        if ragService.localModelAssessment == .available && !LocalModelRuntime.supportsInference {
            #if targetEnvironment(simulator)
                return LLMError.simulatorInferenceUnavailable.localizedDescription
            #else
                return LLMError.mlxPackageNotInstalled.localizedDescription
            #endif
        }
        return ragService.localModelAssessment.message
    }

    private var canRetryModelFiles: Bool {
        guard isChatVisible, scenePhase == .active,
              case .unavailable = ragService.localModelAssessment else { return false }
        return true
    }

    private var readinessTitle: String {
        switch ragService.localModelAssessment {
        case .unavailable: return "Model temporarily unavailable"
        case .missing, .incomplete: return "Model files need attention"
        case .available: return "Model generation unavailable"
        default: return "AI not ready"
        }
    }

    private func restoreConversation() {
        if currentConversation?.isDeleted == true || messages.contains(where: \.isDetachedFromStore) {
            currentConversation = nil
            messages = []
        }
        guard currentConversation == nil, !isLoading else { return }
        do {
            let restored = try ContinuousChatStore.resume(in: modelContext)
            currentConversation = restored.0
            messages = restored.1
            let ids = restored.0.activeAttachmentIDs ?? restored.1.last(where: { $0.isUser }).map { AssistantStore.references(for: $0).map(\.documentId) } ?? []
            let documents = try modelContext.fetch(FetchDescriptor<DriveDocument>())
            let excluded = AssistantStore.excludedIDs(in: modelContext)
            attachments = Array(ids.prefix(4)).compactMap { id in documents.first { $0.fileId == id && !excluded.contains(id) } }
        } catch {
            reportCompanionError("I couldn't open your saved chat. Please try again.")
        }
    }

    private func showCompanionFeedback(_ state: FiboCompanionState) {
        companionFeedbackTask?.cancel()
        companionFeedback = state
        companionFeedbackTask = Task {
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            guard !Task.isCancelled else { return }
            companionFeedback = nil
        }
    }

    private func clearCompanionFeedback() {
        companionFeedbackTask?.cancel()
        companionFeedback = nil
    }

    private func reportCompanionError(_ message: String) {
        actionNotice = message
        showCompanionFeedback(.attention)
    }

    private func importAttachments(_ urls: [URL]) {
        guard attachments.count + urls.count <= 4 else { reportCompanionError("Attach up to four files per message."); return }
        Task {
            clearCompanionFeedback()
            isImportingAttachments = true
            defer { isImportingAttachments = false }
            for url in urls {
                do {
                    let document = try await DocumentCapture.importFile(url, in: modelContext)
                    guard !AssistantStore.excludedIDs(in: modelContext).contains(document.fileId) else { throw AssistantError.sourceMissing }
                    if !attachments.contains(where: { $0.fileId == document.fileId }) { attachments.append(document) }
                } catch { reportCompanionError("\(url.lastPathComponent): \(error.localizedDescription)") }
            }
        }
    }

    private func provideFeedback(message: ChatMessage, isHelpful: Bool) {
        guard !isLoading else { return }
        if isHelpful {
            do {
                if try AssistantStore.toggleHelpfulFeedback(for: message, in: modelContext) == true {
                    showCompanionFeedback(.success)
                }
            } catch {
                reportCompanionError("Couldn't save feedback. Please try again.")
            }
        } else if message.isHelpful == false {
            do {
                try AssistantStore.clearFeedback(for: message, in: modelContext)
            } catch {
                reportCompanionError("Couldn't clear feedback. Please try again.")
            }
        } else {
            feedbackPreviousHelpful = (message.id, message.isHelpful)
            message.isHelpful = false
            try? modelContext.save()
            feedbackTargetMessage = message
        }
    }

    private func dismissFeedbackDialogRestoringIfCancelled() {
        let target = feedbackTargetMessage
        let previous = feedbackPreviousHelpful
        feedbackTargetMessage = nil
        feedbackPreviousHelpful = nil
        guard let target, let previous, previous.id == target.id, !target.isDetachedFromStore else { return }
        if previous.wasHelpful == true {
            target.isHelpful = true
            target.feedback = "helpful"
        } else {
            target.isHelpful = nil
            target.feedback = nil
        }
        try? modelContext.save()
    }

    private func isReminderRequest(for assistantMessage: ChatMessage) -> Bool {
        guard let assistantIndex = messages.firstIndex(where: { $0.id == assistantMessage.id }),
              let userMessage = messages[..<assistantIndex].last(where: \.isUser) else { return false }
        return ChatActionSession.startsLocalReminder(userMessage.content)
    }

    private func applyFeedbackAdjustment(_ option: ResponseFeedbackOption, to assistantMessage: ChatMessage) {
        guard !isLoading, !assistantMessage.isDetachedFromStore else { return }
        if isReminderRequest(for: assistantMessage) {
            // Repair an old mistaken reply only at the live turn. Retrying a past turn must
            // not silently replace the current proposal or reinterpret its relative date.
            guard assistantMessage.id == messages.last?.id else {
                actionNotice = "Send the reminder again to review it. No reminder was changed."
                return
            }
            regenerateResponse(for: assistantMessage, adjustment: nil, retryingReminder: true)
            return
        }
        followUpGeneration = nil
        isLoading = true
        DiagnosticsService.shared.recordBreadcrumb("feedback-retry", detail: option.rawValue)
        RAGService.shared.configure(modelContext: modelContext)
        Task {
            do {
                try await AssistantStore.applyNegativeFeedback(option, to: assistantMessage, in: modelContext)
                if option != .tryAgain { showCompanionFeedback(.success) }
            } catch {
                isLoading = false
                reportCompanionError("Couldn't save your response preference.")
                return
            }
            regenerateResponse(for: assistantMessage, adjustment: option.regenerationHint, allowWhenAlreadyLoading: true)
        }
    }

    private func regenerateResponse(
        for assistantMessage: ChatMessage, adjustment: String?, retryingReminder: Bool = false,
        allowWhenAlreadyLoading: Bool = false
    ) {
        guard (allowWhenAlreadyLoading || !isLoading), assistantMessage.isReminderReply != true else {
            if allowWhenAlreadyLoading { isLoading = false }
            return
        }
        guard let assistantIndex = messages.firstIndex(where: { $0.id == assistantMessage.id }),
              let userIndex = messages[..<assistantIndex].lastIndex(where: { $0.isUser }) else {
            if allowWhenAlreadyLoading { isLoading = false }
            return
        }
        let userMessage = messages[userIndex].content
        let isDirectEmailLookup = GmailReadRequest(userMessage, previous: messages[..<userIndex].last(where: \.isUser)?.content)?.canAnswerWithoutModel == true
        guard ragService.isReady || retryingReminder || isDirectEmailLookup else {
            if allowWhenAlreadyLoading { isLoading = false }
            return
        }
        let attachmentIDs = retryingReminder || isDirectEmailLookup ? [] : AssistantStore.references(for: messages[userIndex]).map(\.documentId)
        let conversationSummary = ConversationMemoryAgent.summary(for: currentConversation, before: messages[..<userIndex])
        let history: [(role: String, content: String)] = messages[..<userIndex]
            .suffix(ConversationMemoryAgent.recentLimit)
            .map { (role: $0.role, content: $0.content) }
        let conversationID = assistantMessage.conversationId
        messages.remove(at: assistantIndex)
        streamAssistantReply(
            for: userMessage,
            conversationID: conversationID,
            history: history,
            attachmentIDs: attachmentIDs,
            isLocalReminder: retryingReminder,
            styleAdjustment: adjustment,
            allowChatActions: retryingReminder,
            conversationSummary: conversationSummary,
            replacing: assistantMessage,
            insertIndex: assistantIndex)
    }

    private func toggleVoiceInput() {
        if speechRecognition.isRecording {
            speechRecognition.stopRecording()
        } else {
            Task {
                guard !isStartingVoiceInput else { return }
                clearCompanionFeedback()
                isStartingVoiceInput = true
                defer { isStartingVoiceInput = false }
                // Refresh both permissions, including when speech was allowed previously.
                guard await speechRecognition.requestAuthorization() else {
                    showCompanionFeedback(.attention)
                    showingVoicePermissionAlert = true
                    return
                }
                guard isChatVisible else { return }

                // Start recording
                do {
                    voiceDraftPrefix = inputText.isEmpty ? "" : inputText + " "
                    try speechRecognition.startRecording()
                } catch {
                    voiceDraftPrefix = nil
                    reportCompanionError(error.localizedDescription)
                }
            }
        }
    }
}

// The compatible Mac app otherwise adds a blank system keyboard-assistant window.
// Keep this workaround local to the Mac chat composer; iPhone uses SwiftUI's field.
private struct MacChatInput: View {
    @Binding var text: String
    var isFocused: Binding<Bool>

    var body: some View {
        ZStack(alignment: .topLeading) {
            if text.isEmpty {
                Text("Ask me anything...")
                    .foregroundStyle(Color(uiColor: .placeholderText))
                    .allowsHitTesting(false)
            }
            MacChatTextView(text: $text, isFocused: isFocused)
        }
    }
}

private struct MacChatTextView: UIViewRepresentable {
    @Environment(\.fiboPalette) private var palette
    @Binding var text: String
    var isFocused: Binding<Bool>

    final class InputView: UITextView {
        override var inputAssistantItem: UITextInputAssistantItem {
            let item = super.inputAssistantItem
            item.leadingBarButtonGroups = []
            item.trailingBarButtonGroups = []
            return item
        }
    }

    func makeUIView(context: Context) -> InputView {
        let view = InputView()
        view.delegate = context.coordinator
        view.backgroundColor = .clear
        view.font = .preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.textColor = .label
        view.tintColor = palette.uiAccent
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.autocorrectionType = .no
        view.inputAccessoryView = nil
        view.accessibilityLabel = "Ask me anything..."
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateUIView(_ view: InputView, context: Context) {
        context.coordinator.parent = self
        view.tintColor = palette.uiAccent
        if view.text != text { view.text = text }
        if !isFocused.wrappedValue && view.isFirstResponder { view.resignFirstResponder() }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: InputView, context: Context) -> CGSize? {
        guard let width = proposal.width else { return nil }
        let lineHeight = uiView.font?.lineHeight ?? 22
        let measured = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        let height = min(max(lineHeight, measured.height), lineHeight * 5)
        uiView.isScrollEnabled = measured.height > lineHeight * 5
        return CGSize(width: width, height: height)
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: MacChatTextView
        init(_ parent: MacChatTextView) { self.parent = parent }
        func textViewDidChange(_ textView: UITextView) { parent.text = textView.text }
        func textViewDidBeginEditing(_ textView: UITextView) {
            if !parent.isFocused.wrappedValue { parent.isFocused.wrappedValue = true }
        }
        func textViewDidEndEditing(_ textView: UITextView) {
            if parent.isFocused.wrappedValue { parent.isFocused.wrappedValue = false }
        }
    }
}

// MARK: - Message Bubble
struct MessageBubble: View {
    @Environment(\.fiboPalette) private var palette
    let message: ChatMessage
    let isHelpful: Bool?
    var isGreetingReply = false
    var isFeedbackDisabled = false
    let onShowContext: () -> Void
    let onFeedback: (Bool) -> Void

    @State private var saveKind: RecordKind?
    @StateObject private var textToSpeech = TextToSpeechService.shared

    var body: some View {
        if message.isDetachedFromStore {
            EmptyView()
        } else if message.isUser {
            bubbleContent
        } else {
            bubbleContent
                .contextMenu {
                    Button("Save as output", systemImage: "doc.badge.plus") { saveKind = .output }
                    Button("Review as memory", systemImage: "brain") { saveKind = .memory }
                    Button("Create a task", systemImage: "checklist") { saveKind = .task }
                }
                .sheet(item: $saveKind) { kind in
                    RecordEditorView(
                        kind: kind, title: String(message.content.prefix(60)), content: message.content,
                        references: AssistantStore.references(for: message))
                }
        }
    }

    private var bubbleContent: some View {
        HStack(alignment: .top) {
            if message.isUser {
                Spacer(minLength: 60)
            }

            VStack(alignment: message.isUser ? .trailing : .leading, spacing: 8) {
                if message.isUser {
                    ForEach(AssistantStore.references(for: message), id: \.documentId) { attachment in
                        Label(attachment.title, systemImage: "paperclip").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Group {
                    if message.isAssistant {
                        ChatMarkdown(content: isGreetingReply ? ConversationRouter.greetingDisplayText(message.content) : message.content)
                    } else {
                        Text(message.content)
                    }
                }
                    .padding(12)
                    .background(message.isUser ? palette.fill : Color(.systemGray6))
                    .foregroundStyle(message.isUser ? .white : .primary)
                    .clipShape(RoundedRectangle(cornerRadius: 16))

                if message.isAssistant {
                    HStack(spacing: 12) {
                        // Speaker button for AI responses
                        Button {
                            if textToSpeech.isSpeaking {
                                textToSpeech.stop()
                            } else {
                                textToSpeech.speak(message.content)
                            }
                        } label: {
                            Image(systemName: textToSpeech.isSpeaking ? "speaker.wave.3.fill" : "speaker.wave.2")
                                .font(.caption)
                        }
                        .foregroundStyle(textToSpeech.isSpeaking ? palette.accent : .secondary)

                        if message.contextSnippets?.isEmpty == false {
                            Button {
                                onShowContext()
                            } label: {
                                Label("View Sources", systemImage: "doc.text.magnifyingglass")
                                    .font(.caption)
                            }
                            .buttonStyle(.bordered)
                            .buttonBorderShape(.capsule)
                        }

                        HStack(spacing: 4) {
                            Button {
                                onFeedback(true)
                            } label: {
                                Image(
                                    systemName: isHelpful == true ? "hand.thumbsup.fill" : "hand.thumbsup"
                                )
                                .font(.caption)
                                .padding(6)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Helpful reply")
                            .foregroundStyle(isHelpful == true ? .green : .secondary)
                            .disabled(isFeedbackDisabled)

                            if message.isReminderReply != true {
                                Button {
                                    onFeedback(false)
                                } label: {
                                    Image(
                                        systemName: isHelpful == false
                                            ? "hand.thumbsdown.fill" : "hand.thumbsdown"
                                    )
                                    .font(.caption)
                                    .padding(6)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Adjust reply")
                                .foregroundStyle(isHelpful == false ? .red : .secondary)
                                .disabled(isFeedbackDisabled)
                            }
                        }
                    }
                }
            }

            if !message.isUser {
                Spacer(minLength: 60)
            }
        }
    }
}

struct TypingIndicator: View {
    var isActive = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 12, paused: reduceMotion || !isActive)) { timeline in
            HStack(spacing: 5) {
                ForEach(0..<3) { index in
                    let phase = timeline.date.timeIntervalSinceReferenceDate * 5 - Double(index) * 0.8
                    Circle().fill(.secondary.opacity(0.65)).frame(width: 7, height: 7)
                        .offset(y: reduceMotion || !isActive ? 0 : -max(0, sin(phase)) * 4)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
            .background(Color(.systemGray6), in: Capsule())
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Fibo is typing")
    }
}

// Native Markdown views keep model output local: no HTML, scripts, or remote images.
enum ChatMarkdownParser {
    enum Style: Equatable { case paragraph, heading(Int), list(String), quote, code }
    struct Block: Equatable {
        let text: String
        let style: Style
        let language: String?

        init(text: String, style: Style, language: String? = nil) {
            self.text = text
            self.style = style
            self.language = language
        }
    }

    static func inline(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible))) ?? AttributedString(text)
    }

    static func blocks(_ content: String) -> [Block] {
        var result: [Block] = []
        var paragraph: [String] = []
        var code: [String] = []
        var fence: String?
        var fenceLanguage: String?
        func flushParagraph() {
            if !paragraph.isEmpty {
                result.append(Block(text: paragraph.joined(separator: "\n"), style: .paragraph))
                paragraph = []
            }
        }
        for line in content.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let delimiter = fence {
                if trimmed.hasPrefix(delimiter), trimmed.dropFirst(delimiter.count).allSatisfy({ $0 == delimiter.first || $0.isWhitespace }) {
                    result.append(Block(text: code.joined(separator: "\n"), style: .code, language: fenceLanguage))
                    code = []; fence = nil; fenceLanguage = nil
                } else { code.append(line) }
                continue
            }
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                flushParagraph()
                let marker = trimmed.first!
                let delim = String(trimmed.prefix(while: { $0 == marker }))
                fence = delim
                let info = trimmed.dropFirst(delim.count).trimmingCharacters(in: .whitespaces)
                fenceLanguage = info.isEmpty ? nil : info.split(whereSeparator: \.isWhitespace).first.map(String.init)
            } else if trimmed.isEmpty {
                flushParagraph()
            } else {
                let hashes = trimmed.prefix(while: { $0 == "#" }).count
                if (1...6).contains(hashes), trimmed.dropFirst(hashes).first == " " {
                    flushParagraph()
                    result.append(Block(text: String(trimmed.dropFirst(hashes + 1)), style: .heading(hashes)))
                } else if trimmed.hasPrefix("> ") {
                    flushParagraph()
                    result.append(Block(text: String(trimmed.dropFirst(2)), style: .quote))
                } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ") || trimmed.hasPrefix("• ") {
                    flushParagraph()
                    result.append(Block(text: String(trimmed.dropFirst(2)), style: .list("•")))
                } else if let number = trimmed.range(of: #"^\d+[.)] "#, options: .regularExpression) {
                    flushParagraph()
                    result.append(Block(text: String(trimmed[number.upperBound...]),
                                        style: .list(String(trimmed[number]).trimmingCharacters(in: .whitespaces))))
                } else { paragraph.append(line) }
            }
        }
        flushParagraph()
        // A streaming reply may not have delivered its closing fence yet.
        if fence != nil { result.append(Block(text: code.joined(separator: "\n"), style: .code, language: fenceLanguage)) }
        return result
    }
}

struct ChatMarkdown: View {
    @Environment(\.fiboPalette) private var palette
    let content: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(ChatMarkdownParser.blocks(content).enumerated()), id: \.offset) { _, block in
                switch block.style {
                case .paragraph:
                    Text(ChatMarkdownParser.inline(block.text))
                case .heading(let level):
                    Text(ChatMarkdownParser.inline(block.text))
                        .font(level == 1 ? .title2 : (level == 2 ? .title3 : .headline))
                        .fontWeight(.semibold)
                        .accessibilityAddTraits(.isHeader)
                case .list(let marker):
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(marker)
                        Text(ChatMarkdownParser.inline(block.text))
                    }
                case .quote:
                    HStack(alignment: .top, spacing: 8) {
                        RoundedRectangle(cornerRadius: 2).fill(palette.accent.opacity(0.4)).frame(width: 3)
                        Text(ChatMarkdownParser.inline(block.text)).foregroundStyle(.secondary)
                    }.fixedSize(horizontal: false, vertical: true)
                case .code:
                    if let spec = ChatChartSpec.parse(language: block.language, body: block.text) {
                        ChatChartBlockView(spec: spec)
                    } else {
                        ScrollView(.horizontal) {
                            Text(verbatim: block.text)
                                .font(.system(.body, design: .monospaced))
                                .fixedSize(horizontal: true, vertical: false)
                                .padding(10)
                        }
                        .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
        }
        .textSelection(.enabled)
        .tint(palette.accent)
    }
}

struct ChatChartBlockView: View {
    @Environment(\.fiboPalette) private var palette
    let spec: ChatChartSpec

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title = spec.title {
                Text(title)
                    .font(.subheadline.weight(.semibold))
            }
            chartBody
                .frame(height: 190)
            if let unit = spec.unit {
                Text("Values in \(unit)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder
    private var chartBody: some View {
        switch spec.type {
        case .bar:
            Chart(Array(spec.points.enumerated()), id: \.offset) { _, point in
                BarMark(
                    x: .value("Label", point.label),
                    y: .value("Value", point.value)
                )
                .foregroundStyle(palette.accent)
                .cornerRadius(4)
            }
        case .line:
            Chart(Array(spec.points.enumerated()), id: \.offset) { _, point in
                LineMark(
                    x: .value("Label", point.label),
                    y: .value("Value", point.value)
                )
                .foregroundStyle(palette.accent)
                .interpolationMethod(.catmullRom)
                PointMark(
                    x: .value("Label", point.label),
                    y: .value("Value", point.value)
                )
                .foregroundStyle(palette.accent)
            }
        case .pie:
            Chart(Array(spec.points.enumerated()), id: \.offset) { _, point in
                SectorMark(
                    angle: .value("Value", max(0, point.value)),
                    innerRadius: .ratio(0.5),
                    angularInset: 1.5
                )
                .foregroundStyle(by: .value("Label", point.label))
            }
            .chartLegend(position: .bottom, spacing: 8)
        }
    }
}

// MARK: - Suggested Question Card
struct SuggestedQuestionCard: View {
    @Environment(\.fiboPalette) private var palette
    let question: SuggestedQuestion
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: question.icon)
                    .font(.title3)
                    .foregroundStyle(palette.accent)

                Text(question.question)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .background(Color(.systemGray6))
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
    }
}

// MARK: - Context View
struct ContextView: View {
    @Environment(\.fiboPalette) private var palette
    @Environment(\.dismiss) private var dismiss
    let contexts: [ChatContext]

    var body: some View {
        NavigationStack {
            Group {
                if contexts.isEmpty {
                    VStack(spacing: 16) {
                        Image(systemName: "doc.questionmark")
                            .font(.system(size: 50))
                            .foregroundStyle(.secondary)
                        Text("No sources available")
                            .font(.headline)
                            .foregroundStyle(.secondary)
                        Text("The AI generated this response without retrieving specific documents.")
                            .font(.subheadline)
                            .foregroundStyle(.tertiary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        ForEach(Array(contexts.enumerated()), id: \.offset) { index, context in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Image(systemName: iconForType(context.documentType))
                                        .foregroundStyle(palette.accent)
                                    Text(context.title.isEmpty ? "Untitled" : context.title)
                                        .font(.headline)
                                        .lineLimit(2)
                                    Spacer()
                                    Text("[\(index + 1)]")
                                        .font(.caption)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(palette.accent.opacity(0.2))
                                        .cornerRadius(8)
                                }

                                if !["gmail", "drive_live"].contains(context.documentType) {
                                    NavigationLink("Read saved original") { SourceDetailView(reference: context) }
                                }
                                if !context.snippet.isEmpty {
                                    Text(context.snippet)
                                        .font(.body)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(4)
                                }

                                HStack {
                                    Label(context.documentType == "drive_live" ? "Google Drive" : context.documentType.capitalized, systemImage: "tag")
                                        .font(.caption)
                                        .foregroundStyle(.tertiary)

                                    if let date = context.date {
                                        Spacer()
                                        Text(date, style: .date)
                                            .font(.caption)
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
            .navigationTitle("Sources (\(contexts.count))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
        }
    }

    private func iconForType(_ type: String) -> String {
        switch type.lowercased() {
        case "email", "gmail": return "envelope"
        case "journal": return "book"
        case "profile": return "person"
        default: return "doc.text"
        }
    }
}

#Preview {
    ChatView()
        .modelContainer(for: [ChatMessage.self, Conversation.self], inMemory: true)
}
