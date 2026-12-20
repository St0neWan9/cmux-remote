import SwiftUI
import TermRemoteCore
import TermRemoteClient

struct ProjectView: View {
    @Bindable var model: ProjectModel
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @State private var showPathBar = false
    @FocusState private var pathFocused: Bool

    init(model: ProjectModel) {
        self.model = model
    }

    init(session: SessionDescriptor, client: RemoteClient, initialPath: String = "") {
        self.model = ProjectModel(session: session, client: client, initialPath: initialPath)
    }

    var body: some View {
        let directoryEntries = model.directoryEntries
        let entries = model.entries
        let content = model.content
        let resource = model.resource
        let busy = model.busy
        let error = model.error

        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let error {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                }

                switch resource {
                case .files:
                    directoryList(entries: directoryEntries, busy: busy)
                case .changes:
                    changesList(entries: entries, busy: busy)
                case .file:
                    fileContentView(content: content, busy: busy)
                case .diff:
                    diffContentView(content: content, busy: busy)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.white.ignoresSafeArea())
        .background(InteractivePopInstaller())
        .toolbar(.hidden, for: .navigationBar)
        .safeAreaInset(edge: .top, spacing: 0) {
            topChrome(resource: resource, busy: busy)
        }
        .environment(\.colorScheme, .light)
        .modifier(ConditionalEdgeBackSwipe(back: { dismiss() }))
        .accessibilityAction(.escape) { dismiss() }
        .onDisappear { model.suspendReads() }
        .onChange(of: phase) { _, value in if value != .active { model.suspendReads() } }
        .task(id: phase) {
            guard phase == .active else { model.suspendReads(); return }
            model.resumeReads()
            await model.loadIfNeeded()
        }
    }

