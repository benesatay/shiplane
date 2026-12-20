import Foundation

enum RelativeTime {
    private static let formatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "tr_TR")
        formatter.unitsStyle = .short
        return formatter
    }()

    static func text(_ date: Date, now: Date = Date()) -> String {
        if now.timeIntervalSince(date) < 60 { return "şimdi" }
        return formatter.localizedString(for: date, relativeTo: now)
    }
}
