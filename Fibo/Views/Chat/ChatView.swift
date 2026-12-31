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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.fiboPalette) private var palette
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var appState: AppState
    @AppStorage("localModelPath") private var selectedModelPath = ""
    @AppStorage(PrivacyPolicy.strictLocalKey) private var strictLocalMode = PrivacyPolicy.strictLocalDefault
    @AppStorage(LLMService.thinkingModeValueKey) private var thinkingModeRaw = LLMService.ThinkingMode.auto.rawValue

    private var thinkingMode: LLMService.ThinkingMode {
        LLMService.ThinkingMode(rawValue: thinkingModeRaw) ?? LLMService.thinkingMode
    }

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
    @State private var streamModel = StreamingReplyModel()
    @State private var hasStreamingTokens = false
    #if DEBUG && targetEnvironment(simulator)
    @State private var startedStreamingTest = false
    #endif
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
    @State private var sideChats: [Conversation] = []
    @State private var showingChatDrawer = false
    @State private var showingNewSideChatAlert = false
    @State private var newSideChatTitle = ""
    @State private var renameTargetChat: Conversation?
    @State private var renameChatTitle = ""
    @State private var deleteTargetChat: Conversation?

    private var isViewingSideChat: Bool {
        currentConversation?.isMainChat == false
    }
    @State private var companionFeedback: FiboCompanionState?
    @State private var companionFeedbackTask: Task<Void, Never>?
    @State private var feedbackTargetMessage: ChatMessage?
    @State private var feedbackPreviousHelpful: (id: UUID, wasHelpful: Bool?)?
    @State private var replyingTo: ChatMessage?
    @State private var deleteMessageTarget: ChatMessage?
    @State private var scrollTargetMessageID: UUID?

    private var companionState: FiboCompanionState {
        FiboCompanionState.resolve(
            listening: speechRecognition.isRecording,
            searching: isSearchingWeb,
            reading: isImportingAttachments || isReadingSources,
            thinking: isStartingVoiceInput || (isLoading && !hasStreamingTokens),
            replying: isLoading && hasStreamingTokens,
            speaking: textToSpeech.isSpeaking,
            saving: actions.activity == .saving,
            waiting: actions.activity == .waiting,
            feedback: companionFeedback,
            modelReady: ragService.isReady)
    }

    var body: some View {
        NavigationStack {
            chatWithSideChatAlerts
                .blur(radius: showingChatDrawer ? 6 : 0)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: showingChatDrawer)
                .overlay { sideChatDrawerOverlay }
        }
    }

    private var chatWithSideChatAlerts: some View {
        chatWithPresentations
            .alert("New side chat", isPresented: $showingNewSideChatAlert) {
                TextField("Topic (optional)", text: $newSideChatTitle)
                Button("Create") {
                    createAndOpenSideChat(title: newSideChatTitle)
                    newSideChatTitle = ""
                }
                Button("Cancel", role: .cancel) {
                    newSideChatTitle = ""
                }
            } message: {
                Text("Organize a focused discussion. Fibo keeps memories, tasks, and context connected across all chats.")
            }
            .alert(
                "Rename side chat",
                isPresented: Binding(
                    get: { renameTargetChat != nil },
                    set: { if !$0 { renameTargetChat = nil } }
                )
            ) {
                TextField("Side chat title", text: $renameChatTitle)
                Button("Save") {
                    if let target = renameTargetChat {
                        renameSideChat(target, to: renameChatTitle)
                    }
                    renameTargetChat = nil
                }
                Button("Cancel", role: .cancel) {
                    renameTargetChat = nil
                }
            }
            .confirmationDialog(
                "Delete side chat?",
                isPresented: Binding(
                    get: { deleteTargetChat != nil },
                    set: { if !$0 { deleteTargetChat = nil } }
                ),
                titleVisibility: .visible
            ) {
                if let target = deleteTargetChat {
                    Button("Delete \"\(target.title)\"", role: .destructive) {
                        deleteSideChat(target)
                        deleteTargetChat = nil
                    }
                }
                Button("Cancel", role: .cancel) {
                    deleteTargetChat = nil
                }
            } message: {
                Text("This removes messages in this side chat only. Your Main chat, memories, tasks, and files stay intact.")
            }
    }

    @ViewBuilder
    private var sideChatDrawerOverlay: some View {
        if showingChatDrawer {
            ZStack(alignment: .leading) {
                Color.black.opacity(0.48)
                    .ignoresSafeArea()
                    .onTapGesture {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
                            showingChatDrawer = false
                        }
                    }

                SideChatDrawerView(
                    sideChats: sideChats,
                    activeConversationID: currentConversation?.id,
                    isMainActive: !isViewingSideChat,
                    onSelectMain: {
                        openMainChat()
                    },
                    onSelectSideChat: { chat in
                        openSideChat(chat)
                    },
                    onNewSideChat: {
                        newSideChatTitle = ""
                        showingNewSideChatAlert = true
                    },
                    onRenameSideChat: { chat in
                        renameChatTitle = chat.title
                        renameTargetChat = chat
                    },
                    onDeleteSideChat: { chat in
                        deleteTargetChat = chat
                    },
                    onClose: {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
                            showingChatDrawer = false
                        }
                    }
                )
                .frame(maxWidth: 300)
                .frame(maxHeight: .infinity)
                .transition(.move(edge: .leading).combined(with: .opacity))
            }
            .zIndex(20)
        }
    }

    private var chatWithPresentations: some View {
        chatWithLifecycle
            .sheet(isPresented: $showingSettings) {
                SettingsView()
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
                importSelectedPhotos(items)
            }
            .alert("Fibo", isPresented: Binding(
                get: { actionNotice != nil }, set: { if !$0 { actionNotice = nil } }
            )) { Button("OK") { actionNotice = nil } } message: { Text(actionNotice ?? "") }
            .alert("Delete message?", isPresented: Binding(
                get: { deleteMessageTarget != nil },
                set: { if !$0 { deleteMessageTarget = nil } }
            )) {
                Button("Delete", role: .destructive) {
                    if let target = deleteMessageTarget {
                        deleteMessage(target)
                    }
                    deleteMessageTarget = nil
                }
                Button("Cancel", role: .cancel) {
                    deleteMessageTarget = nil
                }
            } message: {
                Text("This permanently removes the message from this chat.")
            }
            .confirmationDialog(
                "What should Fibo adjust?",
                isPresented: Binding(
                    get: { feedbackTargetMessage != nil },
                    set: { if !$0 { dismissFeedbackDialogRestoringIfCancelled() } }
                ),
                titleVisibility: .visible
            ) {
                feedbackDialogButtons
            } message: {
                if let target = feedbackTargetMessage, isReminderRequest(for: target) {
                    Text("Retrying reviews the reminder without scheduling it.")
                } else {
                    Text("Choosing a style option saves a local response preference in Memories and regenerates this reply.")
                }
            }
    }

    private var chatWithLifecycle: some View {
        chatContent
            .navigationTitle("Fibo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: showingChatDrawer)
            .onAppear { isChatVisible = true; ragService.refreshReadiness(); restoreConversation(); consumePendingChatPrompt() }
            .onChange(of: appState.pendingChatPrompt) { _, _ in
                consumePendingChatPrompt()
            }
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
                handleRecallInvalidated()
            }
            .onAppear {
                #if DEBUG && targetEnvironment(simulator)
                if !startedStreamingTest && ProcessInfo.processInfo.arguments.contains("--test-stop-generation") {
                    startedStreamingTest = true
                    Task { @MainActor in
                        inputText = "Hi"
                        sendMessage()
                    }
                }
                #endif
            }
            .onChange(of: speechRecognition.recognizedText) { _, newText in
                if let prefix = voiceDraftPrefix, !newText.isEmpty {
                    inputText = prefix + newText
                }
            }
    }

    private var canSendCurrentInput: Bool {
        !((inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && attachments.isEmpty)
            || isLoading || followUpGeneration != nil || isImportingAttachments
            || !(ragService.isReady || actions.handlesLocalReminder(inputText)
                || WebSearchService.SearchCommand(inputText) != nil
                || (ConversationRouter.currentOffice(in: inputText) != nil
                    && attachments.isEmpty && !PrivateSourceAgent.mentionsConnector(inputText))
                || GmailReadRequest(inputText, previous: lastUserMessage)?.canAnswerWithoutModel == true
                || ConversationRouter.isWakeScheduleQuestion(inputText)
                || ConversationRouter.isDayPlanRequest(inputText)
                || ConversationRouter.directReply(for: inputText) != nil))
    }

    private var chatContent: some View {
        ZStack {
            if messages.isEmpty {
                emptyStateView
            } else {
                messageListView
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(chatBackground)
        .simultaneousGesture(TapGesture().onEnded { showNavigation() })
        .overlay(alignment: .top) { topHeaderOverlay }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            floatingBottomDock
                .opacity(showingChatDrawer ? 0 : 1)
                .allowsHitTesting(!showingChatDrawer)
        }
    }

    @ViewBuilder
    private var feedbackDialogButtons: some View {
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
    }

    private func showNavigation() {
        isInputFocused = false
        isMacInputFocused = false
    }

    private func handleRecallInvalidated() {
        responseTask?.cancel()
        voiceDraftPrefix = nil
        speechRecognition.stopRecording(finalize: false)
        actions.reset()
        attachments = []
        currentConversation = nil
        sideChats = []
        showingChatDrawer = false
        messages = []
        streamModel.reset()
        hasStreamingTokens = false
        replyingTo = nil
        deleteMessageTarget = nil
        sourcePresentation = nil
        nativeActionPresentation = nil
        isLoading = false
        isReadingSources = false
        isSearchingWeb = false
        showNavigation()
    }

    private func importSelectedPhotos(_ items: [PhotosPickerItem]) {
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

    private var chatBackground: some View {
        ZStack {
            Color(uiColor: .systemGroupedBackground)
            RadialGradient(
                colors: [palette.accent.opacity(0.11), .clear],
                center: .topLeading,
                startRadius: 20,
                endRadius: 420
            )
            RadialGradient(
                colors: [palette.accent.opacity(0.08), .clear],
                center: .bottomTrailing,
                startRadius: 10,
                endRadius: 380
            )
        }
        .ignoresSafeArea()
    }

    private var topHeaderOverlay: some View {
        ZStack {
            if !messages.isEmpty || isViewingSideChat {
                chatHeader.frame(maxWidth: .infinity)
            }
            HStack {
                sidebarButton
                Spacer()
                settingsButton
            }
        }
        .background(.clear)
    }

    private var sidebarButton: some View {
        Button {
            showNavigation()
            refreshSideChats()
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
                showingChatDrawer.toggle()
            }
        } label: {
            Image(systemName: "sidebar.left")
                .font(.body.weight(.medium))
                .foregroundStyle(.secondary)
                .frame(width: 36, height: 36)
                .modifier(FluidGlassModifier(shape: Circle()))
        }
        .accessibilityLabel("Chats")
        .accessibilityHint("Open Main chat and side chats")
        .accessibilityIdentifier("ChatSidebarButton")
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var floatingBottomDock: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let draftConflict = ConflictRadarService.checkDraft(
                inputText,
                activeConversationID: currentConversation?.id,
                in: modelContext
            ) {
                HStack(spacing: 8) {
                    Image(systemName: draftConflict.icon)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(draftConflict.title)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(draftConflict.detail)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .modifier(FluidGlassModifier(shape: RoundedRectangle(cornerRadius: 16)))
                .padding(.horizontal, 12)
            }
            if !ragService.isReady {
                modelStatusBanner
            }
            inputBarView
        }
        .frame(maxWidth: .infinity)
    }

    private var settingsButton: some View {
        Button {
            showingSettings = true
        } label: {
            Image(systemName: "gearshape")
                .font(.body.weight(.medium))
                .foregroundStyle(.secondary)
                .frame(width: 36, height: 36)
                .background(.regularMaterial, in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Settings")
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    // The capsule has its own row; the surrounding space remains transparent.
    private var chatHeader: some View {
        HStack(spacing: 8) {
            if isViewingSideChat {
                Image(systemName: "bubble.left.and.bubble.right.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accent)
                Text(currentConversation?.title ?? ContinuousChatStore.defaultSideChatTitle)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("FiboChatTitle")
            } else {
                FiboCompanion(state: companionState, isActive: isChatVisible && scenePhase == .active)
                Text("Fibo")
                    .font(.subheadline.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("FiboChatTitle")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .frame(maxWidth: 230)
        .modifier(FluidGlassModifier(shape: Capsule()))
        .padding(.vertical, 10)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("FiboChatHeader")
    }

    // MARK: - Empty State
    private var emptyStateView: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 26) {
                Spacer(minLength: isViewingSideChat ? 76 : 28)

                if isViewingSideChat {
                    VStack(spacing: 14) {
                        ZStack {
                            Circle()
                                .fill(palette.accent.opacity(0.14))
                                .frame(width: 72, height: 72)
                            Image(systemName: "bubble.left.and.bubble.right")
                                .font(.system(size: 28, weight: .medium))
                                .foregroundStyle(palette.accent)
                        }

                        Text(currentConversation?.title ?? ContinuousChatStore.defaultSideChatTitle)
                            .font(.title2.weight(.bold))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 28)

                        Text("Focused discussion managed by the same Fibo assistant. Memories, tasks, and key context stay shared with Main chat.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 36)

                        Button {
                            openMainChat()
                        } label: {
                            Label("Back to Main chat", systemImage: "arrow.uturn.backward")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(palette.accent)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(palette.accent.opacity(0.11), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 4)
                    }
                    Spacer(minLength: 80)
                } else {
                    FiboCompanion(
                        state: companionState,
                        isActive: isChatVisible && scenePhase == .active,
                        diameter: 88)

                    VStack(spacing: 8) {
                        Text("Your Personal AI")
                            .font(.title2.weight(.bold))

                        Text(
                            "Ask anything, summarize emails or files, save memories, or plan your day. Review and confirm changes right here in chat."
                        )
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 36)
                    }

                    // Suggested Questions
                    VStack(alignment: .leading, spacing: 12) {
                        Text("TRY ASKING")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 4)

                        LazyVGrid(
                            columns: [
                                GridItem(.flexible()),
                                GridItem(.flexible()),
                            ], spacing: 10
                        ) {
                            ForEach(SuggestedQuestion.defaults.prefix(6)) { question in
                                SuggestedQuestionCard(question: question) {
                                    inputText = question.question
                                    sendMessage()
                                }
                            }
                        }
                    }
                    .frame(maxWidth: 520)
                    .padding(.horizontal, 20)

                    Spacer(minLength: 80)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .contentMargins(.top, 16, for: .scrollContent)
        .modifier(ChatNavigationScroll(onScroll: updateNavigation))
        .accessibilityIdentifier("ChatContent")
        .clipped()
    }

    // MARK: - Message List
    private var messageListView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                // Use VStack instead of LazyVStack so `.defaultScrollAnchor(.bottom)` + `scrollTo`
                // never miscalculate height and leave the chat viewport blank while loading on iOS/Mac.
                VStack(spacing: 16) {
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
                            },
                            onReply: {
                                startReply(to: message)
                            },
                            onDelete: {
                                deleteMessageTarget = message
                            },
                            onJumpToReplySource: { sourceID in
                                scrollTargetMessageID = sourceID
                            }
                        )
                        .id(message.id)
                    }

                    if !isLoading, let last = messages.last(where: { !$0.isDetachedFromStore }), last.isAssistant {
                        followUpOptions(for: last)
                            .id("followUpOptions")
                    }

                    StreamingReplySection(
                        model: streamModel,
                        isLoading: isLoading,
                        isIndicatorActive: isChatVisible && scenePhase == .active,
                        onHeightChange: {
                            proxy.scrollTo("chatBottom", anchor: .bottom)
                        }
                    )

                    Color.clear
                        .frame(height: 1)
                        .id("chatBottom")
                }
                .padding()
                .frame(maxWidth: .infinity)
            }
            .accessibilityIdentifier("ChatContent")
            .scrollDismissesKeyboard(.interactively)
            .modifier(ChatNavigationScroll(onScroll: updateNavigation))
            .contentMargins(.top, 70, for: .scrollContent)
            .contentMargins(.bottom, 12, for: .scrollContent)
            .defaultScrollAnchor(.bottom)
            .onAppear { scrollToLatestReply(using: proxy, animated: false) }
            .onChange(of: messages.count) { _, _ in
                Task { @MainActor in
                    await Task.yield()
                    scrollToLatestReply(using: proxy, animated: false)
                }
            }
            .onChange(of: isLoading) { _, _ in
                Task { @MainActor in
                    await Task.yield()
                    scrollToLatestReply(using: proxy, animated: false)
                }
            }
            .onChange(of: scrollTargetMessageID) { _, targetID in
                guard let targetID else { return }
                withAnimation(.easeInOut(duration: 0.25)) {
                    proxy.scrollTo(targetID, anchor: .center)
                }
                scrollTargetMessageID = nil
            }
        }
    }

    private func updateNavigation(towardLatest: Bool) {
        _ = towardLatest
    }

    private func scrollToLatestReply(using proxy: ScrollViewProxy, animated: Bool = false) {
        guard !messages.isEmpty || isLoading || hasStreamingTokens || !streamModel.blocks.isEmpty else { return }
        if animated {
            withAnimation(.easeOut(duration: 0.18)) {
                proxy.scrollTo("chatBottom", anchor: .bottom)
            }
        } else {
            proxy.scrollTo("chatBottom", anchor: .bottom)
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
        if reply.content == ReminderTiming.expiredReply
            || reply.content.contains("What future date and time should I use?")
            || reply.content.contains("What should I remind you about")
            || reply.content.contains("I couldn't safely work out that action") {
            return true
        }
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
        let isPublicWebReply = reply.content.contains("\n\n**Web sources**\n")
        let suggestions = await AssistantOrchestrator.suggestFollowUps(
            question: question, answer: answer, modelPath: modelPath, recent: recent,
            canRetry: canRetryConnectorReply(reply),
            isPublicWebReply: isPublicWebReply)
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
            let isPublicWeb = message.content.contains("\n\n**Web sources**\n")
            let answer = message.content.components(separatedBy: "\n\n**Web sources**\n").first ?? message.content
            suggestions = FollowUpAgent.displayActions(
                saved: message.suggestedFollowUps,
                question: previousUserPrompt(before: message) ?? "",
                answer: answer,
                canRetry: canRetryConnectorReply(message),
                isPublicWebReply: isPublicWeb)
        }

        let header: String? = {
            if starters != nil { return "Try asking" }
            if actionReplies == nil && suggestions.contains(where: \.isAction) { return nil }
            return "Suggested next steps"
        }()

        return VStack(alignment: .leading, spacing: 8) {
            if skipsSuggestedFollowUps(message) {
                EmptyView()
            } else if !suggestions.isEmpty {
                if let header {
                    Text(header).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                }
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
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.accent)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(palette.accent.opacity(0.11), in: Capsule())
                            .overlay(Capsule().strokeBorder(palette.accent.opacity(0.16), lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("ChatFollowUp-\(suggestion.label)")
                }
                .disabled(isImportingAttachments || speechRecognition.isRecording)
            } else if !ragService.isReady {
                Button {
                    showingSettings = true
                } label: {
                    Label("Set up on-device AI", systemImage: "gearshape")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(palette.accent.opacity(0.11), in: Capsule())
                        .overlay(Capsule().strokeBorder(palette.accent.opacity(0.16), lineWidth: 0.5))
                }
                .buttonStyle(.plain)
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
        VStack(spacing: 6) {
            if isImportingAttachments {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Reading attachments on this device…")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.primary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
                .padding(.horizontal, 12)
            }
            if !attachments.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(attachments) { document in
                                HStack(spacing: 6) {
                                    Label(document.name, systemImage: document.iconName).lineLimit(1)
                                    Button { attachments.removeAll { $0.fileId == document.fileId } } label: {
                                        Image(systemName: "xmark.circle.fill")
                                    }
                                    .accessibilityLabel("Remove attachment \(document.name)")
                                }
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.accent)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Color(uiColor: .secondarySystemGroupedBackground), in: Capsule())
                                .overlay(Capsule().strokeBorder(palette.accent.opacity(0.28), lineWidth: 0.8))
                            }
                        }
                    }
                    Text("Files stay attached until removed and are saved in Library. Photos use on-device visual tags and text recognition; long files use excerpts.")
                        .font(.caption2)
                        .foregroundStyle(.primary.opacity(0.75))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.6))
                .shadow(color: .black.opacity(0.08), radius: 8, x: 0, y: 2)
                .padding(.horizontal, 12)
            }
            if let target = replyingTo, !target.isDetachedFromStore {
                let ctx = target.replyContext
                HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(palette.accent)
                        .frame(width: 3, height: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Replying to \(ctx.speakerLabel)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accent)
                        Text(ctx.snippet)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Button {
                        replyingTo = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Cancel reply")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(palette.accent.opacity(0.22), lineWidth: 0.6))
                .padding(.horizontal, 12)
            }
            if speechRecognition.isRecording {
                Text("Listening · \(inputText.count) characters kept in your draft")
                    .font(.caption.weight(.medium)).foregroundStyle(palette.accent).padding(.vertical, 2)
            }

            HStack(alignment: .bottom, spacing: 6) {
                Menu {
                    Button("Choose files", systemImage: "folder") { showingFileImporter = true }
                        .disabled(attachments.count >= 4)
                    Button("Photo Library", systemImage: "photo") { showingPhotoPicker = true }
                        .disabled(attachments.count >= 4)
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(palette.accent)
                        .frame(width: 34, height: 34)
                        .background(palette.accent.opacity(0.10), in: Circle())
                }
                .accessibilityLabel("Attach files")
                .disabled(isLoading || isImportingAttachments)

                // Microphone button for voice input
                Button {
                    toggleVoiceInput()
                } label: {
                    Image(systemName: speechRecognition.isRecording ? "mic.fill" : "mic")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(speechRecognition.isRecording ? .red : palette.accent)
                        .frame(width: 34, height: 34)
                        .background(
                            speechRecognition.isRecording ? Color.red.opacity(0.12) : palette.accent.opacity(0.10),
                            in: Circle()
                        )
                }
                .accessibilityLabel(speechRecognition.isRecording ? "Stop dictation" : "Start dictation")
                .accessibilityValue(speechRecognition.isRecording ? "Recording" : "Not recording")
                .disabled(isLoading || !ragService.isReady || isStartingVoiceInput)

                // Thinking mode menu: pick Auto, On, or Off directly with clear icons and labels.
                Menu {
                    ForEach(LLMService.ThinkingMode.allCases) { mode in
                        Button {
                            thinkingModeRaw = mode.rawValue
                            LLMService.thinkingMode = mode
                        } label: {
                            Label {
                                Text("\(mode.title) — \(mode.subtitle)")
                            } icon: {
                                Image(systemName: thinkingMode == mode ? "checkmark" : mode.icon)
                            }
                        }
                    }
                } label: {
                    Image(systemName: thinkingMode.icon)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(
                            thinkingMode == .on ? .white : (thinkingMode == .auto ? palette.accent : .secondary)
                        )
                        .frame(width: 34, height: 34)
                        .background(
                            thinkingMode == .on
                                ? palette.fill
                                : (thinkingMode == .auto ? palette.accent.opacity(0.14) : Color.primary.opacity(0.06)),
                            in: Circle()
                        )
                }
                .accessibilityIdentifier("ChatThinkingToggle")
                .accessibilityLabel("Thinking mode")
                .accessibilityValue(thinkingMode.title)
                .help("Thinking mode: \(thinkingMode.title) — \(thinkingMode.subtitle)")
                .disabled(isLoading)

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
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color(uiColor: .tertiarySystemBackground).opacity(0.45), in: RoundedRectangle(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Color.white.opacity(0.35), lineWidth: 0.6))

                if (isLoading && activeResponseRunID != nil && actions.activity != .saving) || followUpGeneration != nil {
                    Button(action: stopGeneration) {
                        Image(systemName: "stop.circle.fill")
                            .font(.system(size: 34))
                            .foregroundStyle(palette.accent)
                            .frame(width: 36, height: 36)
                    }
                    .accessibilityLabel("Stop generating")
                } else {
                    let canSend = canSendCurrentInput
                    Button {
                        sendMessage()
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background(canSend ? palette.fill : Color.secondary.opacity(0.35), in: Circle())
                    }
                    .accessibilityLabel("Send message")
                    .disabled(!canSend)
                }
            }
            .padding(8)
            .modifier(FluidGlassModifier(shape: RoundedRectangle(cornerRadius: 26)))
            .padding(.horizontal, 12)
            .padding(.bottom, 6)
            .padding(.top, 4)
        }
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
            streamModel.reset()
            hasStreamingTokens = false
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
        let activeReplyContext: ChatReplyContext? = suggestion == nil
            ? replyingTo.flatMap { $0.isDetachedFromStore ? nil : $0.replyContext }
            : nil
        if suggestion == nil {
            inputText = ""
            replyingTo = nil
        }
        showNavigation()

        // Conversation history (prior turns) before we append the new message.
        let activeConversation = currentConversation!
        if !activeConversation.isMainChat,
           messages.isEmpty,
           activeConversation.title == ContinuousChatStore.defaultSideChatTitle {
            activeConversation.title = ContinuousChatStore.suggestedTitle(from: userMessage)
        }
        let conversationSummary = ConversationMemoryAgent.summary(for: activeConversation, before: messages[...])
        let otherChatsContext = (try? ContinuousChatStore.crossChatContext(
            excluding: activeConversation, for: userMessage, in: modelContext))
        let history = ConversationMemoryAgent.history(for: userMessage, before: messages[...])

        // Add user message
        let userChatMessage = ChatMessage(
            content: userMessage,
            role: MessageRole.user.rawValue,
            conversationId: activeConversation.id,
            replyToMessageID: activeReplyContext?.messageID,
            replyToRole: activeReplyContext?.role,
            replyToSnippet: activeReplyContext?.snippet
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
        let conversationID = activeConversation.id
        refreshSideChats()
        streamAssistantReply(
            for: userMessage,
            conversationID: conversationID,
            history: history,
            attachmentIDs: sentAttachments.map(\.fileId),
            isLocalReminder: isLocalReminder,
            answersPreviousReply: answersPreviousReply,
            conversationSummary: conversationSummary,
            otherChatsContext: otherChatsContext,
            actionContext: actionContext,
            replyContext: activeReplyContext)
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
        otherChatsContext: String? = nil,
        actionContext: ActionSourceContext? = nil,
        replyContext: ChatReplyContext? = nil,
        replacing targetMessage: ChatMessage? = nil,
        insertIndex: Int? = nil
    ) {
        // Stream the assistant response.
        isLoading = true
        streamModel.reset()
        hasStreamingTokens = false

        let recallRevision = AssistantStore.recallRevision
        followUpGeneration = nil
        responseTask?.cancel()
        let runID = UUID()
        activeResponseRunID = runID
        responseTask = Task {
            defer {
                if activeResponseRunID == runID {
                    streamModel.reset()
                    hasStreamingTokens = false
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
            do {
                try Task.checkCancellation()
                #if DEBUG && targetEnvironment(simulator)
                if ProcessInfo.processInfo.arguments.contains("--test-stop-generation"), userMessage == "Hi" {
                    streamModel.setPreviewBlocks(ChatMarkdownParser.blocks("### Live preview\n\n**Partial test response**"))
                    hasStreamingTokens = true
                    try await Task.sleep(for: .seconds(15))
                }
                #endif
                let orchestrator = AssistantOrchestrator(rag: ragService, actions: actions, context: modelContext)
                let outcome = try await orchestrator.respond(
                    to: userMessage, history: history, attachmentIDs: attachmentIDs,
                    isLocalReminder: isLocalReminder, styleAdjustment: styleAdjustment,
                    allowChatActions: allowChatActions, answersPreviousReply: answersPreviousReply,
                    conversationSummary: conversationSummary,
                    otherChatsContext: otherChatsContext,
                    actionContext: actionContext,
                    replyContext: replyContext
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
                        streamModel.enqueue(delta) {
                            if activeResponseRunID == runID && !hasStreamingTokens {
                                hasStreamingTokens = true
                            }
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

            streamModel.reset()
            hasStreamingTokens = false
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
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.orange.opacity(0.14))
                    .frame(width: 34, height: 34)
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.orange)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(readinessTitle).font(.subheadline.weight(.semibold))
                Text(notReadyMessage).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                if ragService.localModelAssessment != .notSelected && ragService.localModelAssessment != .available {
                    Button("Retry model check") { ragService.refreshReadiness() }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.accent)
                }
            }
            Spacer()
        }
        .padding(12)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.orange.opacity(0.25), lineWidth: 0.75))
        .shadow(color: .black.opacity(0.03), radius: 3, y: 1)
        .padding(.horizontal, 12)
        .padding(.bottom, 4)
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
        refreshSideChats()
        guard currentConversation == nil, !isLoading else { return }
        do {
            let restored = try ContinuousChatStore.resume(in: modelContext)
            applyConversation(restored.0, messages: restored.1)
        } catch {
            reportCompanionError("I couldn't open your saved chat. Please try again.")
        }
    }

    private func refreshSideChats() {
        sideChats = (try? ContinuousChatStore.sideChats(in: modelContext)) ?? []
    }

    private func applyConversation(_ conversation: Conversation, messages loaded: [ChatMessage]) {
        currentConversation = conversation
        messages = loaded
        let ids = conversation.activeAttachmentIDs ?? loaded.last(where: { $0.isUser }).map { AssistantStore.references(for: $0).map(\.documentId) } ?? []
        let documents = (try? modelContext.fetch(FetchDescriptor<DriveDocument>())) ?? []
        let excluded = AssistantStore.excludedIDs(in: modelContext)
        attachments = Array(ids.prefix(4)).compactMap { id in documents.first { $0.fileId == id && !excluded.contains(id) } }
    }

    private func switchToConversation(_ target: Conversation, messages loaded: [ChatMessage]) {
        if isLoading || followUpGeneration != nil {
            stopGeneration()
        }
        voiceDraftPrefix = nil
        speechRecognition.stopRecording(finalize: false)
        actions.reset()
        streamModel.reset()
        hasStreamingTokens = false
        replyingTo = nil
        deleteMessageTarget = nil
        sourcePresentation = nil
        nativeActionPresentation = nil
        applyConversation(target, messages: loaded)
        refreshSideChats()
        showNavigation()
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
            showingChatDrawer = false
        }
    }

    private func openMainChat() {
        do {
            let restored = try ContinuousChatStore.resume(in: modelContext)
            switchToConversation(restored.0, messages: restored.1)
        } catch {
            reportCompanionError("I couldn't open Main chat. Please try again.")
        }
    }

    private func openSideChat(_ conversation: Conversation) {
        guard !conversation.isDeleted else {
            openMainChat()
            return
        }
        do {
            let loaded = try ContinuousChatStore.messages(for: conversation, in: modelContext)
            switchToConversation(conversation, messages: loaded)
        } catch {
            reportCompanionError("I couldn't open that side chat. Please try again.")
        }
    }

    private func consumePendingChatPrompt() {
        guard let prompt = appState.pendingChatPrompt?.trimmingCharacters(in: .whitespacesAndNewlines),
              !prompt.isEmpty else { return }
        appState.pendingChatPrompt = nil
        inputText = prompt
        if isViewingSideChat {
            openMainChat()
        }
    }

    private func createAndOpenSideChat(title: String) {
        do {
            let created = try ContinuousChatStore.createSideChat(title: title, in: modelContext)
            ActionAuditStore.record(
                operation: .created,
                targetKind: "sideChat",
                targetID: created.id,
                title: created.title,
                detail: "Created side chat",
                sourceLabel: "Chats"
            )
            switchToConversation(created, messages: [])
        } catch {
            reportCompanionError("I couldn't create a side chat. Please try again.")
        }
    }

    private func renameSideChat(_ conversation: Conversation, to title: String) {
        do {
            try ContinuousChatStore.renameConversation(conversation, title: title, in: modelContext)
            refreshSideChats()
        } catch {
            reportCompanionError("I couldn't rename that side chat. Please try again.")
        }
    }

    private func deleteSideChat(_ conversation: Conversation) {
        let wasActive = currentConversation?.id == conversation.id
        do {
            try ContinuousChatStore.deleteSideChat(conversation, in: modelContext)
            refreshSideChats()
            if wasActive {
                openMainChat()
            }
        } catch {
            reportCompanionError("I couldn't delete that side chat. Please try again.")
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

    private func startReply(to message: ChatMessage) {
        guard !message.isDetachedFromStore else { return }
        replyingTo = message
        if ProcessInfo.processInfo.isiOSAppOnMac {
            isMacInputFocused = true
        } else {
            isInputFocused = true
        }
    }

    private func deleteMessage(_ target: ChatMessage) {
        guard !target.isDetachedFromStore else { return }
        if replyingTo?.id == target.id {
            replyingTo = nil
        }
        if followUpGeneration?.reply == target.id {
            followUpGeneration = nil
        }
        if let conversation = currentConversation, conversation.summaryThroughMessageID == target.id {
            conversation.summary = nil
            conversation.summaryThroughMessageID = nil
        }
        messages.removeAll { $0.id == target.id }
        modelContext.delete(target)
        currentConversation?.updatedAt = Date()
        try? modelContext.save()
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

    private func isDirectActionRequest(for assistantMessage: ChatMessage) -> Bool {
        guard let assistantIndex = messages.firstIndex(where: { $0.id == assistantMessage.id }),
              let userMessage = messages[..<assistantIndex].last(where: \.isUser) else { return false }
        return ChatActionSession.directRequest(userMessage.content) != nil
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
        if option == .tryAgain,
           assistantMessage.id == messages.last?.id,
           isDirectActionRequest(for: assistantMessage) {
            regenerateResponse(for: assistantMessage, adjustment: nil, retryingReminder: false, allowDirectActions: true)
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
        allowWhenAlreadyLoading: Bool = false, allowDirectActions: Bool = false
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
        let otherChatsContext = currentConversation.flatMap {
            try? ContinuousChatStore.crossChatContext(excluding: $0, for: userMessage, in: modelContext)
        }
        let history = ConversationMemoryAgent.history(for: userMessage, before: messages[..<userIndex])
        let conversationID = assistantMessage.conversationId
        messages.remove(at: assistantIndex)
        streamAssistantReply(
            for: userMessage,
            conversationID: conversationID,
            history: history,
            attachmentIDs: attachmentIDs,
            isLocalReminder: retryingReminder,
            styleAdjustment: adjustment,
            allowChatActions: retryingReminder || allowDirectActions,
            conversationSummary: conversationSummary,
            otherChatsContext: otherChatsContext,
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

// Mouse wheels can move the transcript without entering SwiftUI's interacting phase.
@available(iOS 18.0, *)
private struct MacNavigationScroll: UIGestureRecognizerRepresentable {
    let onScroll: (Bool) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            true
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        pan.allowedScrollTypesMask = .all
        pan.allowedTouchTypes = []
        pan.cancelsTouchesInView = false
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let delta = pan.translation(in: pan.view)
        guard abs(delta.y) > 16, abs(delta.y) > abs(delta.x) else { return }
        onScroll(delta.y < 0)
        pan.setTranslation(.zero, in: pan.view)
    }
}

private struct ChatNavigationScroll: ViewModifier {
    let onScroll: (Bool) -> Void
    @State private var startOffset: CGFloat?

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *), ProcessInfo.processInfo.isiOSAppOnMac {
            content.gesture(MacNavigationScroll(onScroll: onScroll))
        } else if #available(iOS 18.0, *) {
            content.onScrollPhaseChange { oldPhase, phase, context in
                // Only measure a user's scroll, not streaming, keyboard relayout or scrollTo.
                let offset = context.geometry.contentOffset.y
                if phase == .interacting {
                    startOffset = offset
                } else if oldPhase == .interacting, let startOffset {
                    self.startOffset = nil
                    let distance = offset - startOffset
                    if abs(distance) > 16 { onScroll(distance > 0) }
                }
            }
        } else {
            content.simultaneousGesture(DragGesture(minimumDistance: 16).onEnded { drag in
                if abs(drag.translation.height) > abs(drag.translation.width) {
                    onScroll(drag.translation.height < 0)
                }
            })
        }
    }
}

// The compatible Mac app otherwise adds a blank system keyboard-assistant window.
// Keep this workaround local to the Mac chat composer; iPhone uses SwiftUI's field.
struct MacChatInput: View {
    @Binding var text: String
    var isFocused: Binding<Bool>

    var body: some View {
        ZStack(alignment: .topLeading) {
            if text.isEmpty {
                Text("Ask me anything...")
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .foregroundStyle(Color(uiColor: .placeholderText))
                    .allowsHitTesting(false)
            }
            MacChatTextView(text: $text, isFocused: isFocused)
        }
    }
}

private struct MacChatTextView: UIViewRepresentable {
    @Environment(\.fiboPalette) private var palette
    @ScaledMetric(relativeTo: .body) private var bodySize: CGFloat = 17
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
        if view.font?.pointSize != bodySize { view.font = .systemFont(ofSize: bodySize) }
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
private struct AssistantReplySurface: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16)
        content
            .padding(12)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: shape)
            .overlay {
                shape.strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5)
                    .allowsHitTesting(false)
            }
            .shadow(color: .black.opacity(0.03), radius: 3, y: 1)
    }
}

