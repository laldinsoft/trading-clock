import Foundation

/// CME Globex hours for US equity index futures (E-mini S&P 500, Nasdaq-100 and their
/// micros), in New York time: Sunday 18:00 to Friday 17:00, with a daily break from 17:00
/// to 18:00. CME sets them in Chicago time (17:00–16:00 CT), which keeps the same
/// one-hour offset from New York all year.
///
/// Only the weekly schedule: CME publishes each holiday's hours separately, so the app
/// can't know them offline. On a holiday this says what a normal week would.
public enum FuturesHours {
    /// Open at `date`?
    public static func isOpen(at date: Date) -> Bool {
        let c = NewYork.calendar.dateComponents([.weekday, .hour], from: date)
        guard let wd = c.weekday, let h = c.hour else { return false }
        switch wd {
        case 1: return h >= 18           // Sunday from 18:00
        case 2...5: return h != 17       // Monday–Thursday, but for the 17:00 break
        case 6: return h < 17            // Friday until 17:00
        default: return false            // Saturday
        }
    }

    /// The next close strictly after `date`, while open: 17:00 today or tomorrow.
    public static func nextClose(after date: Date) -> Date {
        let day = Day(date)
        let today = day.at(hour: 17, minute: 0)
        return today > date ? today : day.adding(days: 1).at(hour: 17, minute: 0)
    }

    /// The next open strictly after `date`, while closed: 18:00 today on Sunday to
    /// Thursday, otherwise Sunday 18:00.
    public static func nextOpen(after date: Date) -> Date {
        var day = Day(date)
        for _ in 0..<8 {
            let t = day.at(hour: 18, minute: 0)
            if t > date, (1...5).contains(day.weekday) { return t }
            day = day.adding(days: 1)
        }
        return day.at(hour: 18, minute: 0)
    }
}
