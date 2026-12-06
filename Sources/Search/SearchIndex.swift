import Foundation
import NaturalLanguage
import SQLite3
public final class SearchIndex {
    private var db: OpaquePointer?
    public init() throws {
        guard sqlite3_open(":memory:", &db) == SQLITE_OK else { throw Failure.database }
        do { try execute("CREATE VIRTUAL TABLE passages USING fts5(content, tokens)") }
        catch { sqlite3_close(db); db = nil; throw error }
    }
    deinit { sqlite3_close(db) }
    public enum Failure: Error { case database }
    public static func tokens(_ text: String) -> String {
        // Segment Han runs separately: a dominant-language tokenizer can omit Latin words
        // adjacent to CJK punctuation in mixed-language paragraphs.
        let expression = try! NSRegularExpression(pattern: #"[\p{Han}]+|[\p{L}\p{N}]+"#)
        var words: [String] = []
        for match in expression.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            let run = (text as NSString).substring(with: match.range)
            if run.range(of: #"^\p{Han}+$"#, options: .regularExpression) != nil {
                let tokenizer = NLTokenizer(unit: .word); tokenizer.setLanguage(.simplifiedChinese); tokenizer.string = run
                tokenizer.enumerateTokens(in: run.startIndex..<run.endIndex) { range, _ in words.append(String(run[range])); return true }
            } else { words.append(run.lowercased()) }
        }
        return words.joined(separator: " ")
    }
    private func execute(_ sql: String) throws { guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw Failure.database } }
    public func insert(_ content: String) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "INSERT INTO passages(content,tokens) VALUES (?,?)", -1, &statement, nil) == SQLITE_OK else { throw Failure.database }
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(statement, 1, content, -1, transient); sqlite3_bind_text(statement, 2, Self.tokens(content), -1, transient)
        guard sqlite3_step(statement) == SQLITE_DONE else { throw Failure.database }
    }
    public func search(_ query: String) throws -> [String] {
        let words = Self.tokens(query).split(separator: " ")
        guard !words.isEmpty else { return [] }
        let match = words.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }.joined(separator: " AND ")
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT content FROM passages WHERE tokens MATCH ? LIMIT 50", -1, &statement, nil) == SQLITE_OK else { throw Failure.database }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, match, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        var rows: [String] = []
        while true {
            let result = sqlite3_step(statement)
            if result == SQLITE_DONE { break }
            guard result == SQLITE_ROW, let value = sqlite3_column_text(statement, 0) else { throw Failure.database }
            rows.append(String(cString: value))
        }
        return rows
    }
}