struct MessageBubble: View {
    @Environment(\.fiboPalette) private var palette
    let message: ChatMessage
    let isHelpful: Bool?
    var isGreetingReply = false
    var isFeedbackDisabled = false
    let onShowContext: () -> Void
    let onFeedback: (Bool) -> Void
    var onReply: (() -> Void)? = nil
    var onDelete: (() -> Void)? = nil
    var onJumpToReplySource: ((UUID) -> Void)? = nil

    @State private var saveKind: RecordKind?
    @State private var didCopy = false
    @State private var copyResetTask: Task<Void, Never>?
    @StateObject private var textToSpeech = TextToSpeechService.shared

    var body: some View {
        if message.isDetachedFromStore {
            EmptyView()
        } else if message.isUser {
            bubbleContent
                .contextMenu {
                    if let onReply {
                        Button("Reply", systemImage: "arrowshape.turn.up.left", action: onReply)
                    }
                    Button("Copy text", systemImage: "doc.on.doc", action: copyResponse)
                    if let onDelete {
                        Divider()
                        Button("Delete", systemImage: "trash", role: .destructive, action: onDelete)
                    }
                }
                .onDisappear { copyResetTask?.cancel() }
        } else {
            bubbleContent
                .contextMenu {
                    if let onReply {
                        Button("Reply", systemImage: "arrowshape.turn.up.left", action: onReply)
                    }
                    Button("Copy text", systemImage: "doc.on.doc") { copyResponse() }
                    Button("Save as output", systemImage: "doc.badge.plus") { saveKind = .output }
                    Button("Review as memory", systemImage: "brain") { saveKind = .memory }
                    Button("Create a task", systemImage: "checklist") { saveKind = .task }
                    if let onDelete {
                        Divider()
                        Button("Delete", systemImage: "trash", role: .destructive, action: onDelete)
                    }
                }
                .onDisappear { copyResetTask?.cancel() }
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
                    if let sourceID = message.replyToMessageID, let snippet = message.replyToSnippet, !snippet.isEmpty {
                        let speaker = message.replyToRole == MessageRole.user.rawValue ? "you" : "Fibo"
                        Button {
                            onJumpToReplySource?(sourceID)
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "arrowshape.turn.up.left")
                                    .font(.caption2)
                                Text("Replying to \(speaker): \(snippet)")
                                    .font(.caption2)
                                    .lineLimit(1)
                            }
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Color(uiColor: .secondarySystemGroupedBackground).opacity(0.9), in: Capsule())
                            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Replying to \(speaker): \(snippet)")
                    }
                    ForEach(AssistantStore.references(for: message), id: \.documentId) { attachment in
                        Label(attachment.title, systemImage: "paperclip").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Group {
                    if message.isAssistant {
                        let displayText = isGreetingReply ? ConversationRouter.greetingDisplayText(message.content) : message.content
                        let cached = ChatMarkdownParser.cached(for: displayText)
                        ChatMarkdown(
                            content: cached.sanitized,
                            sourcesCount: message.contextSnippets?.count ?? 0,
                            onOpenSources: onShowContext,
                            parsedBlocks: cached.blocks,
                            precomputedStructured: cached.isStructured,
                            precomputedSections: cached.sections
                        )
                        .modifier(AssistantReplySurface())
                    } else {
                        Text(message.content.trimmingCharacters(in: .whitespacesAndNewlines))
                            .font(.subheadline)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(palette.fill.gradient)
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 18))
                    }
                }

                if message.isUser {
                    HStack(spacing: 6) {
                        if let onReply {
                            Button(action: onReply) {
                                Image(systemName: "arrowshape.turn.up.left")
                                    .font(.caption)
                                    .padding(5)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Reply to message")
                            .foregroundStyle(.secondary.opacity(0.8))
                        }

                        Button(action: copyResponse) {
                            Image(systemName: didCopy ? "checkmark" : "doc.on.doc")
                                .font(.caption)
                                .padding(5)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(didCopy ? "Copied message" : "Copy message")
                        .foregroundStyle(didCopy ? .green : .secondary.opacity(0.8))

                        if let onDelete {
                            Button(action: onDelete) {
                                Image(systemName: "trash")
                                    .font(.caption)
                                    .padding(5)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Delete message")
                            .foregroundStyle(.secondary.opacity(0.8))
                        }
                    }
                }

                if message.isAssistant {
                    HStack(spacing: 12) {
                        if let onReply {
                            Button(action: onReply) {
                                Image(systemName: "arrowshape.turn.up.left")
                                    .font(.caption)
                                    .padding(6)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Reply to response")
                            .foregroundStyle(.secondary)
                        }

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

                        Button(action: copyResponse) {
                            Image(systemName: didCopy ? "checkmark" : "doc.on.doc")
                                .font(.caption)
                                .padding(6)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(didCopy ? "Copied response" : "Copy response")
                        .foregroundStyle(didCopy ? .green : .secondary)

                        if message.contextSnippets?.isEmpty == false {
                            Button {
                                onShowContext()
                            } label: {
                                Label("View Sources", systemImage: "doc.text.magnifyingglass")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.accent)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(palette.accent.opacity(0.12), in: Capsule())
                            }
                            .buttonStyle(.plain)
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

    private func copyResponse() {
        let displayText: String
        if message.isUser {
            displayText = message.content.trimmingCharacters(in: .whitespacesAndNewlines)
            UIPasteboard.general.string = displayText
        } else {
            displayText = isGreetingReply ? ConversationRouter.greetingDisplayText(message.content) : message.content
            UIPasteboard.general.string = ChatMarkdownParser.plainText(from: displayText)
        }
        didCopy = true
        copyResetTask?.cancel()
        copyResetTask = Task {
            do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
            guard !Task.isCancelled else { return }
            didCopy = false
        }
    }
}

struct FluidGlassModifier<S: InsettableShape>: ViewModifier {
    let shape: S

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content
                .glassEffect(.regular.interactive(), in: shape)
        } else {
            fallback(content)
        }
        #else
        fallback(content)
        #endif
    }

    private func fallback(_ content: Content) -> some View {
        content
            .background(.ultraThinMaterial, in: shape)
            .overlay(
                shape.strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(0.45), Color.primary.opacity(0.08)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.75
                )
            )
            .shadow(color: .black.opacity(0.06), radius: 8, y: 2)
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
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.03), radius: 3, y: 1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Fibo is typing")
    }
}

// Native Markdown views keep model output local: no HTML, scripts, or remote images.
enum ChatMarkdownParser {
    enum Style: Equatable, Sendable {
        case paragraph
        case heading(Int)
        case list(String)
        case quote
        case code
        case divider
        case keyValue(label: String, value: String)
        case table(headers: [String], rows: [[String]])
    }
    struct Block: Equatable, Sendable {
        let text: String
        let style: Style
        let language: String?

        init(text: String, style: Style, language: String? = nil) {
            self.text = text
            self.style = style
            self.language = language
        }
    }

    struct Section: Equatable, Sendable {
        let title: String?
        let level: Int
        let blocks: [Block]
    }

    final class CachedMessage: @unchecked Sendable {
        let sanitized: String
        let blocks: [Block]
        let isStructured: Bool
        let sections: [Section]

        init(sanitized: String, blocks: [Block], isStructured: Bool, sections: [Section]) {
            self.sanitized = sanitized
            self.blocks = blocks
            self.isStructured = isStructured
            self.sections = sections
        }
    }

    private static let messageCache: NSCache<NSString, CachedMessage> = {
        let cache = NSCache<NSString, CachedMessage>()
        cache.countLimit = 120
        return cache
    }()

    // Precompiled once so streaming and long-chat rendering never recompile regexes per line.
    private static let citationLinkRegex = try? NSRegularExpression(pattern: #"(?<!\])\[(\d{1,2})\](?!\()"#)
    private static let droppedMetaRegex = try? NSRegularExpression(
        pattern: #"^\s*(?:[-*•]\s+)?(?:Type:\s*(?:BILL\s*/\s*PAYMENT|MEETING\s*/\s*EVENT|ACTION\s+NEEDED|UPDATE)|Briefing category:.*|(?:Amounts|Dates(?:/Times)?)\s+mentioned:.*)\s*$"#,
        options: [.caseInsensitive]
    )
    private static let echoedEmailRegex = try? NSRegularExpression(
        pattern: #"^\s*(?:[-*•]\s+)?Email\s*[—:\-]\s*"([^"]+)"(?:\s+from\s+([^\[\n]+?))?(?:\s*\[([A-Z][a-z]{2}\s+\d{1,2},\s*\d{4})\])?\s*$"#,
        options: [.caseInsensitive]
    )
    private static let headingBulletRegex = try? NSRegularExpression(
        pattern: #"^\s*(?:[-*•])\s+([A-Z][A-Za-z0-9 &.,'-]{1,36}):\s*$"#
    )
    private static let senderPlaceholderRegex = try? NSRegularExpression(
        pattern: #"^(?:#{1,6}\s+|\*\*)?sender\s*[—–\-]\s*short\s+subject(?:\*\*)?$"#,
        options: [.caseInsensitive]
    )
    private static let dividerRegex = try? NSRegularExpression(
        pattern: #"^(?:-\s*){3,}$|^(?:\*\s*){3,}$|^(?:_\s*){3,}$"#
    )
    private static let tableSeparatorRegex = try? NSRegularExpression(pattern: #"^:?-{2,}:?$"#)
    private static let boldKeyValueRegex = try? NSRegularExpression(
        pattern: #"^\*\*([A-Za-z][A-Za-z0-9 /&()-]{0,28}):\*\*\s+(.+)$"#
    )
    private static let plainKeyValueRegex = try? NSRegularExpression(
        pattern: #"^([A-Z][A-Za-z0-9 /&()-]{1,26}):\s+(.+)$"#
    )
    fileprivate static let incompleteLineRegex = try? NSRegularExpression(
        pattern: #"^(?:#{1,6}|[-+*]|\d+[.)])$"#
    )

    static func cached(for content: String) -> CachedMessage {
        let key = content as NSString
        if let hit = messageCache.object(forKey: key) { return hit }
        let sanitized = sanitizeForDisplay(content)
        let parsed = blocks(sanitized)
        let structured = isStructured(parsed, allowCharts: true)
        let sections = structured ? groupIntoSections(parsed) : []
        let entry = CachedMessage(sanitized: sanitized, blocks: parsed, isStructured: structured, sections: sections)
        messageCache.setObject(entry, forKey: key)
        return entry
    }

    static func inline(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible))) ?? AttributedString(text)
    }

    /// Styles inline `[1]` citation markers as tappable source badges in display views.
    static func displayInline(_ text: String, linkCitations: Bool) -> AttributedString {
        let source: String
        if linkCitations, text.contains("["), let regex = citationLinkRegex {
            let range = NSRange(text.startIndex..., in: text)
            source = regex.stringByReplacingMatches(in: text, range: range, withTemplate: "[$1](fibo-source://$1)")
        } else {
            source = text
        }
        return inline(source)
    }

    /// Domain-agnostic cleanup that removes echoed internal RAG scaffolding from assistant replies
    /// (preserving code blocks and stored message text untouched).
    static func sanitizeForDisplay(_ content: String) -> String {
        let strippedControl = content
            .replacingOccurrences(of: #"\s*(?:<end_of_turn>|<start_of_turn>|<\|eot_id\|>|<\|im_end\|>|\.<end_of_turn>)+"#, with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"\s*\(\s*(?:CONTEXT|SOURCE)\s*(?:\[\d+\]|\d+)\s*\)|\s*\[CONTEXT\s*\d+\]|\s*\bCONTEXT\s*\[\d+\]"#, with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "\r\n", with: "\n")
        let lines = strippedControl.components(separatedBy: "\n")
        var result: [String] = []
        var fence: String?

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let delimiter = fence {
                result.append(line)
                if trimmed.hasPrefix(delimiter),
                   trimmed.dropFirst(delimiter.count).allSatisfy({ $0 == delimiter.first || $0.isWhitespace }) {
                    fence = nil
                }
                continue
            }
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                let marker = trimmed.first!
                fence = String(trimmed.prefix(while: { $0 == marker }))
                result.append(line)
                continue
            }
            let fullRange = NSRange(line.startIndex..., in: line)
            if droppedMetaRegex?.firstMatch(in: line, range: fullRange) != nil {
                continue
            }
            if let match = echoedEmailRegex?.firstMatch(in: line, range: fullRange),
               let subjectRange = Range(match.range(at: 1), in: line) {
                let subject = String(line[subjectRange]).trimmingCharacters(in: .whitespaces)
                let date = Range(match.range(at: 3), in: line).map { String(line[$0]) }
                result.append(date.map { "**\(subject)** · \($0)" } ?? "**\(subject)**")
                continue
            }
            if let match = headingBulletRegex?.firstMatch(in: line, range: fullRange),
               let titleRange = Range(match.range(at: 1), in: line) {
                let title = String(line[titleRange]).trimmingCharacters(in: .whitespaces)
                if !title.lowercased().hasPrefix("actions") && !title.lowercased().hasPrefix("type") {
                    result.append("### \(title)")
                    continue
                }
            }
            if let regex = senderPlaceholderRegex,
               regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)) != nil {
                continue
            }
            result.append(line)
        }
        return result.joined(separator: "\n")
    }

    static func isStructured(_ content: String) -> Bool {
        isStructured(blocks(content))
    }

    static func isStructured(_ parsed: [Block], allowCharts: Bool = true) -> Bool {
        var kvCount = 0
        for block in parsed {
            switch block.style {
            case .heading, .table, .divider:
                return true
            case .code:
                if allowCharts && ChatChartSpec.parse(language: block.language, body: block.text) != nil { return true }
            case .keyValue:
                kvCount += 1
                if kvCount >= 2 { return true }
            default:
                break
            }
        }
        return false
    }

    static func groupIntoSections(_ blocks: [Block]) -> [Section] {
        var sections: [Section] = []
        var currentTitle: String?
        var currentLevel = 0
        var buffer: [Block] = []
        func flush() {
            if currentTitle != nil || !buffer.isEmpty {
                sections.append(Section(title: currentTitle, level: currentLevel, blocks: buffer))
                currentTitle = nil
                currentLevel = 0
                buffer = []
            }
        }
        for block in blocks {
            switch block.style {
            case .heading(let level):
                flush()
                currentTitle = block.text
                currentLevel = level
            case .divider:
                flush()
            default:
                buffer.append(block)
            }
        }
        flush()
        return sections
    }

    static func blocks(_ content: String) -> [Block] {
        let lines = content.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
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
        var index = 0
        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            defer { index += 1 }
            if let delimiter = fence {
                if trimmed.hasPrefix(delimiter), trimmed.dropFirst(delimiter.count).allSatisfy({ $0 == delimiter.first || $0.isWhitespace }) {
                    let body = code.joined(separator: "\n")
                    if let uiTable = parseUITableJSON(body) {
                        result.append(uiTable)
                    } else if !isSuppressedUIPayloadJSON(language: fenceLanguage, body: body) {
                        result.append(Block(text: body, style: .code, language: fenceLanguage))
                    }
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
            } else if trimmed == "{" || (trimmed.hasPrefix("{") && trimmed.contains(#""type""#)) {
                // Capture unfenced raw JSON UI payloads (e.g. {"type":"table","rows":[...]}) so they never render as raw JSON.
                var depth = 0
                var jsonLines: [String] = []
                var scan = index
                var closed = false
                while scan < lines.count {
                    let candidate = lines[scan]
                    jsonLines.append(candidate)
                    for ch in candidate {
                        if ch == "{" { depth += 1 }
                        else if ch == "}" { depth -= 1 }
                    }
                    if depth == 0 { closed = true; break }
                    if scan - index > 80 { break }
                    scan += 1
                }
                let rawJSON = jsonLines.joined(separator: "\n")
                if closed, let uiTable = parseUITableJSON(rawJSON) {
                    flushParagraph()
                    result.append(uiTable)
                    index = scan
                } else if closed, isSuppressedUIPayloadJSON(language: "json", body: rawJSON) {
                    flushParagraph()
                    index = scan
                } else if !closed, isSuppressedUIPayloadJSON(language: "json", body: rawJSON) {
                    flushParagraph()
                    index = scan
                } else {
                    paragraph.append(line)
                }
            } else if trimmed.isEmpty {
                flushParagraph()
            } else if isDivider(trimmed) {
                flushParagraph()
                result.append(Block(text: "", style: .divider))
            } else if index + 1 < lines.count,
                      let headers = parseTableRow(trimmed), headers.count >= 2,
                      isTableSeparator(lines[index + 1], expectedColumns: headers.count) {
                flushParagraph()
                index += 1 // skip separator
                var rows: [[String]] = []
                while index + 1 < lines.count {
                    let candidate = lines[index + 1].trimmingCharacters(in: .whitespaces)
                    guard let cells = parseTableRow(candidate), !cells.isEmpty else { break }
                    var normalized = Array(cells.prefix(headers.count))
                    while normalized.count < headers.count { normalized.append("") }
                    rows.append(normalized)
                    index += 1
                }
                result.append(Block(text: headers.joined(separator: " | "), style: .table(headers: headers, rows: rows)))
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
                    let item = String(trimmed.dropFirst(2))
                    if let kv = parseKeyValue(item) {
                        result.append(Block(text: item, style: .keyValue(label: kv.label, value: kv.value)))
                    } else {
                        result.append(Block(text: item, style: .list("•")))
                    }
                } else if let number = trimmed.range(of: #"^\d+[.)] "#, options: .regularExpression) {
                    flushParagraph()
                    result.append(Block(text: String(trimmed[number.upperBound...]),
                                        style: .list(String(trimmed[number]).trimmingCharacters(in: .whitespaces))))
                } else if let kv = parseKeyValue(trimmed) {
                    flushParagraph()
                    result.append(Block(text: trimmed, style: .keyValue(label: kv.label, value: kv.value)))
                } else if isStandaloneBoldHeading(trimmed) {
                    flushParagraph()
                    let title = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "*: \t"))
                    let isCategory = ["action needed", "bills and dates", "important updates", "actions to take"]
                        .contains(title.lowercased())
                    result.append(Block(text: title, style: .heading(isCategory ? 2 : 3)))
                } else { paragraph.append(line) }
            }
        }
        flushParagraph()
        // A streaming reply may not have delivered its closing fence yet.
        if fence != nil {
            let body = code.joined(separator: "\n")
            if let uiTable = parseUITableJSON(body) {
                result.append(uiTable)
            } else if !isSuppressedUIPayloadJSON(language: fenceLanguage, body: body) {
                result.append(Block(text: body, style: .code, language: fenceLanguage))
            }
        }
        return deduplicateBlocks(result)
    }

    private struct UITableJSONPayload: Decodable {
        let type: String
        let headers: [String]?
        let rows: [[String]]?
    }

    private static func parseUITableJSON(_ body: String) -> Block? {
        var cleaned = body.trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned = cleaned.replacingOccurrences(of: #",\s*([}\]])"#, with: "$1", options: .regularExpression)
        guard let data = cleaned.data(using: .utf8),
              let payload = try? JSONDecoder().decode(UITableJSONPayload.self, from: data),
              payload.type.lowercased() == "table",
              let rawRows = payload.rows, !rawRows.isEmpty else { return nil }
        let headers: [String]
        let rows: [[String]]
        if let explicitHeaders = payload.headers, !explicitHeaders.isEmpty {
            headers = explicitHeaders
            rows = rawRows
        } else if rawRows.count >= 2 {
            headers = rawRows[0]
            rows = Array(rawRows.dropFirst())
        } else {
            return nil
        }
        guard headers.count >= 2 else { return nil }
        let normalizedRows = rows.map { row -> [String] in
            var padded = Array(row.prefix(headers.count))
            while padded.count < headers.count { padded.append("") }
            return padded
        }
        return Block(text: headers.joined(separator: " | "), style: .table(headers: headers, rows: normalizedRows))
    }

    private static func isSuppressedUIPayloadJSON(language: String?, body: String) -> Bool {
        let lang = language?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if ["fibo-chart", "chart", "fibo-graph", "graph"].contains(lang) {
            return ChatChartSpec.parse(language: lang, body: body) == nil
        }
        if trimmed.hasPrefix("{"),
           trimmed.range(of: #""type"\s*:\s*"(?:table|chart|fibo-chart|graph|fibo-graph)""#, options: [.regularExpression, .caseInsensitive]) != nil {
            return ChatChartSpec.parse(json: body) == nil
        }
        return false
    }

    /// Removes duplicate tables and key-value sections that repeat the exact same row labels as a table.
    static func deduplicateBlocks(_ blocks: [Block]) -> [Block] {
        func normalizeKey(_ text: String) -> String {
            text.lowercased()
                .replacingOccurrences(of: "**", with: "")
                .trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        }
        var seenTables: Set<String> = []
        var allTableRowKeys: [Set<String>] = []
        var uniqueBlocks: [Block] = []
        for block in blocks {
            if case let .table(headers, rows) = block.style {
                let rowKeys = Set(rows.compactMap { $0.first.map(normalizeKey) }.filter { !$0.isEmpty })
                let sig = (headers.map(normalizeKey) + rows.flatMap { $0.map(normalizeKey) }).joined(separator: "|")
                if !seenTables.insert(sig).inserted { continue }
                if !rowKeys.isEmpty && allTableRowKeys.contains(rowKeys) { continue }
                if !rowKeys.isEmpty { allTableRowKeys.append(rowKeys) }
            }
            uniqueBlocks.append(block)
        }
        guard !allTableRowKeys.isEmpty else { return uniqueBlocks }

        // Group runs of .keyValue blocks; drop any run that duplicates a table's column-0 row keys.
        var output: [Block] = []
        var i = 0
        while i < uniqueBlocks.count {
            if case .keyValue = uniqueBlocks[i].style {
                var j = i
                var labels: [String] = []
                while j < uniqueBlocks.count, case let .keyValue(label, _) = uniqueBlocks[j].style {
                    labels.append(normalizeKey(label))
                    j += 1
                }
                let labelSet = Set(labels.filter { !$0.isEmpty })
                let duplicatesTable = labelSet.count >= 2 && allTableRowKeys.contains { rowKeys in
                    let overlap = labelSet.intersection(rowKeys).count
                    return overlap >= 2 && overlap * 5 >= labelSet.count * 3
                }
                if duplicatesTable {
                    if case .heading(let level) = output.last?.style, level >= 2 {
                        output.removeLast()
                    }
                } else {
                    output.append(contentsOf: uniqueBlocks[i..<j])
                }
                i = j
            } else {
                output.append(uniqueBlocks[i])
                i += 1
            }
        }
        return output
    }

    /// Converts sanitized Markdown (including tables and fibo-chart blocks) into clean copyable plain text.
    static func plainText(from content: String) -> String {
        let parsed = blocks(sanitizeForDisplay(content))
        var parts: [String] = []
        for block in parsed {
            switch block.style {
            case .paragraph, .heading:
                parts.append(stripInlineMarkdown(block.text))
            case .keyValue(let label, let value):
                parts.append("\(label): \(stripInlineMarkdown(value))")
            case .list(let marker):
                parts.append("\(marker) \(stripInlineMarkdown(block.text))")
            case .quote:
                parts.append("> \(stripInlineMarkdown(block.text))")
            case .divider:
                parts.append("---")
            case .table(let headers, let rows):
                let headerLine = headers.map(stripInlineMarkdown).joined(separator: "\t")
                let bodyLines = rows.map { $0.map(stripInlineMarkdown).joined(separator: "\t") }
                parts.append(([headerLine] + bodyLines).joined(separator: "\n"))
            case .code:
                if let spec = ChatChartSpec.parse(language: block.language, body: block.text) {
                    var lines: [String] = []
                    if let title = spec.title { lines.append(title) }
                    for point in spec.points {
                        let num = point.value == floor(point.value) ? String(format: "%.0f", point.value) : String(format: "%.2f", point.value)
                        let formatted: String
                        if let unit = spec.unit, ["$", "€", "£"].contains(unit) { formatted = "\(unit)\(num)" }
                        else if let unit = spec.unit, unit == "%" { formatted = "\(num)%" }
                        else if let unit = spec.unit { formatted = "\(num) \(unit)" }
                        else { formatted = num }
                        lines.append("• \(point.label): \(formatted)")
                    }
                    parts.append(lines.joined(separator: "\n"))
                } else {
                    parts.append(block.text)
                }
            }
        }
        return parts.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func stripInlineMarkdown(_ text: String) -> String {
        String(inline(text).characters)
    }

    private static func isDivider(_ line: String) -> Bool {
        guard let regex = dividerRegex else { return false }
        return regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil
    }

    private static func isStandaloneBoldHeading(_ line: String) -> Bool {
        guard line.hasPrefix("**"), (line.hasSuffix("**") || line.hasSuffix("**:")) else { return false }
        let inner = line.trimmingCharacters(in: CharacterSet(charactersIn: "*:"))
        return !inner.isEmpty && !inner.contains("**") && inner.count <= 48 && !inner.contains(". ")
    }

    private static func parseKeyValue(_ line: String) -> (label: String, value: String)? {
        guard line.contains(":"), !line.contains("://") else { return nil }
        let fullRange = NSRange(line.startIndex..., in: line)
        for regex in [boldKeyValueRegex, plainKeyValueRegex].compactMap({ $0 }) {
            guard let match = regex.firstMatch(in: line, range: fullRange),
                  let labelRange = Range(match.range(at: 1), in: line),
                  let valueRange = Range(match.range(at: 2), in: line) else { continue }
            let label = String(line[labelRange]).trimmingCharacters(in: .whitespaces)
            let value = String(line[valueRange]).trimmingCharacters(in: .whitespaces)
            if !label.isEmpty && !value.isEmpty && label.split(separator: " ").count <= 4 {
                return (label, value)
            }
        }
        return nil
    }

    private static func parseTableRow(_ line: String) -> [String]? {
        guard line.contains("|") else { return nil }
        var trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("|") { trimmed.removeFirst() }
        if trimmed.hasSuffix("|") { trimmed.removeLast() }
        let cells = trimmed.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        return cells.isEmpty ? nil : cells
    }

    private static func isTableSeparator(_ line: String, expectedColumns: Int) -> Bool {
        guard let regex = tableSeparatorRegex,
              let cells = parseTableRow(line), cells.count >= min(2, expectedColumns) else { return false }
        return cells.allSatisfy { cell in
            regex.firstMatch(in: cell, range: NSRange(cell.startIndex..., in: cell)) != nil
        }
    }
}

/// Parses committed paragraphs once and reparses only the unfinished tail.
/// A blank line inside a fenced block is not a commit boundary.
struct StreamingChatMarkdown: Sendable {
    private var committed: [ChatMarkdownParser.Block] = []
    private var tail = ""

    mutating func append(_ delta: String) -> [ChatMarkdownParser.Block] {
        tail += delta
        var lastBoundary = tail.startIndex
        var start = tail.startIndex
        var fence: String?
        while let newline = tail[start...].firstIndex(of: "\n") {
            let line = tail[start..<newline].trimmingCharacters(in: .whitespacesAndNewlines)
            start = tail.index(after: newline)
            if let delimiter = fence {
                if line.hasPrefix(delimiter), line.dropFirst(delimiter.count).allSatisfy({ $0 == delimiter.first }) {
                    fence = nil
                }
            } else if line.hasPrefix("```") || line.hasPrefix("~~~") {
                fence = String(line.prefix(while: { $0 == line.first }))
            } else if line.isEmpty {
                lastBoundary = start
            }
        }
        if lastBoundary != tail.startIndex {
            committed += ChatMarkdownParser.blocks(ChatMarkdownParser.sanitizeForDisplay(String(tail[..<lastBoundary])))
            tail.removeSubrange(..<lastBoundary)
        }
        var current = ChatMarkdownParser.sanitizeForDisplay(tail)
        if fence == nil, let lastLine = current.split(separator: "\n", omittingEmptySubsequences: false).last {
            let trimmed = lastLine.trimmingCharacters(in: .whitespaces)
            if let regex = ChatMarkdownParser.incompleteLineRegex,
               regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)) != nil {
                current.removeLast(lastLine.count)
            } else if lastLine.components(separatedBy: "**").count.isMultiple(of: 2) {
                current += "**"
            }
        }
        return committed + ChatMarkdownParser.blocks(current)
    }
}

