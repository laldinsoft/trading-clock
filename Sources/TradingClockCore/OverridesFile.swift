import Foundation

/// `calendar-overrides.json`: NYSE's three lists at the top level, and the same lists
/// inside optional `"london"`, `"tokyo"` and `"futures"` objects. Reading it says what
/// loaded, or why it didn't, so Settings can show it under Reload.
///
/// For `"futures"` (CME equity index futures, `FuturesCalendar`): `closed` is a day with
/// no trading (and no evening session before it), `earlyClose` a halt at 13:00 New York
/// time until 18:00, and `open` drops the built-in table's entry for that day.
public struct OverridesFile: Equatable, Sendable {
    public var nyse = NYSECalendar.Overrides()
    public var london = NYSECalendar.Overrides()
    public var tokyo = NYSECalendar.Overrides()
    public var futures = NYSECalendar.Overrides()
    /// Entries that aren't a real date, as written in the file.
    public var rejected: [String] = []

    public init(nyse: NYSECalendar.Overrides = .init(), london: NYSECalendar.Overrides = .init(),
                tokyo: NYSECalendar.Overrides = .init(), futures: NYSECalendar.Overrides = .init(), rejected: [String] = []) {
        self.nyse = nyse; self.london = london; self.tokyo = tokyo; self.futures = futures; self.rejected = rejected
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
            var futures: NYSECalendar.Overrides?
            enum Keys: String, CodingKey { case london, tokyo, futures }
            init(from decoder: Decoder) throws {
                nyse = try NYSECalendar.Overrides(from: decoder)
                let c = try decoder.container(keyedBy: Keys.self)
                london = try c.decodeIfPresent(NYSECalendar.Overrides.self, forKey: .london)
                tokyo = try c.decodeIfPresent(NYSECalendar.Overrides.self, forKey: .tokyo)
                futures = try c.decodeIfPresent(NYSECalendar.Overrides.self, forKey: .futures)
            }
        }
        let wire: Wire
        do { wire = try JSONDecoder().decode(Wire.self, from: data) } catch { throw Failure.unreadable(describe(error)) }
        let n = wire.nyse.normalized(), l = (wire.london ?? .init()).normalized(), t = (wire.tokyo ?? .init()).normalized()
        let f = (wire.futures ?? .init()).normalized()
        return OverridesFile(nyse: n.overrides, london: l.overrides, tokyo: t.overrides, futures: f.overrides,
                             rejected: n.rejected + l.rejected + t.rejected + f.rejected)
    }

    /// "Loaded 3 NYSE, 1 London and 0 Tokyo dates" ("…, 0 Tokyo and 2 futures dates" when
    /// the file has futures dates), plus what was ignored.
    public var summary: String {
        // Futures dates count once each, however many lists name them: a date in the file
        // replaces that day's built-in row (`FuturesCalendar`).
        let futuresDays = Set(futures.open + futures.closed + futures.earlyClose).count
        var s = futuresDays > 0
            ? "Loaded \(nyse.count) NYSE, \(london.count) London, \(tokyo.count) Tokyo and \(futuresDays) futures dates"
            : "Loaded \(nyse.count) NYSE, \(london.count) London and \(tokyo.count) Tokyo dates"
        if !rejected.isEmpty {
            s += ". Ignored, not a date: " + rejected.prefix(5).map { "\"\($0)\"" }.joined(separator: ", ")
            if rejected.count > 5 { s += " and \(rejected.count - 5) more" }
        }
        return s
    }

    /// A decoding error in words a person can act on.
    static func describe(_ error: Error) -> String {
        /// `"futures.earlyClose[0]"`, or "the top level".
        func path(_ p: [CodingKey]) -> String {
            let s = p.reduce("") { s, k in
                if let i = k.intValue { return s + "[\(i)]" }
                return s.isEmpty ? k.stringValue : s + "." + k.stringValue
            }
            return s.isEmpty ? "the top level" : "\"\(s)\""
        }
        switch error as? DecodingError {
        case .dataCorrupted(let c):
            let detail = (c.underlyingError as NSError?)?.userInfo[NSDebugDescriptionErrorKey] as? String
            return "Not valid JSON" + (detail.map { ": \($0)" } ?? ".")
        case .typeMismatch(let type, let c):
            // Say what belongs at the level that's wrong: the file and "london", "tokyo"
            // and "futures" are objects, their lists are lists, a list's entries are dates.
            let wanted = String(describing: type)
            let what: String
            if wanted.hasPrefix("Dictionary") { what = "an object, like {\"closed\": [\"2026-12-24\"]}" }
            else if wanted.hasPrefix("Array") { what = "a list of dates like \"2026-12-24\"" }
            else { what = "a date like \"2026-12-24\"" }
            return "\(path(c.codingPath)) should be \(what)."
        case .keyNotFound(let k, _): return "\"\(k.stringValue)\" is missing."
        case .valueNotFound(_, let c): return "\(path(c.codingPath)) is empty."
        default: return error.localizedDescription
        }
    }
}
