import SwiftUI
import TradingClockCore

struct SettingsView: View {
    @Bindable var settings: AppSettings
    let model: ClockModel
    let updater: Updater

    @State private var keyCheck: Task<Void, Never>?

    private var syncStatus: String {
        guard let t = model.sync.lastChecked else { return model.sync.status }
        return "\(model.sync.status) · checked \(t.formatted(date: .abbreviated, time: .shortened))"
    }

    private var worldSyncStatus: String {
        guard settings.checkWorldHolidays, let t = model.worldSync.lastChecked else { return model.worldSync.status }
        return "\(model.worldSync.status) · checked \(t.formatted(date: .abbreviated, time: .shortened))"
    }

    var body: some View {
        Form {
            Section("Sound") {
                Toggle("Mute everything", isOn: $settings.muted)
                Slider(value: $settings.volume, in: 0...1) { Text("Volume") }
                Picker("Heads-up", selection: $settings.headsUpMinutes) {
                    ForEach(HeadsUp.choices, id: \.self) { m in Text(m == 0 ? "Off" : "\(m) min before").tag(m) }
                }
                Text("Before the open, the close and the after-hours close: a soft double tick, and the session line counts down.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Candles") {
                Picker("Timeframe", selection: $settings.candleMinutes) {
                    ForEach(Candle.choices, id: \.self) { m in Text(m == 60 ? "1 hour" : "\(m) min").tag(m) }
                }
                Toggle("Tick at each candle close", isOn: $settings.candleTick)
                Toggle("Show time to the candle close", isOn: $settings.candleCountdown)
                Text("In regular hours. Candles start at the open, 09:30. The countdown shows on the session line once the opening range is done.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            AlertsSection(settings: settings, sounds: model.sounds)
            Section("Events") {
                Grid(alignment: .leading, verticalSpacing: 6) {
                    GridRow {
                        Text("").gridCellUnsizedAxes(.horizontal)
                        Text("Chime").font(.caption).foregroundStyle(.secondary)
                        Text("Speak").font(.caption).foregroundStyle(.secondary)
                        Text("").gridCellUnsizedAxes(.horizontal)
                    }
                    ForEach(EventKind.allCases, id: \.key) { kind in
                        GridRow {
                            Text(kind.title).frame(minWidth: 150, alignment: .leading)
                            Toggle("", isOn: Binding(get: { settings.chimes(kind) }, set: { settings.setChimes(kind, $0) })).labelsHidden()
                            Toggle("", isOn: Binding(get: { settings.speaks(kind) }, set: { settings.setSpeaks(kind, $0) })).labelsHidden()
                            Button("Play") { model.sounds.preview(kind) }.controlSize(.small)
                        }
                    }
                }
                Text("Spoken: “\(EventKind.rangeStage(minutes: 15).phrase)” and similar short phrases.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Window") {
                Slider(value: $settings.opacity, in: 0.2...1) { Text("Background opacity") }
                Toggle("Click-through (clicks go to the window beneath)", isOn: $settings.clickThrough)
                Toggle("Show seconds", isOn: $settings.showSeconds)
                Toggle("Show local time", isOn: $settings.showLocalTime)
                Toggle("Show session line and range bar", isOn: $settings.showInfoLine)
                Toggle("Countdown to the next boundary instead of the session name", isOn: $settings.showCountdown)
                    .disabled(!settings.showInfoLine)
                Text("Drag anywhere to move; drag an edge to resize. Right-click for the menu.").font(.caption).foregroundStyle(.secondary)
            }
            Section("World markets") {
                ForEach(WorldMarket.all) { market in
                    Toggle(market.title, isOn: Binding(get: { settings.shows(market) },
                                                       set: { settings.setShows(market, $0); model.refreshChips() }))
                }
                Text("A small chip beside the session line says whether the market is open and when that changes, in New York time. Hidden during the opening range.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Check official holiday lists daily", isOn: $settings.checkWorldHolidays)
                    .onChange(of: settings.checkWorldHolidays) { _, _ in model.worldSync.enabledChanged() }
                HStack {
                    Text(worldSyncStatus).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Check now") { Task { await model.worldSync.refresh() } }.controlSize(.small)
                        .disabled(!settings.checkWorldHolidays)
                }
                Text("Holidays are computed from the rules. The check adds one-off days such as a coronation, from GOV.UK's bank holidays and the Japanese Cabinet Office. No key or account is needed. Manual entries go in the overrides file below, under \"london\" and \"tokyo\".")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Calendar") {
                Text("NYSE holidays and 13:00 closes are computed from the exchange rules, so nothing needs updating each year. Two optional layers catch unscheduled closures:")
                    .font(.caption).foregroundStyle(.secondary)
                SecureField("Polygon.io API key", text: $settings.polygonAPIKey, prompt: Text("paste your free Polygon.io key here"))
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { Task { await model.sync.refresh() } }
                    .onChange(of: settings.polygonAPIKey) { _, _ in
                        // Check shortly after the key stops changing, so a paste checks itself.
                        keyCheck?.cancel()
                        keyCheck = Task {
                            try? await Task.sleep(for: .seconds(1.5))
                            guard !Task.isCancelled else { return }
                            await model.sync.refresh()
                        }
                    }
                if let error = settings.polygonKeyError {
                    Text(error).font(.caption).foregroundStyle(.red).textSelection(.enabled)
                }
                HStack {
                    Text(syncStatus).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Check now") { Task { await model.sync.refresh() } }.controlSize(.small)
                        .disabled(settings.polygonAPIKey.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                Text("Polygon's free plan lists closures and early closes as the exchange announces them. The key is kept in your Keychain on this Mac and checked at launch and every six hours. Clearing it drops the closures it found.")
                    .font(.caption).foregroundStyle(.secondary)
                LabeledContent("Manual overrides") {
                    VStack(alignment: .trailing, spacing: 4) {
                        Text(CalendarOverridesFile.url.path).font(.caption.monospaced()).textSelection(.enabled)
                        Button("Reload") { model.reloadCalendar() }.controlSize(.small)
                    }
                }
                Text(model.overridesStatus)
                    .font(.caption)
                    .foregroundStyle(model.overridesStatus.hasPrefix("Not loaded") ? Color.red : Color.secondary)
                    .textSelection(.enabled)
                Text("A JSON file with \"closed\", \"earlyClose\" and \"open\" lists of ISO dates for NYSE, and the same lists inside \"london\" and \"tokyo\" objects.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Updates") {
                Toggle("Check for updates automatically", isOn: $settings.autoCheckUpdates)
                Toggle("Install updates automatically", isOn: $settings.autoInstallUpdates)
                    .disabled(!settings.autoCheckUpdates)
                HStack {
                    Text(updater.statusText).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Check now") { Task { await updater.check(userInitiated: true) } }.controlSize(.small)
                }
                Text("Looks for a new version on GitHub at launch and once a day. Automatic installs wait until outside regular hours and at least ten minutes from a bell, and the clock reopens by itself. A download installs only if it carries Laldinsoft's signature and Apple's notarization.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 640)
    }
}
