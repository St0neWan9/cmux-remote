import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import TermRemoteCore
import TermRemoteClient

struct ConversationView: View {
    @State private var model: ConversationModel
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @State private var atLatest = true
    @State private var userScrolling = false
    @State private var latestVisible = true
    @State private var initiallyScrolled = false
    /// Whether this visit has already opened the page; a return from a pushed page must not re-open it.
    @State private var openedConversation = false
    /// The opening scroll, which waits for the stored copy to appear before it settles.
    @State private var initialScroll: Task<Void, Never>?
    /// Retries the opening jump: a row's height is known only after it lays out.
    @State private var settleTask: Task<Void, Never>?
    /// Re-asserts the page's end after content grew, while the stack measures the rows it gained.
    @State private var followTask: Task<Void, Never>?
    /// The reader opened or closed a card: the page stays where it is until they scroll or ask for the latest.
    @State private var holdingPlace = false
    /// The scrolling page's own height, which a waiting question's form blurs its edge against.
    @State private var scrollHeight: CGFloat = 0
    @State private var scrollTrace = ScrollTrace()
    /// A message opened on its own page to select part of it.
    @State private var selecting: SelectTextPage.Request?
    @State private var showProject = false
    @State private var ownedProjectModel: ProjectModel?
    @State private var showFeed = false
    @State private var showTiming = false
    @State private var showTerminalMirror = false
    @State private var terminalThemeStore = TerminalThemeStore()
    @State private var mirrorHeaderVisible = true
    @State private var mirrorHeaderHideTask: Task<Void, Never>?
    @State private var confirmHardStop = false
    @State private var showingPhotos = false
    @State private var showingImageFiles = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var photoLoadTask: Task<Void, Never>?
    @State private var confirmPendingReset = false
    @State private var showRename = false
    @State private var renameDraft = ""
    @State private var selectedImage: ConversationImageReference?
    @State private var selectedToolDetail: ToolDetailReference?
    /// The page's height above the keyboard; the composer may use half of it.
    @State private var pageHeight: CGFloat = 700
    @FocusState private var composerFocused: Bool
    /// This Mac's link, shown above the conversation while it is not up.
    @State private var linkState: LinkState?
    /// When another page of earlier messages may load. Scrolling past the top fires a geometry change for every
    /// layout pass, and a prepended page changes the layout again: without a pause the loader chained page after
    /// page, each one re-laying the whole list and scrolling, and a long conversation simply froze.
    @State private var nextPageAllowed = Date.distantPast
    /// Set while the pull gesture's own refresh control is on screen, so the timeline does not draw a second spinner
    /// for the same load.
    @State private var pulling = false
    /// The stretch of the timeline laid out: the newest rows, grown a page at a time as the reader reads back.
    @State private var window = TimelineWindow()
    private let hostName: String
    private let sharedProjectModel: ProjectModel?
    /// The Mac's link as the list shows it, and the retry that goes with it. Read from the list's own state, so the
    /// page never says "reconnecting" for a Mac the list has just shown as connected. Without them (previews and
    /// fixtures) the page follows its client directly.
    private let sharedLinkState: (() -> LinkState?)?
    private let sharedRetry: (() async -> Void)?
    init(model: ConversationModel, hostName: String = "", projectModel: ProjectModel? = nil, linkState: (() -> LinkState?)? = nil, retryLink: (() async -> Void)? = nil) {
        _model = State(initialValue: model); self.hostName = hostName
        sharedProjectModel = projectModel
        sharedLinkState = linkState; sharedRetry = retryLink
    }
    private func resolvedProjectModel() -> ProjectModel {
        if let sharedProjectModel { return sharedProjectModel }
        if let ownedProjectModel { return ownedProjectModel }
        let created = ProjectModel(session: model.session, client: model.client)
        ownedProjectModel = created
        return created
    }
    private func openProject(filePath: String? = nil) {
        let project = resolvedProjectModel()
        if let filePath, !filePath.isEmpty {
            project.resumeReads()
            Task { await project.openFile(filePath, from: .files) }
        }
        showProject = true
    }
    /// The page may be behind: back from another app before its first read lands, or its link dialing. Said quietly
    /// on the composer's status line, where a running turn shows its time; a pill at the top read as "cannot connect".
    private var showsUpdating: Bool { (model.updating || shownLinkState == .connecting) && !showsInitialLoading }
    private var shownLinkState: LinkState? {
        if let sharedLinkState { return sharedLinkState() }
        return linkState
    }
    /// The first history read has not answered yet: the page is loading, not empty.
    ///
    /// Drawn as a centred overlay instead of a row, because the empty timeline's blank tail rests an only row
    /// against the composer, where the label would sit half under it.
    private var showsInitialLoading: Bool { model.messages.isEmpty && model.error == nil && model.historyGeneration == nil }
    private var mirrorChrome: TerminalChromePalette { TerminalChromePalette(theme: terminalThemeStore.theme) }
    private var activeColorScheme: ColorScheme { showTerminalMirror ? mirrorChrome.colorScheme : .light }
    var body: some View {
        ZStack(alignment: .top) {
            if showTerminalMirror {
                ConversationTerminalMirrorView(
                    session: model.session,
                    client: model.client,
                    themeStore: terminalThemeStore,
                    headerVisible: $mirrorHeaderVisible,
                    onHideHeader: { hideMirrorHeader() }
                )
                if mirrorHeaderVisible {
                    VStack(spacing: 6) {
                        header
                        ConnectionStatusBar(state: shownLinkState == .connecting ? nil : shownLinkState) { Task { await reconnect() } }
                    }
                    .background(mirrorChrome.headerBackground.ignoresSafeArea(edges: .top))
                    .overlay(Rectangle().frame(height: 0.5).foregroundStyle(mirrorChrome.dividerHairline), alignment: .bottom)
                    .transition(.move(edge: .top).combined(with: .opacity))
                } else {
                    mirrorHeaderRevealPill
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            } else {
                timelineScroller()
            }
        }
        .background((showTerminalMirror ? mirrorChrome.terminalSurface : Color.white).ignoresSafeArea())
        .background(InteractivePopInstaller())
        .toolbar(.hidden, for: .navigationBar)
        .safeAreaInset(edge: .top, spacing: 0) {
            if !showTerminalMirror {
                VStack(spacing: 6) {
                    header
                    // Once the link is up the page may still be showing what it had before the reader left; it says so
                    // until the first fresh read lands. The opening spinner already says it for an empty page.
                    // The page uses the list's own link and never dials it; a dial in progress is the list's to show, on
                    // its Mac's tab, and here only means content is on its way (see `showsUpdating`). A link that failed
                    // still offers its retry at the top.
                    ConnectionStatusBar(state: shownLinkState == .connecting ? nil : shownLinkState) { Task { await reconnect() } }
                }
                // A translucent white veil, like the page itself: content shows faintly under it, with no material
                // tint and no per-row rasterization.
                .background(Color.white.opacity(0.95))
            }
        }
        .task { guard sharedLinkState == nil else { return }; for await state in model.client.linkStates() { linkState = state } }
        // The first page lands, then the rest of the conversation is filled into the store in the background.
        .onChange(of: model.historyGeneration) { _, _ in model.startBackfill() }
        .onChange(of: model.canMirrorTerminal) { _, available in
            if !available && showTerminalMirror { showTerminalMirror = false }
        }
        .onChange(of: showTerminalMirror) { _, mirroring in
            if mirroring {
                showMirrorHeaderWithAutoHide()
            } else {
                mirrorHeaderHideTask?.cancel()
                mirrorHeaderHideTask = nil
                mirrorHeaderVisible = true
            }
        }
        .onDisappear {
            mirrorHeaderHideTask?.cancel()
            mirrorHeaderHideTask = nil
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !showTerminalMirror {
            VStack(spacing: 12) {
                SpeechDraftStrip(model: model.speech, useText: model.useSpeechDraft)
                if model.imageDraft.loading { ProgressView(String(localized: "image.preparing")) }
                if let error = model.imageDraft.error { Text(error).font(.footnote).foregroundStyle(.red) }
                if (model.pendingSend != nil || model.recoveryFailed) && !model.busy {
                    HStack {
                        if model.pendingSend != nil { Button(String(localized: "operation.check")) { Task { await model.checkPendingSend() } }.disabled(model.busy) }
                        Button(String(localized: "operation.inspected")) { confirmPendingReset = true }.disabled(model.busy)
                    }.font(.footnote).buttonStyle(FloatingButtonStyle())
                }
                // Tasks the agent detached outlive the turn that started them, so this shows whenever any run.
                if !model.backgroundTasks.isEmpty { BackgroundTasksBar(tasks: model.backgroundTasks, sessionID: model.session.id, client: model.client) }
                if !model.displayedQueuedPrompts.isEmpty { QueuedPromptsBar(prompts: model.displayedQueuedPrompts) }
                if model.stopRequested {
                    Label(String(localized: "chat.stop_requested"), systemImage: "checkmark.circle").font(.footnote).foregroundStyle(.secondary)
                } else if model.hasActiveResponse {
                    HStack(spacing: 7) {
                        ProgressView().controlSize(.mini)
                        if let start = model.runningSince { LiveRunLabel(since: start, compacting: model.compacting, showsMark: false) }
                        else { Text(String(localized: "chat.working")).font(.footnote) }
                        Spacer(); Label(model.session.agent.capitalized, systemImage: "sparkles").font(.caption)
                    }.foregroundStyle(.secondary).padding(.horizontal, 12)
                } else if showsUpdating {
                    HStack(spacing: 7) {
                        ProgressView().controlSize(.mini)
                        Text(String(localized: "connection.updating")).font(.footnote)
                        Spacer()
                    }.foregroundStyle(.secondary).padding(.horizontal, 12)
                    .accessibilityElement(children: .combine).accessibilityIdentifier("connection.updating")
                } else if model.canResume {
                    // The Agent's terminal is gone but its session can be reopened, so the page offers that instead
                    // of a composer that would have nowhere to type.
                    Button { Task { await model.resume() } } label: {
                        Label(String(localized: "sessions.resume"), systemImage: "arrow.clockwise.circle")
                    }
                    .buttonStyle(FloatingButtonStyle(prominent: true)).disabled(model.busy)
                    .accessibilityIdentifier("sessions.resume")
                } else if !model.canSend { Text(String(localized: "sessions.read_only")).font(.caption).foregroundStyle(.secondary) }
                composer
            }.padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 10)
            .background(Color.white.opacity(0.95))
            }
        }
        .photosPicker(isPresented: $showingPhotos, selection: $photoItems, maxSelectionCount: max(1, 4 - model.imageDraft.images.count), selectionBehavior: .ordered, matching: .images)
        .fileImporter(isPresented: $showingImageFiles, allowedContentTypes: [.image], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                photoLoadTask?.cancel(); model.imageDraft.cancelLoading()
                let selections = urls.map { url in ImageSelection(name: url.lastPathComponent, load: { try await ImageFileLoader().load(url) }) }
                photoLoadTask = Task { await model.imageDraft.load(selections, encode: ImageAttachmentEncoder().encode) }
            case .failure(let error):
                if (error as NSError).code != CocoaError.userCancelled.rawValue { model.imageDraft.error = String(localized: "error.image_load") }
            }
        }
        .onChange(of: photoItems) { _, selected in
            photoLoadTask?.cancel(); model.imageDraft.cancelLoading()
            let selections = selected.enumerated().map { index, item in
                ImageSelection(name: "Image-\(index + 1).jpg", load: {
                    guard let data = try await item.loadTransferable(type: PhotoSelectionFile.self) else { throw BridgeError("invalid_image", "The selected image is unavailable.", status: 422) }
                    return data.data
                })
            }
            photoLoadTask = Task { await model.imageDraft.load(selections, encode: ImageAttachmentEncoder().encode) }
        }
        .onDisappear { model.speech.suspend(); model.suspendReads(); photoLoadTask?.cancel(); model.imageDraft.cancelLoading() }
        .onChange(of: phase) { _, value in if value == .background { model.speech.suspend() }; if value != .active { model.suspendReads(); photoLoadTask?.cancel(); model.imageDraft.cancelLoading() } }
        .alert(String(localized: "model.confirm_title"), isPresented: Binding(get: { model.modelAwaitingConfirmation != nil }, set: { if !$0 { model.modelAwaitingConfirmation = nil } })) {
            Button(String(localized: "model.switch")) {
                if let pending = model.modelAwaitingConfirmation { Task { await model.switchModel(to: pending.name, label: pending.label, confirmed: true) } }
            }
            Button(String(localized: "pair.cancel"), role: .cancel) {}
        } message: { Text(String(format: String(localized: "model.confirm_note"), model.modelAwaitingConfirmation?.label ?? "")) }
        .alert(String(localized: "chat.rename_title"), isPresented: $showRename) {
            TextField(String(localized: "chat.rename_placeholder"), text: $renameDraft)
            Button(String(localized: "chat.rename_save")) { let title = renameDraft; Task { await model.rename(to: title) } }
            Button(String(localized: "pair.cancel"), role: .cancel) {}
        } message: { Text(String(localized: "chat.rename_note")) }
        .alert(String(localized: "operation.inspected"), isPresented: $confirmPendingReset) {
            Button(String(localized: "operation.release")) { Task { await model.acknowledgePendingSend() } }
            Button(String(localized: "pair.cancel"), role: .cancel) {}
        } message: { Text(String(localized: "operation.inspect_note")) }
        .navigationDestination(isPresented: $showProject) { ProjectView(model: resolvedProjectModel()) }
        .navigationDestination(isPresented: $showFeed) { FeedView(client: model.client) }
        .navigationDestination(isPresented: Binding(get: { selectedImage != nil }, set: { if !$0 { selectedImage = nil } })) {
            if let reference = selectedImage { HistoricalImageView(reference: reference, sessionID: model.session.id, client: model.client) }
        }
        .navigationDestination(isPresented: Binding(get: { selectedToolDetail != nil }, set: { if !$0 { selectedToolDetail = nil } })) {
            if let reference = selectedToolDetail { ToolDetailView(reference: reference, sessionID: model.session.id, client: model.client) }
        }
        .navigationDestination(isPresented: $showTiming) {
                WhitePage(title: String(localized: "chat.timing")) {
                    VStack(alignment: .leading, spacing: 18) {
                        if let seconds = model.recordedRunSeconds {
                            ResponseRunLabel(seconds: seconds, recorded: true)
                            Text(String.localizedStringWithFormat(String(localized: "chat.recorded_turns"), model.recordedTurnCount)).font(.footnote).foregroundStyle(.secondary)
                        } else { Text(String(localized: "chat.no_timing")).foregroundStyle(.secondary) }
                        Text(String(localized: "chat.timing_note")).font(.footnote).foregroundStyle(.secondary)
                        Spacer()
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(MobileDesign.pageInset)
                }
        }
        .alert(String(localized: "chat.hard_stop"), isPresented: $confirmHardStop) {
            Button(String(localized: "chat.hard_stop"), role: .destructive) { Task { await model.interrupt(hard: true) } }
            Button(String(localized: "pair.cancel"), role: .cancel) {}
        } message: { Text(String(localized: "chat.hard_stop_note")) }
        .sheet(item: $selecting) { request in SelectTextPage(request: request) }
        // Read on every visit and every return to the foreground, so an edit on the Mac shows without a relaunch.
        .task(id: model.canSend && phase == .active) { if phase == .active { await model.loadModelChoices() } }
        .task(id: phase) {
            guard phase == .active else { model.suspendReads(); return }; model.resumeReads()
            // Returning after the system reclaimed the page's memory re-shows the stored conversation at once; the
            // read that follows takes seconds over a redialed link, and the page must not wait on it blank.
            await model.restoreStored()
            // The page reads at once rather than waiting for its subscription, and says so until a read lands.
            async let caughtUp: Void = model.catchUp()
            await model.observeChanges()
            await caughtUp
        }
        .environment(\.colorScheme, activeColorScheme)
        .preferredColorScheme(showTerminalMirror ? activeColorScheme : nil)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { pageHeight = $0 }
        .accessibilityAction(.escape) { dismiss() }
    }
    /// The message list. Separate from `body` so the page stays type-checkable.
    @ViewBuilder private func timeline(bottom: CGFloat, reachedTop: @escaping () -> Void) -> some View {
        // Lookups are built once per change, not once per body evaluation: a scroll re-evaluates this page many
        // times a second, and rebuilding three dictionaries over every message each time was the cost of reading
        // back through a long conversation.
        let index = TimelineIndexCache.shared.index(key: model.timelineIndexKey) {
            TimelineIndexCache.Index(
                firstResponse: Dictionary(model.responses.map { ($0.firstMessageID, $0) }, uniquingKeysWith: { _, latest in latest }),
                lastResponse: Dictionary(model.responses.map { ($0.lastMessageID, $0) }, uniquingKeysWith: { _, latest in latest }),
                imagesByMessage: Dictionary(grouping: model.images, by: \.messageID))
        }
        let firstResponse = index.firstResponse, lastResponse = index.lastResponse, imagesByMessage = index.imagesByMessage
        let runningSince = model.runningSince
        // The live label belongs at the top of the reply in progress; before the first reply it has its own row.
        // A prompt not recorded yet has no reply above it: the label then follows the bubble instead.
        let activeAnchor: String? = runningSince == nil || !model.outgoing.isEmpty ? nil : model.responses.last.flatMap { $0.completed ? nil : $0.firstMessageID }
        let items = model.timelineItems
        let shown = items[window.range(count: items.count) { id in items.firstIndex { $0.id == id } }]
        let hidesEarlier = shown.startIndex > 0
        VStack(spacing: 0) {
        // The page's own bottom anchor holds the last row against the composer when the conversation is shorter
        // than the page. It used to be a blank filler sized from the rows' measured height, which is zero before
        // the first layout pass: the filler then took the whole page, the rows fell below the fold where a lazy
        // stack never lays out, and the page stayed blank for good. The system's anchor needs no measurement.
        //
        // The rows are measured whole, not lazily: see `TimelineWindow` for the blank page a lazy stack's guessed
        // heights made, and for how the window keeps a measured stack small.
        VStack(alignment: .leading, spacing: 6) {
            if model.hasMore || hidesEarlier {
                // Reaching the top while reading back pages in the earlier messages; the page opens at the latest.
                // It is also a button: the geometry trigger needs the marker to move, so a page already resting at
                // the top would otherwise wait for a scroll it cannot make.
                Group {
                    if model.loadingOlder && !pulling { ProgressView() }
                    else { Button(String(localized: "chat.load_earlier")) { reachedTop() }.buttonStyle(.plain).font(.footnote) }
                }
                .frame(maxWidth: .infinity).frame(height: 32).padding(.top, 12)
                    // Position, not appearance: the row stays alive offscreen, so its appearance fires only once.
                    .onGeometryChange(for: Bool.self) { $0.frame(in: .named("chatTimeline")).minY > -240 } action: { near in
                        // No state is written here: the page must not re-evaluate on every scroll frame.
                        if near && !atLatest { reachedTop() }
                    }
            }
            else if model.clipped { Text(String(localized: "chat.clipped")).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.top, 12).accessibilityIdentifier("chat.clipped") }
            if model.messages.isEmpty && model.error == nil && !showsInitialLoading {
                ContentUnavailableView(String(localized: "chat.empty"), systemImage: "bubble.left.and.bubble.right")
            }
            ForEach(shown) { item in
                timelineRow(item, firstResponse: firstResponse, lastResponse: lastResponse, imagesByMessage: imagesByMessage, activeAnchor: activeAnchor, runningSince: runningSince, bottom: bottom)
                    .id(item.id)
            }
            if activeAnchor == nil, model.outgoing.isEmpty, let runningSince {
                LiveRunLabel(since: runningSince, compacting: model.compacting, showsDivider: true, font: .subheadline)
            }
            // The live tail changes on every poll; keeping that read in its own view stops the whole timeline
            // from being rebuilt for each delta.
            LivePreviewRow(model: model)
            ForEach(model.outgoing) { prompt in
                OutgoingPromptRow(prompt: prompt).id(prompt.id)
            }
            // A prompt still on its way runs from the tap: its label sits under the bubble, where the recorded
            // prompt's label then takes over without a gap.
            if !model.outgoing.isEmpty, let runningSince {
                LiveRunLabel(since: runningSince, compacting: model.compacting, showsDivider: true, font: .subheadline)
            }
            if let error = model.error {
                Label(error, systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(.red).padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading).background(Color.red.opacity(0.055), in: RoundedRectangle(cornerRadius: 14))

            }
        }
        // The page's foot, so the marker below it is the true end of the content: anchoring that to the
        // bottom lands exactly where a drag to the end does.
        Color.clear.frame(height: 18)
        Color.clear.frame(height: 1).id("latest")
        }
        .padding(.horizontal, 18).padding(.top, 12)
            // A tap on the conversation puts the keyboard away; rows keep their own taps.
            .simultaneousGesture(TapGesture().onEnded { composerFocused = false })
    }
    /// One timeline item: its duration label, content and footer. Separate so the page body stays type-checkable.
    @ViewBuilder private func timelineRow(_ item: ConversationTimelineItem, firstResponse: [String: ConversationResponse], lastResponse: [String: ConversationResponse],
                                          imagesByMessage: [String: [ConversationImageReference]], activeAnchor: String?, runningSince: Date?, bottom: CGFloat) -> some View {
        let images = item.messages.flatMap { imagesByMessage[$0.id] ?? [] }
        VStack(alignment: .leading, spacing: 12) {
            if item.id == activeAnchor, let runningSince {
                LiveRunLabel(since: runningSince, compacting: model.compacting, showsDivider: true, font: .subheadline)
            } else if let response = firstResponse[item.id], let seconds = response.durationSeconds {
                ResponseRunLabel(seconds: seconds, recorded: response.recordedDuration)
            }
            if item.isActivity { ActivityGroupView(item: item, projectRoot: model.session.cwd, openFile: model.client.allows(.projectRead) ? { openProject(filePath: $0) } : nil, images: images, openImage: { selectedImage = $0 }, openDetail: openToolDetail, sessionID: model.session.id, client: model.client, generation: model.historyGeneration, isLatest: item.id == model.timelineItems.last?.id) }
            else {
                let prompt = item.first.kind.questionPrompt
                MessageRow(message: item.first, projectRoot: model.session.cwd, openFile: model.client.allows(.projectRead) ? { openProject(filePath: $0) } : nil, images: images, openImage: { selectedImage = $0 }, openDetail: openToolDetail,
                           pendingQuestion: prompt.flatMap { model.pendingQuestions[$0] }, questionsVerified: model.questionsVerified,
                           answering: model.answeringQuestion,
                           answerQuestion: model.client.canReplyFeed ? { answers in Task { await model.answer(prompt: prompt ?? "", selections: answers) } } : nil,
                           chosenAnswer: prompt.flatMap { model.answeredQuestions[$0] }, edgeBlur: bottom)
            }
            if let response = lastResponse[item.id], response.completed, case .prose = item.first.kind {
                ResponseFooter(response: response, text: model.responseText(response), quote: quote)
            }
        }
        // A waiting question's form blurs line by line instead (see `FeedQuestionView.edgeBlur`): as one row it
        // is taller than the screen, and rasterizing it whole on every frame made scrolling past it stutter. A
        // `visualEffect` rasterizes what it wraps even with every effect disabled, so this row opts out entirely.
    }
    /// Puts text into the follow-up draft as a Markdown quote, ahead of what is already typed.
    private func quote(_ text: String) {
        let quoted = text.split(separator: "\n", omittingEmptySubsequences: false).map { "> " + $0 }.joined(separator: "\n")
        model.draft = quoted + "\n\n" + model.draft
    }
    private func openToolDetail(_ messageID: String, _ field: String) {
        guard let generation = model.historyGeneration else { return }
        selectedToolDetail = ToolDetailReference(messageID: messageID, generation: generation, initialField: field)
    }
    /// Pages in earlier messages and keeps the message that was on top where it was.
    /// `pull` is the reader asking with the pull gesture: that gesture answers with its own spinner, so it must do
    /// work even when an automatic page loaded a moment ago.
    private func loadOlder(_ proxy: ScrollViewProxy, pull: Bool = false) async {
        let ids = model.timelineItems.map(\.id), first = window.range(in: ids).lowerBound
        guard !model.loadingOlder, pull || Date() >= nextPageAllowed, first < ids.count else { return }
        let anchor = ids[first]
        // Rows the phone already holds are laid out first; the Mac is asked only once every held row is on the page.
        if window.extend(in: ids) {
            nextPageAllowed = Date().addingTimeInterval(0.8)
            try? await Task.sleep(for: .milliseconds(50))
            scrollTrace.note("scroll window-page"); proxy.scrollTo(anchor, anchor: .top)
            return
        }
        // A person asking is not filtered by what the page believes: a stale `hasMore` is exactly what made the pull
        // do nothing, and asking the chain again costs one request that answers "no more" honestly.
        guard pull || model.hasMore else { return }
        nextPageAllowed = Date().addingTimeInterval(0.8)
        await model.older()
        // A page that brings nothing new is not the end of the record: the loader keeps its pause, and the reader
        // scrolling again asks for the next one. Only `hasMore == false` ends the paging.
        guard model.timelineItems.first?.id != anchor else { return }
        window.showFromFirst(in: model.timelineItems.map(\.id))
        // A scroll in the same update as the insertion is overridden by its layout; restore once the rows exist.
        try? await Task.sleep(for: .milliseconds(50))
        scrollTrace.note("scroll older-page"); proxy.scrollTo(anchor, anchor: .top)
        // The next page waits for the reader to reach the top again: chaining here fired while the list was still
        // laying out, and a long conversation froze.
        diagLog(.info, category: "open", "older page loaded messages=\(model.messages.count) items=\(model.timelineItems.count)")
    }
    /// A pull reads earlier messages while there are any, otherwise the latest; it redials only a link that is down.
    private func pullToRefresh(_ proxy: ScrollViewProxy) async {
        if shownLinkState != nil && shownLinkState != .connected { await reconnect(); return }
        // The pull is the same load as the automatic one; only its indicator belongs to the system, so the row's
        // own spinner stays out of the way while it is on screen.
        pulling = true
        defer { pulling = false }
        if model.hasMore || window.hidesEarlier(in: model.timelineItems.map(\.id)) { await loadOlder(proxy, pull: true) } else { await model.refresh() }
    }
    /// Scrolls to the newest message, then again while the freshly inserted rows finish measuring.
    ///
    /// A row's height is known only after it lays out, so the opening scroll of a long conversation can land
    /// short and leave the page above the newest message with nothing left to correct it.
    private func settleAtBottom(_ proxy: ScrollViewProxy, retries: Int = 3) {
        settleTask?.cancel()
        settleTask = Task { @MainActor in
            for attempt in 0...retries {
                guard !Task.isCancelled else { return }
                if attempt > 0 { try? await Task.sleep(for: .milliseconds(60)) }
                guard !Task.isCancelled, atLatest else { return }
                scrollTrace.note("scroll settle"); scrollToNewest(proxy)
            }
        }
    }
    /// Keeps the page at its end after content grew, for a moment.
    ///
    /// One scroll resolves against the layout of the moment, and a row that arrived in the same update has not
    /// been measured yet: the page can stop short of its new end. Asking again as the rows measure lands where
    /// the page really ends.
    private func follow(_ proxy: ScrollViewProxy) {
        guard atLatest else { return }
        scrollTrace.note("scroll follow"); scrollToNewest(proxy)
        followTask?.cancel()
        followTask = Task { @MainActor in
            for _ in 0..<3 {
                try? await Task.sleep(for: .milliseconds(90))
                // Nothing to correct once the end is in sight; the ask was only for the layout that had not
                // measured the page's new rows yet.
                guard !Task.isCancelled, atLatest, !userScrolling, !latestVisible else { return }
                scrollTrace.note("scroll follow again"); scrollToNewest(proxy)
            }
        }
    }
    /// Scrolls to the newest message.
    ///
    /// Anchoring the newest row itself puts its last line just above the composer, but leaves the page's own
    /// 18pt foot and the marker after it below the fold, so the page stops short of its real end: the reader
    /// still has to pull up once more to see the very bottom. The marker therefore takes the bottom anchor,
    /// which lands the page where a drag to the end would. That is right for a reply that fits, and wrong for
    /// one taller than the page: its first line would then be pushed off the top and the reader would open on
    /// the middle of it. A tall newest row starts at the top instead.
    ///
    /// Either way the newest row is the target rather than the page's end alone: a row inserted in the same
    /// update is placed before the marker after it, so asking for the row first puts the marker in place for
    /// the last attempt.
    private func scrollToNewest(_ proxy: ScrollViewProxy) {
        // The page's end is where a drag to the end lands, whatever the newest row's height: a reply
        // taller than the page opens at its last line too, because that is the newest content the reader
        // came back for. Asking for the row first builds it, so the end marker lands where it really is.
        if let newest = model.timelineItems.last?.id { proxy.scrollTo(newest, anchor: .bottom) }
        proxy.scrollTo("latest", anchor: .bottom)
    }
    /// The scrolling page: the timeline and everything that follows, moves or restores its position.
    private func timelineScroller() -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                timeline(bottom: scrollHeight) { Task { await loadOlder(proxy) } }
            }
            // A page at its end keeps its end as content grows, so a sent prompt and the reply under it arrive
            // without the page moving on its own.
            .defaultScrollAnchor(.bottom)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                if abs(height - scrollHeight) > 0.5 { scrollHeight = height }
            }
            .scrollClipDisabled()
            .coordinateSpace(name: "chatTimeline")
            // Whether the newest content is in sight, measured by the scroll view itself. Its offset counts from
            // under the header while its container height leaves the header and composer out, so adding the two
            // stopped a header's height short of the end: a page dragged to its end by hand still read as away
            // from it and kept the latest button. The visible rect reaches under the composer; what the reader
            // sees ends where the composer begins. The page's foot is not content.
            .onScrollGeometryChange(for: Bool.self) { geometry in
                let seen = geometry.visibleRect.maxY - geometry.contentInsets.bottom
                return seen >= geometry.contentSize.height - pageTail - 8
            } action: { old, atEnd in
                _ = old
                bottomVisible(atEnd)
            }
            // Content that shrank under a resting page (a row collapsing) leaves the offset
            // past the new end. A scroll view keeps such an offset until it is dragged, and since the end is "in
            // sight" nothing offered the way back: the last rows sat under the header above a page of blank. Out of
            // a reader's own scroll, the page goes back to its end.
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentSize.height > geometry.containerSize.height
                    && geometry.visibleRect.maxY - geometry.contentInsets.bottom > geometry.contentSize.height + 40
            } action: { _, past in
                guard past, !userScrolling else { return }
                scrollTrace.note("scroll past-end"); atLatest = true; scrollToNewest(proxy)
            }
            .modifier(TimelineScrollInteraction(userScrolling: $userScrolling, atLatest: $atLatest, latestVisible: latestVisible))
            .onChange(of: userScrolling) { _, scrolling in
                scrollTrace.note("userScrolling=\(scrolling)")
                if scrolling { holdingPlace = false }
            }
            .onChange(of: atLatest) { _, value in
                scrollTrace.note("atLatest=\(value) hold=\(holdingPlace)")
                // Away from the newest row the rows above the reader stay laid out; back at it, a stretch the
                // reader grew while reading back returns to the newest rows.
                let ids = model.timelineItems.map(\.id)
                if value { window.settle(in: ids) } else { window.pin(in: ids) }
            }
            .modifier(ScrollJumpTrace(trace: scrollTrace))
            // A card opened at the newest message would otherwise be carried off by the next one to arrive.
            .environment(\.holdPlace) { scrollTrace.toggled("atLatest=\(atLatest) latestVisible=\(latestVisible)"); atLatest = false; holdingPlace = true }
            .scrollDismissesKeyboard(.interactively)
            // The pull is read from the scroll itself rather than from the system's refresh control: that control
            // showed its own spinner beside the timeline's, and it only arms in states this page does not always
            // sit in. Overscrolling past the top now loads one earlier page with the same indicator as every other
            // load.
            .onScrollGeometryChange(for: Bool.self) { geometry in geometry.contentOffset.y + geometry.contentInsets.top < -56 } action: { _, pulled in
                guard pulled else { return }
                Task { await loadOlder(proxy, pull: true) }
            }
            // Offered only while newest content is out of sight: a page that rests at its end, by hand or after a
            // card closed, has nowhere to go back to.
            .overlay(alignment: .bottom) {
                if !latestVisible && !atLatest {
                    latestButton(proxy)
                }
            }
            // The first read's spinner sits in the middle of the page, not in the timeline: a timeline holding a
            // single row would rest it against the composer, half under it.
            .overlay {
                if showsInitialLoading {
                    ProgressView(String(localized: "chat.loading")).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .onChange(of: model.timelineItems.last?.id) { _, _ in
                if !initiallyScrolled && !model.messages.isEmpty { settleAtBottom(proxy); initiallyScrolled = true }
                else if atLatest {
                    // A long run watched from the end keeps adding rows; the stretch laid out stays bounded.
                    window.settle(in: model.timelineItems.map(\.id))
                    scrollTrace.note("scroll new-item"); follow(proxy)
                }
            }
            // The transcript was rewritten under the page (a compaction): every row on screen was replaced, so the
            // page's offset no longer names anything and can rest past the shorter end — the latest is what is left.
            .onChange(of: model.replacementCount) { _, _ in
                scrollTrace.note("scroll replaced"); window = TimelineWindow(); atLatest = true; settleAtBottom(proxy, retries: 4)
            }
            .onChange(of: model.latestMessageText) { _, _ in if atLatest { scrollTrace.note("scroll new-text"); follow(proxy) } }
            .onChange(of: model.preview) { _, _ in if atLatest { scrollTrace.note("scroll preview"); follow(proxy) } }
            // Opening a cached conversation re-enters with its follow state; start from the last message.
            .onAppear {
                diagLog(.info, category: "open", "page appeared messages=\(model.messages.count)")
                userScrolling = false
                // Coming back from a pushed page — the preview, a tool detail, the timing sheet — is not
                // opening the conversation again: the reader's place and any expanded card stay as they were.
                guard !openedConversation else { return }
                openedConversation = true
                atLatest = true; holdingPlace = false
                initialScroll = Task {
                    // Show the conversation read last, then settle once the fresh read lands.
                    await model.restoreStored()
                    guard !Task.isCancelled, !model.messages.isEmpty else { return }
                    initiallyScrolled = true; settleAtBottom(proxy, retries: 6)
                }
            }
            .onDisappear { settleTask?.cancel(); settleTask = nil; followTask?.cancel(); followTask = nil; initialScroll?.cancel(); initialScroll = nil }
            // A prompt this phone sent lands at the end of the conversation, above the composer, where the reader
            // typed it; the reply then grows under it and the page follows. It used to be lifted to the top of the
            // page over a page of blank room left for the reply: the page jumped up on every send, sat blank, and a
            // miscounted room pushed the prompt half under the header.
            .onChange(of: model.jumpToLatest) { _, _ in
                holdingPlace = false; atLatest = true
                scrollTrace.note("scroll after-send"); follow(proxy)
            }
            .environment(\.selectText) { text, monospaced in selecting = SelectTextPage.Request(text: text, monospaced: monospaced) }
        }
    }
    /// The input bar and the actions beside it; its own view keeps the page's body type-checkable.
    private var composer: some View {
        ChatComposer(draft: $model.draft, focused: $composerFocused, canSend: model.canSend, busy: model.busy, working: model.hasActiveResponse,
                     images: model.imageDraft.images, removeImage: model.imageDraft.remove,
                     send: { Task { await model.send() } }, stop: { Task { await model.interrupt() } },
                     canReadProject: model.client.allows(.projectRead), canReadFeed: model.client.allows(.feedRead),
                     showProject: { openProject() }, showFeed: { showFeed = true },
                     hasImages: !model.imageDraft.images.isEmpty,
                     sendBlocked: model.recoveryBlocked || model.imageDraft.loading || model.speech.active,
                     showPhotos: { showPhotos() },
                     dictating: model.speech.state == .recording,
                     startVoice: { Task { await model.speech.start() } }, finishVoice: { model.speech.finish() },
                     showImageFiles: { showingImageFiles = true },
                     maxLines: max(3, Int((pageHeight * 0.5 - 120) / 22)))
    }
    private func showPhotos() {
        guard model.imageDraft.images.count < 4 else { model.imageDraft.error = String(localized: "error.image"); return }
        photoItems = []; showingPhotos = true
    }
    /// The blank height after the newest content: the page's foot and end marker the timeline lays out.
    private let pageTail: CGFloat = 19
    /// The page's follow decision, taken from the marker's position each time it is re-measured.
    private func bottomVisible(_ visible: Bool) {
        // Scrolling reports every frame; only a real change may invalidate the timeline.
        if latestVisible != visible { latestVisible = visible }
        if userScrolling || !atLatest {
            // While the page holds its place, the newest row coming into view does not resume following.
            if !holdingPlace, atLatest != visible { atLatest = visible }
        }
    }
    /// The way back to the page's end after a scroll away.
    private func latestButton(_ proxy: ScrollViewProxy) -> some View {
        Button {
            holdingPlace = false; atLatest = true
            withAnimation { scrollTrace.note("scroll latest-button"); scrollToNewest(proxy) }
        } label: {
            Image(systemName: "arrow.down")
        }
        .floatingIconButton().accessibilityLabel(String(localized: "chat.latest"))
        // A tap that lands just outside a 44-point circle is a tap on the page; this keeps the whole visible
        // control, and a little more, his to press.
        .contentShape(Circle().inset(by: -8))
        .accessibilityIdentifier("chat.latest").padding(.bottom, 10)
    }
    /// The menu's refresh redials a link that may be dead before reading, and shows the dial while it happens.
    private func reconnect() async {
        if let sharedRetry { await sharedRetry() }
        else { if linkState != .connected { linkState = .connecting }; await model.client.reconnect() }
        await model.refresh()
    }
    private var header: some View {
        HStack(spacing: 12) {
            Button { dismiss() } label: { Image(systemName: "chevron.left") }
                .floatingIconButton().accessibilityLabel(String(localized: "chat.back")).accessibilityIdentifier("chat.back")
            VStack(alignment: .leading, spacing: 3) {
                Text(model.shownTitle).font(.subheadline.weight(.semibold)).lineLimit(1)
                AgentModelMenu(subtitle: [model.session.agent.capitalized, model.modelLabel ?? "", hostName].filter { !$0.isEmpty }.joined(separator: " · "),
                               current: model.modelLabel, choices: model.canSwitchModel ? model.modelChoices : nil,
                               enabled: !model.busy && !model.working && model.pendingSend == nil) { name, label in
                    Task { await model.switchModel(to: name, label: label) }
                }
                .equatable()
            }.frame(maxWidth: .infinity, alignment: .leading)
            if model.canMirrorTerminal {
                Button {
                    composerFocused = false
                    withAnimation(.easeInOut(duration: 0.18)) { showTerminalMirror.toggle() }
                } label: {
                    Image(systemName: showTerminalMirror ? "bubble.left.and.bubble.right" : "terminal")
                        .foregroundStyle(Color.primary)
                }
                .floatingIconButton()
                .accessibilityLabel(String(localized: showTerminalMirror ? "chat.mirror_close" : "chat.mirror_open"))
                .accessibilityIdentifier("chat.mirror_toggle")
                .accessibilityAddTraits(showTerminalMirror ? .isSelected : [])
            }
            Menu {
                if model.client.allows(.conversationControl) {
                    Button { renameDraft = model.shownTitle; showRename = true } label: { Label(String(localized: "chat.rename"), systemImage: "pencil") }.accessibilityIdentifier("chat.rename")
                }
                Button { showTiming = true } label: { Label(String(localized: "chat.timing"), systemImage: "clock") }.accessibilityIdentifier("chat.timing")
                if model.client.allows(.projectRead) { Button { openProject() } label: { Label(String(localized: "project.title"), systemImage: "doc.text.magnifyingglass") }.accessibilityIdentifier("chat.project") }
                if model.client.allows(.feedRead) { Button { showFeed = true } label: { Label(String(localized: "feed.title"), systemImage: "checkmark.bubble") }.accessibilityIdentifier("chat.feed") }
                Button { Task { await reconnect() } } label: { Label(String(localized: "chat.refresh"), systemImage: "arrow.clockwise") }
                if model.canSend {
                    Button { Task { await model.interrupt() } } label: { Label(String(localized: "chat.stop"), systemImage: "stop.circle") }
                    Button(role: .destructive) { confirmHardStop = true } label: { Label(String(localized: "chat.hard_stop"), systemImage: "stop.circle.fill") }
                }
            } label: { Image(systemName: "ellipsis").font(.system(size: 22, weight: .medium)).modifier(FloatingGlassCircle()) }
                .tint(.primary).accessibilityLabel(String(localized: "chat.more")).accessibilityIdentifier("chat.more")
        }.padding(.horizontal, MobileDesign.pageInset).padding(.vertical, 8)
    }

    /// Subtle translucent top pill shown when the mirror header auto-hides; tapping or pulling down reveals the header.
    private var mirrorHeaderRevealPill: some View {
        Button {
            showMirrorHeaderWithAutoHide()
        } label: {
            HStack(spacing: 4) {
                Capsule()
                    .fill(mirrorChrome.secondaryInk.opacity(0.65))
                    .frame(width: 24, height: 3.5)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(mirrorChrome.secondaryInk)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(mirrorChrome.revealPillBackground, in: Capsule())
            .overlay(Capsule().stroke(mirrorChrome.keyBorder, lineWidth: 0.5))
            .frame(minWidth: 64, minHeight: 44, alignment: .top)
            .padding(.top, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .gesture(
            DragGesture(minimumDistance: 12)
                .onEnded { value in
                    if value.translation.height > 12 {
                        showMirrorHeaderWithAutoHide()
                    }
                }
        )
        .accessibilityLabel(String(localized: "mirror.header.show"))
        .accessibilityIdentifier("mirror.header.reveal")
    }

    private func showMirrorHeaderWithAutoHide() {
        mirrorHeaderHideTask?.cancel()
        withAnimation(.easeInOut(duration: 0.22)) {
            mirrorHeaderVisible = true
        }
        mirrorHeaderHideTask = Task { @MainActor in
            do { try await Task.sleep(for: .seconds(3.5)) } catch { return }
            guard showTerminalMirror else { return }
            withAnimation(.easeInOut(duration: 0.24)) {
                mirrorHeaderVisible = false
            }
        }
    }

    private func hideMirrorHeader() {
        mirrorHeaderHideTask?.cancel()
        mirrorHeaderHideTask = nil
        guard mirrorHeaderVisible else { return }
        withAnimation(.easeInOut(duration: 0.2)) {
            mirrorHeaderVisible = false
        }
    }
}

/// The agent's live tail. It is deliberately a separate view: reading `model.preview` in the timeline's body
/// made every delta re-evaluate the whole page.
private struct LivePreviewRow: View {
    let model: ConversationModel
    var body: some View {
        if let preview = model.preview {
            VStack(alignment: .leading, spacing: 10) {
                Label(String(localized: "chat.preview"), systemImage: "ellipsis.bubble").font(.caption).foregroundStyle(.secondary)
                MarkdownMessageView(text: preview)
            }
        }
    }
}
