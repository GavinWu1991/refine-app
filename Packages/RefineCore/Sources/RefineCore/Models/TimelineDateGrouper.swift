import Foundation

public struct TimelineDateSection: Sendable, Equatable, Identifiable {
    public var id: String
    public var title: String
    public var records: [PolishRecord]

    public init(id: String, title: String, records: [PolishRecord]) {
        self.id = id
        self.title = title
        self.records = records
    }
}

public enum TimelineDateGrouper {
    private static let unknownKey = "unknown"

    public static func group(
        _ records: [PolishRecord],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [TimelineDateSection] {
        guard !records.isEmpty else { return [] }

        let todayStart = calendar.startOfDay(for: now)
        let yesterdayStart = calendar.date(byAdding: .day, value: -1, to: todayStart)
        let currentYear = calendar.component(.year, from: todayStart)

        var order: [String] = []
        var titles: [String: String] = [:]
        var buckets: [String: [PolishRecord]] = [:]

        for record in records {
            let iso = record.adoptedAt ?? record.createdAt
            if let date = Timestamp.date(from: iso) {
                let dayStart = calendar.startOfDay(for: date)
                let key = dayKey(for: dayStart, calendar: calendar)
                if buckets[key] == nil {
                    order.append(key)
                    titles[key] = sectionTitle(
                        for: dayStart,
                        todayStart: todayStart,
                        yesterdayStart: yesterdayStart,
                        currentYear: currentYear,
                        calendar: calendar
                    )
                }
                buckets[key, default: []].append(record)
            } else {
                if buckets[unknownKey] == nil {
                    order.append(unknownKey)
                    titles[unknownKey] = "未知日期"
                }
                buckets[unknownKey, default: []].append(record)
            }
        }

        return order.map { key in
            TimelineDateSection(
                id: key,
                title: titles[key] ?? key,
                records: buckets[key] ?? []
            )
        }
    }

    public static func localTimeHHmm(for iso: String, calendar: Calendar = .current) -> String {
        shortLocalTime(iso, calendar: calendar)
    }

    public static func shortLocalTime(_ iso: String, calendar: Calendar = .current) -> String {
        guard let date = Timestamp.date(from: iso) else {
            let replaced = iso.replacingOccurrences(of: "T", with: " ")
            if replaced.count >= 16 {
                return String(replaced.dropFirst(11).prefix(5))
            }
            return replaced
        }
        let hour = calendar.component(.hour, from: date)
        let minute = calendar.component(.minute, from: date)
        return String(format: "%02d:%02d", hour, minute)
    }

    private static func dayKey(for dayStart: Date, calendar: Calendar) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: dayStart)
        return String(format: "%04d-%02d-%02d", comps.year ?? 0, comps.month ?? 0, comps.day ?? 0)
    }

    private static func sectionTitle(
        for dayStart: Date,
        todayStart: Date,
        yesterdayStart: Date?,
        currentYear: Int,
        calendar: Calendar
    ) -> String {
        if calendar.isDate(dayStart, inSameDayAs: todayStart) {
            return "今天"
        }
        if let yesterdayStart, calendar.isDate(dayStart, inSameDayAs: yesterdayStart) {
            return "昨天"
        }
        let comps = calendar.dateComponents([.year, .month, .day, .weekday], from: dayStart)
        let year = comps.year ?? currentYear
        let month = comps.month ?? 1
        let day = comps.day ?? 1
        let weekday = chineseWeekday(comps.weekday ?? 1)
        if year == currentYear {
            return String(format: "%02d月%02d日 %@", month, day, weekday)
        }
        return String(format: "%04d年%02d月%02d日 %@", year, month, day, weekday)
    }

    private static func chineseWeekday(_ weekday: Int) -> String {
        switch weekday {
        case 1: return "周日"
        case 2: return "周一"
        case 3: return "周二"
        case 4: return "周三"
        case 5: return "周四"
        case 6: return "周五"
        case 7: return "周六"
        default: return ""
        }
    }
}
