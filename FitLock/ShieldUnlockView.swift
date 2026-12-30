import SwiftUI
import FamilyControls

private extension EnvironmentValues {
    var usesVerticalUnlockBar: Bool {
        if #available(iOS 27.1, *) { return toolbarVerticalEdge != nil }
        return false
    }
}

struct ShieldUnlockView: View {
    @Environment(\.usesVerticalUnlockBar) private var usesVerticalBar
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var custom = 7
    @State private var changingReturnApp = false

    private var available: Int { Int(model.state.ledger.balance(at: Date()) / 60) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if model.state.ledger.session != nil {
                        Text("You already have an active session. Close this screen to manage it.")
                    } else if !model.ready {
                        ProgressView("Checking your balance…")
                    } else if available == 0 {
                        ContentUnavailableView("No full minutes left", systemImage: "hourglass",
                            description: Text("Move or stand to earn more time. House minutes arrive at midnight."))
                        Button("Check Health credits") {
                            Task { await model.syncHealth() }
                        }.disabled(model.isSyncing || !model.state.healthRequested)
                            .frame(maxWidth: .infinity)
                    } else {
                        Text("\(available) min available").font(.title2.bold())
                        if let token = model.shieldSourceApplication {
                            Label(token).labelStyle(.titleAndIcon)
                        }
                        if let destination = model.shieldReturnDestination, !changingReturnApp {
                            HStack {
                                Text("Returns to \(destination.title)").foregroundStyle(.secondary)
                                Spacer()
                                Button("Change") { changingReturnApp = true }
                                    .disabled(model.isChangingSession)
                            }
                        } else {
                            Picker("Return to", selection: $model.shieldReturnDestination) {
                                Text("Switch back manually").tag(nil as ReturnDestination?)
                                ForEach(ReturnDestination.allCases) { destination in
                                    Text(destination.title).tag(Optional(destination))
                                }
                            }.disabled(model.isChangingSession)
                            Text(model.shieldSourceApplication == nil
                                 ? "Choose an app to open after unlocking. This choice isn't saved for website/category shields."
                                 : "This app isn't associated yet. Choose its name once; future unlocks return automatically.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        HStack {
                            ForEach(CreditLedger.presets, id: \.self) { minutes in
                                Button("\(minutes) min") { unlock(minutes) }
                                    .buttonStyle(.borderedProminent).disabled(!canSpend(minutes))
                                    .frame(maxWidth: .infinity)
                            }
                        }
                        Text("Custom time").font(.headline)
                        Picker("Custom minutes", selection: $custom) {
                            ForEach(1...max(1, available), id: \.self) { minutes in
                                Text("\(minutes) min").tag(minutes)
                            }
                        }.pickerStyle(.wheel).frame(height: 140).clipped()
                        unlockButton
                        Text("All selected apps unlock together. You may return to the app’s home feed.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if model.isChangingSession { ProgressView("Unlocking…") }
                }.padding(16)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if #available(iOS 27.1, *), usesVerticalBar {
                    ToolbarItem(placement: .topBarTrailing) { cancelButton }
                        .axisBehavior(.verticalPreferred)
                } else {
                    ToolbarItem(placement: .topBarLeading) { cancelButton.labelStyle(.titleOnly) }
                }
            }
            .interactiveDismissDisabled(model.isChangingSession)
            .onChange(of: available, initial: true) { old, limit in
                let preferred = old == limit || old == 0 ? model.state.lastCustomMinutes ?? 7 : custom
                custom = min(max(1, limit), preferred)
            }
            .alert("Couldn't unlock", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
                Button("OK") { model.errorMessage = nil }
            } message: { Text(model.errorMessage ?? "") }
        }
    }

    private var cancelButton: some View {
        Button("Cancel", systemImage: "xmark") { dismiss() }
            .disabled(model.isChangingSession)
    }

    private var unlockButton: some View {
        Button {
            let minutes = custom
            Task {
                await model.saveCustomTime(minutes: minutes)
                unlock(minutes)
            }
        } label: {
            Label(custom == 1 ? "Unlock 1 minute" : "Unlock \(custom) minutes", systemImage: "lock.open.fill")
                .frame(maxWidth: .infinity)
        }
        .controlSize(.large)
        .buttonStyle(.borderedProminent)
        .disabled(!canSpend(custom))
    }

    private func canSpend(_ minutes: Int) -> Bool {
        model.ready && !model.isChangingSession && model.state.ledger.session == nil &&
        Double(minutes) * 60 <= model.state.ledger.balance(at: Date())
    }
    private func unlock(_ minutes: Int) { model.start(minutes: minutes, returnToPreviousApp: true) }
}
