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
                Toggle("Heads-up before the overnight open too", isOn: $settings.headsUpOvernight)
                    .disabled(settings.headsUpMinutes == 0)
                Text("A soft double tick before the open, the close and the after-hours close, and a countdown on the session line. Before the overnight open at 21:00 only if you turn it on.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Candles") {
                Toggle(CandleWords.switchTitle, isOn: $settings.liveCandle)
                Text(CandleWords.switchCaption)
                    .font(.caption).foregroundStyle(.secondary)
                Picker("Timeframe", selection: $settings.candleMinutes) {
                    ForEach(Candle.choices, id: \.self) { m in Text(m == 60 ? "1 hour" : "\(m) min").tag(m) }
                }
                Picker(CandleWords.openTitle, selection: $settings.openCandleMinutes) {
                    Text(CandleWords.openOff).tag(0)
                    ForEach(OpenTimeframe.choices, id: \.self) { m in Text("\(m) min").tag(m) }
                }
                Text(CandleWords.openCaption)
                    .font(.caption).foregroundStyle(.secondary)
                Picker("Hourly candles start", selection: $settings.hourlyAlignment) {
                    Text("On the hour").tag(HourlyAlignment.clockHour)
                    Text("At 09:30").tag(HourlyAlignment.sessionOpen)
                }
                .disabled(settings.candleMinutes != 60)
                Text(CandleWords.hourlyCaption)
                    .font(.caption).foregroundStyle(.secondary)
                Picker("Runs during", selection: $settings.candleHours) {
                    Text("US stock hours").tag(CandleHours.stocks)
                    Text("US stock and futures hours").tag(CandleHours.stocksAndFutures)
                    Text("All hours").tag(CandleHours.always)
                }
                .disabled(!settings.liveCandle)
                Text(CandleWords.hoursCaption)
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Tick at each candle close", isOn: $settings.candleTick)
                // With the timer on, it shows the time left itself (designer's SPEC §2).
                Toggle("Count down to the candle close", isOn: $settings.candleCountdown)
                    .disabled(settings.liveCandle)
                Text(CandleWords.tickCaption)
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
                Text("The overnight open is 21:00 New York time, when the US overnight session starts on NYSE Arca and Nasdaq. Its chime and its spoken phrase are both off until you turn them on.")
                    .font(.caption).foregroundStyle(.secondary)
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
                Text("Polygon's free plan lists closures and early closes as the exchange announces them. The app checks it at launch and every six hours. The key is kept in this Mac's Keychain; clearing it drops the closures it found.")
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
                Text("Looks for a new version on GitHub at launch and once a day. No update installs within ten minutes of a bell or during a simulation or the tour. Automatic ones also wait until outside regular hours. Then the clock reopens by itself. Only versions signed by Laldinsoft and notarized by Apple install.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 640)
    }
}

/// Settings ▸ Candles, in the writer's words (23 Dec).
enum CandleWords {
    static let switchTitle = "Show a candle timer beside the clock"
    static let switchCaption = "It fills as the current candle runs and counts down to its close. It tracks time, not prices."
    // Draft (apps, 27 Dec); the writer may revise.
    static let openTitle = "Timeframe at the open"
    static let openOff = "Off"
    static let openCaption = "From 09:30 to 09:45 on trading days, the candle timer, the tick and the countdown use this timeframe instead. A candle still running at 09:45 finishes first; then the timeframe above takes over, partway through its own candle. Off: the timeframe above all day."
    static let hourlyCaption = "On the hour: 09:00, 10:00 and so on, as on charts with extended hours and on futures charts. At 09:30: 09:30, 10:30 and so on, as on charts of regular hours only; the last before the close is half an hour. Shorter timeframes are the same either way."
    static let hoursCaption = "Stock hours: overnight, pre-market, regular and after-hours, resting in between. Futures hours add CME's equity index futures, Sunday 18:00 to Friday 17:00 with a daily pause 17:00–18:00, so a normal week runs unbroken from Sunday 18:00 to Friday 20:00. Futures holiday hours are built in where this version knows them; other days get the usual hours. Add or correct one in the overrides file under Calendar, under \"futures\". All hours: it never rests, open market or not."
    static let tickCaption = "Regular hours only, on the candles above. The countdown shows on the session line from 10:00, once the opening range is done. With the candle timer on, the timer counts down instead."
}
