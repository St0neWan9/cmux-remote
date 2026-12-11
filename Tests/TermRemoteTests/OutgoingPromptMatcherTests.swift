import Foundation
import Testing
import CmuxAgentChat
import TermRemoteCore

@Suite struct OutgoingPromptMatcherTests {
    private func user(_ id: String, _ seq: Int, _ text: String) -> ChatMessage {
        ChatMessage(id: id, seq: seq, role: .user, timestamp: Date(timeIntervalSince1970: 0), kind: .prose(ChatProse(text: text)))
    }
    private func agent(_ id: String, _ seq: Int, _ text: String) -> ChatMessage {
        ChatMessage(id: id, seq: seq, role: .agent, timestamp: Date(timeIntervalSince1970: 0), kind: .prose(ChatProse(text: text)))
    }
    @Test func aPromptStaysUntilTheTranscriptRecordsItAfterTheSend() {
        let history = [user("old", 0, "continue"), agent("reply", 1, "Done")]
        let prompt = OutgoingPrompt(request: SendRequest(text: "continue"), after: history, generation: "g1")
        // The earlier identical prompt is not this one.
        #expect(OutgoingPromptMatcher().pending([prompt], messages: history, generation: "g1") == [prompt])
        let recorded = history + [user("new", 2, "continue")]
        #expect(OutgoingPromptMatcher().pending([prompt], messages: recorded, generation: "g1").isEmpty)
    }
    /// Claude records a pasted multi-line prompt inside a wrapper; the phone's own prompt still matches it.
    @Test func aPromptRecordedAsAPasteReplacesThePendingBubble() {
        let history = [agent("reply", 1, "Done")]
        let sent = "题型数量要实时\n\n设备筛选横排可以"
        let prompt = OutgoingPrompt(request: SendRequest(text: sent), after: history, generation: "g1")
        let recorded = history + [user("new", 2, "\n\n<pasted_content id=\"919e\">\n" + sent + "\n</pasted_content id=\"919e\">\n")]
        #expect(OutgoingPromptMatcher().pending([prompt], messages: recorded, generation: "g1").isEmpty)
    }
    @Test func thePasteWrapperIsNotShown() {
        #expect(PromptText.displayed("\n\n<pasted_content id=\"919e\">\n第一行\n\n第二行\n</pasted_content id=\"919e\">\n") == "第一行\n\n第二行")
        // A prompt without a wrapper is shown exactly as typed, spacing included.
        #expect(PromptText.displayed("  indented\nlines ") == "  indented\nlines ")
        // Text that only talks about the tag keeps it.
        #expect(PromptText.displayed("what is <pasted_content>?") == "what is <pasted_content>?")
    }
    @Test func onlyAMessageRecordedAfterTheSendCanReplaceIt() {
        let history = [agent("reply", 5, "Done")]
        let prompt = OutgoingPrompt(request: SendRequest(text: "fix it"), after: history, generation: "g1")
        // An older page loaded later is not new, though the phone had not seen it at send time.
        let paged = [user("older", 2, "fix it")] + history
        #expect(OutgoingPromptMatcher().pending([prompt], messages: paged, generation: "g1") == [prompt])
    }
    @Test func eachTranscriptMessageReplacesOnlyOneOfTwoIdenticalPrompts() {
        let history = [agent("reply", 1, "Done")]
        let first = OutgoingPrompt(request: SendRequest(text: "go on"), after: history, generation: "g1")
        let second = OutgoingPrompt(request: SendRequest(text: "go on"), after: history, generation: "g1")
        let pending = OutgoingPromptMatcher().pending([first, second], messages: history + [user("a", 2, "go on")], generation: "g1")
        #expect(pending == [second])
    }
    @Test func textMatchesWinOverRecordingOrderAndRewrittenPromptsStillMatch() {
        let history = [agent("reply", 1, "Done")]
        let photo = OutgoingPrompt(request: SendRequest(text: "", attachments: [ChatImagePayload(fileName: "a.jpg", format: "jpeg", data: Data([1]))]), after: history, generation: "g1")
        let typed = OutgoingPrompt(request: SendRequest(text: "look at\nthis"), after: history, generation: "g1")
        let recorded = history + [user("b", 2, "[Image #1] look at this"), user("c", 3, "[Image #1]")]
        #expect(OutgoingPromptMatcher().pending([photo, typed], messages: recorded, generation: "g1").isEmpty)
    }
    @Test func aReplacedHistoryOnlyMatchesOnText() {
        let history = [user("old", 0, "start"), agent("reply", 1, "Done")]
        let prompt = OutgoingPrompt(request: SendRequest(text: "next step"), after: history, generation: "g1")
        // A new history window re-reads earlier prompts with new positions; none of them is this prompt.
        let replaced = [user("earlier", 0, "something else"), agent("reply2", 1, "Done")]
        #expect(OutgoingPromptMatcher().pending([prompt], messages: replaced, generation: "g2") == [prompt])
        #expect(OutgoingPromptMatcher().pending([prompt], messages: replaced + [user("new", 2, "next step")], generation: "g2").isEmpty)
    }
    @Test func aConfirmedPromptScrolledPastTheNewestPageClearsOnceTurnCompactsOrCompletes() {
        let initial = [user("u1", 100, "start"), agent("a1", 200, "working")]
        let sent = OutgoingPrompt(request: SendRequest(text: "怎么还开了两个浏览器在跑"), after: initial, generation: "g1", delivery: .sent)
        let unconfirmed = OutgoingPrompt(request: SendRequest(text: "unconfirmed"), after: initial, generation: "g1", delivery: .unconfirmed)

        // Single huge tool step past afterSeq while still running must NOT drop the prompt prematurely.
        let singleStep = [agent("a2", 500, "big tool output")]
        #expect(OutgoingPromptMatcher().pending([sent], messages: singleStep, generation: "g1", currentTurnCompleted: false) == [sent])

        // Once the turn finishes after scrolling past afterSeq (no user message left on the newest page),
        // the confirmed send clears, while an unconfirmed send stays for operator review.
        #expect(OutgoingPromptMatcher().pending([sent], messages: singleStep, generation: "g1", currentTurnCompleted: true).isEmpty)
        #expect(OutgoingPromptMatcher().pending([unconfirmed], messages: singleStep, generation: "g1", currentTurnCompleted: true) == [unconfirmed])

        // Context compaction or >= 3 agent steps after scrolling past afterSeq also clears the confirmed send.
        let compacted = [ChatMessage(id: "c1", seq: 900, role: .system, timestamp: Date(timeIntervalSince1970: 0), kind: .status(ChatStatusTransition(event: .contextCompacted)))]
        #expect(OutgoingPromptMatcher().pending([sent], messages: compacted, generation: "g1", currentTurnCompleted: false).isEmpty)

        // Sending on an already-idle conversation (firstSeq <= afterSeq) must NOT clear prematurely.
        #expect(OutgoingPromptMatcher().pending([sent], messages: initial, generation: "g1", currentTurnCompleted: true) == [sent])
    }
}
