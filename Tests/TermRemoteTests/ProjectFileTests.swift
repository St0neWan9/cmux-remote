import Foundation
import Testing
import TermRemoteCore
import TermRemoteBridge

@Suite struct ProjectFileTests {
    @Test func traversalAndSymlinkEscapeAreRejected() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let project = directory.appendingPathComponent("project")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let secret = directory.appendingPathComponent("secret.txt"); try Data("private".utf8).write(to: secret)
        try FileManager.default.createSymbolicLink(at: project.appendingPathComponent("escape.txt"), withDestinationURL: secret)
        let policy = ProjectFilePolicy(home: directory.appendingPathComponent("home"))
        #expect(throws: BridgeError.self) { try policy.resolve(root: project.path, relativePath: "../secret.txt") }
        #expect(throws: BridgeError.self) { try policy.resolve(root: project.path, relativePath: "escape.txt") }
    }
    @Test func homeAndCredentialFilesAreRejected() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let policy = ProjectFilePolicy(home: home)
        #expect(throws: BridgeError.self) { try policy.projectRoot(home.path) }
        #expect(throws: BridgeError.self) { try policy.projectRoot(home.appendingPathComponent(".ssh").path) }
        #expect(throws: BridgeError.self) { try policy.resolve(root: home.appendingPathComponent("project").path, relativePath: ".env") }
    }
    @Test func symlinkAliasCannotExposeHiddenCredentialFile() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let secret = directory.appendingPathComponent(".env"); try Data("fixture-secret".utf8).write(to: secret)
        try FileManager.default.createSymbolicLink(at: directory.appendingPathComponent("public.txt"), withDestinationURL: secret)
        #expect(throws: BridgeError.self) { try ProjectFilePolicy(home: URL(fileURLWithPath: "/unrelated/home")).resolve(root: directory.path, relativePath: "public.txt") }
    }
    @Test func directoryListingFiltersSensitiveFilesSymlinksAndSupportsSubdirectories() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let project = root.appendingPathComponent("project")
        let src = project.appendingPathComponent("src")
        try FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        try Data("# Docs\n".utf8).write(to: project.appendingPathComponent("README.md"))
        try Data("print('hi')\n".utf8).write(to: src.appendingPathComponent("app.py"))
        try Data("SECRET=1\n".utf8).write(to: project.appendingPathComponent(".env"))
        try Data("key".utf8).write(to: project.appendingPathComponent("private.pem"))
        try Data("cred".utf8).write(to: project.appendingPathComponent("credentials.json"))
        let outside = root.appendingPathComponent("outside.txt")
        try Data("outside".utf8).write(to: outside)
        try FileManager.default.createSymbolicLink(at: project.appendingPathComponent("escape.py"), withDestinationURL: outside)
        try FileManager.default.createSymbolicLink(at: project.appendingPathComponent("alias-env.txt"), withDestinationURL: project.appendingPathComponent(".env"))

        let policy = ProjectFilePolicy(home: root.appendingPathComponent("home"))
        let listing = try policy.list(root: project.path)
        #expect(listing.path == "")
        #expect(!listing.truncated)
        // Directories sort first, followed by shareable regular files only.
        #expect(listing.entries.map(\.name) == ["src", "README.md"])
        #expect(listing.entries[0].isDirectory)
        #expect(listing.entries[0].size == nil)
        #expect(!listing.entries[1].isDirectory)
        #expect(listing.entries[1].size == 7)

        let sub = try policy.list(root: project.path, relativePath: "src")
        #expect(sub.path == "src")
        #expect(sub.entries.map(\.path) == ["src/app.py"])

        // Bounded listing reports truncation honestly.
        let bounded = try policy.list(root: project.path, limit: 1)
        #expect(bounded.entries.count == 1)
        #expect(bounded.truncated)

        // Traversal and hidden folders are denied.
        #expect(throws: BridgeError.self) { try policy.list(root: project.path, relativePath: "../") }
        #expect(throws: BridgeError.self) { try policy.list(root: project.path, relativePath: ".git") }
    }
    @Test func sessionServiceFilesRouteEnforcesProjectReadAndListsDirectory() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let project = root.appendingPathComponent("repo")
        let sub = project.appendingPathComponent("web")
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let transcript = root.appendingPathComponent("demo.jsonl")
        try Data().write(to: transcript)
        try Data("export const x: number = 1;\n".utf8).write(to: sub.appendingPathComponent("index.ts"))
        try Data("# Readme\n".utf8).write(to: project.appendingPathComponent("README.md"))

        let service = SessionService(cmux: DemoCmux(transcript: transcript.path, project: project.path), home: root.appendingPathComponent("home"), transcriptRoots: [root])
        let sessions = try await service.sessions()
        let id = try #require(sessions.first?.id)

        let rootList = try await service.files(id: id)
        #expect(rootList.entries.map(\.name) == ["web", "README.md"])

        let webList = try await service.files(id: id, path: "web")
        #expect(webList.entries.map(\.path) == ["web/index.ts"])

        let fileSnap = try await service.file(id: id, path: "web/index.ts")
        #expect(fileSnap.text == "export const x: number = 1;\n")
    }
}
