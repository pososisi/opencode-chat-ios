import Foundation

struct APITimeoutRecord: Codable, Hashable {
    let integrationID: String
    var until: Date
    var message: String
    var detectedAt: Date
}

enum APITimeoutMonitor {
    private static let isoFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static let isoFormatterNoFraction: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    static func parseReset(from text: String, now: Date = Date()) -> Date? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }

        if let absolute = absoluteDate(in: value) {
            return absolute > now ? absolute : nil
        }

        if let unix = unixDate(in: value) {
            return unix > now ? unix : nil
        }

        if let duration = duration(in: value), duration > 0, duration < 60 * 60 * 24 * 31 {
            return now.addingTimeInterval(duration)
        }

        if let clockDuration = clockDuration(in: value), clockDuration > 0, clockDuration < 60 * 60 * 24 * 31 {
            return now.addingTimeInterval(clockDuration)
        }

        if let clock = clockDate(in: value, now: now), clock > now {
            return clock
        }

        return nil
    }

    static func mentionsTimeout(_ text: String) -> Bool {
        let lower = text.lowercased()
        let markers = [
            "timeout", "timed out", "rate limit", "ratelimit", "rate_limit", "quota", "too many requests",
            "retry", "retry_after", "retry-after", "try again", "reset", "resets", "reset_at", "resets_at",
            "cooldown", "usage limit", "limit reached", "overloaded", "temporarily unavailable", "429", "503",
            "таймаут", "лимит", "квота", "повтори", "попробуй", "подожд", "сброс",
            "недоступ", "перегруз", "превыш"
        ]
        return markers.contains { lower.contains($0) }
    }

    private static func absoluteDate(in text: String) -> Date? {
        let pattern = #"(\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}(?::\d{2})?(?:\.\d+)?(?:Z|[+-]\d{2}:?\d{2})?)"#
        guard let match = firstMatch(pattern, in: text) else { return nil }
        var value = match
        if value.contains(" ") {
            value = value.replacingOccurrences(of: " ", with: "T")
        }
        if !value.hasSuffix("Z"),
           value.range(of: #"[+-]\d{2}:?\d{2}$"#, options: .regularExpression) == nil {
            value += "Z"
        }
        return isoFormatter.date(from: value)
            ?? isoFormatterNoFraction.date(from: value)
            ?? ISO8601DateFormatter().date(from: value)
    }

    private static func unixDate(in text: String) -> Date? {
        let lower = text.lowercased()
        guard lower.contains("reset") || lower.contains("retry") || lower.contains("until")
                || lower.contains("at ") || lower.contains("timestamp")
                || lower.contains("сброс") || lower.contains("до ")
        else { return nil }

        let pattern = #"\b(1[6-9]\d{8}|2\d{9}|1[6-9]\d{11}|2\d{12})\b"#
        guard let match = firstMatch(pattern, in: text), let raw = Double(match) else { return nil }
        let seconds = raw > 10_000_000_000 ? raw / 1000 : raw
        let date = Date(timeIntervalSince1970: seconds)
        guard date.timeIntervalSince1970 > 1_600_000_000 else { return nil }
        return date
    }

    private static func duration(in text: String) -> TimeInterval? {
        let lower = text.lowercased()
        let triggers = [
            "retry", "try again", "reset", "wait", "after", "in ", "available", "until",
            "quota", "limit", "timeout", "cooldown", "повтор", "сброс", "подожд", "через",
            "доступ", "лимит", "таймаут"
        ]
        guard triggers.contains(where: { lower.contains($0) }) else { return nil }

        let pattern = #"(\d+(?:[.,]\d+)?)\s*(days?|hours?|hrs?|minutes?|mins?|seconds?|secs?|ms|d|h|m|s|дн[а-я]*|час[а-я]*|мин[а-я]*|сек[а-я]*|мс|ч|м|с)(?=\s|$|[.,;:!?)])"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }

        let range = NSRange(lower.startIndex..<lower.endIndex, in: lower)
        var total: TimeInterval = 0
        for match in regex.matches(in: lower, range: range) {
            guard match.numberOfRanges >= 3,
                  let valueRange = Range(match.range(at: 1), in: lower),
                  let unitRange = Range(match.range(at: 2), in: lower)
            else { continue }

            let valueText = lower[valueRange].replacingOccurrences(of: ",", with: ".")
            guard let value = Double(valueText) else { continue }
            let unit = String(lower[unitRange])

            if unit.hasPrefix("d") || unit.hasPrefix("дн") {
                total += value * 86_400
            } else if unit.hasPrefix("h") || unit == "hrs" || unit.hasPrefix("час") || unit == "ч" {
                total += value * 3_600
            } else if unit == "m" || unit == "min" || unit == "mins" || unit.hasPrefix("minute")
                        || unit.hasPrefix("мин") || unit == "м" {
                total += value * 60
            } else if unit == "ms" || unit == "мс" {
                total += value / 1000
            } else if unit.hasPrefix("s") || unit.hasPrefix("sec") || unit.hasPrefix("сек") || unit == "с" {
                total += value
            }
        }

        if total > 0 { return total }

        let millisecondsKey = #"(?:retry[-_ ]?after|retry[-_ ]?in|reset[-_ ]?in|timeout)[-_ ]?(?:ms|milliseconds?)"#
        let millisecondsValue = #"\s*["']?\s*[:=]\s*["']?\s*(\d+(?:\.\d+)?)(?![\d.])(?!\s*:)"#
        if let match = firstMatch("(?:" + millisecondsKey + ")" + millisecondsValue, in: lower),
           let milliseconds = Double(match) {
            return milliseconds / 1000
        }

        let headerKey = #"(?:retry[-_ ]?after|retry[-_ ]?in|reset[s]?[-_ ]?(?:in|after|at)|available[-_ ]?in|try[-_ ]?again[-_ ]?in|timeout)(?:[-_ ]?(?:seconds?|secs?))?"#
        let headerValue = #"\s*["']?\s*[:=]\s*["']?\s*(\d+(?:\.\d+)?)(?![\d.])(?!\s*:)"#
        if let match = firstMatch("(?:" + headerKey + ")" + headerValue, in: lower),
           let seconds = Double(match) {
            return seconds
        }

        let plainPattern = #"(?:retry[-_ ]?after|retry[-_ ]?in|reset[s]?[-_ ]?(?:in|after|at)|available[-_ ]?in|try[-_ ]?again[-_ ]?in|timeout)\s+(?:about\s+)?(\d+(?:\.\d+)?)(?![\d.])(?!\s*:)(?!\s*(?:minute|minutes|hour|hours|second|seconds|day|days|мин|час|сек|дн))"#
        if let match = firstMatch(plainPattern, in: lower), let seconds = Double(match) {
            return seconds
        }

        return nil
    }

    private static func clockDuration(in text: String) -> TimeInterval? {
        let lower = text.lowercased()
        let pattern = #"(?:retry|reset|wait|available|try again|through|in|after|через|после|сброс|повтор)\s*:?\s*(\d{1,2}):(\d{2})(?::(\d{2}))?"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let range = NSRange(lower.startIndex..<lower.endIndex, in: lower)
        guard let match = regex.firstMatch(in: lower, range: range),
              let hourRange = Range(match.range(at: 1), in: lower),
              let minuteRange = Range(match.range(at: 2), in: lower),
              let hours = Int(lower[hourRange]),
              let minutes = Int(lower[minuteRange])
        else { return nil }

        var seconds = hours * 3600 + minutes * 60
        if match.numberOfRanges >= 4, let secondsRange = Range(match.range(at: 3), in: lower),
           let value = Int(lower[secondsRange]) {
            seconds += value
        }
        return TimeInterval(seconds)
    }

    private static func clockDate(in text: String, now: Date) -> Date? {
        let lower = text.lowercased()
        let pattern = #"(?:resets?|reset|retry|available|until|try again|at|до)\D{0,24}(\d{1,2}):(\d{2})(?:\s*(am|pm))?"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let range = NSRange(lower.startIndex..<lower.endIndex, in: lower)
        guard let match = regex.firstMatch(in: lower, range: range),
              let hourRange = Range(match.range(at: 1), in: lower),
              let minuteRange = Range(match.range(at: 2), in: lower),
              var hour = Int(lower[hourRange]),
              let minute = Int(lower[minuteRange]),
              hour >= 0, hour <= 23, minute >= 0, minute <= 59
        else { return nil }

        if match.numberOfRanges >= 4, let meridiemRange = Range(match.range(at: 3), in: lower) {
            let meridiem = lower[meridiemRange]
            if meridiem == "pm", hour < 12 { hour += 12 }
            if meridiem == "am", hour == 12 { hour = 0 }
        }

        var calendar = Calendar.current
        calendar.timeZone = .current
        let start = calendar.startOfDay(for: now)
        guard let candidate = calendar.date(byAdding: .minute, value: hour * 60 + minute, to: start) else {
            return nil
        }
        if candidate <= now {
            return calendar.date(byAdding: .day, value: 1, to: candidate)
        }
        return candidate
    }

    private static func firstMatch(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              match.numberOfRanges >= 2,
              let valueRange = Range(match.range(at: 1), in: text)
        else { return nil }
        return String(text[valueRange])
    }
}