private actor StreamingMarkdownWorker {
    private var parser = StreamingChatMarkdown()

    func reset() {
        parser = StreamingChatMarkdown()
    }

    func append(_ delta: String) -> [ChatMarkdownParser.Block] {
        parser.append(delta)
    }
}

/// Isolates live streaming token updates from `ChatView` so past messages,
/// navigation chrome, and the composer never re-render per token chunk.
@MainActor
private final class StreamingReplyModel: ObservableObject {
    @Published private(set) var blocks: [ChatMarkdownParser.Block] = []
    private let worker = StreamingMarkdownWorker()
    private var pending = ""
    private var flushTask: Task<Void, Never>?
    private var generation = 0
    private var hasPublishedOnce = false

    func reset() {
        generation &+= 1
        flushTask?.cancel()
        flushTask = nil
        pending = ""
        hasPublishedOnce = false
        if !blocks.isEmpty {
            blocks = []
        }
        let worker = worker
        Task { await worker.reset() }
    }

    func setPreviewBlocks(_ preview: [ChatMarkdownParser.Block]) {
        generation &+= 1
        flushTask?.cancel()
        flushTask = nil
        pending = ""
        hasPublishedOnce = !preview.isEmpty
        blocks = preview
    }

    func enqueue(_ delta: String, onFirstToken: @escaping @MainActor () -> Void) {
        pending += delta
        guard flushTask == nil else { return }
        let gen = generation
        let waitBeforeFlush = hasPublishedOnce
        flushTask = Task { [weak self] in
            if waitBeforeFlush {
                try? await Task.sleep(for: .milliseconds(65))
            }
            guard !Task.isCancelled, let self, self.generation == gen else { return }
            let chunk = self.pending
            self.pending = ""
            guard !chunk.isEmpty else {
                self.flushTask = nil
                return
            }
            // Run regex sanitation & Markdown parsing completely off the MainActor.
            let parsed = await self.worker.append(chunk)
            guard !Task.isCancelled, self.generation == gen else { return }
            let wasFirst = !self.hasPublishedOnce && !parsed.isEmpty
            if !parsed.isEmpty {
                self.hasPublishedOnce = true
            }
            self.blocks = parsed
            self.flushTask = nil
            if wasFirst {
                onFirstToken()
            }
            if !self.pending.isEmpty {
                self.enqueue("", onFirstToken: onFirstToken)
            }
        }
    }
}

