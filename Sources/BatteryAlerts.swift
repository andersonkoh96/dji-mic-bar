import SwiftUI
import Combine
import UserNotifications

// Raw steps run backwards: 1 full, 7 empty. Display 1 low to 7 full.
enum ChargeStep {
    static func label(_ step: Int?) -> String {
        guard let step, (1...7).contains(step) else { return "—" }
        return "\(8 - step)/7"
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
    static let mic = BatteryAlerts(receiver: false)
    static let receiver = BatteryAlerts(receiver: true)
    private let isReceiver: Bool
    private let prefix: String

    private init(receiver: Bool) {
        isReceiver = receiver
        let key = receiver ? "alerts.rx." : "alerts.tx."
        prefix = key
        let defaults = UserDefaults.standard
        func saved<T>(_ name: String, fallback: T) -> T {
            if let value = defaults.object(forKey: key + name) as? T { return value }
            let value = defaults.object(forKey: "alerts." + name) as? T ?? fallback
            defaults.set(value, forKey: key + name)
            return value
        }
        enabled = saved("enabled", fallback: false)
        low = saved("low", fallback: 4)
        high = saved("high", fallback: 2)
    }

    @Published var enabled: Bool {
        didSet {
            UserDefaults.standard.set(enabled, forKey: prefix + "enabled")
            configure()
        }
    }
    @Published var low: Int {
        didSet { UserDefaults.standard.set(low, forKey: prefix + "low"); evaluate(MicStore.shared.state) }
    }
    @Published var high: Int {
        didSet { UserDefaults.standard.set(high, forKey: prefix + "high"); evaluate(MicStore.shared.state) }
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
        if isReceiver {
            guard let rx = state.rx else { return }
            check("RX", step: rx.batteryLevel, charging: rx.charging)
            return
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
    @AppStorage("alerts.selectedDevice") private var device = "mic"

    var body: some View {
        SectionCard(title: "Battery") {
            Picker("Device", selection: $device) {
                Text("Mic").tag("mic")
                Text("Receiver").tag("rx")
            }
            .pickerStyle(.segmented).labelsHidden().controlSize(.small)
            .padding(.horizontal, 8).padding(.vertical, 4)
            DeviceAlertControls(alerts: device == "rx" ? BatteryAlerts.receiver : BatteryAlerts.mic)
                .id(device)
        }
    }
}

private struct DeviceAlertControls: View {
    @ObservedObject var alerts: BatteryAlerts

    var body: some View {
        VStack(spacing: 0) {
            SettingRow(icon: "bell.fill", title: "Battery Alerts", value: "", on: alerts.enabled) {
                Toggle("Battery Alerts", isOn: $alerts.enabled)
                    .labelsHidden().toggleStyle(.switch).controlSize(.mini)
            }
            if alerts.enabled {
                threshold("Low Battery", icon: "battery.25", step: $alerts.low, range: 1...6)
                threshold("Unplug Reminder", icon: "bolt.fill", step: $alerts.high, range: 2...7)
                Text("1 = low · 7 = full · Alerts only")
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
            get: { Double(8 - step.wrappedValue) },
            set: { value in
                let raw = 8 - Int(value.rounded())
                if range.lowerBound == 1 && raw <= alerts.high {
                    alerts.high = raw - 1
                } else if range.lowerBound == 2 && raw >= alerts.low {
                    alerts.low = raw + 1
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
