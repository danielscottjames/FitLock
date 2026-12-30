import SwiftUI
import FamilyControls
import Combine
import UIKit

private let ink = Color(red: 0.11, green: 0.18, blue: 0.16)
private let forest = Color(red: 0.16, green: 0.34, blue: 0.27)
private let lime = Color(red: 0.81, green: 0.94, blue: 0.48)
private let paper = Color(red: 0.96, green: 0.96, blue: 0.92)

struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var pickerPresented = false
    @State private var draftSelection = FamilyActivitySelection()
    @State private var chosenMinutes = 7
    @State private var restoredDuration = false
    @State private var customMinutes = 7
    private var available: Int { Int(model.state.ledger.balance(at: Date()) / 60) }
    @State private var timePickerPresented = false
    @State private var showDetails = false
    @State private var reduction: CreditKind?
    @State private var confirmCalorieIncrease = false
    @AppStorage(SessionBackgroundKeeper.preferenceKey) private var backgroundAudio = SessionBackgroundKeeper.enabledByDefault
    private let refreshTimer = Timer.publish(every: 5, on: .main, in: .common).autoconnect()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    balanceCard
                    if !model.screenTimeAllowed { permissions }
                    sessionCard
                    if model.screenTimeAllowed && !model.state.healthRequested { permissions }
                    earnings
                    apps
                    if let notice = model.notice {
                        Label(notice, systemImage: "checkmark.circle").font(.subheadline).foregroundStyle(forest)
                    }
                    details
                    if let message = model.liveActivityNotice {
                        Text(message).font(.footnote).foregroundStyle(.secondary)
                    }
                }.padding(16).frame(maxWidth: 620).frame(maxWidth: .infinity)
            }
            .background(paper).foregroundStyle(ink)
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $timePickerPresented) { timePicker }
            .sheet(isPresented: $model.shieldUnlockPresented) { ShieldUnlockView().environmentObject(model) }
            .sheet(isPresented: $pickerPresented) {
                NavigationStack {
                    FamilyActivityPicker(selection: $draftSelection)
                        .navigationTitle("Choose distractions")
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { pickerPresented = false } }
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Save") { model.saveSelection(draftSelection); pickerPresented = false }
                            }
                        }
                }
            }
            .alert("FitLock needs attention", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
                Button("OK") { model.errorMessage = nil }
            } message: { Text(model.errorMessage ?? "") }
            .confirmationDialog("Increase calories per minute?", isPresented: $confirmCalorieIncrease, titleVisibility: .visible) {
                Button("Increase to \(model.state.ledger.caloriesPerMinute + 1) calories", role: .destructive) {
                    Task { await model.tightenRate(for: .energy) }
                }
                Button("Cancel", role: .cancel) { }
            } message: {
                Text("New earning windows will require \(model.state.ledger.caloriesPerMinute + 1) calories per minute, starting with the next five-minute Health window. Already-earned minutes stay unchanged. This increase cannot be undone in FitLock.")
            }
            .confirmationDialog("Reduce minutes?", isPresented: Binding(
                get: { reduction != nil }, set: { if !$0 { reduction = nil } }
            ), titleVisibility: .visible, presenting: reduction) { kind in
                Button("Reduce by 1 minute", role: .destructive) {
                    Task { await model.tightenRate(for: kind) }
                }
                Button("Cancel", role: .cancel) {}
            } message: { kind in
                Text(kind == .standing
                     ? "Future stand hours will earn one minute less. This cannot be undone."
                     : "Starting at midnight, you'll get one fewer house minute each day. This cannot be undone.")
            }
            .onChange(of: available) { _, limit in
                customMinutes = min(customMinutes, max(1, limit))
                if limit == 0 { timePickerPresented = false }
            }
            .task { await model.activate() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Task { await model.activate() } }
            }
            .onReceive(refreshTimer) { _ in
                if scenePhase == .active && model.ready { model.refresh() }
            }
            .refreshable { await model.activate() }
            .onReceive(NotificationCenter.default.publisher(for: Notification.Name("FitLock.sessionChanged"))) { _ in model.refresh() }
            .onChange(of: backgroundAudio) { _, _ in model.refresh() }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)) { _ in
                model.protectedHealthDataBecameAvailable()
            }
            .onChange(of: model.ready, initial: true) { _, ready in
                guard ready, !restoredDuration else { return }
                restoredDuration = true
                chosenMinutes = model.state.lastCustomMinutes ?? 7
                customMinutes = chosenMinutes
            }
        }.tint(forest).preferredColorScheme(.light)
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 5) {
                Text("FITLOCK").font(.system(.caption, design: .monospaced).weight(.bold)).tracking(3)
                Text("Move more. Scroll with intention.").font(.system(.title3, design: .serif).weight(.medium))
            }
            Spacer(minLength: 8)
            Image(systemName: "figure.walk").font(.system(size: 28, weight: .medium))
                .frame(width: 44, height: 44).background(lime, in: Circle()).accessibilityHidden(true)
        }
    }

    private var balanceCard: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let balance = model.state.ledger.balance(at: context.date)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("YOUR TIME, EARNED").font(.system(.caption, design: .monospaced).weight(.medium)).tracking(2)
                    Spacer()
                    Image(systemName: "sparkle")
                }.foregroundStyle(lime)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(model.ready ? "\(Int(balance / 60))" : "—")
                        .font(.system(size: 54, weight: .medium, design: .rounded)).monospacedDigit().contentTransition(.numericText())
                    Text("min").font(.title2).foregroundStyle(.white.opacity(0.7))
                    Spacer()
                }
                Text(model.state.ledger.session != nil ? "Available beyond your current session."
                     : !model.ready ? "Checking your balance…"
                     : balance < 60 ? "Move or stand to earn your next minute."
                     : balance >= CreditLedger.capacity ? "Your 120-minute wallet is full."
                     : "Available for a little screen time.")
                    .font(.subheadline).foregroundStyle(.white.opacity(0.8))
                Divider().overlay(.white.opacity(0.2))
                HStack {
                    Image(systemName: model.state.ledger.session == nil ? "lock.fill" : "lock.open.fill")
                    Text(!model.screenTimeAllowed ? "Screen Time access needed" : !model.state.hasSelection ? "Choose apps to start blocking" : model.state.ledger.session?.monitoringReady == false ? "Preparing your unlock…" : model.state.ledger.session == nil ? "Your distractions are locked" : "Your distractions are unlocked")
                        .font(.subheadline.weight(.medium))
                }
            }.foregroundStyle(.white).padding(16).background(forest, in: RoundedRectangle(cornerRadius: 28))
        }
    }

    private var permissions: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(model.screenTimeAllowed ? "Earn time through Health" : "Set up FitLock").font(.headline)
            if !model.screenTimeAllowed {
                Button { Task { await model.allowScreenTime() } } label: {
                    Label("Allow Screen Time", systemImage: "lock.shield")
                }.buttonStyle(.borderedProminent).foregroundStyle(.white)
            }
            if !model.state.healthRequested {
                Button { Task { await model.allowHealth() } } label: {
                    Label("Connect Apple Health", systemImage: "heart")
                }.buttonStyle(.bordered)
                Text("Read active calories and stand hours from your Apple Watch. Nothing is written to Health.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.padding(20).frame(maxWidth: .infinity, alignment: .leading).background(.white, in: RoundedRectangle(cornerRadius: 22))
    }

    private var sessionCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let session = model.state.ledger.session, session.monitoringReady != false {
                HStack {
                    Text("Enjoy your time").font(.title3.weight(.semibold))
                    Spacer()
                    Text("LIVE").font(.system(.caption, design: .monospaced)).padding(.horizontal, 10).padding(.vertical, 5).background(lime, in: Capsule())
                }
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(AppModel.duration(session.endsAt.timeIntervalSince(context.date)))
                        .font(.system(size: 44, weight: .medium, design: .rounded)).monospacedDigit()
                        .accessibilityLabel("Time remaining").accessibilityValue(AppModel.duration(session.endsAt.timeIntervalSince(context.date)))
                }
                Text("All selected apps are open until \(session.endsAt.formatted(date: .omitted, time: .shortened)). Time runs even when your phone is idle.")
                    .font(.subheadline).foregroundStyle(.secondary)
                Button { model.stop() } label: {
                    Label(model.isChangingSession ? "Updating session…" : "Relock & return unused time", systemImage: "lock.fill").frame(maxWidth: .infinity).padding(.vertical, 7)
                }.buttonStyle(.borderedProminent).foregroundStyle(.white)
                .disabled(model.isChangingSession)
            } else if model.ready && available == 0 {
                Label("No full minutes left", systemImage: "hourglass").font(.headline)
                Text("Check your Health credits below. House minutes arrive at midnight.")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                let amount = min(chosenMinutes, available)
                Text("Take a little break").font(.title3.weight(.semibold))
                HStack(spacing: 10) {
                    ForEach(CreditLedger.presets, id: \.self) { minutes in
                        Button { chosenMinutes = minutes } label: {
                            Text("\(minutes) min").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity).padding(.vertical, 12)
                                .background(amount == minutes ? lime : paper, in: RoundedRectangle(cornerRadius: 12))
                        }.buttonStyle(.plain).disabled(minutes > available)
                    }
                }
                HStack {
                    Text("Or choose your time").font(.subheadline)
                    Spacer()
                    Button {
                        customMinutes = min(available, model.state.lastCustomMinutes ?? amount)
                        timePickerPresented = true
                    } label: {
                        HStack(spacing: 6) {
                            Text("\(min(available, model.state.lastCustomMinutes ?? amount)) min").monospacedDigit()
                            Image(systemName: "chevron.up.chevron.down").font(.caption)
                        }.padding(10).background(paper, in: RoundedRectangle(cornerRadius: 10))
                    }.disabled(!model.ready || available == 0)
                        .accessibilityLabel("Choose custom unlock duration")
                        .accessibilityValue("\(min(available, model.state.lastCustomMinutes ?? amount)) minutes")
                }
                Button { model.start(minutes: amount) } label: {
                    Label(model.isChangingSession ? "Starting session…" : "Unlock for \(amount) min", systemImage: "lock.open").frame(maxWidth: .infinity).padding(.vertical, 7)
                }.buttonStyle(.borderedProminent).foregroundStyle(.white)
                .disabled(model.isChangingSession || !model.ready || !model.screenTimeAllowed || !model.state.hasSelection || amount < 1 || Double(amount) * 60 > model.state.ledger.balance(at: Date()))
                Text("Spend elapsed minutes. End early to get unused time back.").font(.caption).foregroundStyle(.secondary)
            }
        }.padding(20).background(.white, in: RoundedRectangle(cornerRadius: 22))
    }

    private var timePicker: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Picker("Minutes", selection: $customMinutes) {
                    ForEach(1...max(1, available), id: \.self) { minutes in
                        Text("\(minutes) \(minutes == 1 ? "minute" : "minutes")").tag(minutes)
                    }
                }
                .pickerStyle(.wheel)
                .frame(height: 180)
                .accessibilityLabel("Custom duration in minutes")
                Text("Your custom choice is saved here for next time.")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .padding(.horizontal, 24)
            .navigationTitle("Choose your time")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { timePickerPresented = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        guard available > 0 else { return }
                        let minutes = min(customMinutes, available)
                        chosenMinutes = minutes
                        timePickerPresented = false
                        Task { await model.saveCustomTime(minutes: minutes) }
                    }
                }
            }
        }
        .presentationDetents([.height(330)])
        .presentationDragIndicator(.visible)
    }

    private var earnings: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Movement pays off").font(.title3.weight(.semibold))
                Spacer()
                Button { Task { await model.syncHealth() } } label: {
                    if model.isSyncing { ProgressView() } else { Image(systemName: "arrow.clockwise") }
                }.disabled(model.isSyncing || !model.state.healthRequested).accessibilityLabel("Refresh Health credits")
            }
            HStack {
                earningRow("Active energy", rule: "\(model.state.ledger.caloriesPerMinute) calories → 1 minute", kind: .energy, symbol: "flame.fill", color: .orange)
                Button("+1") { confirmCalorieIncrease = true }
                    .buttonStyle(.bordered)
                    .disabled(!model.ready || model.isChangingRate)
                    .accessibilityLabel("Increase calories required per minute by one")
            }
            rewardRow(.standing, minutes: model.state.ledger.standMinutes)
            rewardRow(.daily, minutes: model.state.ledger.houseMinutes)
            if let sync = model.state.lastHealthSync {
                Text("Health checked \(sync.formatted(date: .omitted, time: .shortened)). Watch data may take time to sync.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func rewardRow(_ kind: CreditKind, minutes: Int) -> some View {
        let stand = kind == .standing
        let title = stand ? "Stand hours" : "On the house"
        return HStack {
            earningRow(title, rule: stand ? "1 stand hour → \(minutes) min" : "\(minutes) min at midnight",
                       kind: kind, symbol: stand ? "figure.stand" : "sun.max.fill", color: stand ? forest : .orange)
            Button("−1") { reduction = kind }
                .buttonStyle(.bordered)
                .disabled(minutes <= 1 || !model.ready || model.isChangingRate)
                .accessibilityLabel("Reduce \(title) by one minute")
        }
    }

    private func earningRow(_ title: String, rule: String, kind: CreditKind, symbol: String, color: Color) -> some View {
        let seconds = model.state.ledger.lots.filter { $0.kind == kind && $0.expiresAt > Date() }.reduce(0) { $0 + $1.remaining }
        return HStack(spacing: 12) {
            Image(systemName: symbol).font(.title3).foregroundStyle(color).frame(width: 42, height: 42).background(.white, in: RoundedRectangle(cornerRadius: 13))
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(rule).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text("\(Int(seconds / 60))m").font(.system(.body, design: .rounded).weight(.semibold)).monospacedDigit()
        }
    }

    private var apps: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Your distractions").font(.title3.weight(.semibold))
                Spacer()
                Button("Choose") { draftSelection = model.state.selection; pickerPresented = true }.disabled(!model.screenTimeAllowed || !model.ready)
            }
            if !model.state.hasSelection {
                Text("Pick apps, categories, or websites with Apple's Screen Time picker. Keep FitLock outside your selection.").font(.subheadline).foregroundStyle(.secondary)
            } else {
                Text("\(model.state.selection.applicationTokens.count) apps · \(model.state.selection.categoryTokens.count) categories · \(model.state.selection.webDomainTokens.count) websites")
                    .font(.subheadline).foregroundStyle(.secondary)
                ForEach(model.orderedApplications, id: \.self) { token in
                    Label(token).labelStyle(.titleAndIcon).font(.subheadline)
                }
                Text("One session unlocks everything selected. Blocking applies everywhere.").font(.caption).foregroundStyle(.secondary)
            }
        }.padding(20).background(.white, in: RoundedRectangle(cornerRadius: 22))
    }

    private var details: some View {
        DisclosureGroup("Credit details & recent sessions", isExpanded: $showDetails) {
            VStack(alignment: .leading, spacing: 14) {
                Toggle("Experimental automatic dismissal", isOn: $backgroundAudio)
                Text("Uses silent background audio only during an unlock to keep FitLock running until the deadline. May use more battery or affect audio routing. Calls, iOS suspension, and force-quitting can interrupt it. Private-use experiment, not an App Store feature.")
                Text("All minutes last 48 hours. The clock starts at midnight for house minutes, at the start of each stand hour, and at the end of each five-minute active energy window.")
                Text("Your wallet holds up to 120 minutes, including unused session time. Any minutes above the limit are discarded.")
                Button("Copy return-app associations") { model.copyReturnAssociations() }
                    .disabled(!model.ready)
                Text("Session time is reserved up front. Ending early refunds unused seconds, provided those credits haven't expired. Screen Time callbacks are scheduled by iOS and may arrive late.")
                Text("Health keeps read permissions private. A successful sync with no credits can mean no data or denied access. Change access in Settings → Health → Data Access & Devices → FitLock.")
                ForEach(model.state.ledger.receipts) { receipt in
                    HStack {
                        Text(receipt.endedAt.formatted(date: .abbreviated, time: .shortened))
                        Spacer()
                        Text("\(AppModel.duration(receipt.usedSeconds)) used")
                    }
                }
                if let callback = model.state.lastMonitorCallback {
                    Text("Last Screen Time callback: \(callback.formatted(date: .abbreviated, time: .standard))")
                }
            }.font(.caption).foregroundStyle(.secondary).padding(.top, 12)
        }.font(.subheadline)
    }
}
