import SwiftUI

enum DurationOption: String, Hashable, CaseIterable, Identifiable {
    case indefinite    = "indefinite"
    case thirtyMinutes = "thirtyMinutes"
    case oneHour       = "oneHour"
    case twoHours      = "twoHours"
    case untilTime     = "untilTime"
    case custom        = "custom"

    var id: Self { self }

    var label: String {
        switch self {
        case .indefinite:    return "Indefinite"
        case .thirtyMinutes: return "30 minutes"
        case .oneHour:       return "1 hour"
        case .twoHours:      return "2 hours"
        case .untilTime:     return "Until a time…"
        case .custom:        return "Custom…"
        }
    }

    var presetSeconds: Int? {
        switch self {
        case .indefinite, .untilTime, .custom: return nil
        case .thirtyMinutes:       return 30 * 60
        case .oneHour:             return 60 * 60
        case .twoHours:            return 2 * 60 * 60
        }
    }
}

struct DurationPickerView: View {
    @Binding var option: DurationOption
    @Binding var customMinutes: Int
    /// Minutes after midnight for "Until a time…".
    @Binding var untilMinuteOfDay: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Duration")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)

            Picker("", selection: $option) {
                ForEach(DurationOption.allCases) { opt in
                    Text(opt.label).tag(opt)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)

            if option == .untilTime {
                HStack(spacing: 6) {
                    DatePicker("", selection: untilBinding, displayedComponents: .hourAndMinute)
                        .labelsHidden()
                    Text(endsTomorrow ? "tomorrow" : "today")
                        .foregroundStyle(.secondary)
                }
            }

            if option == .custom {
                HStack(spacing: 6) {
                    TextField("Minutes", value: $customMinutes, format: .number)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 80)
                    Text("minutes")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var untilDate: Date {
        DurationOption.nextDate(minuteOfDay: untilMinuteOfDay, after: Date())
    }

    private var endsTomorrow: Bool {
        !Calendar.current.isDateInToday(untilDate)
    }

    private var untilBinding: Binding<Date> {
        Binding(
            get: { untilDate },
            set: {
                let parts = Calendar.current.dateComponents([.hour, .minute], from: $0)
                untilMinuteOfDay = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            }
        )
    }
}

extension DurationOption {
    /// The next time the clock reads `minuteOfDay` — tomorrow if it has
    /// already passed today.
    static func nextDate(minuteOfDay: Int, after now: Date, calendar: Calendar = .current) -> Date {
        let parts = DateComponents(hour: minuteOfDay / 60, minute: minuteOfDay % 60, second: 0)
        return calendar.nextDate(after: now, matching: parts, matchingPolicy: .nextTime)
            ?? now.addingTimeInterval(24 * 60 * 60)
    }

    static func resolveSeconds(
        option: DurationOption,
        customMinutes: Int,
        untilMinuteOfDay: Int,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Int? {
        switch option {
        case .untilTime:
            let end = nextDate(minuteOfDay: untilMinuteOfDay, after: now, calendar: calendar)
            return max(1, Int(end.timeIntervalSince(now).rounded(.up)))
        case .indefinite:
            return nil
        case .custom:
            return customMinutes > 0 ? customMinutes * 60 : nil
        default:
            return option.presetSeconds
        }
    }
}
