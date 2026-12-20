import Foundation
import Observation
import TermRemoteCore
import TermRemoteClient

@MainActor @Observable
final class ProjectModel {
    enum Resource: Equatable, Sendable { case files, changes, file, diff }
    enum PresentationMode: Equatable, Sendable { case rendered, source }
    enum FileOrigin: Equatable, Sendable { case files, changes }

    var filePath: String
    var resource: Resource
    var fileOrigin: FileOrigin = .files
    var directoryPath = ""
    var directoryEntries: [ProjectFileEntry] = []
    var directoryTruncated = false
    var entries: [ProjectChange] = []
    var content = ""
    var loadedPath = ""
    var truncated = false
    var presentation: PresentationMode = .rendered
    var hasLoadedCurrent = false
    var busy = false
    var error: String?

    private let reads = ReadRequestOwner()
    private var readsEnabled = true
    private let read: @Sendable (String, [String: String]) async throws -> TextFileSnapshot
    private let list: @Sendable () async throws -> [ProjectChange]
    private let listFiles: @Sendable (String) async throws -> ProjectDirectorySnapshot

    var activePath: String {
        loadedPath.isEmpty ? filePath : loadedPath
    }

    var fileName: String {
        let path = activePath
        guard let slash = path.lastIndex(of: "/") else { return path }
        return String(path[path.index(after: slash)...])
    }

    var fileParentDirectory: String {
        Self.parentDirectory(of: activePath)
    }

    var fileFormat: ProjectFileFormat {
        ProjectFileFormat.detect(path: activePath)
    }

    var canNavigateUp: Bool {
        switch resource {
        case .file:
            return true
        case .diff:
            return !filePath.isEmpty
        case .files:
            return !directoryPath.isEmpty
        case .changes:
            return false
        }
    }

    init(
        initialPath: String = "",
        read: @escaping @Sendable (String, [String: String]) async throws -> TextFileSnapshot,
        list: @escaping @Sendable () async throws -> [ProjectChange],
        listFiles: @escaping @Sendable (String) async throws -> ProjectDirectorySnapshot = { path in
            ProjectDirectorySnapshot(path: path, entries: [], truncated: false)
        }
    ) {
        filePath = initialPath
        resource = initialPath.isEmpty ? .files : .file
        directoryPath = Self.parentDirectory(of: initialPath)
        if !initialPath.isEmpty {
            let format = ProjectFileFormat.detect(path: initialPath)
            presentation = format.supportsRenderedView ? .rendered : .source
        }
        self.read = read
        self.list = list
        self.listFiles = listFiles
    }

    convenience init(session: SessionDescriptor, client: RemoteClient, initialPath: String = "") {
        self.init(
            initialPath: initialPath,
            read: { resource, query in
                try await client.get("/v1/sessions/\(session.id)/\(resource)", query: query, as: TextFileSnapshot.self)
            },
            list: {
                let value = try await client.get("/v1/sessions/\(session.id)/changes", as: JSONValue.self)
                return ProjectChange.parse(entries: value["entries"].array ?? [])
            },
            listFiles: { path in
                let query = path.isEmpty ? [:] : ["path": path]
                return try await client.get("/v1/sessions/\(session.id)/files", query: query, as: ProjectDirectorySnapshot.self)
            }
        )
    }

    func suspendReads() { readsEnabled = false; reads.suspend(); busy = false }
    func resumeReads() { readsEnabled = true }
    func reload() async { await load(resource) }

    /// Loads the current resource only when not already loaded, preserving open files and folders across navigation.
    func loadIfNeeded() async {
        guard !hasLoadedCurrent else { return }
        await reload()
    }

    func openDirectory(_ path: String) async {
        directoryPath = path
        hasLoadedCurrent = false
        await load(.files)
    }

    func openParentDirectory() async {
        guard !directoryPath.isEmpty else { return }
        await openDirectory(Self.parentDirectory(of: directoryPath))
    }

    func openFile(_ path: String, from origin: FileOrigin = .files) async {
        fileOrigin = origin
        filePath = path
        if origin == .files {
            directoryPath = Self.parentDirectory(of: path)
        }
        let format = ProjectFileFormat.detect(path: path)
        presentation = format.supportsRenderedView ? .rendered : .source
        hasLoadedCurrent = false
        await load(.file)
    }

    func openDiff(path: String = "", from origin: FileOrigin = .changes) async {
        fileOrigin = origin
        filePath = path
        hasLoadedCurrent = false
        await load(.diff)
    }

    func navigateUp() async {
        switch resource {
        case .file:
            if fileOrigin == .changes {
                await load(.changes)
            } else {
                await openDirectory(Self.parentDirectory(of: activePath))
            }
        case .diff:
            if !filePath.isEmpty {
                filePath = ""
                await load(.changes)
            }
        case .files:
            await openParentDirectory()
        case .changes:
            break
        }
    }

    func load(_ resource: Resource) async {
        guard readsEnabled else { return }
        await reads.run { [self] request in
            busy = true; error = nil; hasLoadedCurrent = false
            let path = filePath
            let dir = directoryPath
            self.resource = resource
            if resource != .files {
                content = ""; entries = []; truncated = false
            } else {
                content = ""; truncated = false
            }
            defer { if reads.revision == request { busy = false } }
            do {
                switch resource {
                case .files:
                    let snapshot = try await listFiles(dir)
                    guard reads.isCurrent(request) else { return }
                    directoryPath = snapshot.path
                    directoryEntries = snapshot.entries
                    directoryTruncated = snapshot.truncated
                case .changes:
                    let value = try await list(); guard reads.isCurrent(request) else { return }
                    entries = value; content = ""; truncated = false
                case .file, .diff:
                    let value = try await read(resource == .file ? "file" : "diff", path.isEmpty && resource == .diff ? [:] : ["path": path])
                    guard reads.isCurrent(request) else { return }
                    content = value.text
                    loadedPath = value.path.isEmpty ? path : value.path
                    truncated = value.truncated
                    if resource == .file {
                        let format = ProjectFileFormat.detect(path: loadedPath)
                        if !format.supportsRenderedView { presentation = .source }
                    }
                }
                self.resource = resource
                hasLoadedCurrent = true
            } catch { if reads.isCurrent(request) { self.error = ErrorPresentation().message(error) } }
        }
    }

    static func parentDirectory(of path: String) -> String {
        guard !path.isEmpty else { return "" }
        let trimmed = path.hasSuffix("/") ? String(path.dropLast()) : path
        guard let slash = trimmed.lastIndex(of: "/") else { return "" }
        return String(trimmed[..<slash])
    }
}
