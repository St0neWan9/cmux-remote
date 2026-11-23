import Foundation
import TermRemoteCore

/// Sources come only from a complete transcript; callers cannot supply a filesystem path.
struct TranscriptImageRecord: Sendable {
    enum Source: Sendable { case recorded(Data), transcriptMedia(String), projectPath(String) }
    let messageID: String
    let name: String
    let source: Source
    /// Additional transcript-referenced paths (e.g. a `read_file` argument path before a media copy
    /// was attached) whose earlier generation-bound reference hashes remain valid for this record.
    let aliasPaths: [String]
    init(messageID: String, name: String, source: Source, aliasPaths: [String] = []) {
        self.messageID = messageID
        self.name = name
        self.source = source
        self.aliasPaths = aliasPaths
    }
    func reference(generation: String) -> ConversationImageReference {
        let crypto = IdentityCryptography()
        let content: String
        switch source {
        case .recorded(let data): content = crypto.digest(data)
        case .transcriptMedia(let path): content = "media:" + path
        case .projectPath(let path): content = path
        }
        let id = crypto.digest((try? JSONEncoder().encode([generation, messageID, content])) ?? Data())
        return ConversationImageReference(id: id, messageID: messageID, generation: generation, name: name,
            requiresProjectRead: { if case .projectPath = source { return true }; return false }())
    }
    func matches(referenceID: String, generation: String) -> Bool {
        if reference(generation: generation).id == referenceID { return true }
        guard case .transcriptMedia(let path) = source else { return false }
        let crypto = IdentityCryptography()
        for legacy in [path] + aliasPaths {
            let id = crypto.digest((try? JSONEncoder().encode([generation, messageID, legacy])) ?? Data())
            if id == referenceID { return true }
        }
        return false
    }
}
