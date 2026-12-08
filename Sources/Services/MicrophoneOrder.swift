import AVFoundation
import Observation
import SwiftUI

/// The microphones in the user's order of preference. Dictation records from the
/// topmost one that is connected, or from the system default input when none is.
///
/// Every microphone that shows up is added at the end and kept while it's
/// disconnected, so a headset gets its place back the next time it's plugged in.
/// The first time the list is filled the system default input goes first, so
/// nothing changes until the user reorders.
@MainActor
@Observable
final class MicrophoneOrder {
    struct Microphone: Codable, Identifiable, Hashable {
        /// The Core Audio device UID, which stays the same across reconnects.
        let id: String
        let name: String
    }

    private(set) var all: [Microphone]
    private(set) var connectedIDs: Set<String> = []

    var current: Microphone? {
        all.first { connectedIDs.contains($0.id) }
    }

    private let defaults: UserDefaults
    private static let key = "microphoneOrder"
    private var observers: [NSObjectProtocol] = []

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        all = defaults.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode([Microphone].self, from: $0) } ?? []
    }

    /// Reads the connected microphones now and again whenever one connects or disconnects.
    func start() {
        refresh()
        for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            })
        }
    }

    private func refresh() {
        let devices = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone], mediaType: .audio, position: .unspecified
        ).devices
        update(
            connected: devices.map { Microphone(id: $0.uniqueID, name: $0.localizedName) },
            defaultID: AVCaptureDevice.default(for: .audio)?.uniqueID
        )
    }

    func update(connected: [Microphone], defaultID: String?) {
        connectedIDs = Set(connected.map(\.id))
        var new = connected.filter { microphone in !all.contains { $0.id == microphone.id } }
        if all.isEmpty, let index = new.firstIndex(where: { $0.id == defaultID }) {
            new.insert(new.remove(at: index), at: 0)
        }
        guard !new.isEmpty else { return }
        all += new
        save()
    }

    func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        all.move(fromOffsets: source, toOffset: destination)
        save()
    }

    /// Only disconnected microphones can be removed; a connected one would come right back.
    func remove(_ id: Microphone.ID) {
        guard !connectedIDs.contains(id) else { return }
        all.removeAll { $0.id == id }
        save()
    }

    private func save() {
        defaults.set(try? JSONEncoder().encode(all), forKey: Self.key)
    }
}