private struct StreamingReplySection: View {
    @ObservedObject var model: StreamingReplyModel
    let isLoading: Bool
    let isIndicatorActive: Bool
    let onHeightChange: () -> Void
    @State private var lastScrollAt = ContinuousClock.now
    @State private var lastHeight: CGFloat = 0

    var body: some View {
        if isLoading && model.blocks.isEmpty {
            HStack {
                TypingIndicator(isActive: isIndicatorActive)
                Spacer(minLength: 0)
            }
            .accessibilityIdentifier("FiboWorkingIndicator")
            .id("loading")
        }

        if !model.blocks.isEmpty {
            HStack(alignment: .top) {
                ChatMarkdown(content: "", parsedBlocks: model.blocks, isStreaming: true)
                    .modifier(AssistantReplySurface())
                Spacer(minLength: 60)
            }
            .id("streaming")
            .onGeometryChange(for: CGFloat.self) { ($0.size.height / 16).rounded() * 16 } action: { bucket in
                let now = ContinuousClock.now
                guard bucket != lastHeight || now >= lastScrollAt.advanced(by: .milliseconds(120)) else { return }
                if now >= lastScrollAt.advanced(by: .milliseconds(90)) || bucket - lastHeight >= 32 {
                    lastHeight = bucket
                    lastScrollAt = now
                    onHeightChange()
                }
            }
        }
    }
}

