import SwiftUI

/// Renders the Markdown Syph writes: headings, paragraphs, lists (nested, numbered, tasks), quotes,
/// tables, fenced code (with copy and wrap) and inline styles. Text follows the iPhone's text size
/// (Dynamic Type), and the run's file names become links that open the file.
struct MarkdownView: View {
    var text: String
    /// Files the answer may name; each mention links to it (see `FileLink`).
    var files: [FileRef] = []
    /// Still arriving: only the last paragraph is parsed again on each new word.
    var streaming = false
    /// The body size at the default text size; it scales with the user's setting.
    @ScaledMetric private var size: CGFloat

    init(text: String, size: CGFloat = 17, files: [FileRef] = [], streaming: Bool = false) {
        self.text = text
        self.files = files
        self.streaming = streaming
        _size = ScaledMetric(wrappedValue: size, relativeTo: .body)
    }

    struct ListItem: Hashable {
        enum Marker: Hashable { case bullet, number(String), task(Bool) }
        var level: Int
        var marker: Marker
        var text: String
    }

    enum Block: Hashable {
        case heading(Int, String)
        case paragraph(String)
        case list([ListItem])
        case quote(String)
        case code(String, String)
        case table([String], [[String]])
        case rule
    }

    /// Room between lines: about 1.4x the font size, for long reading on a phone.
    private var leading: CGFloat { (size * 0.38).rounded() }

