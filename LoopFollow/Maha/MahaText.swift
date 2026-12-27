// LoopFollow
// MahaText.swift

import SwiftUI

/// Arabic text for a string that reaches the screen as a value rather than as a
/// SwiftUI literal. Falls back to the English text when there is no translation.
func ar(_ text: String) -> String {
    Bundle.main.localizedString(forKey: text, value: text, table: nil)
}

/// Numbers and times with Western digits, whatever the phone's region is.
enum MahaFormat {
    private static let clockFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "d/M/yyyy"
        return formatter
    }()

    static func clock(_ date: Date) -> String {
        clockFormatter.string(from: date)
    }

    static func day(_ date: Date) -> String {
        dayFormatter.string(from: date)
    }

    static func whole(_ value: Double) -> String {
        String(format: "%.0f", value)
    }

    static func units(_ value: Double) -> String {
        let rounded = (value * 100).rounded() / 100
        if abs(rounded * 10 - (rounded * 10).rounded()) < 0.001 {
            return String(format: "%.1f", rounded) + " وحدة"
        }
        return String(format: "%.2f", rounded) + " وحدة"
    }

    static func grams(_ value: Double) -> String {
        whole(max(value, 0)) + " جم"
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = max(0, Int((seconds / 60).rounded()))
        let hours = minutes / 60
        let rest = minutes % 60
        if hours == 0 { return "\(rest) د" }
        if rest == 0 { return "\(hours) س" }
        return "\(hours) س \(rest) د"
    }

    static func ago(_ date: Date, now: Date) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return "الآن" }
        return "قبل " + duration(seconds)
    }

    /// Sensors stop at 40 and 400, and a forecast can run below zero.
    static func glucose(_ value: Double) -> String {
        if value < 40 { return "أقل من 40" }
        if value > 400 { return "أعلى من 400" }
        return whole(value)
    }
}

enum MahaColor {
    static let glucose = Color(red: 0.0, green: 0.48, blue: 1.0)
    static let insulin = Color.orange
    static let carbs = Color.green
    static let low = Color.red
}