private struct OptionalTextSelectionModifier: ViewModifier {
    let enabled: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content.textSelection(.enabled)
        } else {
            content
        }
    }
}

struct ChatMarkdown: View {
    @Environment(\.fiboPalette) private var palette
    let content: String
    var sourcesCount: Int = 0
    var onOpenSources: (() -> Void)? = nil
    var parsedBlocks: [ChatMarkdownParser.Block]? = nil
    var isStreaming = false
    var precomputedStructured: Bool? = nil
    var precomputedSections: [ChatMarkdownParser.Section]? = nil

    var body: some View {
        let parsed = parsedBlocks ?? ChatMarkdownParser.blocks(content)
        let structured = precomputedStructured ?? ChatMarkdownParser.isStructured(parsed, allowCharts: !isStreaming)
        Group {
            if structured {
                let sections = precomputedSections ?? ChatMarkdownParser.groupIntoSections(parsed)
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(sections.enumerated()), id: \.offset) { _, section in
                        if let title = section.title, (1...2).contains(section.level) {
                            VStack(alignment: .leading, spacing: 6) {
                                MemoizedInlineMarkdown(text: title, linkCitations: sourcesCount > 0).equatable()
                                    .font(.headline)
                                    .accessibilityAddTraits(.isHeader)
                                if !section.blocks.isEmpty { blockStack(section.blocks) }
                            }
                            .padding(.top, 4)
                        } else if section.title != nil {
                            VStack(alignment: .leading, spacing: 8) {
                                if let title = section.title {
                                    HStack(spacing: 6) {
                                        RoundedRectangle(cornerRadius: 2)
                                            .fill(palette.accent)
                                            .frame(width: 3, height: 14)
                                        MemoizedInlineMarkdown(text: title, linkCitations: sourcesCount > 0).equatable()
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                            .accessibilityAddTraits(.isHeader)
                                    }
                                }
                                if isStreaming {
                                    blockStack(section.blocks)
                                } else {
                                    MaxHeightScrollPanel(maxHeight: 360) {
                                        blockStack(section.blocks)
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14)
                                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                            )
                            .shadow(color: .black.opacity(0.03), radius: 3, x: 0, y: 1)
                        } else {
                            blockStack(section.blocks)
                        }
                    }
                }
            } else {
                blockStack(parsed)
            }
        }
        // Keep text selectable on completed messages without rebuilding selection containers per streaming token.
        .modifier(OptionalTextSelectionModifier(enabled: !isStreaming))
        .tint(palette.accent)
        .environment(\.openURL, OpenURLAction { url in
            if url.scheme == "fibo-source" {
                onOpenSources?()
                return .handled
            }
            return .systemAction
        })
    }

    @ViewBuilder
    private func blockStack(_ blocks: [ChatMarkdownParser.Block]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                blockView(block)
            }
        }
    }

    @ViewBuilder
    private func blockView(_ block: ChatMarkdownParser.Block) -> some View {
        switch block.style {
        case .paragraph:
            MemoizedInlineMarkdown(text: block.text, linkCitations: sourcesCount > 0).equatable()
                .font(.subheadline)
        case .heading(let level):
            MemoizedInlineMarkdown(text: block.text, linkCitations: sourcesCount > 0).equatable()
                .font(level == 1 ? .title3 : .subheadline)
                .fontWeight(.semibold)
                .accessibilityAddTraits(.isHeader)
        case .keyValue(let label, let value):
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(label)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 68, alignment: .leading)
                CollapsibleInlineText(text: value, linkCitations: sourcesCount > 0)
                    .font(.subheadline)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 2)
        case .list(let marker):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if marker == "•" {
                    Circle()
                        .fill(palette.accent.opacity(0.75))
                        .frame(width: 5, height: 5)
                        .offset(y: -1)
                } else {
                    Text(marker)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accent)
                }
                CollapsibleInlineText(text: block.text, linkCitations: sourcesCount > 0)
                    .font(.subheadline)
            }
        case .quote:
            HStack(alignment: .top, spacing: 8) {
                RoundedRectangle(cornerRadius: 2).fill(palette.accent.opacity(0.45)).frame(width: 3)
                MemoizedInlineMarkdown(text: block.text, linkCitations: sourcesCount > 0).equatable()
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }.fixedSize(horizontal: false, vertical: true)
        case .divider:
            Divider().padding(.vertical, 2)
        case .table(let headers, let rows):
            ChatTableBlockView(headers: headers, rows: rows, linkCitations: sourcesCount > 0, showsInferredChart: !isStreaming)
        case .code:
            if !isStreaming, let spec = ChatChartSpec.parse(language: block.language, body: block.text) {
                ChatChartBlockView(spec: spec)
            } else if isStreaming && block.language == "fibo-chart" {
                Text("Preparing chart…").font(.caption).foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal) {
                    Text(verbatim: block.text)
                        .font(.system(.caption, design: .monospaced))
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(10)
                }
                .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }
}

