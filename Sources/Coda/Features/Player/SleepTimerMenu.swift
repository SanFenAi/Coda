import SwiftUI

struct SleepTimerMenu: View {
    @ObservedObject private var player: PlayerService
    @ObservedObject private var sleepTimer: SleepTimer

    enum Presentation {
        case menu
        case action(() -> Void)
        case picker(() -> Void)
    }
    private let presentation: Presentation

    init(player: PlayerService, presentation: Presentation = .menu) {
        _player = ObservedObject(wrappedValue: player)
        _sleepTimer = ObservedObject(wrappedValue: player.sleepTimer)
        self.presentation = presentation
    }

    var body: some View {
        switch presentation {
        case .menu:
            Menu { options } label: { menuLabel }
                .disabled(unavailable)
        case .action(let open):
            Button(action: open) { menuLabel }
                .disabled(unavailable)
        case .picker:
            VStack(alignment: .leading, spacing: 0) {
                Label("睡眠定时", systemImage: "timer")
                    .font(.headline)
                    .padding(.vertical, 14)
                Divider()
                ViewThatFits(in: .vertical) {
                    rows.fixedSize(horizontal: false, vertical: true)
                    ScrollView { rows }
                }
            }
            .frame(width: 224)
            .padding(.horizontal, 18)
            .padding(.bottom, 10)
            .accessibilityIdentifier("sleepTimerPicker")
        }
    }

    private var unavailable: Bool { !player.hasCurrentTrack && !sleepTimer.state.isActive }

    private var menuLabel: some View {
        Label(menuTitle, systemImage: sleepTimer.state.isActive ? "timer.circle.fill" : "timer")
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 0) { options }
            .buttonStyle(TimerRowStyle())
    }

    private struct TimerRowStyle: ButtonStyle {
        @Environment(\.isEnabled) private var enabled
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .foregroundStyle(configuration.role == .destructive ? Color.red : .primary)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
                .opacity(enabled ? (configuration.isPressed ? 0.55 : 1) : 0.35)
        }
    }

    private func finish() {
        if case .picker(let dismiss) = presentation { dismiss() }
    }

    @ViewBuilder
    private var options: some View {
        if let activeStatus {
            Label(activeStatus, systemImage: "timer")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .padding(.vertical, 10)
                .disabled(true)
            Divider()
        }
        ForEach([15, 30, 45, 60, 90], id: \.self) { minutes in
            Button(String(localized: "\(minutes) 分钟")) {
                sleepTimer.schedule(afterMinutes: minutes)
                finish()
            }
            .disabled(!player.hasCurrentTrack)
        }
        Button {
            sleepTimer.scheduleAtEndOfCurrentTrack()
            finish()
        } label: {
            Label("当前歌曲结束时停止", systemImage: "music.note")
        }
        .disabled(!player.hasCurrentTrack)

        if sleepTimer.state.isActive {
            Divider()
            Button("取消睡眠定时", role: .destructive) {
                sleepTimer.cancel()
                finish()
            }
        }
    }

    private var menuTitle: String {
        switch sleepTimer.state {
        case .inactive:
            return String(localized: "睡眠定时")
        case .countdown:
            return String.localizedStringWithFormat(
                String(localized: "睡眠定时（剩余 %@）"),
                remainingDuration
            )
        case .endOfCurrentTrack:
            return String(localized: "睡眠定时（本曲结束）")
        }
    }

    private var activeStatus: String? {
        switch sleepTimer.state {
        case .inactive:
            return nil
        case .countdown:
            return String.localizedStringWithFormat(
                String(localized: "剩余 %@"),
                remainingDuration
            )
        case .endOfCurrentTrack:
            return String(localized: "将在当前歌曲结束时停止")
        }
    }

    private var remainingDuration: String {
        guard case .countdown(let deadline) = sleepTimer.state else { return "" }
        return Formatters.duration(max(0, deadline.timeIntervalSinceNow))
    }
}
