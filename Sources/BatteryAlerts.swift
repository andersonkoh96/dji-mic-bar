import SwiftUI
import Combine
import UserNotifications

// Raw steps run backwards: 1 full, 7 empty. Percentages are estimates.
enum ChargeStep {
    // Approximate display labels, indexed by raw step minus one.
    static let estimates = [100, 80, 70, 50, 30, 10, 0]
    static func label(_ step: Int?) -> String {
        guard let step, (1...7).contains(step) else { return "—" }
        return "~\(estimates[step - 1])%"
    }
}

struct AlertGate {
    private var last: [String: Bool] = [:]

    mutating func shouldNotify(_ key: String, step: Int?, charging: Bool?,
                               low: Int, high: Int) -> Bool {
        guard let step, (1...7).contains(step), let charging else { return false }
        guard charging ? step <= high : step >= low else {
            last[key] = nil
            return false
        }
        guard last[key] != charging else { return false }
        last[key] = charging
        return true
    }
}

@MainActor
final class BatteryAlerts: ObservableObject {
    static let shared = BatteryAlerts()
    @Published var enabled = UserDefaults.standard.bool(forKey: "alerts.enabled") {
        didSet {
            UserDefaults.standard.set(enabled, forKey: "alerts.enabled")
            configure()
        }
    }
    @Published var low = UserDefaults.standard.integer(forKey: "alerts.low") == 0 ? 4 : UserDefaults.standard.integer(forKey: "alerts.low") {
        didSet { UserDefaults.standard.set(low, forKey: "alerts.low"); evaluate(MicStore.shared.state) }
    }
    @Published var high = UserDefaults.standard.integer(forKey: "alerts.high") == 0 ? 2 : UserDefaults.standard.integer(forKey: "alerts.high") {
        didSet { UserDefaults.standard.set(high, forKey: "alerts.high"); evaluate(MicStore.shared.state) }
    }
    @Published private(set) var warning = ""
    private var authorized = false
    private var gate = AlertGate()
    private var subscription: AnyCancellable?

    func start() {
        subscription = MicStore.shared.$state.sink { [weak self] state in self?.evaluate(state) }
        configure()
    }

    private func configure() {
        authorized = false
        warning = ""
        gate = AlertGate()
        guard enabled else { return }
        Task {
            do {
                let allowed = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                guard enabled else { return }
                authorized = allowed
                if !allowed { warning = "Allow notifications in System Settings, then toggle alerts again." }
                evaluate(MicStore.shared.state)
            } catch { warning = error.localizedDescription }
        }
    }

    private func evaluate(_ state: MicState) {
        guard enabled, authorized, state.link == .connected else { return }
        if let rx = state.rx {
            check("RX", step: rx.batteryLevel, charging: rx.charging)
        }
        for tx in state.transmitters {
            check("TX \(tx.slot)", step: tx.batteryLevel, charging: tx.charging)
        }
    }

    private func check(_ name: String, step: Int?, charging: Bool?) {
        guard let charging, gate.shouldNotify(name, step: step, charging: charging, low: low, high: high) else { return }
        let content = UNMutableNotificationContent()
        content.title = "\(name) • \(ChargeStep.label(step))"
        content.body = charging
            ? (name == "RX" ? "Charge target reached. Unplugging USB interrupts audio." : "Charge target reached. Remove the magnetic cable.")
            : "Battery low. Time to recharge."
        content.sound = .default
        let request = UNNotificationRequest(identifier: "battery.\(name)", content: content, trigger: nil)
        Task {
            do { try await UNUserNotificationCenter.current().add(request) }
            catch { warning = error.localizedDescription }
        }
    }
}

struct BatteryAlertControls: View {
    @ObservedObject private var alerts = BatteryAlerts.shared

    var body: some View {
        SectionCard(title: "Battery") {
            SettingRow(icon: "bell.fill", title: "Battery Alerts", value: "", on: alerts.enabled) {
                Toggle("Battery Alerts", isOn: $alerts.enabled)
                    .labelsHidden().toggleStyle(.switch).controlSize(.mini)
            }
            if alerts.enabled {
                threshold("Low Battery", icon: "battery.25", step: $alerts.low, range: 1...4)
                threshold("Unplug Reminder", icon: "bolt.fill", step: $alerts.high, range: (alerts.low == 3 ? 5.0 : 4.0)...6)
                Text("Estimated levels only. Charging stays on.")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10).padding(.vertical, 4)
                if !alerts.warning.isEmpty {
                    Text(alerts.warning).font(.caption).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true).padding(8)
                }
            }
        }
    }

    // The receiver counts down from 7 to 1 as the battery fills.
    private func threshold(_ title: String, icon: String, step: Binding<Int>,
                           range: ClosedRange<Double>) -> some View {
        let position = Binding<Double>(
            get: { Double(7 - step.wrappedValue) },
            set: { value in
                let raw = 7 - Int(value.rounded())
                if raw == 3 && range.lowerBound == 1 && alerts.high == 3 {
                    alerts.high = 2
                }
                step.wrappedValue = raw
            }
        )
        return SettingRow(icon: icon, title: title, value: "", on: true) {
            HStack(spacing: 4) {
                Slider(value: position, in: range, step: 1)
                    .controlSize(.small).frame(width: 78)
                    .accessibilityLabel(Text(title))
                    .accessibilityValue(Text(ChargeStep.label(step.wrappedValue)))
                Text(ChargeStep.label(step.wrappedValue))
                    .font(.system(size: 11).monospacedDigit())
                    .frame(width: 42, alignment: .trailing)
            }
        }
    }
}