private struct MemoizedInlineMarkdown: View, Equatable {
    let text: String
    let linkCitations: Bool

    var body: some View {
        Text(ChatMarkdownParser.displayInline(text, linkCitations: linkCitations))
    }
}

struct CollapsibleInlineText: View {
    let text: String
    var linkCitations: Bool = false

    var body: some View {
        MemoizedInlineMarkdown(text: text, linkCitations: linkCitations).equatable()
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Renders content normally when compact and switches to an inner scroll view
/// only once it exceeds `maxHeight`, continuously re-measuring so cards never leave blank space.
struct MaxHeightScrollPanel<Content: View>: View {
    let maxHeight: CGFloat
    @ViewBuilder let content: () -> Content
    @State private var measuredHeight: CGFloat = 0

    var body: some View {
        let needsScroll = measuredHeight > maxHeight + 16
        Group {
            if needsScroll {
                ScrollView(.vertical, showsIndicators: true) {
                    measuredContent
                }
                .frame(height: maxHeight)
            } else {
                measuredContent
            }
        }
    }

    private var measuredContent: some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded() } action: { height in
                if height > 0 && abs(height - measuredHeight) > 1 {
                    measuredHeight = height
                }
            }
    }
}

struct ChatTableBlockView: View {
    @Environment(\.fiboPalette) private var palette
    let headers: [String]
    let rows: [[String]]
    var linkCitations: Bool = false
    var showsInferredChart = true

