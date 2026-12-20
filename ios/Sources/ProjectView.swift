import SwiftUI
import TermRemoteCore
import TermRemoteClient

struct ProjectView: View {
    @State private var model: ProjectModel
    @Environment(\.scenePhase) private var phase
    init(session: SessionDescriptor, client: RemoteClient, initialPath: String = "") {
        _model = State(initialValue: ProjectModel(session: session, client: client, initialPath: initialPath))
    }
    var body: some View {
        let directoryEntries = model.directoryEntries
        let entries = model.entries
        let content = model.content
        let resource = model.resource
        let busy = model.busy
        let error = model.error
        WhitePage(title: String(localized: "project.title")) {
            ScrollView {
                VStack(alignment: .leading, spacing: MobileDesign.sectionGap) {
                    TextField(String(localized: "project.path"), text: $model.filePath).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .submitLabel(.go).onSubmit { Task { await model.openFile(model.filePath) } }.accessibilityIdentifier("project.path")
                        .modifier(FloatingInput())
                    ActionRow {
                        Button(String(localized: "project.files")) { Task { await model.load(.files) } }
                            .buttonStyle(FloatingButtonStyle(prominent: resource == .files))
                            .accessibilityIdentifier("project.files")
                        Button(String(localized: "project.file")) { Task { await model.openFile(model.filePath) } }
                            .buttonStyle(FloatingButtonStyle(prominent: resource == .file))
                            .disabled(model.filePath.isEmpty)
                            .accessibilityIdentifier("project.file")
                        Button(String(localized: "project.diff")) { Task { await model.load(.diff) } }
                            .buttonStyle(FloatingButtonStyle(prominent: resource == .diff))
                            .accessibilityIdentifier("project.diff")
                        Button(String(localized: "project.changes")) { Task { await model.load(.changes) } }
                            .buttonStyle(FloatingButtonStyle(prominent: resource == .changes))
                            .accessibilityIdentifier("project.changes")
                    }.buttonStyle(FloatingButtonStyle()).disabled(busy)
                    if busy { ProgressView() }
                    if let error { Text(error).foregroundStyle(.red) }

                    switch resource {
                    case .files:
                        directoryBrowser(entries: directoryEntries, busy: busy)
                    case .changes:
                        if entries.isEmpty && !busy { Text(String(localized: "project.empty_changes")).foregroundStyle(.secondary) }
                        ForEach(entries) { change in
                            Button {
                                if change.status.contains("D") {
                                    model.filePath = change.path
                                    Task { await model.load(.diff) }
                                } else {
                                    Task { await model.openFile(change.path) }
                                }
                            } label: {
                                HStack(alignment: .top, spacing: 12) {
                                    Text(change.status).font(.caption.monospaced()).foregroundStyle(.secondary)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(change.path).font(.callout).frame(maxWidth: .infinity, alignment: .leading)
                                        if let previous = change.previousPath { Text(previous + " → " + change.path).font(.caption).foregroundStyle(.secondary) }
                                    }
                                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                                }.frame(minHeight: 44).contentShape(Rectangle())
                            }.buttonStyle(.plain).disabled(busy).accessibilityIdentifier("project.change." + change.path)
                        }
                    case .file:
                        fileContentView(content: content, busy: busy)
                    case .diff:
                        if model.truncated { Label(String(localized: "project.truncated"), systemImage: "text.badge.minus").font(.footnote).foregroundStyle(.secondary) }
                        if content.isEmpty && !busy { Text(String(localized: "project.empty_content")).foregroundStyle(.secondary) }
                        if !content.isEmpty {
                            CodeFileView(text: content, format: .plain, highlighted: false)
                            copyShareRow(content: content)
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(MobileDesign.pageInset)
            }
        }.onDisappear { model.suspendReads() }
        .onChange(of: phase) { _, value in if value != .active { model.suspendReads() } }
        .task(id: phase) {
            guard phase == .active else { model.suspendReads(); return }
            model.resumeReads(); await model.reload()
        }
    }

    @ViewBuilder
    private func directoryBrowser(entries: [ProjectFileEntry], busy: Bool) -> some View {
        let segments = model.directoryPath.split(separator: "/").map(String.init)
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Button {
                    Task { await model.openDirectory("") }
                } label: {
                    Label(String(localized: "project.root"), systemImage: "folder")
                        .font(.footnote.weight(segments.isEmpty ? .semibold : .regular))
                        .foregroundStyle(segments.isEmpty ? Color.accentColor : Color.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color(uiColor: .secondarySystemBackground), in: Capsule())
                }.buttonStyle(.plain).disabled(busy)

                ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                    Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                    let target = segments.prefix(index + 1).joined(separator: "/")
                    let isCurrent = index == segments.count - 1
                    Button {
                        Task { await model.openDirectory(target) }
                    } label: {
                        Text(segment)
                            .font(.footnote.weight(isCurrent ? .semibold : .regular))
                            .foregroundStyle(isCurrent ? Color.accentColor : Color.secondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color(uiColor: .secondarySystemBackground), in: Capsule())
                    }.buttonStyle(.plain).disabled(busy)
                }
            }
        }

