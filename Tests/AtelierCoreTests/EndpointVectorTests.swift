import Foundation
import Synchronization
import Testing
@testable import AtelierCore

/// Atelier's end-of-utterance vectors (Tests/Fixtures/voice-endpoint-vectors.json, which the Mac's speech helper runs
/// on its own rules): the phone's port ends an utterance at the same moment, with the same words, as the Mac would.
/// Each case runs as the file's `about` fields say.
@Suite("End of utterance, against the Mac side's vectors", .enabled(if: Fixtures.url("voice-endpoint-vectors.json") != nil,
                                                                    "voice-endpoint-vectors.json not provided"))
struct EndpointVectorTests {
    struct Vectors: Decodable {
        struct Eou: Decodable {
            let min: Int
            let max: Int
            let hang: Int?
            let trailing: [String]
        }

        struct Span: Decodable {
            let from: Int
            let until: Int
        }

        struct Words: Decodable {
            let from: Int
            let text: String
        }

        struct Event: Decodable {
            let at: Int
            let action: String
            enum CodingKeys: String, CodingKey { case at, action = "do" }
        }

        struct Expect: Decodable {
            let due: Int?
            let speechEnd: Double?
            let starts: Int
        }

        struct EndpointCase: Decodable {
            let name: String
            let why: String
            let eou: Eou?
            let db: Double?
            let until: Int?
            let loud: [Span]
            let words: [Words]
            let events: [Event]?
            let expect: Expect
            enum CodingKeys: String, CodingKey { case name = "case", why, eou, db, until, loud, words, events, expect }
        }

        struct Timelines: Decodable {
            let eou: Eou
            let db: Double
            let windowEvery: Int
            let askEvery: Int
            let until: Int
            let cases: [EndpointCase]
        }

        struct Check: Decodable {
            let text: String
            let expect: Bool
        }

        struct TrailsOff: Decodable {
            let trailing: [String]
            let cases: [Check]
        }

        struct Checks: Decodable {
            let cases: [Check]
        }

        /// What an op with an expectation gives: a text (`close`, `heard`), a yes or no (`settling`), a time
        /// (`through`).
        enum Value: Decodable, Equatable {
            case text(String), flag(Bool), time(Double)

            init(from decoder: any Decoder) throws {
                let c = try decoder.singleValueContainer()
                if let flag = try? c.decode(Bool.self) {
                    self = .flag(flag)
                } else if let time = try? c.decode(Double.self) {
                    self = .time(time)
                } else {
                    self = .text(try c.decode(String.self))
                }
            }
        }

        struct BookOp: Decodable {
            let op: String
            let text: String?
            let start: Double?
            let end: Double?
            let boundary: Double?
            let expect: Value?
        }

        struct BookCase: Decodable {
            let name: String
            let why: String
            let ops: [BookOp]
            enum CodingKeys: String, CodingKey { case name = "case", why, ops }
        }

        struct Book: Decodable {
            let cases: [BookCase]
        }

        let endpoint: Timelines
        let trailsOff: [TrailsOff]
        let endsSentence: Checks
        let book: Book
    }

    static func vectors() throws -> Vectors {
        try JSONDecoder().decode(Vectors.self, from: Fixtures.data("voice-endpoint-vectors.json"))
    }

    @Test("where utterances start and end, on every timeline")
    func timelines() throws {
        let e = try Self.vectors().endpoint
        #expect(!e.cases.isEmpty)
        for c in e.cases {
            let eou = c.eou ?? e.eou
            let starts = Mutex(0)
            let endpoint = Endpoint(min: eou.min, max: eou.max, hang: eou.hang, trailing: Set(eou.trailing)) {
                starts.withLock { $0 += 1 }
            }
            var due: Int?
            var speechEnd: Double?
            steps: for t in 0...(c.until ?? e.until) {
                for event in c.events ?? [] where event.at == t {
                    switch event.action {
                    case "hold": endpoint.hold()
                    case "reset": endpoint.reset()
                    case "release": endpoint.release()
                    default: Issue.record("\(c.name): unknown event \(event.action)")
                    }
                }
                if t % e.windowEvery == 0, c.loud.contains(where: { $0.from <= t && t < $0.until }) {
                    endpoint.window(db: c.db ?? e.db, at: Double(t))
                }
                guard t % e.askEvery == 0 else { continue }
                let heard = c.words.last { $0.from <= t }?.text ?? ""
                if let end = endpoint.due(at: Double(t), endsSentence: Endpoint.endsSentence(heard),
                                          trailsOff: endpoint.trailsOff(heard), words: heard) {
                    due = t
                    speechEnd = end
                    break steps
                }
            }
            #expect(due == c.expect.due, "\(c.name): \(c.why)")
            #expect(speechEnd == c.expect.speechEnd, "\(c.name): \(c.why)")
            #expect(starts.withLock { $0 } == c.expect.starts, "\(c.name): \(c.why)")
        }
    }

    @Test("which words leave a sentence hanging, and which end one")
    func words() throws {
        let v = try Self.vectors()
        for group in v.trailsOff {
            let endpoint = Endpoint(min: 500, max: 800, trailing: Set(group.trailing)) {}
            for c in group.cases {
                #expect(endpoint.trailsOff(c.text) == c.expect, "trailsOff(\(c.text.debugDescription)) with \(group.trailing)")
            }
        }
        for c in v.endsSentence.cases {
            #expect(Endpoint.endsSentence(c.text) == c.expect, "endsSentence(\(c.text.debugDescription))")
        }
    }

    @Test("which words belong to which utterance")
    func book() throws {
        for c in try Self.vectors().book.cases {
            var book = UtteranceBook()
            var got: [Vectors.Value] = []
            var expected: [Vectors.Value] = []
            for op in c.ops {
                switch (op.op, op.text, op.start, op.end, op.boundary) {
                case let ("volatile", text?, start?, end?, _): book.volatile(text, start: start, end: end)
                case let ("final", text?, start?, end?, _): book.final(text, start: start, end: end)
                case let ("close", _, _, _, boundary?): got.append(.text(book.close(boundary: boundary)))
                case ("settling", _, _, _, _): got.append(.flag(book.settling))
                case ("heard", _, _, _, _): got.append(.text(book.heardText))
                case ("through", _, _, _, _): got.append(.time(book.closedThrough))
                default: Issue.record("\(c.name): op \(op.op) without its fields")
                }
                if let value = op.expect { expected.append(value) }
            }
            #expect(got == expected, "\(c.name): \(c.why)")
        }
    }
}