    private var inferredChart: ChatChartSpec? {
        showsInferredChart ? ChatChartSpec.inferred(fromTable: headers, rows: rows) : nil
    }

    private var tableGrid: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 0) {
            GridRow {
                ForEach(Array(headers.enumerated()), id: \.offset) { _, header in
                    Text(ChatMarkdownParser.displayInline(header, linkCitations: linkCitations))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: headers.count <= 3 ? .infinity : nil, alignment: .leading)
                        .padding(.vertical, 8)
                        .padding(.horizontal, 8)
                }
            }
            .background(palette.accent.opacity(0.10))

            ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, row in
                GridRow {
                    ForEach(Array(row.enumerated()), id: \.offset) { colIndex, cell in
                        Text(ChatMarkdownParser.displayInline(cell, linkCitations: linkCitations))
                            .font(colIndex == 0 ? .caption.weight(.medium) : .caption)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: headers.count <= 3 ? .infinity : nil, alignment: .leading)
                            .padding(.vertical, 7)
                            .padding(.horizontal, 8)
                    }
                }
                .background(rowIndex.isMultiple(of: 2) ? Color.clear : Color.primary.opacity(0.03))
                if rowIndex < rows.count - 1 {
                    Divider()
                }
            }
        }
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if headers.count <= 3 {
                tableGrid
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ScrollView(.horizontal, showsIndicators: true) {
                    tableGrid
                }
            }

            if let chart = inferredChart {
                ChatChartBlockView(spec: chart, caption: "Visualized from table")
            }
        }
    }
}

