import Foundation

/// `calendar-overrides.json`: NYSE's three lists at the top level, and the same lists
/// inside optional `"london"` and `"tokyo"` objects. Reading it says what loaded, or
/// why it didn't, so Settings can show it under Reload.
public struct OverridesFile: Equatable, Sendable {
    public var nyse = NYSECalendar.Overrides()
    public var london = NYSECalendar.Overrides()
    public var tokyo = NYSECalendar.Overrides()
    /// Entries that aren't a real date, as written in the file.
    public var rejected: [String] = []

    public init(nyse: NYSECalendar.Overrides = .init(), london: NYSECalendar.Overrides = .init(),
                tokyo: NYSECalendar.Overrides = .init(), rejected: [String] = []) {
        self.nyse = nyse; self.london = london; self.tokyo = tokyo; self.rejected = rejected
    }

    public var world: [WorldMarket.Exchange: NYSECalendar.Overrides] { [.london: london, .tokyo: tokyo] }

    public enum Failure: Error, Equatable, LocalizedError {
        case unreadable(String)
        public var errorDescription: String? {
            if case .unreadable(let why) = self { return why }
            return nil
        }
    }

    /// Dates normalised (`2026-12-3` becomes `2026-12-03`); what isn't a date goes to `rejected`.
    public static func parse(_ data: Data) throws -> OverridesFile {
        struct Wire: Decodable {
            var nyse: NYSECalendar.Overrides
            var london: NYSECalendar.Overrides?
            var tokyo: NYSECalendar.Overrides?
            enum Keys: String, CodingKey { case london, tokyo }
            init(from decoder: Decoder) throws {
                nyse = try NYSECalendar.Overrides(from: decoder)
                let c = try decoder.container(keyedBy: Keys.self)
                london = try c.decodeIfPresent(NYSECalendar.Overrides.self, forKey: .london)
                tokyo = try c.decodeIfPresent(NYSECalendar.Overrides.self, forKey: .tokyo)
            }
        }
        let wire: Wire
        do { wire = try JSONDecoder().decode(Wire.self, from: data) } catch { throw Failure.unreadable(describe(error)) }
        let n = wire.nyse.normalized(), l = (wire.london ?? .init()).normalized(), t = (wire.tokyo ?? .init()).normalized()
        return OverridesFile(nyse: n.overrides, london: l.overrides, tokyo: t.overrides,
                             rejected: n.rejected + l.rejected + t.rejected)
    }

    /// "Loaded 3 NYSE, 1 London and 0 Tokyo dates", plus what was ignored.
    public var summary: String {
        var s = "Loaded \(nyse.count) NYSE, \(london.count) London and \(tokyo.count) Tokyo dates"
        if !rejected.isEmpty {
            s += ". Ignored, not a date: " + rejected.prefix(5).map { "\"\($0)\"" }.joined(separator: ", ")
            if rejected.count > 5 { s += " and \(rejected.count - 5) more" }
        }
        return s
    }

    /// A decoding error in words a person can act on.
    static func describe(_ error: Error) -> String {
        func path(_ p: [CodingKey]) -> String {
            let s = p.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }.joined(separator: ".")
            return s.isEmpty ? "the top level" : "\"\(s)\""
        }
        switch error as? DecodingError {
        case .dataCorrupted(let c):
            let detail = (c.underlyingError as NSError?)?.userInfo[NSDebugDescriptionErrorKey] as? String
            return "Not valid JSON" + (detail.map { ": \($0)" } ?? ".")
        case .typeMismatch(_, let c):
            return "\(path(c.codingPath)) should be \(c.codingPath.isEmpty ? "an object" : "a list of dates like \"2026-12-24\"")."
        case .keyNotFound(let k, _): return "\"\(k.stringValue)\" is missing."
        case .valueNotFound(_, let c): return "\(path(c.codingPath)) is empty."
        default: return error.localizedDescription
        }
    }
}
