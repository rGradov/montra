import Foundation

enum ReminderSchedule {
    struct Request: Equatable {
        enum Kind: Equatable {
            case overdue(count: Int)
            case inactivity
        }

        let date: Date
        let kind: Kind
    }

    static func overdue(
        dueDates: [Date],
        time: String,
        now: Date,
        calendar: Calendar
    ) -> [Request] {
        let today = calendar.startOfDay(for: now)
        var counts: [Date: Int] = [:]
        for date in dueDates {
            let dueDay = calendar.startOfDay(for: date)
            let elapsed = calendar.dateComponents([.day], from: dueDay, to: today).day ?? 0
            let offset = max(0, elapsed - 1)
            var day = 1 + ((offset + 2) / 3) * 3
            // Queue a rolling month and keep one future occurrence for distant plans.
            for _ in 0..<11 {
                guard let reminderDay = calendar.date(byAdding: .day, value: day, to: dueDay),
                      let fire = fireDate(on: reminderDay, time: time, calendar: calendar) else { break }
                day += 3
                guard fire > now else { continue }
                counts[fire, default: 0] += 1
                if calendar.dateComponents([.day], from: today, to: reminderDay).day ?? 0 >= 30 { break }
            }
        }
        return counts.keys.sorted().prefix(48).map { Request(date: $0, kind: .overdue(count: counts[$0, default: 0])) }
    }

    static func inactivity(
        operationDates: [Date],
        time: String,
        now: Date,
        calendar: Calendar
    ) -> Request? {
        let today = calendar.startOfDay(for: now)
        for offset in 0...1 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  let fire = fireDate(on: day, time: time, calendar: calendar),
                  fire > now,
                  !operationDates.contains(where: { calendar.isDate($0, inSameDayAs: day) }) else { continue }
            return Request(date: fire, kind: .inactivity)
        }
        return nil
    }

    static func fireDate(on day: Date, time: String, calendar: Calendar) -> Date? {
        guard let time = SettingsStore.ReminderSettings.timeComponents(time) else { return nil }
        return calendar.date(
            bySettingHour: time.hour, minute: time.minute, second: 0,
            of: day, matchingPolicy: .nextTime, repeatedTimePolicy: .first
        )
    }
}