struct ChatChartBlockView: View {
    @Environment(\.fiboPalette) private var palette
    let spec: ChatChartSpec
    var caption: String? = nil
    @State private var selectedType: ChatChartSpec.ChartType

    init(spec: ChatChartSpec, caption: String? = nil) {
        self.spec = spec
        self.caption = caption
        _selectedType = State(initialValue: spec.type)
    }

    private var canShowPie: Bool {
        spec.points.allSatisfy { $0.value >= 0 }
    }

    private var usesHorizontalBars: Bool {
        spec.points.count > 4 || spec.points.contains { $0.label.count > 9 }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    if let title = spec.title {
                        Text(title)
                            .font(.subheadline.weight(.semibold))
                    }
                    if let subtitle = caption ?? spec.unit.map({ "Values in \($0)" }) {
                        Text(subtitle)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                HStack(spacing: 4) {
                    chartTypeButton(.bar, icon: "chart.bar.fill", label: "Bar chart")
                    chartTypeButton(.line, icon: "chart.xyaxis.line", label: "Line chart")
                    if canShowPie {
                        chartTypeButton(.pie, icon: "chart.pie.fill", label: "Pie chart")
                    }
                }
            }

            chartBody
                .frame(height: usesHorizontalBars && selectedType == .bar ? CGFloat(max(160, spec.points.count * 32 + 24)) : 190)
        }
        .padding(12)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.03), radius: 3, x: 0, y: 1)
    }

    private func chartTypeButton(_ type: ChatChartSpec.ChartType, icon: String, label: String) -> some View {
        let active = selectedType == type
        return Button {
            withAnimation(.easeInOut(duration: 0.15)) { selectedType = type }
        } label: {
            Image(systemName: icon)
                .font(.caption2)
                .frame(width: 24, height: 24)
                .foregroundStyle(active ? .white : .secondary)
                .background(active ? palette.accent : Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(label)
    }

    private func formatValue(_ value: Double) -> String {
        let formatted = value == floor(value) ? String(format: "%.0f", value) : String(format: "%.2f", value)
        guard let unit = spec.unit else { return formatted }
        if ["$", "€", "£"].contains(unit) { return "\(unit)\(formatted)" }
        if unit == "%" { return "\(formatted)%" }
        return "\(formatted) \(unit)"
    }

    @ViewBuilder
    private var chartBody: some View {
        switch selectedType {
        case .bar:
            if usesHorizontalBars {
                Chart(Array(spec.points.enumerated()), id: \.offset) { _, point in
                    BarMark(
                        x: .value("Value", point.value),
                        y: .value("Label", point.label)
                    )
                    .foregroundStyle(palette.accent.gradient)
                    .cornerRadius(4)
                    .annotation(position: .trailing, spacing: 4) {
                        Text(formatValue(point.value))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                Chart(Array(spec.points.enumerated()), id: \.offset) { _, point in
                    BarMark(
                        x: .value("Label", point.label),
                        y: .value("Value", point.value)
                    )
                    .foregroundStyle(palette.accent.gradient)
                    .cornerRadius(4)
                    .annotation(position: .top, spacing: 2) {
                        Text(formatValue(point.value))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        case .line:
            Chart(Array(spec.points.enumerated()), id: \.offset) { _, point in
                AreaMark(
                    x: .value("Label", point.label),
                    y: .value("Value", point.value)
                )
                .foregroundStyle(
                    LinearGradient(
                        colors: [palette.accent.opacity(0.25), palette.accent.opacity(0.02)],
                        startPoint: .top,
                        endPoint: .bottom)
                )
                .interpolationMethod(.catmullRom)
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
                    innerRadius: .ratio(0.52),
                    angularInset: 1.5
                )
                .cornerRadius(3)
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
            VStack(alignment: .leading, spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(palette.accent.opacity(0.12))
                        .frame(width: 34, height: 34)
                    Image(systemName: question.icon)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.accent)
                }

                Text(question.question)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
            .padding(14)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.03), radius: 3, y: 1)
        }
        .buttonStyle(.plain)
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
        .environmentObject(AppState())
        .modelContainer(for: [ChatMessage.self, Conversation.self], inMemory: true)
}

// MARK: - Side Chat Drawer
private struct SideChatDrawerView: View {
    @Environment(\.fiboPalette) private var palette
    let sideChats: [Conversation]
    let activeConversationID: UUID?
    let isMainActive: Bool
    let onSelectMain: () -> Void
    let onSelectSideChat: (Conversation) -> Void
    let onNewSideChat: () -> Void
    let onRenameSideChat: (Conversation) -> Void
    let onDeleteSideChat: (Conversation) -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Chats")
                    .font(.headline.weight(.semibold))
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 30, height: 30)
                        .background(Color(uiColor: .tertiarySystemFill), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close chats")
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)

            Button(action: onSelectMain) {
                HStack(spacing: 10) {
                    Image(systemName: "bubble.left.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isMainActive ? palette.accent : .secondary)
                    Text("Main chat")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Spacer()
                    if isMainActive {
                        Image(systemName: "checkmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(palette.accent)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .background(
                    isMainActive ? Color(uiColor: .tertiarySystemBackground) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 14)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .strokeBorder(isMainActive ? palette.accent.opacity(0.28) : Color.clear, lineWidth: 0.8)
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("MainChatDrawerRow")
            .padding(.horizontal, 12)

            HStack {
                Text("Side chats")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(action: onNewSideChat) {
                    Image(systemName: "plus")
                        .font(.body.weight(.medium))
                        .foregroundStyle(palette.accent)
                        .frame(width: 28, height: 28)
                        .background(palette.accent.opacity(0.12), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("New side chat")
                .accessibilityIdentifier("NewSideChatButton")
            }
            .padding(.horizontal, 18)
            .padding(.top, 6)

            if sideChats.isEmpty {
                VStack(spacing: 12) {
                    Spacer()
                    Image(systemName: "bubble.left.and.bubble.right")
                        .font(.system(size: 32, weight: .regular))
                        .foregroundStyle(.secondary)
                    Text("Create a focused thread")
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text("Spin up a separate thread for a project, trip, or plan. Fibo keeps your memories and decisions aligned with Main chat.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 18)
                    Button(action: onNewSideChat) {
                        Label("New side chat", systemImage: "plus")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .background(palette.fill, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 4)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(sideChats, id: \.id) { chat in
                            let isActive = activeConversationID == chat.id && !isMainActive
                            HStack(spacing: 8) {
                                Button {
                                    onSelectSideChat(chat)
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: "bubble.left.and.text.bubble.right")
                                            .font(.subheadline)
                                            .foregroundStyle(isActive ? palette.accent : .secondary)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(chat.title)
                                                .font(.subheadline.weight(isActive ? .semibold : .medium))
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                            Text(chat.updatedAt.formatted(.relative(presentation: .named)))
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer(minLength: 0)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("SideChatRow-\(chat.title)")

                                Menu {
                                    Button("Rename", systemImage: "pencil") {
                                        onRenameSideChat(chat)
                                    }
                                    Button("Delete", systemImage: "trash", role: .destructive) {
                                        onDeleteSideChat(chat)
                                    }
                                } label: {
                                    Image(systemName: "ellipsis")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 28, height: 28)
                                        .contentShape(Rectangle())
                                }
                                .accessibilityLabel("Options for \(chat.title)")
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(
                                isActive ? Color(uiColor: .tertiarySystemBackground) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 12)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .strokeBorder(isActive ? palette.accent.opacity(0.28) : Color.clear, lineWidth: 0.8)
                            )
                            .contextMenu {
                                Button("Rename", systemImage: "pencil") {
                                    onRenameSideChat(chat)
                                }
                                Button("Delete", systemImage: "trash", role: .destructive) {
                                    onDeleteSideChat(chat)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                }
            }

            Divider().padding(.horizontal, 16)

            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.caption)
                    .foregroundStyle(palette.accent)
                    .padding(.top, 2)
                Text("Same Fibo assistant across Main chat and side chats — memories, tasks, and key context stay connected.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            Color(uiColor: .secondarySystemGroupedBackground)
                .ignoresSafeArea(.container, edges: .vertical)
        }
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(width: 0.5)
                .ignoresSafeArea(.container, edges: .vertical)
        }
        .shadow(color: .black.opacity(0.22), radius: 18, x: 4, y: 0)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("SideChatDrawer")
    }
}
