import SwiftUI
import TradingClockCore

/// Settings ▸ Your alerts: a short list of the user's own times.
struct AlertsSection: View {
    @Bindable var settings: AppSettings
    let sounds: SoundPlayer

    var body: some View {
        Section("Your alerts") {
            ForEach($settings.customAlerts) { $alert in
                AlertRow(alert: $alert, sounds: sounds) {
                    settings.customAlerts.removeAll { $0.id == alert.id }
                }
            }
            HStack {
                Button("Add alert") {
                    settings.customAlerts.append(CustomAlert(hour: 8, minute: 30, label: ""))
                }
                .disabled(settings.customAlerts.count >= AppSettings.maxAlerts)
                Spacer()
            }
            Text("Times are New York time. The session line counts down from five minutes before. The chime is the pre-market bell, and a spoken label uses the Mac's system voice.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct AlertRow: View {
    @Binding var alert: CustomAlert
    let sounds: SoundPlayer
    let delete: () -> Void

    /// Monday first, as a trader's week reads.
    private static let days: [(Int, String)] = [(2, "M"), (3, "T"), (4, "W"), (5, "T"), (6, "F"), (7, "S"), (1, "S")]

    private var time: Binding<Date> {
        Binding(get: { alert.time(on: Day(Date())) ?? Day(Date()).at(hour: 8, minute: 30) },
                set: {
                    let c = NewYork.calendar.dateComponents([.hour, .minute], from: $0)
                    alert.hour = c.hour ?? alert.hour; alert.minute = c.minute ?? alert.minute
                })
    }

    private var once: Binding<Bool> {
        Binding(get: { alert.date != nil },
                set: { alert.date = $0 ? (alert.date ?? Day(Date())) : nil })
    }

    private var date: Binding<Date> {
        Binding(get: { (alert.date ?? Day(Date())).at(hour: 12, minute: 0) },
                set: { alert.date = Day($0) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Toggle("", isOn: $alert.enabled).labelsHidden().help("Turn this alert on or off")
                DatePicker("", selection: time, displayedComponents: .hourAndMinute)
                    .labelsHidden()
                    .environment(\.timeZone, NewYork.timeZone)
                TextField("Label, such as CPI", text: $alert.label).textFieldStyle(.roundedBorder)
                Button { sounds.preview(alert) } label: { Image(systemName: "play.circle") }
                    .buttonStyle(.borderless).help("Play this alert")
                Button(role: .destructive, action: delete) { Image(systemName: "minus.circle") }
                    .buttonStyle(.borderless).help("Remove this alert")
            }
            HStack(spacing: 8) {
                Picker("", selection: once) {
                    Text("Repeats").tag(false); Text("Once").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                if alert.date == nil {
                    HStack(spacing: 2) {
                        ForEach(Self.days, id: \.0) { day, letter in
                            Toggle(letter, isOn: Binding(
                                get: { alert.weekdays.contains(day) },
                                set: { on in if on { alert.weekdays.insert(day) } else { alert.weekdays.remove(day) } }))
                            .toggleStyle(.button).controlSize(.small)
                        }
                    }
                } else {
                    DatePicker("", selection: date, displayedComponents: .date)
                        .labelsHidden()
                        .environment(\.timeZone, NewYork.timeZone)
                }
            }
            HStack(spacing: 14) {
                Toggle("Chime", isOn: $alert.chime)
                Toggle("Speak the label", isOn: $alert.speak)
                if alert.date == nil { Toggle("Skip market holidays", isOn: $alert.skipHolidays) }
            }
            .toggleStyle(.checkbox).controlSize(.small)
        }
        .padding(.vertical, 2)
        .opacity(alert.enabled ? 1 : 0.55)
    }
}