    @ViewBuilder
    private func topChrome(resource: ProjectModel.Resource, busy: Bool) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 38, height: 38)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "page.back"))
                .accessibilityIdentifier("page.back")

                if resource == .file {
                    fileHeaderCenter
                    fileHeaderTrailing(busy: busy)
                } else {
                    browseModeSwitcher(resource: resource, busy: busy)
                    browseHeaderTrailing(resource: resource, busy: busy)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color.white)

            if showPathBar {
                inlinePathBar(busy: busy)
            }

            if model.canNavigateUp {
                parentNavigationStrip(resource: resource, busy: busy)
            }

            Rectangle()
                .fill(Color(uiColor: .separator).opacity(0.35))
                .frame(height: 0.5)
        }
        .background(Color.white)
    }

    private var fileHeaderCenter: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(model.fileName.isEmpty ? String(localized: "project.file") : model.fileName)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.middle)
            if !model.fileParentDirectory.isEmpty {
                Text(model.fileParentDirectory)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func fileHeaderTrailing(busy: Bool) -> some View {
        let format = model.fileFormat
        if format.supportsRenderedView {
            let isRendered = model.presentation == .rendered
            Button {
                model.presentation = isRendered ? .source : .rendered
            } label: {
                Text(String(localized: isRendered ? "project.view_source" : "project.view_rendered"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.accentColor.opacity(0.10), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("project.view_mode")
        }

        if busy {
            ProgressView()
                .controlSize(.small)
                .frame(width: 34, height: 34)
        } else {
            Menu {
                if !model.content.isEmpty {
                    Button { UIPasteboard.general.string = model.content } label: {
                        Label(String(localized: "project.copy"), systemImage: "doc.on.doc")
                    }
                    ShareLink(item: model.content) {
                        Label(String(localized: "project.share"), systemImage: "square.and.arrow.up")
                    }
                }
                Button { Task { await model.reload() } } label: {
                    Label(String(localized: "chat.refresh"), systemImage: "arrow.clockwise")
                }
                if !model.activePath.isEmpty {
                    Button {
                        let path = model.activePath
                        Task { await model.openDiff(path: path, from: model.fileOrigin) }
                    } label: {
                        Label(String(localized: "project.diff"), systemImage: "arrow.left.arrow.right")
                    }
                }
                Button {
                    showPathBar.toggle()
                    if showPathBar { pathFocused = true }
                } label: {
                    Label(String(localized: "project.open_path"), systemImage: "magnifyingglass")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(String(localized: "chat.more"))
        }
    }

    private func browseModeSwitcher(resource: ProjectModel.Resource, busy: Bool) -> some View {
        HStack(spacing: 2) {
            modeTab(title: String(localized: "project.files"), selected: resource == .files, id: "project.files", disabled: busy) {
                Task { await model.load(.files) }
            }
            modeTab(title: String(localized: "project.changes_short"), selected: resource == .changes, id: "project.changes", disabled: busy) {
                Task { await model.load(.changes) }
            }
            modeTab(title: String(localized: "project.diff"), selected: resource == .diff, id: "project.diff", disabled: busy) {
                Task { await model.openDiff(path: "", from: .files) }
            }
        }
        .padding(3)
        .background(Color.black.opacity(0.05), in: Capsule())
        .frame(maxWidth: .infinity)
    }

    private func modeTab(title: String, selected: Bool, id: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.footnote.weight(selected ? .semibold : .regular))
                .foregroundStyle(selected ? Color.primary : Color.secondary)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(selected ? Color.white : Color.clear, in: Capsule())
                .shadow(color: selected ? Color.black.opacity(0.06) : .clear, radius: 2, y: 1)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityIdentifier(id)
    }

    @ViewBuilder
    private func browseHeaderTrailing(resource: ProjectModel.Resource, busy: Bool) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.16)) { showPathBar.toggle() }
            if showPathBar { pathFocused = true }
        } label: {
            Image(systemName: showPathBar ? "xmark" : "magnifyingglass")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(showPathBar ? Color.accentColor : Color.secondary)
                .frame(width: 34, height: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "project.open_path"))

        if busy {
            ProgressView()
                .controlSize(.small)
                .frame(width: 34, height: 36)
        } else if resource == .diff && !model.content.isEmpty {
            Menu {
                Button { UIPasteboard.general.string = model.content } label: {
                    Label(String(localized: "project.copy"), systemImage: "doc.on.doc")
                }
                ShareLink(item: model.content) {
                    Label(String(localized: "project.share"), systemImage: "square.and.arrow.up")
                }
                Button { Task { await model.reload() } } label: {
                    Label(String(localized: "chat.refresh"), systemImage: "arrow.clockwise")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 34, height: 36)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(String(localized: "chat.more"))
        } else {
            Button { Task { await model.reload() } } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 34, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "chat.refresh"))
        }
    }

    private func inlinePathBar(busy: Bool) -> some View {
        HStack(spacing: 8) {
            TextField(String(localized: "project.path"), text: $model.filePath)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.footnote.monospaced())
                .submitLabel(.go)
                .focused($pathFocused)
                .onSubmit {
                    let target = model.filePath.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !target.isEmpty else { return }
                    showPathBar = false
                    Task { await model.openFile(target, from: .files) }
                }
                .accessibilityIdentifier("project.path")

            Button(String(localized: "project.file")) {
                let target = model.filePath.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !target.isEmpty else { return }
                showPathBar = false
                Task { await model.openFile(target, from: .files) }
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Color.accentColor)
            .buttonStyle(.plain)
            .disabled(busy || model.filePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityIdentifier("project.file")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(uiColor: .secondarySystemBackground).opacity(0.65), in: RoundedRectangle(cornerRadius: 10))
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }

    @ViewBuilder
    private func parentNavigationStrip(resource: ProjectModel.Resource, busy: Bool) -> some View {
        HStack(spacing: 8) {
            Button {
                Task { await model.navigateUp() }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.up.left")
                        .font(.system(size: 11, weight: .semibold))
                    Text(upButtonLabel(for: resource))
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.head)
                }
                .foregroundStyle(Color.accentColor)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(busy)
            .accessibilityLabel(String(localized: "project.go_up"))
            .accessibilityIdentifier("project.dir.parent")

            if resource == .files {
                Rectangle()
                    .fill(Color(uiColor: .separator).opacity(0.4))
                    .frame(width: 0.5, height: 14)

                compactBreadcrumbs(busy: busy)
            } else {
                Spacer(minLength: 8)
                if model.truncated {
                    Text(String(localized: "project.truncated"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else if resource == .file, let badge = model.fileFormat.badgeLabel {
                    Text(badge)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 34)
        .background(Color.black.opacity(0.02))
    }

    private func upButtonLabel(for resource: ProjectModel.Resource) -> String {
        switch resource {
        case .file:
            if model.fileOrigin == .changes {
                return String(localized: "project.changes_short")
            }
            let parent = model.fileParentDirectory
            if parent.isEmpty { return String(localized: "project.root") }
            return parent.split(separator: "/").last.map(String.init) ?? parent
        case .diff:
            return String(localized: "project.changes_short")
        case .files, .changes:
            return String(localized: "project.go_up")
        }
    }

    private func compactBreadcrumbs(busy: Bool) -> some View {
        let segments = model.directoryPath.split(separator: "/").map(String.init)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                Button {
                    Task { await model.openDirectory("") }
                } label: {
                    Text(String(localized: "project.root"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .disabled(busy)

                ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                    Text("/")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                    let target = segments.prefix(index + 1).joined(separator: "/")
                    let isCurrent = index == segments.count - 1
                    Button {
                        if !isCurrent { Task { await model.openDirectory(target) } }
                    } label: {
                        Text(segment)
                            .font(.caption.weight(isCurrent ? .semibold : .regular))
                            .foregroundStyle(isCurrent ? Color.primary : Color.secondary)
                    }
                    .buttonStyle(.plain)
                    .disabled(busy)
                }
            }
        }
    }

    @ViewBuilder
    private func directoryList(entries: [ProjectFileEntry], busy: Bool) -> some View {
        if model.directoryTruncated {
            Text(String(localized: "project.truncated"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
                .padding(.top, 8)
        }
        if entries.isEmpty && !busy {
            Text(String(localized: "project.empty_files"))
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
                .padding(.vertical, 20)
        } else if entries.isEmpty && busy {
            HStack { Spacer(); ProgressView(); Spacer() }
                .padding(.vertical, 32)
        } else {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(entries) { entry in
                    let format = entry.isDirectory ? .plain : ProjectFileFormat.detect(path: entry.path)
                    Button {
                        if entry.isDirectory {
                            Task { await model.openDirectory(entry.path) }
                        } else {
                            Task { await model.openFile(entry.path, from: .files) }
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: entry.isDirectory ? "folder.fill" : Self.fileIcon(for: format))
                                .font(.subheadline)
                                .foregroundStyle(entry.isDirectory ? Color.accentColor : Color.secondary)
                                .frame(width: 20)
                            Text(entry.name)
                                .font(.callout)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if let tag = format.shortTag {
                                Text(tag)
                                    .font(.caption2.monospaced().weight(.semibold))
                                    .foregroundStyle(Color.accentColor)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 4))
                            }
                            if let size = entry.size {
                                Text(Self.formattedSize(size))
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(busy)
                    .accessibilityIdentifier("project.entry." + entry.path)

                    Divider()
                        .padding(.leading, 44)
                }
            }
        }
    }

    @ViewBuilder
    private func changesList(entries: [ProjectChange], busy: Bool) -> some View {
        if entries.isEmpty && !busy {
            Text(String(localized: "project.empty_changes"))
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
                .padding(.vertical, 20)
        } else if entries.isEmpty && busy {
            HStack { Spacer(); ProgressView(); Spacer() }
                .padding(.vertical, 32)
        } else {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(entries) { change in
                    Button {
                        if change.status.contains("D") {
                            Task { await model.openDiff(path: change.path, from: .changes) }
                        } else {
                            Task { await model.openFile(change.path, from: .changes) }
                        }
                    } label: {
                        HStack(alignment: .center, spacing: 10) {
                            Text(change.status)
                                .font(.caption2.monospaced().weight(.semibold))
                                .foregroundStyle(.secondary)
                                .frame(minWidth: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(change.path)
                                    .font(.callout)
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                if let previous = change.previousPath {
                                    Text(previous + " → " + change.path)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.head)
                                }
                            }
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(busy)
                    .accessibilityIdentifier("project.change." + change.path)

                    Divider()
                        .padding(.leading, 46)
                }
            }
        }
    }

    @ViewBuilder
    private func fileContentView(content: String, busy: Bool) -> some View {
        let format = model.fileFormat
        if content.isEmpty && busy {
            HStack { Spacer(); ProgressView(); Spacer() }
                .padding(.vertical, 36)
        } else if content.isEmpty {
            Text(String(localized: "project.empty_content"))
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
                .padding(.vertical, 20)
        } else if model.presentation == .rendered && format == .markdown {
            MarkdownMessageView(text: content)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("project.markdown")
        } else {
            CodeFileView(
                text: content,
                format: format,
                highlighted: model.presentation == .rendered && format.isCodeLanguage
            )
        }
    }

    @ViewBuilder
    private func diffContentView(content: String, busy: Bool) -> some View {
        if content.isEmpty && busy {
            HStack { Spacer(); ProgressView(); Spacer() }
                .padding(.vertical, 36)
        } else if content.isEmpty {
            Text(String(localized: "project.empty_content"))
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
                .padding(.vertical, 20)
        } else {
            if model.truncated {
                Text(String(localized: "project.truncated"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 14)
                    .padding(.top, 8)
            }
            CodeFileView(text: content, format: .plain, highlighted: false)
        }
    }

    private static func fileIcon(for format: ProjectFileFormat) -> String {
        switch format {
        case .markdown: return "doc.richtext"
        case .python, .javascript, .typescript: return "chevron.left.forwardslash.chevron.right"
        case .plain: return "doc.text"
        }
    }

    private static func formattedSize(_ bytes: Int) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        let kb = Double(bytes) / 1024.0
        if kb < 1024 { return String(format: "%.1f KB", kb) }
        return String(format: "%.1f MB", kb / 1024.0)
    }
}