    var body: some View {
        VStack(alignment: .leading, spacing: (size * 0.85).rounded()) {
            ForEach(Array(Self.blocks(text, streaming: streaming).enumerated()), id: \.offset) { _, b in
                block(b)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func block(_ b: Block) -> some View {
        switch b {
        case .heading(let level, let s):
            // Clear steps, with more room above than below, so sections read as sections.
            inline(s).font(.system(size: (size * (level == 1 ? 1.3 : level == 2 ? 1.18 : 1.06)).rounded(), weight: level == 1 ? .bold : .semibold))
                .lineSpacing(2)
                .padding(.top, (size * 0.45).rounded())
                .accessibilityAddTraits(.isHeader)
        case .paragraph(let s):
            inline(s).font(.system(size: size)).lineSpacing(leading)
        case .list(let items):
            VStack(alignment: .leading, spacing: (size * 0.45).rounded()) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, it in
                    HStack(alignment: .firstTextBaseline, spacing: 9) {
                        marker(it)
                        inline(it.text).font(.system(size: size)).lineSpacing(leading)
                            .strikethrough(it.marker == .task(true), color: Palette.faint)
                    }
                    .padding(.leading, CGFloat(it.level) * (size * 1.15).rounded())
                }
            }
        case .quote(let s):
            HStack(spacing: 12) {
                Capsule().fill(Palette.accent.opacity(0.6)).frame(width: 3)
                inline(s).font(.system(size: size)).lineSpacing(leading).foregroundStyle(Palette.muted)
            }
        case .code(let lang, let code):
            CodeBlock(lang: lang, code: code)
        case .table(let head, let rows):
            TableBlock(head: head, rows: rows, size: size) { inline($0) }
        case .rule:
            Divider().overlay(Palette.stroke)
        }
    }

    /// A hanging marker, so wrapped lines line up with the text rather than the bullet.
    @ViewBuilder private func marker(_ it: ListItem) -> some View {
        switch it.marker {
        case .bullet:
            Group {
                if it.level == 0 { Circle().fill(Palette.muted) } else { Circle().strokeBorder(Palette.muted, lineWidth: 1.2) }
            }
            .frame(width: 5.5, height: 5.5)
            .frame(width: size * 0.7)
            .alignmentGuide(.firstTextBaseline) { $0[.bottom] + size * 0.28 }
        case .number(let n):
            Text("\(n).").font(.system(size: size, weight: .semibold).monospacedDigit()).foregroundStyle(Palette.muted)
                .frame(minWidth: size * 0.7, alignment: .trailing)
        case .task(let done):
            Image(systemName: done ? "checkmark.square.fill" : "square")
                .font(.system(size: size * 0.9))
                .foregroundStyle(done ? Palette.ok : Palette.muted)
        }
    }

    private func inline(_ s: String) -> Text {
        let opts = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        if var a = try? AttributedString(markdown: s, options: opts) {
            for run in a.runs where run.inlinePresentationIntent?.contains(.code) == true {
                a[run.range].font = .system(size: size * 0.88, design: .monospaced)
                a[run.range].backgroundColor = Palette.surface3
            }
            FileLink.mark(&a, files: files)
            for run in a.runs where run.link != nil {
                a[run.range].foregroundColor = Palette.accent
            }
            return Text(a).foregroundColor(Palette.text)
        }
        return Text(s).foregroundColor(Palette.text)
    }

    // MARK: Parsing

    private final class Parsed { let blocks: [Block]; init(_ b: [Block]) { blocks = b } }
    nonisolated(unsafe) private static let cache: NSCache<NSString, Parsed> = { let c = NSCache<NSString, Parsed>(); c.countLimit = 200; return c }()

    private static func cached(_ text: String) -> [Block] {
        if let hit = cache.object(forKey: text as NSString) { return hit.blocks }
        let b = parse(text)
        cache.setObject(Parsed(b), forKey: text as NSString)
        return b
    }

    /// Parsed once per text; while streaming, everything before the last blank line is reused
    /// and only the paragraph being written is parsed again.
    static func blocks(_ text: String, streaming: Bool) -> [Block] {
        guard streaming, let r = text.range(of: "\n\n", options: .backwards) else { return cached(text) }
        let head = String(text[..<r.lowerBound])
        let fences = head.components(separatedBy: "\n").filter { $0.trimmingCharacters(in: .whitespaces).hasPrefix("```") }.count
        if fences % 2 == 1 { return parse(text) }
        return cached(head) + parse(String(text[r.upperBound...]))
    }

    private static func cells(_ line: String) -> [String] {
        var t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("|") { t.removeFirst() }
        if t.hasSuffix("|") { t.removeLast() }
        return t.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func isTableRule(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard t.contains("-"), t.contains("|") || t.hasPrefix("-") || t.hasPrefix(":") else { return false }
        return t.allSatisfy { "|-: ".contains($0) }
    }

    /// "- x", "* x", "1. x", "- [ ] x" with its indent, or nil.
    private static func listItem(_ raw: String) -> (indent: Int, marker: ListItem.Marker, text: String)? {
        let indent = raw.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
        let line = raw.trimmingCharacters(in: .whitespaces)
        for b in ["- ", "* ", "+ ", "• "] where line.hasPrefix(b) {
            let rest = String(line.dropFirst(2))
            if rest.hasPrefix("[ ] ") { return (indent, .task(false), String(rest.dropFirst(4))) }
            if rest.lowercased().hasPrefix("[x] ") { return (indent, .task(true), String(rest.dropFirst(4))) }
            return (indent, .bullet, rest)
        }
        if let end = line.firstIndex(where: { $0 == "." || $0 == ")" }), !line[..<end].isEmpty, line[..<end].count <= 3,
           line[..<end].allSatisfy(\.isNumber), line[line.index(after: end)...].hasPrefix(" ") {
            return (indent, .number(String(line[..<end])), String(line[line.index(end, offsetBy: 2)...]))
        }
        return nil
    }

    static func parse(_ text: String) -> [Block] {
        var out: [Block] = []
        var para: [String] = []
        var items: [ListItem] = []
        var indents: [Int] = []
        var quote: [String] = []
        let lines = text.components(separatedBy: "\n")

        func flush() {
            if !para.isEmpty { out.append(.paragraph(para.joined(separator: "\n"))); para = [] }
            if !items.isEmpty { out.append(.list(items)); items = []; indents = [] }
            if !quote.isEmpty { out.append(.quote(quote.joined(separator: "\n"))); quote = [] }
        }

        var i = 0
        while i < lines.count {
            let raw = lines[i]
            let line = raw.trimmingCharacters(in: .whitespaces)
            i += 1
            if line.hasPrefix("```") || line.hasPrefix("~~~") {
                flush()
                let fence = String(line.prefix(3))
                let lang = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                var code: [String] = []
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(fence) { code.append(lines[i]); i += 1 }
                i += 1
                out.append(.code(lang, code.joined(separator: "\n")))
                continue
            }
            if line.isEmpty { flush(); continue }
            // A table: a row of cells, then a |---|---| rule.
            if line.contains("|"), i < lines.count, isTableRule(lines[i]) {
                flush()
                let head = cells(line)
                i += 1
                var rows: [[String]] = []
                while i < lines.count, lines[i].contains("|"), !lines[i].trimmingCharacters(in: .whitespaces).isEmpty {
                    var r = cells(lines[i])
                    if r.count < head.count { r += Array(repeating: "", count: head.count - r.count) }
                    rows.append(Array(r.prefix(head.count)))
                    i += 1
                }
                out.append(.table(head, rows))
                continue
            }
            if line == "---" || line == "***" || line == "___" { flush(); out.append(.rule); continue }
            if line.hasPrefix("#"), let h = line.firstIndex(where: { $0 != "#" }), line[h] == " ", line.distance(from: line.startIndex, to: h) <= 6 {
                flush(); out.append(.heading(line.distance(from: line.startIndex, to: h), String(line[h...]).trimmingCharacters(in: .whitespaces))); continue
            }
            if let li = listItem(raw) {
                if !para.isEmpty || !quote.isEmpty { let keep = items; items = []; flush(); items = keep }
                while let last = indents.last, last > li.indent { indents.removeLast() }
                if indents.last.map({ li.indent > $0 }) ?? true { indents.append(li.indent) }
                items.append(ListItem(level: min(indents.count - 1, 3), marker: li.marker, text: li.text))
                continue
            }
            if line.hasPrefix(">") {
                if !para.isEmpty || !items.isEmpty { let keep = quote; quote = []; flush(); quote = keep }
                quote.append(String(line.dropFirst()).trimmingCharacters(in: .whitespaces))
                continue
            }
            // A wrapped line under a list item belongs to it.
            if !items.isEmpty, raw.first == " " || raw.first == "\t" {
                items[items.count - 1].text += " " + line
                continue
            }
            if !items.isEmpty || !quote.isEmpty { flush() }
            para.append(line)
        }
        flush()
        return out
    }
}

/// A Markdown table: a header row and lines between rows; wide tables scroll sideways.
struct TableBlock: View {
    var head: [String]
    var rows: [[String]]
    var size: CGFloat
    var inline: (String) -> Text

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    ForEach(Array(head.enumerated()), id: \.offset) { _, c in
                        cell(c).font(.system(size: size * 0.9, weight: .semibold))
                    }
                }
                .background(Palette.surface2)
                ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
                    Divider().overlay(Palette.stroke).gridCellUnsizedAxes(.horizontal)
                    GridRow {
                        ForEach(Array(r.enumerated()), id: \.offset) { _, c in cell(c).font(.system(size: size * 0.9)) }
                    }
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.stroke))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private func cell(_ s: String) -> some View {
        inline(s)
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
            .frame(minWidth: 64, maxWidth: 240, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
    }
}

