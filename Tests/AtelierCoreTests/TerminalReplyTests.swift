import Testing
@testable import AtelierCore

@Suite("The terminal's own answers, told apart from the person's input")
struct TerminalReplyTests {
    @Test("answers the terminal makes by itself", arguments: [
        "\u{1b}[I", "\u{1b}[O",
        "\u{1b}[12;40R", "\u{1b}[?12;40;1R", "\u{1b}[0n", "\u{1b}[?997;1n", "\u{1b}[?999;1n",
        "\u{1b}[?1;2c", "\u{1b}[>0;276;0c",
        "\u{1b}[8;34;118t", "\u{1b}[48;34;118;612;944t",
        "\u{1b}[?2026;2$y", "\u{1b}[2004;1$y",
        "\u{1b}[?0u", "\u{1b}[0*{",
        "\u{1b}]11;rgb:0808/0808/0f0f\u{1b}\\", "\u{1b}]10;rgb:ffff/ffff/ffff\u{07}",
        "\u{1b}P>|SwiftTerm(1.99)\u{1b}\\", "\u{1b}P1$r0m\u{1b}\\", "\u{1b}_Gi=1;OK\u{1b}\\",
        "\u{1b}[I\u{1b}[12;40R",
    ])
    func answers(data: String) {
        #expect(TerminalReply.only(data), "\(data.debugDescription)")
    }

    @Test("the person's input", arguments: [
        "", "x", "\r", "\t", "\u{7f}", "\u{3}", "\u{1b}", "\u{1b}\r", "\u{1b}x",
        "\u{1b}[A", "\u{1b}OA", "\u{1b}[1;5A", "\u{1b}[H", "\u{1b}[3~", "\u{1b}[Z", "\u{1b}OR", "\u{1b}[97;5u",
        "\u{1b}[1;5P", "\u{1b}[1;2S", "\u{1b}[{",
        "\u{1b}[<64;10;5M", "\u{1b}[<0;10;5m", "\u{1b}[M !!",
        "\u{1b}[200~hi\u{1b}[201~", "\u{1b}[Ix", "x\u{1b}[I", "\u{1b}]11;unfinished",
    ])
    func input(data: String) {
        #expect(!TerminalReply.only(data), "\(data.debugDescription)")
    }

    /// A modified F3 from a hardware keyboard has the shape of a cursor report on the first row: it is taken for one.
    @Test("a modified F3 is taken for a cursor report")
    func modifiedF3() {
        #expect(TerminalReply.only("\u{1b}[1;5R"))
    }
}
