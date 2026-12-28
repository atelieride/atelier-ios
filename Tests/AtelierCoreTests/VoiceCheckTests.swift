import Foundation
import Testing
@testable import AtelierCore

/// The Debug voice check: the phone's ears and mouth with no computer, saying back each sentence they heard and timing
/// every turn.
@MainActor
@Suite("Voice check: the engine on its own")
struct VoiceCheckTests {
    typealias Engine = VoiceSessionTests.Engine

    /// A clock the test moves, in ms.
    final class Clock {
        var ms: Double = 10_000
    }

    static func check(_ locale: String = "it-IT", background: Bool = false)
        -> (VoiceCheck, Engine, Clock) {
        let engine = Engine()
        let clock = Clock()
        let check = VoiceCheck(engine: engine, locale: locale, now: { clock.ms }, background: { background })
        return (check, engine, clock)
    }

    /// A check that listens: started, ready, the microphone open.
    static func listening(_ locale: String = "it-IT", background: Bool = false) -> (VoiceCheck, Engine, Clock) {
        let (check, engine, clock) = check(locale, background: background)
        check.start()
        engine.report(.ready(locale: locale))
        engine.report(.listening)
        return (check, engine, clock)
    }

    @Test("gets the recognizer ready, then opens the microphone with the computer's end of utterance")
    func starts() {
        let (check, engine, _) = Self.check()
        #expect(check.phase == .idle)
        check.start()
        #expect(check.phase == .preparing)
        #expect(engine.handled == [.prepare(locale: "it-IT", words: ["Claude", "Atelier"])])
        engine.report(.ready(locale: "it-IT"))
        #expect(engine.handled.last == .start(voiceProcessing: true, eou: VoiceCheck.endOfUtterance("it-IT")))
        engine.report(.mic(device: "iPhone Microphone", rate: 48_000, voiceProcessing: true))
        engine.report(.listening)
        #expect(check.phase == .listening)
        #expect(check.microphone == "iPhone Microphone")
        #expect(check.voiceProcessing == true)
    }

    @Test("the end of utterance is the computer's, with the language's hanging words", arguments: [
        ("it-IT", "che"),
        ("en-US", "and"),
    ])
    func endOfUtterance(locale: String, hanging: String) {
        let eou = VoiceCheck.endOfUtterance(locale)
        #expect(eou.min == 500)
        #expect(eou.max == 800)
        #expect(eou.hang == 2500)
        #expect(eou.trailing?.contains(hanging) == true)
    }

    @Test("says back what it heard, in the check's language, and times the turn from the end of the speech")
    func turn() throws {
        let (check, engine, clock) = Self.listening()
        engine.report(.speechStart)
        engine.report(.volatile(text: "controlla"))
        #expect(check.heard == "controlla")
        clock.ms = 10_900
        engine.report(.utterance(text: "Controlla i test.", speechEnd: 10_000, finalizeMs: 40))
        #expect(check.heard == "Controlla i test.")
        #expect(engine.handled.last == .say(id: "check-1", text: "Ho sentito: Controlla i test.", voice: ""))
        let heard = try #require(check.turns.first)
        #expect(heard.text == "Controlla i test.")
        #expect(heard.waited == 900)
        #expect(heard.settled == 40)
        #expect(heard.replied == nil)
        #expect(!heard.background)
        #expect(!heard.echo)
        clock.ms = 11_300
        engine.report(.playing(id: "check-1"))
        #expect(check.speaking)
        #expect(check.turns.first?.replied == 1300)
        engine.report(.played(id: "check-1"))
        #expect(!check.speaking)
        engine.report(.speechStart)
        #expect(check.heard == "", "a new sentence starts empty")
    }

    @Test("in English it says back in English")
    func english() {
        let (check, engine, _) = Self.listening("en-US")
        engine.report(.utterance(text: "Check the tests.", speechEnd: 10_000, finalizeMs: 40))
        #expect(engine.handled.last == .say(id: "check-1", text: "I heard: Check the tests.", voice: ""))
        // The check hears its engine through a weak reference: it must outlive the report.
        _ = check
    }

    @Test("the newest turn comes first, each with its own reply")
    func turns() {
        let (check, engine, _) = Self.listening()
        engine.report(.utterance(text: "Uno.", speechEnd: 10_000, finalizeMs: 10))
        engine.report(.utterance(text: "Due.", speechEnd: 10_000, finalizeMs: 10))
        #expect(check.turns.map(\.text) == ["Due.", "Uno."])
        #expect(engine.handled.last == .say(id: "check-2", text: "Ho sentito: Due.", voice: ""))
    }

    @Test("a sentence heard with the app in the background (the phone locked) says so")
    func background() {
        let (check, engine, _) = Self.listening(background: true)
        engine.report(.utterance(text: "Sei lì?", speechEnd: 10_000, finalizeMs: 10))
        #expect(check.turns.first?.background == true)
    }

