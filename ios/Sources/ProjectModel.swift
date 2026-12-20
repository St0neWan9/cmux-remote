import Foundation
import Observation
import TermRemoteCore
import TermRemoteClient

@MainActor @Observable
final class ProjectModel {
    enum Resource: Equatable, Sendable { case files, changes, file, diff }
    enum PresentationMode: Equatable, Sendable { case rendered, source }

    var filePath: String
    var resource: Resource
    var directoryPath = ""
    var directoryEntries: [ProjectFileEntry] = []
    var directoryTruncated = false
    var entries: [ProjectChange] = []
    var content = ""
    var loadedPath = ""
    var truncated = false
    var presentation: PresentationMode = .rendered
    var busy = false
    var error: String?

    private let reads = ReadRequestOwner()
    private var readsEnabled = true
    private let read: @Sendable (String, [String: String]) async throws -> TextFileSnapshot
    private let list: @Sendable () async throws -> [ProjectChange]
    private let listFiles: @Sendable (String) async throws -> ProjectDirectorySnapshot

    var fileFormat: ProjectFileFormat {
        ProjectFileFormat.detect(path: loadedPath.isEmpty ? filePath : loadedPath)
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

    func openDirectory(_ path: String) async {
        directoryPath = path
        await load(.files)
    }

    func openParentDirectory() async {
        guard !directoryPath.isEmpty else { return }
        let parent = directoryPath.split(separator: "/").dropLast().joined(separator: "/")
        await openDirectory(parent)
    }

    func openFile(_ path: String) async {
        filePath = path
        let format = ProjectFileFormat.detect(path: path)
        presentation = format.supportsRenderedView ? .rendered : .source
        await load(.file)
    }

    func load(_ resource: Resource) async {
        guard readsEnabled else { return }
        await reads.run { [self] request in
            busy = true; error = nil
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
            } catch { if reads.isCurrent(request) { self.error = ErrorPresentation().message(error) } }
        }
    }
}
