import Foundation
import XCTest
@testable import HEX

final class TyprCloudCleanupTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() async throws {
        suiteName = "TyprCloudCleanupTests-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
    }

    // MARK: Helpers

    private static func replying(_ status: Int, _ json: String) -> TyprCloudCleaner.Send {
        { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
            return (Data(json.utf8), response)
        }
    }

    private static func anthropicReply(_ text: String, stop: String = "end_turn") -> String {
        let body: [String: Any] = [
            "content": [["type": "text", "text": text]],
            "stop_reason": stop,
        ]
        return String(data: try! JSONSerialization.data(withJSONObject: body), encoding: .utf8)!
    }

    private static func chatReply(_ text: String, finish: String = "stop") -> String {
        let body: [String: Any] = [
            "choices": [["message": ["role": "assistant", "content": text], "finish_reason": finish]],
        ]
        return String(data: try! JSONSerialization.data(withJSONObject: body), encoding: .utf8)!
    }

    private func json(_ request: URLRequest) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
    }

    private func response(_ status: Int) -> URLResponse {
        HTTPURLResponse(url: URL(string: "https://example.com")!, statusCode: status, httpVersion: nil, headerFields: nil)!
    }

    // MARK: Requests

    func testAnthropicRequest() throws {
        let request = TyprCloudCleaner.cleanupRequest("hello there", provider: .anthropic, model: "claude-haiku-5-5", apiKey: "sk-ant")
        XCTAssertEqual(request.url?.absoluteString, "https://api.anthropic.com/v1/messages")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "sk-ant")
        XCTAssertEqual(request.value(forHTTPHeaderField: "anthropic-version"), "2023-06-01")
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        let body = try json(request)
        XCTAssertEqual(body["model"] as? String, "claude-haiku-5-5")
        XCTAssertEqual(body["system"] as? String, TyprCloudCleaner.instructions)
        XCTAssertEqual(body["max_tokens"] as? Int, TyprCloudCleaner.maxOutputTokens)
        XCTAssertNil(body["temperature"])
        let messages = try XCTUnwrap(body["messages"] as? [[String: String]])
        XCTAssertEqual(messages, [["role": "user", "content": "<transcript>\nhello there\n</transcript>"]])
    }

    func testOpenAIRequest() throws {
        let request = TyprCloudCleaner.cleanupRequest("hello", provider: .openAI, model: "gpt-4.1-mini", apiKey: "sk-oai")
        XCTAssertEqual(request.url?.absoluteString, "https://api.openai.com/v1/chat/completions")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer sk-oai")
        XCTAssertNil(request.value(forHTTPHeaderField: "x-api-key"))
        let body = try json(request)
        XCTAssertEqual(body["max_completion_tokens"] as? Int, TyprCloudCleaner.maxOutputTokens)
        XCTAssertNil(body["max_tokens"])
        XCTAssertEqual(body["temperature"] as? Double, 0.2)
        let messages = try XCTUnwrap(body["messages"] as? [[String: String]])
        XCTAssertEqual(messages.map { $0["role"] }, ["system", "user"])
        XCTAssertEqual(messages.first?["content"], TyprCloudCleaner.instructions)

        XCTAssertNil(body["reasoning_effort"])

        let reasoning = try json(TyprCloudCleaner.cleanupRequest("hello", provider: .openAI, model: "gpt-5-mini", apiKey: "k"))
        XCTAssertNil(reasoning["temperature"])
        XCTAssertNil(reasoning["max_tokens"])
        XCTAssertEqual(reasoning["max_completion_tokens"] as? Int, TyprCloudCleaner.maxOutputTokens)
        XCTAssertEqual(reasoning["reasoning_effort"] as? String, "low")
    }

    func testOpenAIReasoningModels() {
        for model in ["o1", "o3-mini", "o4-mini", "gpt-5", "gpt-5-mini", "gpt-5.1", "gpt-6.1-sol"] {
            XCTAssertTrue(TyprCloudCleaner.isOpenAIReasoning(model: model), model)
        }
        for model in ["gpt-4.1-mini", "gpt-4o", "gpt-5-chat-latest", "chatgpt-4o-latest"] {
            XCTAssertFalse(TyprCloudCleaner.isOpenAIReasoning(model: model), model)
        }
    }

    func testAnthropicThinkingPerModel() throws {
        let expected: [String: TyprCloudCleaner.AnthropicThinking] = [
            "claude-haiku-5-5": .disabled,
            "claude-opus-5-5": .lowEffort,
            "claude-sonnet-5-5": .lowEffort,
            "claude-opus-5": .lowEffort,
            "claude-fable-5-2": .lowEffort,
            "claude-haiku-4-5": .modelDefault,
            "claude-sonnet-4-6": .modelDefault,
            "claude-3-5-haiku-20241022": .modelDefault,
            "claude-3-7-sonnet-20250219": .modelDefault,
            "my-proxy-model": .modelDefault,
        ]
        for (model, thinking) in expected {
            XCTAssertEqual(TyprCloudCleaner.anthropicThinking(model: model), thinking, model)
        }

        let haiku = try json(TyprCloudCleaner.cleanupRequest("hi", provider: .anthropic, model: "claude-haiku-5-5", apiKey: "k"))
        XCTAssertEqual(haiku["thinking"] as? [String: String], ["type": "disabled"])
        XCTAssertNil(haiku["output_config"])
        let opus = try json(TyprCloudCleaner.cleanupRequest("hi", provider: .anthropic, model: "claude-opus-5-5", apiKey: "k"))
        XCTAssertEqual(opus["output_config"] as? [String: String], ["effort": "low"])
        XCTAssertNil(opus["thinking"])
        let older = try json(TyprCloudCleaner.cleanupRequest("hi", provider: .anthropic, model: "claude-haiku-4-5", apiKey: "k"))
        XCTAssertNil(older["thinking"])
        XCTAssertNil(older["output_config"])
    }

    func testDeepSeekRequest() throws {
        let request = TyprCloudCleaner.cleanupRequest("hallo", provider: .deepSeek, model: "deepseek-flash", apiKey: "sk-ds")
        XCTAssertEqual(request.url?.absoluteString, "https://api.deepseek.com/chat/completions")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer sk-ds")
        let body = try json(request)
        XCTAssertEqual(body["max_tokens"] as? Int, TyprCloudCleaner.maxOutputTokens)
        XCTAssertEqual(body["temperature"] as? Double, 0.2)
        XCTAssertEqual(body["thinking"] as? [String: String], ["type": "disabled"])
        XCTAssertNil(body["max_completion_tokens"])
    }

    func testModelsRequests() {
        XCTAssertEqual(TyprCloudCleaner.modelsRequest(provider: .anthropic, apiKey: "k").url?.absoluteString,
                       "https://api.anthropic.com/v1/models?limit=1000")
        XCTAssertEqual(TyprCloudCleaner.modelsRequest(provider: .openAI, apiKey: "k").url?.absoluteString,
                       "https://api.openai.com/v1/models")
        XCTAssertEqual(TyprCloudCleaner.modelsRequest(provider: .deepSeek, apiKey: "k").url?.absoluteString,
                       "https://api.deepseek.com/models")
    }

    // MARK: Responses

    func testParsesReplies() {
        XCTAssertEqual(TyprCloudCleaner.cleanupOutput(Data(Self.anthropicReply("Hi.").utf8), response: response(200), provider: .anthropic), "Hi.")
        XCTAssertNil(TyprCloudCleaner.cleanupOutput(Data(Self.anthropicReply("Hi", stop: "max_tokens").utf8), response: response(200), provider: .anthropic))
        XCTAssertNil(TyprCloudCleaner.cleanupOutput(Data(Self.anthropicReply("Hi.").utf8), response: response(401), provider: .anthropic))
        XCTAssertEqual(TyprCloudCleaner.cleanupOutput(Data(Self.chatReply("Hallo.").utf8), response: response(200), provider: .deepSeek), "Hallo.")
        XCTAssertNil(TyprCloudCleaner.cleanupOutput(Data(Self.chatReply("Hal", finish: "length").utf8), response: response(200), provider: .openAI))
        XCTAssertNil(TyprCloudCleaner.cleanupOutput(Data("not json".utf8), response: response(200), provider: .openAI))
    }

    func testParsesModelLists() throws {
        let anthropic = #"{"data":[{"id":"claude-haiku-5-5","display_name":"Claude Haiku 5.5","type":"model"}],"has_more":false}"#
        XCTAssertEqual(try TyprCloudCleaner.parseModels(Data(anthropic.utf8), provider: .anthropic),
                       [TyprCloudModel(id: "claude-haiku-5-5", name: "Claude Haiku 5.5")])
        let openAI = #"{"object":"list","data":[{"id":"whisper-1"},{"id":"gpt-4.1-mini"},{"id":"text-embedding-3-small"},{"id":"gpt-4o-mini-tts"},{"id":"gpt-4.1"}]}"#
        XCTAssertEqual(try TyprCloudCleaner.parseModels(Data(openAI.utf8), provider: .openAI).map(\.id), ["gpt-4.1", "gpt-4.1-mini"])
        let deepSeek = #"{"object":"list","data":[{"id":"deepseek-flash","object":"model"},{"id":"deepseek-v4-pro","object":"model"}]}"#
        XCTAssertEqual(try TyprCloudCleaner.parseModels(Data(deepSeek.utf8), provider: .deepSeek).map(\.id), ["deepseek-flash", "deepseek-v4-pro"])
    }

    // MARK: Cleaning

    func testCleansWithAcceptedReply() async {
        let cleaner = TyprCloudCleaner(send: Self.replying(200, Self.anthropicReply("Please send the report to Anna.")))
        let cleaned = await cleaner.clean("please send the report to anna", provider: .anthropic, model: "m", apiKey: "k")
        XCTAssertEqual(cleaned, "Please send the report to Anna.")
    }

    func testCleansGermanSelfCorrection() async {
        let cleaner = TyprCloudCleaner(send: Self.replying(200, Self.chatReply("<transcript>\nIch treffe dich am Mittwoch.\n</transcript>")))
        let cleaned = await cleaner.clean("ich treffe dich am dienstag nein warte mittwoch", provider: .deepSeek, model: "m", apiKey: "k")
        XCTAssertEqual(cleaned, "Ich treffe dich am Mittwoch.")
    }

    func testKeepsTextWhenGuardRejectsReply() async {
        let cleaner = TyprCloudCleaner(send: Self.replying(200, Self.chatReply("Sure, I can send the report to Anna.")))
        let text = "can you send the report to anna"
        let cleaned = await cleaner.clean(text, provider: .openAI, model: "m", apiKey: "k")
        XCTAssertEqual(cleaned, text)
    }

    func testKeepsTextOnErrors() async {
        let text = "please send the report to anna"
        let failing = TyprCloudCleaner(send: { _ in throw URLError(.notConnectedToInternet) })
        let failed = await failing.clean(text, provider: .anthropic, model: "m", apiKey: "k")
        XCTAssertEqual(failed, text)
        let unauthorized = TyprCloudCleaner(send: Self.replying(401, #"{"error":{"message":"invalid x-api-key"}}"#))
        let rejected = await unauthorized.clean(text, provider: .anthropic, model: "m", apiKey: "k")
        XCTAssertEqual(rejected, text)
    }

    func testKeepsTextWhenTheProviderIsTooSlow() async {
        let reply = Data(Self.anthropicReply("Too late.").utf8)
        let slow = TyprCloudCleaner(send: { request in
            try await Task.sleep(for: .seconds(5))
            return (reply, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }, budget: .milliseconds(100))
        let cleaned = await slow.clean("too late", provider: .anthropic, model: "m", apiKey: "k")
        XCTAssertEqual(cleaned, "too late")
    }

    func testCleanIfEnabledRunsOnlyWhenOnWithAKey() async {
        let settings = TyprCloudCleanupSettings(defaults: defaults)
        let cleaner = TyprCloudCleaner(send: Self.replying(200, Self.anthropicReply("Please send the report to Anna.")))
        let text = "please send the report to anna"

        let off = await cleaner.cleanIfEnabled(text, style: .polished, settings: settings, apiKey: { _ in "k" })
        XCTAssertNil(off)

        settings.isEnabled = true
        let noKey = await cleaner.cleanIfEnabled(text, style: .polished, settings: settings, apiKey: { _ in nil })
        XCTAssertNil(noKey)
        let verbatim = await cleaner.cleanIfEnabled(text, style: .verbatim, settings: settings, apiKey: { _ in "k" })
        XCTAssertNil(verbatim)
        let cleaned = await cleaner.cleanIfEnabled(text, style: .polished, settings: settings, apiKey: { _ in "k" })
        XCTAssertEqual(cleaned, "Please send the report to Anna.")
    }

    func testSettingsDefaults() {
        let settings = TyprCloudCleanupSettings(defaults: defaults)
        XCTAssertFalse(settings.isEnabled)
        XCTAssertEqual(settings.provider, .anthropic)
        XCTAssertEqual(settings.model(for: .deepSeek), "deepseek-flash")
        settings.setModel("  deepseek-reasoner ", for: .deepSeek)
        XCTAssertEqual(settings.model(for: .deepSeek), "deepseek-reasoner")
        settings.setModel("", for: .deepSeek)
        XCTAssertEqual(settings.model(for: .deepSeek), "deepseek-flash")
        settings.provider = .openAI
        XCTAssertEqual(settings.provider, .openAI)
    }

    // MARK: Log

    func testAttemptReportsHowItEnded() async {
        let text = "please send the report to anna"
        let applied = await TyprCloudCleaner(send: Self.replying(200, Self.anthropicReply("Please send the report to Anna.")))
            .attempt(text, provider: .anthropic, model: "m", apiKey: "k")
        XCTAssertEqual(applied.outcome, .applied)
        XCTAssertEqual(applied.text, "Please send the report to Anna.")

        let unchanged = await TyprCloudCleaner(send: Self.replying(200, Self.anthropicReply(text)))
            .attempt(text, provider: .anthropic, model: "m", apiKey: "k")
        XCTAssertEqual(unchanged.outcome, .unchanged)

        let rejected = await TyprCloudCleaner(send: Self.replying(200, Self.chatReply("Sure, I can send the report to Anna.")))
            .attempt("can you send the report to anna", provider: .openAI, model: "m", apiKey: "k")
        XCTAssertEqual(rejected.outcome, .rejected)
        XCTAssertEqual(rejected.text, "can you send the report to anna")
        XCTAssertEqual(rejected.reply, "Sure, I can send the report to Anna.")

        let unauthorized = await TyprCloudCleaner(send: Self.replying(401, #"{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}"#))
            .attempt(text, provider: .anthropic, model: "m", apiKey: "k")
        XCTAssertEqual(unauthorized.outcome, .failed("HTTP 401: invalid x-api-key"))
        XCTAssertEqual(unauthorized.text, text)

        let cutOff = await TyprCloudCleaner(send: Self.replying(200, Self.anthropicReply("Please", stop: "max_tokens")))
            .attempt(text, provider: .anthropic, model: "m", apiKey: "k")
        XCTAssertEqual(cutOff.outcome, .failed("Reply ended with max_tokens"))

        let reply = Data(Self.anthropicReply("Too late.").utf8)
        let slow = await TyprCloudCleaner(send: { request in
            try await Task.sleep(for: .seconds(5))
            return (reply, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }, budget: .milliseconds(100)).attempt(text, provider: .anthropic, model: "m", apiKey: "k")
        XCTAssertEqual(slow.outcome, .timedOut)
    }

    func testCleanIfEnabledLogsTheCleanup() async throws {
        let settings = TyprCloudCleanupSettings(defaults: defaults)
        settings.isEnabled = true
        settings.setModel("claude-haiku-5-5", for: .anthropic)
        let log = TyprCloudCleanupLog(url: FileManager.default.temporaryDirectory
            .appendingPathComponent("typr-cloud-log-\(UUID().uuidString).json"))
        defer { log.clear() }
        let cleaner = TyprCloudCleaner(send: Self.replying(200, Self.anthropicReply("Please send the report to Anna.")), log: log)
        let ended = Date().addingTimeInterval(-0.5)

        _ = await cleaner.cleanIfEnabled("please send the report to anna", style: .polished, source: .keyboard,
                                         since: ended, settings: settings, apiKey: { _ in "k" })

        let entry = try XCTUnwrap(log.entries().first)
        XCTAssertEqual(entry.source, .keyboard)
        XCTAssertEqual(entry.model, "claude-haiku-5-5")
        XCTAssertEqual(entry.heard, "please send the report to anna")
        XCTAssertEqual(entry.result, "Please send the report to Anna.")
        XCTAssertEqual(entry.outcome, .applied)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(entry.readyMS), 400)
    }

    func testLogKeepsTheNewestEntries() {
        let log = TyprCloudCleanupLog(url: FileManager.default.temporaryDirectory
            .appendingPathComponent("typr-cloud-log-\(UUID().uuidString).json"))
        defer { log.clear() }
        for index in 0..<(TyprCloudCleanupLog.limit + 3) {
            log.append(TyprCloudCleanupEntry(date: Date(), source: .app, provider: "anthropic", model: "m",
                                             heard: "\(index)", reply: nil, outcome: .timedOut, readyMS: nil, cloudMS: 4000))
        }
        let entries = log.entries()
        XCTAssertEqual(entries.count, TyprCloudCleanupLog.limit)
        XCTAssertEqual(entries.first?.heard, "\(TyprCloudCleanupLog.limit + 2)")
        log.clear()
        XCTAssertTrue(log.entries().isEmpty)
    }

    // MARK: Known words

    private func relevant(_ words: [String], in text: String) -> [String] {
        TyprKnownWords.Index(words).relevant(in: text)
    }

    private static let rakazoHeard = "Ich arbeite gerade bei unserem GitHub-Issue in der Rakazo Repository."
    private static let rakudoReply = "Ich arbeite gerade bei unserem GitHub-Issue im Rakudo-Repository."

    func testKnownWordsReadsVocabularyAndLearnedWords() throws {
        let vocabulary = CustomVocabularySettings(defaults: defaults)
        vocabulary.isEnabled = true
        vocabulary.terms = ["OpenCode"]
        defaults.set(try JSONEncoder().encode(["older", "rakazo"]), forKey: LearnedWordsStore.defaultsKey)
        defaults.set(try JSONEncoder().encode(["hallo"]), forKey: LearnedWordsStore.key(for: "de"))
        let index = TyprKnownWords.current(defaults: defaults, journal: nil)
        XCTAssertEqual(index.relevant(in: "hallo older rakazo OpenCode"), ["OpenCode", "rakazo", "older", "hallo"])
    }

    func testKnownWordsKeepsOnlyTheTranscriptsWithinTheCaps() {
        let known = ["rakazo", "github", "Rakudo", "RAKAZO", "repo"]
        XCTAssertEqual(relevant(known, in: Self.rakazoHeard), ["Rakazo", "GitHub"])

        let many = (0..<80).map { "wort\($0)" }
        let capped = relevant(many, in: many.joined(separator: " "))
        XCTAssertEqual(capped, Array(many.prefix(TyprKnownWords.maxWords)))

        // 31 + 9 × 33 + 20 × 34 = 1008 bytes; the next long word passes 1 KB, "kurz" (6) still fits.
        let long = (0..<40).map { "langeswort\($0)abcdefghijklmnopqrst" } + ["kurz"]
        let byBytes = relevant(long, in: long.joined(separator: " "))
        XCTAssertEqual(byBytes, Array(long.prefix(30)) + ["kurz"])
        XCTAssertEqual(byBytes.joined(separator: ", ").utf8.count, 1014)
    }

    func testKnownWordsMatchWholeWordsInAnyCaseAndPunctuation() {
        let heard = "Das Rakazo-Repository, dann Rakazo, über ÜBER-Straße und open code heute; nicht opencode."
        XCTAssertEqual(relevant(["rakazo"], in: heard), ["Rakazo"])
        XCTAssertEqual(relevant(["Rakudo", "Rakaz", "Rakazo-Repositorys"], in: heard), [])
        XCTAssertEqual(relevant(["über"], in: heard), ["über"])
        XCTAssertEqual(relevant(["straße"], in: heard), ["Straße"])
        XCTAssertEqual(relevant(["Open Code"], in: heard), ["open code"])
        XCTAssertEqual(relevant(["Open-Code"], in: heard), ["open code"])
        XCTAssertEqual(relevant(["code heute nicht"], in: heard), ["code heute; nicht"])
        XCTAssertEqual(relevant(["code morgen"], in: heard), [])
        XCTAssertEqual(relevant(["OpenCode"], in: heard), ["opencode"])
        XCTAssertEqual(relevant(["opencode", "--", "RAKAZO", "rakazo", "das"], in: heard),
                       ["opencode", "Rakazo", "Das"])
        XCTAssertEqual(relevant([], in: heard), [])
        XCTAssertEqual(relevant(["rakazo"], in: ""), [])
    }

    func testKnownWordsFindsWordsAndPhrasesInTheirListOrder() {
        let words = ["rakazo", "Open Code", "github", "Rakudo", "repo", "issue"]
        XCTAssertEqual(relevant(words, in: Self.rakazoHeard), ["Rakazo", "GitHub", "Issue"])
        XCTAssertEqual(relevant(words, in: Self.rakudoReply), ["GitHub", "Rakudo", "Issue"])
        XCTAssertEqual(relevant(words, in: "Issue: open code on GitHub"), ["open code", "GitHub", "Issue"])
        XCTAssertEqual(relevant(words, in: "nothing known here"), [])
    }

    func testKnownWordsFindsOneWordAmongThousands() {
        let many = (0..<4000).map { "gelernt\($0)" } + ["rakazo"]
        let index = TyprKnownWords.Index(many)
        XCTAssertEqual(index.relevant(in: Self.rakazoHeard), ["Rakazo"])
    }

    // MARK: Learned dictation fixes

    private func writeJournal(_ fixes: [(heard: String, meant: String, count: Int)]) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("typr-journal-\(UUID().uuidString).json")
        var snapshot = TypingJournalSnapshot()
        snapshot.dictationFixes = fixes.map {
            TypingJournalDictationFix(kind: .substituted, heard: $0.heard, inserted: $0.heard, meant: $0.meant,
                                      count: $0.count, contradictions: 0, before: nil, after: nil, lastAt: 0)
        }
        try JSONEncoder().encode(snapshot).write(to: url)
        return url
    }

    func testCorrectionWordsAreTheLearnedFixesMeantWords() throws {
        let journal = try writeJournal([("cloud", "Claude", 2), ("rack also", "Rakazo", 3), ("once", "Once", 1)])
        defer { try? FileManager.default.removeItem(at: journal) }
        let settings = TypingJournalSettings(defaults: defaults)
        XCTAssertEqual(TyprKnownWords.correctionWords(journal: journal, settings: settings), ["Rakazo", "Claude"])

        let snapshot = try JSONDecoder().decode(TypingJournalSnapshot.self, from: Data(contentsOf: journal))
        let claude = try XCTUnwrap(snapshot.learnedDictationFixes.first { $0.meant == "Claude" })
        settings.disabledDictationFixes = [claude.id]
        XCTAssertEqual(TyprKnownWords.correctionWords(journal: journal, settings: settings), ["Rakazo"])

        settings.isEnabled = false
        XCTAssertEqual(TyprKnownWords.correctionWords(journal: journal, settings: settings), [])
        settings.isEnabled = true
        XCTAssertEqual(TyprKnownWords.correctionWords(journal: nil, settings: settings), [])
    }

    @MainActor
    func testJournalFileNameIsTheTypingJournals() {
        XCTAssertEqual(TyprKnownWords.journalFileName, TypingJournal.fileName)
    }

    func testCurrentKnownWordsFollowEveryStore() throws {
        let journal = try writeJournal([("cloud", "Claude", 2)])
        defer { try? FileManager.default.removeItem(at: journal) }
        let text = "Claude sagt Rakazo und OpenCode"
        func current() -> [String] { TyprKnownWords.current(defaults: defaults, journal: journal).relevant(in: text) }

        XCTAssertEqual(current(), ["Claude"])
        defaults.set(try JSONEncoder().encode(["rakazo"]), forKey: LearnedWordsStore.defaultsKey)
        XCTAssertEqual(current(), ["Rakazo", "Claude"])
        let vocabulary = CustomVocabularySettings(defaults: defaults)
        vocabulary.isEnabled = true
        vocabulary.terms = ["OpenCode"]
        XCTAssertEqual(current(), ["OpenCode", "Rakazo", "Claude"])

        try FileManager.default.removeItem(at: journal)
        XCTAssertEqual(current(), ["OpenCode", "Rakazo"])
        TypingJournalSettings(defaults: defaults).isEnabled = false
        XCTAssertEqual(current(), ["OpenCode", "Rakazo"])
        XCTAssertTrue(TyprKnownWords.current(defaults: nil, journal: journal).relevant(in: text).isEmpty)
    }

    func testCleanupKeepsALearnedFixsWord() async throws {
        let journal = try writeJournal([("rack also", "Rakazo", 2)])
        defer { try? FileManager.default.removeItem(at: journal) }
        let known = TyprKnownWords.current(defaults: defaults, journal: journal)
        let cleaner = TyprCloudCleaner(send: Self.replying(200, Self.anthropicReply(Self.rakudoReply)))
        let result = await cleaner.attempt(Self.rakazoHeard, provider: .anthropic, model: "m", apiKey: "k", known: known)
        XCTAssertEqual(result.outcome, .rejected)
        XCTAssertEqual(result.reason, "Learned-word guard: “Rakazo” was changed.")

        let request = TyprCloudCleaner.cleanupRequest(Self.rakazoHeard, provider: .anthropic, model: "claude-haiku-5-5",
                                                      apiKey: "k", knownWords: known.relevant(in: Self.rakazoHeard))
        let system = try XCTUnwrap(json(request)["system"] as? String)
        XCTAssertTrue(system.hasSuffix("Known words, keep these spellings exactly: Rakazo"))
    }

    func testPromptListsTheKnownWords() throws {
        let request = TyprCloudCleaner.cleanupRequest(Self.rakazoHeard, provider: .anthropic, model: "claude-haiku-5-5",
                                                      apiKey: "k", knownWords: ["Rakazo"])
        let system = try XCTUnwrap(json(request)["system"] as? String)
        XCTAssertTrue(system.hasPrefix(TyprCloudCleaner.instructions))
        XCTAssertTrue(system.hasSuffix("\n\nKnown words, keep these spellings exactly: Rakazo"))

        let chat = TyprCloudCleaner.cleanupRequest("hello", provider: .openAI, model: "gpt-4.1-mini",
                                                   apiKey: "k", knownWords: ["Rakazo", "OpenCode"])
        let messages = try XCTUnwrap(json(chat)["messages"] as? [[String: String]])
        XCTAssertEqual(messages.first?["content"],
                       TyprCloudCleaner.instructions + "\n\nKnown words, keep these spellings exactly: Rakazo, OpenCode")
    }

    func testRejectsAReplyThatChangedALearnedWord() async {
        let cleaner = TyprCloudCleaner(send: Self.replying(200, Self.anthropicReply(Self.rakudoReply)))
        let result = await cleaner.attempt(Self.rakazoHeard, provider: .anthropic, model: "m", apiKey: "k",
                                           known: TyprKnownWords.Index(["older", "rakazo"]))
        XCTAssertEqual(result.text, Self.rakazoHeard)
        XCTAssertEqual(result.outcome, .rejected)
        XCTAssertEqual(result.reason, "Learned-word guard: “Rakazo” was changed.")

        let unguarded = await cleaner.attempt(Self.rakazoHeard, provider: .anthropic, model: "m", apiKey: "k")
        XCTAssertEqual(unguarded.text, Self.rakudoReply)

        let kept = await TyprCloudCleaner(send: Self.replying(200, Self.anthropicReply(
            "Ich arbeite gerade bei unserem GitHub-Issue im Rakazo-Repository."
        ))).attempt(Self.rakazoHeard, provider: .anthropic, model: "m", apiKey: "k", known: TyprKnownWords.Index(["rakazo"]))
        XCTAssertEqual(kept.outcome, .applied)
        XCTAssertNil(kept.reason)
    }

    // MARK: Reasons

    func testAttemptGivesAReasonForEveryTextLeftAsHeard() async {
        let text = "please send the report to anna"
        let unchanged = await TyprCloudCleaner(send: Self.replying(200, Self.anthropicReply(text)))
            .attempt(text, provider: .anthropic, model: "m", apiKey: "k")
        XCTAssertEqual(unchanged.reason, "The model returned identical text.")

        let rejected = await TyprCloudCleaner(send: Self.replying(200, Self.anthropicReply("please send the report to anna 42")))
            .attempt(text, provider: .anthropic, model: "m", apiKey: "k")
        XCTAssertEqual(rejected.outcome, .rejected)
        XCTAssertEqual(rejected.reason, "Transcript guard: a number changed.")

        let failed = await TyprCloudCleaner(send: Self.replying(500, #"{"error":{"message":"overloaded"}}"#))
            .attempt(text, provider: .anthropic, model: "m", apiKey: "k")
        XCTAssertEqual(failed.outcome, .failed("HTTP 500: overloaded"))
        XCTAssertNil(failed.reason)

        let reply = Data(Self.anthropicReply("Too late.").utf8)
        let slow = await TyprCloudCleaner(send: { request in
            try await Task.sleep(for: .seconds(5))
            return (reply, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }, budget: .milliseconds(100)).attempt(text, provider: .anthropic, model: "m", apiKey: "k")
        XCTAssertEqual(slow.reason, "No reply within 0.1 s.")
    }

    func testEntryExplainsWhyNothingChanged() {
        func entry(_ outcome: TyprCloudCleanupEntry.Outcome, reason: String? = nil) -> TyprCloudCleanupEntry {
            TyprCloudCleanupEntry(date: Date(), source: .app, provider: "anthropic", model: "m", heard: "a",
                                  reply: nil, outcome: outcome, readyMS: nil, cloudMS: 0, reason: reason)
        }
        XCTAssertNil(entry(.applied).explanation)
        XCTAssertEqual(entry(.unchanged).explanation, "The model returned identical text.")
        XCTAssertEqual(entry(.rejected).explanation, "A guard turned the reply down.")
        XCTAssertEqual(entry(.rejected, reason: "Transcript guard: a number changed.").explanation,
                       "Transcript guard: a number changed.")
        XCTAssertEqual(entry(.timedOut).explanation, "No reply within 4 s.")
        XCTAssertEqual(entry(.failed("HTTP 401: invalid x-api-key")).explanation, "HTTP 401: invalid x-api-key")
        XCTAssertEqual(entry(.skipped, reason: TyprCloudCleanupReason.noAPIKey(.anthropic)).explanation,
                       "Skipped: no Anthropic API key.")
    }

    func testLogsASkippedCleanupWithoutAKey() async throws {
        let settings = TyprCloudCleanupSettings(defaults: defaults)
        settings.isEnabled = true
        let log = TyprCloudCleanupLog(url: FileManager.default.temporaryDirectory
            .appendingPathComponent("typr-cloud-log-\(UUID().uuidString).json"))
        defer { log.clear() }
        let cleaner = TyprCloudCleaner(send: Self.replying(200, Self.anthropicReply("unused")), log: log)

        let skipped = await cleaner.cleanIfEnabled("hello there", style: .polished, settings: settings,
                                                   apiKey: { _ in nil }, knownWords: [])
        XCTAssertNil(skipped)
        let entry = try XCTUnwrap(log.entries().first)
        XCTAssertEqual(entry.outcome, .skipped)
        XCTAssertEqual(entry.explanation, "Skipped: no Anthropic API key.")

        _ = await cleaner.cleanIfEnabled("  ", style: .polished, settings: settings, apiKey: { _ in nil }, knownWords: [])
        settings.isEnabled = false
        _ = await cleaner.cleanIfEnabled("hello there", style: .polished, settings: settings, apiKey: { _ in nil }, knownWords: [])
        XCTAssertEqual(log.entries().count, 1)
    }

    func testLogsTheLearnedWordRejection() async throws {
        let settings = TyprCloudCleanupSettings(defaults: defaults)
        settings.isEnabled = true
        let log = TyprCloudCleanupLog(url: FileManager.default.temporaryDirectory
            .appendingPathComponent("typr-cloud-log-\(UUID().uuidString).json"))
        defer { log.clear() }
        let cleaner = TyprCloudCleaner(send: Self.replying(200, Self.anthropicReply(Self.rakudoReply)), log: log)

        let text = await cleaner.cleanIfEnabled(Self.rakazoHeard, style: .polished, settings: settings,
                                                apiKey: { _ in "k" }, knownWords: ["rakazo"])
        XCTAssertEqual(text, Self.rakazoHeard)
        let entry = try XCTUnwrap(log.entries().first)
        XCTAssertEqual(entry.outcome, .rejected)
        XCTAssertEqual(entry.reply, Self.rakudoReply)
        XCTAssertEqual(entry.explanation, "Learned-word guard: “Rakazo” was changed.")
    }

    func testDecodesEntriesLoggedBeforeReasons() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("typr-cloud-log-\(UUID().uuidString).json")
        let log = TyprCloudCleanupLog(url: url)
        defer { log.clear() }
        let old = """
            [{"id":"6F1B1C1E-0000-4000-8000-000000000001","date":786000000,"source":"app","provider":"anthropic",\
            "model":"m","heard":"hello","outcome":{"unchanged":{}},"cloudMS":900},\
            {"id":"6F1B1C1E-0000-4000-8000-000000000002","date":786000000,"source":"keyboard","provider":"anthropic",\
            "model":"m","heard":"hello","reply":"hello 42","outcome":{"rejected":{}},"readyMS":300,"cloudMS":1200},\
            {"id":"6F1B1C1E-0000-4000-8000-000000000003","date":786000000,"source":"app","provider":"openai",\
            "model":"m","heard":"hello","outcome":{"failed":{"_0":"HTTP 401"}},"cloudMS":200}]
            """
        try Data(old.utf8).write(to: url)

        let entries = log.entries()
        XCTAssertEqual(entries.map(\.outcome), [.unchanged, .rejected, .failed("HTTP 401")])
        XCTAssertEqual(entries.map(\.reason), [nil, nil, nil])
        XCTAssertEqual(entries.map(\.explanation), [
            "The model returned identical text.", "A guard turned the reply down.", "HTTP 401",
        ])
    }

    // MARK: Stats

    private static func logged(_ outcome: TyprCloudCleanupEntry.Outcome, ready: Int? = nil, cloud: Int,
                               reason: String? = nil) -> TyprCloudCleanupEntry {
        TyprCloudCleanupEntry(date: Date(), source: .app, provider: "anthropic", model: "m", heard: "a",
                              reply: nil, outcome: outcome, readyMS: ready, cloudMS: cloud, reason: reason)
    }

    func testStatsCountOnlyCleanupsThatSentARequest() {
        let entries = [
            Self.logged(.applied, ready: 400, cloud: 1000),
            Self.logged(.skipped, ready: 200, cloud: 0, reason: TyprCloudCleanupReason.noAPIKey(.anthropic)),
            Self.logged(.unchanged, ready: 300, cloud: 2000),
            Self.logged(.skipped, cloud: 0),
            Self.logged(.failed("offline"), cloud: 3000),
        ]
        let stats = TyprCloudCleanupStats(entries)
        XCTAssertEqual(stats.sent, 3)
        XCTAssertEqual(stats.changed, 1)
        XCTAssertEqual(stats.skipped, 2)
        XCTAssertEqual(stats.averageCloudMS, 2000)
        XCTAssertEqual(stats.averageReadyMS, 300)
        XCTAssertEqual(stats.averageLine, "Average: Ready 0.3 s · Cloud +2.0 s")
        XCTAssertEqual(stats.countLine, "1 of 3 changed by the cloud · 2 skipped")

        let none = TyprCloudCleanupStats([Self.logged(.skipped, cloud: 0)])
        XCTAssertNil(none.averageCloudMS)
        XCTAssertNil(none.averageLine)
        XCTAssertEqual(none.countLine, "1 skipped, none sent")
        XCTAssertEqual(TyprCloudCleanupStats([Self.logged(.applied, cloud: 1500)]).countLine, "1 of 1 changed by the cloud")
        XCTAssertEqual(TyprCloudCleanupStats([Self.logged(.skipped, ready: 500, cloud: 0)]).averageLine, "Average: Ready 0.5 s")
    }

    func testSkippedEntryShowsItsReasonInsteadOfACloudTime() {
        let skipped = Self.logged(.skipped, ready: 400, cloud: 0, reason: TyprCloudCleanupReason.noAPIKey(.openAI))
        XCTAssertFalse(skipped.sentRequest)
        XCTAssertEqual(skipped.timings, "Ready 0.4 s")
        XCTAssertEqual(skipped.explanation, "Skipped: no OpenAI API key.")
        XCTAssertNil(Self.logged(.skipped, cloud: 0).timings)

        let sent = Self.logged(.unchanged, ready: 400, cloud: 1200)
        XCTAssertTrue(sent.sentRequest)
        XCTAssertEqual(sent.timings, "Ready 0.4 s · Cloud +1.2 s · Total 1.6 s")
        XCTAssertEqual(Self.logged(.timedOut, cloud: 4000).timings, "Cloud 4.0 s")
    }

    func testDecodesASkipLoggedWithoutAReason() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("typr-cloud-log-\(UUID().uuidString).json")
        let log = TyprCloudCleanupLog(url: url)
        defer { log.clear() }
        let old = """
            [{"id":"6F1B1C1E-0000-4000-8000-000000000004","date":786000000,"source":"app","provider":"anthropic",\
            "model":"m","heard":"hello","outcome":{"skipped":{}},"cloudMS":0},\
            {"id":"6F1B1C1E-0000-4000-8000-000000000005","date":786000000,"source":"app","provider":"anthropic",\
            "model":"m","heard":"hello","outcome":{"applied":{}},"reply":"Hello.","readyMS":300,"cloudMS":900}]
            """
        try Data(old.utf8).write(to: url)

        let entries = log.entries()
        XCTAssertEqual(entries.map(\.outcome), [.skipped, .applied])
        XCTAssertEqual(entries.first?.explanation, "Skipped: nothing was sent.")
        XCTAssertNil(entries.first?.timings)
        XCTAssertEqual(TyprCloudCleanupStats(entries).countLine, "1 of 1 changed by the cloud · 1 skipped")
        XCTAssertEqual(TyprCloudCleanupStats(entries).averageLine, "Average: Ready 0.3 s · Cloud +0.9 s")
    }

    func testWordDiffMarksChangedWords() {
        let diff = TyprWordDiff.compare("ich treffe dich am dienstag", "Ich treffe dich am Mittwoch.")
        XCTAssertEqual(diff.before.filter(\.changed).map(\.text), ["ich", "dienstag"])
        XCTAssertEqual(diff.after.filter(\.changed).map(\.text), ["Ich", "Mittwoch."])
        XCTAssertEqual(TyprWordDiff.changedCount("a b c", "a b c"), 0)
    }
}
