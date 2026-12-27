import SwiftUI
import Combine
import UserNotifications

// Raw steps run backwards: 1 full, 7 empty. Percentages are estimates.
enum ChargeStep {
    static func label(_ step: Int?) -> String {
        guard let step, (1...7).contains(step) else { return "—" }
        return "~\(Int((Double(7 - step) * 100 / 6).rounded()))%"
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
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Battery alerts", isOn: $alerts.enabled).toggleStyle(.checkbox)
            if alerts.enabled {
                HStack {
                    Picker("Low", selection: $alerts.low) {
                        ForEach(4...6, id: \.self) { Text(ChargeStep.label($0)).tag($0) }
                    }
                    Picker("Charged", selection: $alerts.high) {
                        ForEach(1...3, id: \.self) { Text(ChargeStep.label($0)).tag($0) }
                    }
                }
                Text("Estimates from 7 levels. Alerts only.").foregroundStyle(.secondary)
                if !alerts.warning.isEmpty { Text(alerts.warning).foregroundStyle(.orange) }
            }
        }.font(.caption).controlSize(.small)
    }
}
