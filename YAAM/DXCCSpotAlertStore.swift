import Foundation
import Combine
import UserNotifications

@MainActor
final class DXCCSpotAlertStore: ObservableObject {
    static let shared = DXCCSpotAlertStore()

    @Published private(set) var watchedEntityCodes: Set<Int>

    private let watchedCodesKey = "dxccSpotAlertEntityCodes"
    private let lastAlertByEntityKey = "dxccSpotAlertLastAlertByEntity"
    private let cooldown: TimeInterval = 10 * 60
    private var lastProcessedAtBySpotID: [String: Date] = [:]
    private var lastAlertAtByCode: [Int: Date] = [:]
    private var pendingEntityCodes = Set<Int>()

    private init() {
        watchedEntityCodes = Set(UserDefaults.standard.array(forKey: watchedCodesKey) as? [Int] ?? [])
        if let saved = UserDefaults.standard.dictionary(forKey: lastAlertByEntityKey) as? [String: TimeInterval] {
            lastAlertAtByCode = Dictionary(uniqueKeysWithValues: saved.compactMap { key, value in
                guard let code = Int(key) else { return nil }
                return (code, Date(timeIntervalSince1970: value))
            })
        }
    }

    func contains(code: Int) -> Bool {
        watchedEntityCodes.contains(code)
    }

    func setWatching(_ code: Int, isWatching: Bool) {
        guard DXCCEntityCatalog.byCode[code]?.isDeleted == false else { return }
        if isWatching {
            watchedEntityCodes.insert(code)
        } else {
            watchedEntityCodes.remove(code)
        }
        UserDefaults.standard.set(watchedEntityCodes.sorted(), forKey: watchedCodesKey)
    }

    func processIncoming(_ spot: DXSpot) {
        guard !spot.id.isEmpty else { return }
        let age = Date().timeIntervalSince(spot.spottedAt)
        guard (-120...900).contains(age) else { return }
        let now = Date()
        if let previous = lastProcessedAtBySpotID[spot.id], now.timeIntervalSince(previous) < 120 { return }
        lastProcessedAtBySpotID[spot.id] = now
        if lastProcessedAtBySpotID.count > 2_000 {
            lastProcessedAtBySpotID = lastProcessedAtBySpotID.filter { now.timeIntervalSince($0.value) < 600 }
        }
        guard UserDefaults.standard.object(forKey: "dxClusterDeliverNotifications") == nil
                || UserDefaults.standard.bool(forKey: "dxClusterDeliverNotifications") else { return }

        let resolution = LogDXCCEntity.resolve(["CALL": spot.callsign])
        guard let entity = resolution.entity, !entity.isDeleted,
              watchedEntityCodes.contains(entity.code) else { return }
        guard !pendingEntityCodes.contains(entity.code),
              lastAlertAtByCode[entity.code].map({ now.timeIntervalSince($0) >= cooldown }) ?? true else { return }
        pendingEntityCodes.insert(entity.code)

        UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
            guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
                UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
                    guard granted else {
                        Task { @MainActor [weak self] in self?.pendingEntityCodes.remove(entity.code) }
                        return
                    }
                    Task { @MainActor [weak self] in
                        self?.deliver(spot, entityName: entity.name, code: entity.code, center: .current())
                    }
                }
                return
            }
            Task { @MainActor [weak self] in
                self?.deliver(spot, entityName: entity.name, code: entity.code, center: .current())
            }
        }
    }

    private func deliver(_ spot: DXSpot, entityName: String, code: Int, center: UNUserNotificationCenter) {
        defer { pendingEntityCodes.remove(code) }
        guard watchedEntityCodes.contains(code),
              UserDefaults.standard.object(forKey: "dxClusterDeliverNotifications") == nil
                || UserDefaults.standard.bool(forKey: "dxClusterDeliverNotifications") else { return }
        let now = Date()
        guard lastAlertAtByCode[code].map({ now.timeIntervalSince($0) >= cooldown }) ?? true else { return }
        lastAlertAtByCode[code] = now
        UserDefaults.standard.set(
            Dictionary(uniqueKeysWithValues: lastAlertAtByCode.map { (String($0.key), $0.value.timeIntervalSince1970) }),
            forKey: lastAlertByEntityKey
        )

        let content = UNMutableNotificationContent()
        content.title = "DXCC Alert: \(spot.callsign) · \(spot.band)"
        let mode = spot.submode.isEmpty ? spot.mode : spot.submode
        content.body = "\(entityName) · \(String(format: "%.1f", spot.frequencyKHz)) kHz · \(mode)"
        content.sound = .default
        center.add(UNNotificationRequest(
            identifier: "dxcc-spot-\(spot.id)",
            content: content,
            trigger: nil
        ), withCompletionHandler: nil)
    }
}
