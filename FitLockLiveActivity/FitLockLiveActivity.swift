import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

private let forest = Color(red: 0.16, green: 0.34, blue: 0.27)
private let lime = Color(red: 0.81, green: 0.94, blue: 0.48)

@main
struct FitLockWidgets: WidgetBundle {
    var body: some Widget { FitLockSessionWidget() }
}

struct FitLockSessionWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: SessionActivityAttributes.self) { context in
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("FITLOCK", systemImage: "lock.open.fill")
                        .font(.caption.weight(.bold)).tracking(2).foregroundStyle(lime)
                    Spacer()
                    SessionCountdown(state: context.state, stale: context.isStale)
                        .font(.system(.title, design: .rounded).weight(.semibold))
                }
                HStack {
                    Text(context.state.finished ? "Session ended" : context.isStale ? "Time elapsed" : "Your screen time break")
                        .font(.subheadline).foregroundStyle(.white.opacity(0.85))
                    Spacer()
                    if context.isStale && !context.state.finished {
                        repeatButton(context)
                    } else if !context.state.finished {
                        Button(intent: RelockSessionIntent(sessionID: context.attributes.sessionID)) {
                            Label("Relock", systemImage: "lock.fill").font(.subheadline.weight(.semibold))
                        }.buttonStyle(.borderedProminent).tint(lime).foregroundStyle(forest)
                    }
                }
            }
            .padding(16)
            .foregroundStyle(.white)
            .activityBackgroundTint(forest)
            .activitySystemActionForegroundColor(lime)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("FitLock", systemImage: "lock.open.fill").foregroundStyle(lime)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    SessionCountdown(state: context.state, stale: context.isStale)
                        .font(.system(.title2, design: .rounded).weight(.semibold)).foregroundStyle(lime)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        Text(context.isStale ? "Time elapsed" : "Time remaining").font(.subheadline)
                        Spacer()
                        if context.isStale && !context.state.finished {
                            repeatButton(context)
                        } else if !context.state.finished {
                            Button(intent: RelockSessionIntent(sessionID: context.attributes.sessionID)) {
                                Label("Relock", systemImage: "lock.fill")
                            }.buttonStyle(.borderedProminent).tint(lime).foregroundStyle(forest)
                        }
                    }.padding(.top, 4)
                }
            } compactLeading: {
                Image(systemName: "lock.open.fill").foregroundStyle(lime)
            } compactTrailing: {
                SessionCountdown(state: context.state, stale: context.isStale, compact: true)
                    .font(.caption.monospacedDigit()).foregroundStyle(lime)
            } minimal: {
                Image(systemName: context.isStale ? "hourglass" : "lock.open.fill").foregroundStyle(lime)
            }
            .keylineTint(lime)
        }
    }

    private func repeatButton(_ context: ActivityViewContext<SessionActivityAttributes>) -> some View {
        let minutes = max(1, Int((context.state.endsAt.timeIntervalSince(context.state.startedAt) / 60).rounded()))
        return Button(intent: RepeatSessionIntent(sessionID: context.attributes.sessionID, minutes: minutes, deadline: context.state.endsAt)) {
            Label("Repeat \(minutes)m", systemImage: "arrow.clockwise")
                .font(.subheadline.weight(.semibold))
        }.buttonStyle(.borderedProminent).tint(lime).foregroundStyle(forest)
    }
}

private struct SessionCountdown: View {
    let state: SessionActivityAttributes.ContentState
    let stale: Bool
    var compact = false

    var body: some View {
        if state.finished || stale {
            Text("0:00").monospacedDigit()
        } else {
            // Timer Text greedily consumes proposed width. Size a hidden static
            // label instead, then right-align the system-driven timer inside it.
            Text(compact ? "0:00" : widthTemplate)
                .monospacedDigit().hidden()
                .overlay(alignment: .trailing) {
                    Text(timerInterval: state.startedAt...max(state.startedAt, state.endsAt), countsDown: true, showsHours: !compact)
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .monospacedDigit()
                        .multilineTextAlignment(.trailing)
                        .accessibilityLabel("Time remaining")
                }
                .fixedSize(horizontal: true, vertical: false)
        }
    }

    private var widthTemplate: String {
        let seconds = max(0, Int(ceil(state.endsAt.timeIntervalSince(state.startedAt))))
        if seconds >= 3600 { return "\(seconds / 3600):00:00" }
        return "\(seconds / 60):00"
    }
}

#Preview("Session countdown", as: .content, using: SessionActivityAttributes(sessionID: "preview")) {
    FitLockSessionWidget()
} contentStates: {
    SessionActivityAttributes.ContentState(startedAt: .now, endsAt: .now.addingTimeInterval(420))
}