    @Test("its own voice heard back is an echo: marked, and never said back again", arguments: [
        ("it-IT", "Ho sentito controlla i test"),
        ("en-US", "i heard, check the tests"),
    ])
    func echo(locale: String, text: String) {
        let (check, engine, _) = Self.listening(locale)
        let commands = engine.handled.count
        engine.report(.utterance(text: text, speechEnd: 10_000, finalizeMs: 10))
        #expect(check.turns.first?.echo == true)
        #expect(engine.handled.count == commands, "nothing said back")
    }

    /// The echo canceller leaves a trace of the voice, and the recognizer makes a word or two of it.
    @Test("a trace of its own voice is an echo too: words of the reply, heard over it or as it stops", arguments: [
        ("Sentito.", 0.0), ("sentito", 200.0), ("Ciao, mi", 0.0),
    ])
    func trace(text: String, afterStop: Double) {
        let (check, engine, clock) = Self.listening()
        engine.report(.utterance(text: "Ciao, mi senti?", speechEnd: 10_000, finalizeMs: 10))
        engine.report(.playing(id: "check-1"))
        if afterStop == 0 { engine.report(.speechStart) }
        clock.ms = 12_000
        engine.report(.played(id: "check-1"))
        clock.ms += afterStop
        if afterStop > 0 { engine.report(.speechStart) }
        let commands = engine.handled.count
        // Its words settle late: when the sound began is what counts.
        clock.ms += 1_500
        engine.report(.utterance(text: text, speechEnd: clock.ms, finalizeMs: 10))
        #expect(check.turns.first?.text == text)
        #expect(check.turns.first?.echo == true)
        #expect(engine.handled.count == commands, "nothing said back")
    }

    @Test("the person is no echo: other words over the voice, or the same words once it has stopped")
    func overTheVoice() {
        let (check, engine, clock) = Self.listening()
        engine.report(.utterance(text: "Ciao, mi senti?", speechEnd: 10_000, finalizeMs: 10))
        engine.report(.playing(id: "check-1"))
        engine.report(.speechStart)
        engine.report(.utterance(text: "Ciao, aspetta.", speechEnd: 10_000, finalizeMs: 10))
        #expect(check.turns.first?.echo == false)
        #expect(engine.handled.last == .say(id: "check-2", text: "Ho sentito: Ciao, aspetta.", voice: ""))
        engine.report(.played(id: "check-1"))
        engine.report(.playing(id: "check-2"))
        engine.report(.played(id: "check-2"))
        clock.ms += 2_000
        engine.report(.speechStart)
        engine.report(.utterance(text: "Ciao.", speechEnd: 10_000, finalizeMs: 10))
        #expect(check.turns.first?.echo == false)
        #expect(engine.handled.last == .say(id: "check-3", text: "Ho sentito: Ciao.", voice: ""))
    }

    @Test("Mute closes the microphone; who muted it shows, the app or the system (a stem press, a call)")
    func mute() {
        let (check, engine, _) = Self.listening()
        check.setMuted(true)
        #expect(engine.handled.last == .mute(send: false))
        engine.report(.muted(true, by: .app))
        #expect(check.mutedBy == .app)
        check.setMuted(false)
        #expect(engine.handled.last == .unmute)
        engine.report(.muted(false, by: .app))
        #expect(check.mutedBy == nil)
        engine.report(.muted(true, by: .system))
        #expect(check.mutedBy == .system)
    }

    @Test("the speech model's download and an error show as they come")
    func modelAndError() {
        let (check, engine, _) = Self.check()
        check.start()
        engine.report(.assets(locale: "it-IT", state: .installing, progress: 0.4))
        #expect(check.model == "Downloading the speech model… 40%")
        engine.report(.assets(locale: "it-IT", state: .installed, progress: nil))
        #expect(check.model == nil)
        engine.report(.error(code: .assetsMissing, text: "No speech model for it-IT.", locale: "it-IT"))
        #expect(check.problem == "No speech model for it-IT.")
    }

    @Test("Stop closes the engine; nothing it reports after counts")
    func stop() {
        let (check, engine, _) = Self.listening()
        check.stop()
        #expect(check.phase == .ended)
        #expect(engine.handled.last == .stop)
        #expect(engine.shutDowns == 1)
        engine.report(.utterance(text: "Ancora?", speechEnd: 10_000, finalizeMs: 10))
        #expect(check.turns.isEmpty)
        check.stop()
        #expect(engine.shutDowns == 1, "once")
    }

    @Test("the log keeps what happened, seconds from the start, without the volatile words, the newest 50")
    func log() {
        let (check, engine, clock) = Self.check()
        check.start()
        clock.ms = 11_500
        engine.report(.ready(locale: "it-IT"))
        engine.report(.volatile(text: "con"))
        #expect(check.log.map(\.text) == ["prepare it-IT", "ready it-IT", "start"])
        #expect(check.log[1].seconds == 1.5)
        for n in 0..<60 { engine.report(.played(id: "r\(n)")) }
        #expect(check.log.count == 50)
        #expect(check.log.last?.text == "played r59")
        #expect(check.log.first?.id == 14, "each line keeps its number as older ones go")
    }
}