/// Links from an answer's text to the files the run made: `syph-file://open?path=…`.
enum FileLink {
    static let scheme = "syph-file"

    static func url(_ f: FileRef) -> URL? {
        var c = URLComponents()
        c.scheme = scheme
        c.host = "open"
        c.queryItems = [URLQueryItem(name: "path", value: f.path)]
        return c.url
    }

    static func path(_ url: URL) -> String? {
        guard url.scheme == scheme else { return nil }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "path" }?.value
    }

    /// Turns each mention of a file's name into a link to it, in plain text and in `code`.
    static func mark(_ a: inout AttributedString, files: [FileRef]) {
        for f in files where f.name.count > 2 && f.exists != false {
            guard let link = url(f) else { continue }
            var from = a.startIndex
            while from < a.endIndex, let r = a[from...].range(of: f.name, options: .caseInsensitive) {
                if a[r].link == nil { a[r].link = link }
                from = r.upperBound
            }
        }
    }
}

struct CodeBlock: View {
    var lang: String
    var code: String
    @State private var copied = false
    /// Long lines wrap instead of scrolling sideways.
    @State private var wrap = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Text(lang.isEmpty ? "code" : lang).font(.caption.weight(.semibold)).foregroundStyle(Palette.muted)
                Spacer()
                Button {
                    Haptic.tap()
                    withAnimation(.snappy) { wrap.toggle() }
                } label: {
                    Image(systemName: wrap ? "arrow.left.and.right" : "text.alignleft")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(wrap ? Palette.text : Palette.muted)
                }
                .accessibilityLabel(wrap ? "Don't wrap lines" : "Wrap lines")
                Button {
                    UIPasteboard.general.string = code
                    Haptic.success()
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied = false }
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Palette.muted)
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(Palette.surface3.opacity(0.6))
            if wrap {
                codeText.fixedSize(horizontal: false, vertical: true)
            } else {
                ScrollView(.horizontal, showsIndicators: false) { codeText }
            }
        }
        .background(Palette.surface2, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.stroke))
    }

    private var codeText: some View {
        Text(code)
            .font(.system(.footnote, design: .monospaced))
            .lineSpacing(3)
            .foregroundStyle(Palette.text)
            .textSelection(.enabled)
            .padding(14)
    }
}