        if !model.directoryPath.isEmpty {
            Button {
                Task { await model.openParentDirectory() }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "arrow.up.left").font(.callout).foregroundStyle(.secondary).frame(width: 22)
                    Text("..").font(.callout.monospaced()).foregroundStyle(.secondary)
                    Spacer()
                }.frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(busy).accessibilityIdentifier("project.dir.parent")
        }

        if model.directoryTruncated {
            Label(String(localized: "project.truncated"), systemImage: "text.badge.minus").font(.footnote).foregroundStyle(.secondary)
        }
        if entries.isEmpty && !busy {
            Text(String(localized: "project.empty_files")).foregroundStyle(.secondary)
        }

        LazyVStack(alignment: .leading, spacing: 2) {
            ForEach(entries) { entry in
                let format = entry.isDirectory ? .plain : ProjectFileFormat.detect(path: entry.path)
                Button {
                    if entry.isDirectory {
                        Task { await model.openDirectory(entry.path) }
                    } else {
                        Task { await model.openFile(entry.path) }
                    }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: entry.isDirectory ? "folder.fill" : Self.fileIcon(for: format))
                            .font(.callout)
                            .foregroundStyle(entry.isDirectory ? Color.accentColor : Color.secondary)
                            .frame(width: 22)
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
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                        }
                        if let size = entry.size {
                            Text(Self.formattedSize(size))
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(busy).accessibilityIdentifier("project.entry." + entry.path)
            }
        }
    }

    @ViewBuilder
    private func fileContentView(content: String, busy: Bool) -> some View {
        let format = model.fileFormat
        if !content.isEmpty || format.supportsRenderedView {
            HStack(spacing: 10) {
                if let badge = format.badgeLabel {
                    Text(badge)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.accentColor.opacity(0.12), in: Capsule())
                }
                Spacer()
                if format.supportsRenderedView {
                    Picker(String(localized: "project.view_mode"), selection: $model.presentation) {
                        Text(String(localized: "project.view_rendered")).tag(ProjectModel.PresentationMode.rendered)
                        Text(String(localized: "project.view_source")).tag(ProjectModel.PresentationMode.source)
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 180)
                    .accessibilityIdentifier("project.view_mode")
                }
            }
        }

        if model.truncated {
            Label(String(localized: "project.truncated"), systemImage: "text.badge.minus").font(.footnote).foregroundStyle(.secondary)
        }
        if content.isEmpty && !busy {
            Text(String(localized: "project.empty_content")).foregroundStyle(.secondary)
        }
        if !content.isEmpty {
            if model.presentation == .rendered && format == .markdown {
                MarkdownMessageView(text: content)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(uiColor: .secondarySystemBackground).opacity(0.55), in: RoundedRectangle(cornerRadius: 16))
                    .accessibilityIdentifier("project.markdown")
            } else {
                CodeFileView(
                    text: content,
                    format: format,
                    highlighted: model.presentation == .rendered && format.isCodeLanguage
                )
            }
            copyShareRow(content: content)
        }
    }

    private func copyShareRow(content: String) -> some View {
        ActionRow {
            Button { UIPasteboard.general.string = content } label: { Label(String(localized: "project.copy"), systemImage: "doc.on.doc") }
            ShareLink(item: content) { Label(String(localized: "project.share"), systemImage: "square.and.arrow.up") }
        }.buttonStyle(FloatingButtonStyle())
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
