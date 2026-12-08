import Foundation
import Testing
@testable import Yap

@MainActor
struct MicrophoneOrderTests {
    private let builtIn = MicrophoneOrder.Microphone(id: "builtin", name: "MacBook Pro Microphone")
    private let headset = MicrophoneOrder.Microphone(id: "headset", name: "AirPods Pro")
    private let interface = MicrophoneOrder.Microphone(id: "interface", name: "Scarlett 2i2")

    private func isolatedDefaults() -> UserDefaults {
        UserDefaults(suiteName: "yap.microphones.test.\(UUID().uuidString)")!
    }

    @Test func startsWithTheSystemDefaultAndAppendsNewOnes() {
        let order = MicrophoneOrder(defaults: isolatedDefaults())
        order.update(connected: [builtIn, headset], defaultID: "headset")
        #expect(order.all == [headset, builtIn])
        #expect(order.current == headset)

        order.update(connected: [builtIn, headset, interface], defaultID: "builtin")
        #expect(order.all == [headset, builtIn, interface])
    }

    @Test func usesTheTopmostConnectedAndKeepsDisconnectedOnes() {
        let defaults = isolatedDefaults()
        let order = MicrophoneOrder(defaults: defaults)
        order.update(connected: [builtIn, headset], defaultID: "builtin")
        order.move(fromOffsets: [1], toOffset: 0)
        #expect(order.current == headset)

        order.update(connected: [builtIn], defaultID: "builtin")
        #expect(order.all == [headset, builtIn])
        #expect(order.current == builtIn)
        #expect(MicrophoneOrder(defaults: defaults).all == [headset, builtIn])
    }

    @Test func removesOnlyDisconnectedOnes() {
        let order = MicrophoneOrder(defaults: isolatedDefaults())
        order.update(connected: [builtIn, headset], defaultID: "builtin")
        order.update(connected: [builtIn], defaultID: "builtin")
        order.remove("builtin")
        order.remove("headset")
        #expect(order.all == [builtIn])
    }
}
