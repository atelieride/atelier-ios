import Foundation

/// A reply's blocks as they are drawn: consecutive prose (paragraphs, headings, lists, rules) as one text, and the
/// blocks that keep views of their own (code that scrolls sideways, quotes, tables), each ending the prose before it.
public enum MarkdownRun: Sendable, Equatable {
    case prose([MarkdownBlock])
    /// `index`: the block's place among all the reply's blocks.
    case code(index: Int, language: String?, text: String)
    /// `index`: the block's place among all the reply's blocks.
    case quote(index: Int, [MarkdownBlock])
    case table(header: [String], alignments: [TableAlignment], rows: [[String]])

    /// The blocks gathered into runs, in their order.
    public static func runs(_ blocks: [MarkdownBlock]) -> [MarkdownRun] {
        var runs: [MarkdownRun] = []
        var prose: [MarkdownBlock] = []
        func endProse() {
            if !prose.isEmpty { runs.append(.prose(prose)) }
            prose = []
        }
        for (index, block) in blocks.enumerated() {
            switch block {
            case .paragraph, .heading, .list, .rule:
                prose.append(block)
            case .code(let language, let text):
                endProse()
                runs.append(.code(index: index, language: language, text: text))
            case .quote(let inner):
                endProse()
                runs.append(.quote(index: index, inner))
            case .table(let header, let alignments, let rows):
                endProse()
                runs.append(.table(header: header, alignments: alignments, rows: rows))
            }
        }
        endProse()
        return runs
    }
}
