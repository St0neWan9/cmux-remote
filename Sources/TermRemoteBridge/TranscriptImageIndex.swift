import Foundation
import CmuxAgentChat
import TermRemoteCore

/// Reuses upstream call identities, then supplements image blocks omitted by its text projection.
struct TranscriptImageIndex {
    struct Result { let records: [TranscriptImageRecord]; let supplementalMessages: [ChatMessage] }
    /// - Parameter startingSeq: The record number of the first line, so an appended chunk keeps the
    ///   sequence numbers a whole-record read would have given it.
    func read(lines: [String], messages: [ChatMessage], agent: String, startingSeq: Int = 0, transcriptPath: String? = nil) throws -> Result {
        var records: [TranscriptImageRecord] = []
        var supplemental: [ChatMessage] = []
        var calls: [String: ChatMessage] = [:]
        var recordedPaths: [(path: String, seq: Int, data: Data)] = []
        var agyPending: [String: ChatMessage] = [:]
        var agyPendingOrder: [String] = []
        let messagesByID = Dictionary(messages.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        let known = Set(messages.map(\.id))
        for (offset, line) in lines.enumerated() {
            let seq = startingSeq + offset
            try Task.checkCancellation()
            guard let root = try? JSONDecoder().decode(JSONValue.self, from: Data(line.utf8)), root["isSidechain"].bool != true else { continue }
            if agent == "claude" {
                if root["type"].string == "assistant" {
                    let parsed = ClaudeTranscriptParser().parse(lines: [line], startingSeq: seq)
                    for (id, pending) in parsed.state.pendingToolUses {
                        if let message = pending.first, known.contains(message.id) { calls[id] = message }
                    }
                }
                guard root["type"].string == "user", root["isMeta"].bool != true else { continue }
                let blocks = root["message"]["content"].array ?? []
                for (slot, block) in blocks.enumerated() {
                    if block["type"].string == "tool_result", let id = block["tool_use_id"].string, let tool = calls[id] {
                        for image in (block["content"].array ?? []).filter({ $0["type"].string == "image" }).prefix(4) {
                            if let data = imageData(image["source"]) {
                                records.append(TranscriptImageRecord(messageID: tool.id, name: "Image.jpg", source: .recorded(data)))
                                if case .toolUse(let value) = tool.kind, value.toolName == "Read", let path = value.referencedPaths?.first { recordedPaths.append((path, tool.seq, data)) }
                            }
                        }
                    } else if block["type"].string == "image", records.count < 512, supplemental.filter({ $0.seq == seq }).count < 4, let data = imageData(block["source"]) {
                        appendUserImage(data, seq: seq, slot: slot, identity: root["uuid"].string ?? "line-\(seq)", messages: messages, records: &records, supplemental: &supplemental)
                    }
                }
            } else if agent == "antigravity" {
                let rowType = root["type"].string ?? ""
                let stepIndex = root["step_index"].int
                let stepID = stepIndex.map { "agy-step-\($0)" } ?? "agy-line-\(seq)"
                if rowType == "PLANNER_RESPONSE", let toolCalls = root["tool_calls"].array {
                    for callIndex in toolCalls.indices {
                        let messageID = "\(stepID)#tool-\(callIndex)"
                        guard let message = messagesByID[messageID] else { continue }
                        let key = stepIndex.map { String(format: "agy:%09d", $0 + 1 + callIndex) }
                            ?? String(format: "agy:seq-%09d-%04d", seq, callIndex)
                        agyPending[key] = message
                        if !agyPendingOrder.contains(key) { agyPendingOrder.append(key) }
                    }
                } else if rowType == "GENERIC" {
                    let matchedKey: String?
                    if let stepIndex {
                        let exact = String(format: "agy:%09d", stepIndex)
                        matchedKey = agyPending[exact] != nil ? exact : agyPendingOrder.first { agyPending[$0] != nil }
                    } else {
                        matchedKey = agyPendingOrder.first { agyPending[$0] != nil }
                    }
                    let status = (root["status"].string ?? "DONE").uppercased()
                    if let key = matchedKey, let tool = agyPending[key] {
                        if status != "RUNNING" {
                            agyPending.removeValue(forKey: key)
                            agyPendingOrder.removeAll { $0 == key }
                        }
                        if let media = root["media"].array, !media.isEmpty {
                            let toolReferencedPaths: [String] = {
                                if case .toolUse(let value) = tool.kind { return value.referencedPaths ?? [] }
                                return []
                            }()
                            let preferredName = toolReferencedPaths.first.map { String(URL(fileURLWithPath: $0).lastPathComponent.prefix(255)) }
                            for item in media.prefix(4) {
                                let mime = (item["mime_type"].string ?? "").lowercased()
                                guard mime.hasPrefix("image/"), let uri = item["uri"].string,
                                      let path = localFilePath(from: uri),
                                      TranscriptMediaReader.isInsideConversation(path: path, transcript: transcriptPath) else { continue }
                                let name = preferredName ?? String(URL(fileURLWithPath: path).lastPathComponent.prefix(255))
                                records.append(TranscriptImageRecord(messageID: tool.id, name: name, source: .transcriptMedia(path), aliasPaths: toolReferencedPaths))
                            }
                        }
                    }
                } else if rowType == "USER_INPUT", let media = root["media"].array {
                    for (index, item) in media.prefix(4).enumerated() {
                        let mime = (item["mime_type"].string ?? "").lowercased()
                        guard mime.hasPrefix("image/"), let uri = item["uri"].string,
                              let path = localFilePath(from: uri),
                              TranscriptMediaReader.isInsideConversation(path: path, transcript: transcriptPath) else { continue }
                        let messageID = "\(stepID)#media-\(index)"
                        guard known.contains(messageID) else { continue }
                        let name = String(URL(fileURLWithPath: path).lastPathComponent.prefix(255))
                        records.append(TranscriptImageRecord(messageID: messageID, name: name, source: .transcriptMedia(path)))
                    }
                }
            } else if root["type"].string == "response_item", root["payload"]["type"].string == "message", root["payload"]["role"].string == "user" {
                for (slot, block) in (root["payload"]["content"].array ?? []).enumerated() where block["type"].string == "input_image" {
                    if records.count < 512, supplemental.filter({ $0.seq == seq }).count < 4, let url = block["image_url"].string, let data = dataURL(url) { appendUserImage(data, seq: seq, slot: slot, identity: "line-\(seq)", messages: messages, records: &records, supplemental: &supplemental) }
                }
            }
            if records.count > 512 { records = Array(records.prefix(512)); break }
        }
        let userSequences = Array(Set((messages + supplemental).filter { $0.role == .user }.map(\.seq))).sorted()
        for message in messages {
            if records.count >= 512 { break }
            if case .toolUse(let tool) = message.kind {
                for path in (tool.referencedPaths ?? []).prefix(4) where ["png", "jpg", "jpeg"].contains(URL(fileURLWithPath: path).pathExtension.lowercased()) {
                    if !records.contains(where: { $0.messageID == message.id }) {
                        let source: TranscriptImageRecord.Source = (agent == "antigravity" && TranscriptMediaReader.isInsideConversation(path: path, transcript: transcriptPath))
                            ? .transcriptMedia(path) : .projectPath(path)
                        records.append(TranscriptImageRecord(messageID: message.id, name: String(URL(fileURLWithPath: path).lastPathComponent.prefix(255)), source: source))
                    }
                }
            }
            if case .attachment(let value) = message.kind, value.media == .image, let path = value.hostPath {
                if !records.contains(where: { $0.messageID == message.id }) {
                    let nextTurn = nextUserSequence(after: message.seq, sequences: userSequences)
                    let matching = recordedPaths.filter { $0.path == path && $0.seq >= message.seq && $0.seq < nextTurn }.min { $0.seq < $1.seq }
                    let fallback: TranscriptImageRecord.Source = (agent == "antigravity" && TranscriptMediaReader.isInsideConversation(path: path, transcript: transcriptPath))
                        ? .transcriptMedia(path) : .projectPath(path)
                    records.append(TranscriptImageRecord(messageID: message.id, name: String((value.displayName ?? URL(fileURLWithPath: path).lastPathComponent).prefix(255)), source: matching.map { TranscriptImageRecord.Source.recorded($0.data) } ?? fallback))
                }
            }
            if agent == "antigravity", message.role == .agent, case .prose(let value) = message.kind {
                for path in extractFileImagePaths(in: value.text).prefix(4)
                    where TranscriptMediaReader.isInsideConversation(path: path, transcript: transcriptPath)
                       && FileManager.default.fileExists(atPath: path) {
                    if records.count >= 512 { break }
                    records.append(TranscriptImageRecord(
                        messageID: message.id,
                        name: String(URL(fileURLWithPath: path).lastPathComponent.prefix(255)),
                        source: .transcriptMedia(path)
                    ))
                }
            }
        }
        var ids = Set<String>()
        records = records.filter { ids.insert($0.reference(generation: "deduplicate").id).inserted }
        return Result(records: Array(records.prefix(512)), supplementalMessages: supplemental)
    }
    private func localFilePath(from uri: String) -> String? {
        if uri.hasPrefix("file://") {
            return URL(string: uri)?.path
        }
        return uri.hasPrefix("/") ? uri : nil
    }
    private func extractFileImagePaths(in text: String) -> [String] {
        guard text.contains("file:///") else { return [] }
        let pattern = #"file:///[^\s\)\"'>\]`]+\.(?:png|jpe?g)"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let ns = text as NSString
        var seen = Set<String>()
        var result: [String] = []
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let raw = ns.substring(with: match.range)
            guard let path = URL(string: raw)?.path, seen.insert(path).inserted else { continue }
            result.append(path)
        }
        return result
    }
    private func nextUserSequence(after seq: Int, sequences: [Int]) -> Int {
        var low = 0; var high = sequences.count
        while low < high { let middle = (low + high) / 2; if sequences[middle] <= seq { low = middle + 1 } else { high = middle } }
        return low < sequences.count ? sequences[low] : Int.max
    }
    private func imageData(_ source: JSONValue) -> Data? {
        guard source["type"].string == "base64", ["image/png", "image/jpeg"].contains(source["media_type"].string ?? ""),
              let encoded = source["data"].string, encoded.utf8.count <= 5_592_408,
              let bytes = Data(base64Encoded: encoded), !bytes.isEmpty, bytes.count <= 4_194_304 else { return nil }
        return bytes
    }
    private func dataURL(_ url: String) -> Data? {
        guard let separator = url.firstIndex(of: ","), ["data:image/png;base64", "data:image/jpeg;base64"].contains(String(url[..<separator])) else { return nil }
        return imageData(.object(["type": .string("base64"), "media_type": .string("image/jpeg"), "data": .string(String(url[url.index(after: separator)...]))]))
    }
    private func appendUserImage(_ data: Data, seq: Int, slot: Int, identity: String, messages: [ChatMessage], records: inout [TranscriptImageRecord], supplemental: inout [ChatMessage]) {
        let id = "remote-image:" + IdentityCryptography().digest(Data((identity + ":" + String(slot)).utf8))
        supplemental.append(ChatMessage(id: id, seq: seq, role: .user, timestamp: messages.first(where: { $0.seq == seq })?.timestamp ?? .distantPast, kind: .attachment(ChatAttachment(media: .image, displayName: "Image.jpg"))))
        records.append(TranscriptImageRecord(messageID: id, name: "Image.jpg", source: .recorded(data)))
    }
}
