import Testing
@testable import BridgeCore

@Suite("§4.6 and §5.1 Indoor Bike Data")
struct RideDataTests {
    private let zeros: [UInt8] = [0x44, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]

    @Test("Frame example: 30.5 km/h, 90 rpm, 200 W is 44 00 EA 0B B4 00 C8 00")
    func frameExample() {
        let frame = IndoorBikeData.frame(RideData(speed: 3050, cadence: 180, power: 200))
        #expect(frame == [0x44, 0x00, 0xEA, 0x0B, 0xB4, 0x00, 0xC8, 0x00])
    }

    @Test("Negative power is SINT16")
    func negativePower() {
        let frame = IndoorBikeData.frame(RideData(speed: 0, cadence: 0, power: -5))
        #expect(frame == [0x44, 0x00, 0x00, 0x00, 0x00, 0x00, 0xFB, 0xFF])
    }

    @Test("First subscriber gets a frame at once; zeros while the Hub is missing")
    func firstSubscriberGetsFrameAtOnce() {
        var session = Session.launched()
        #expect(session.subscribe(appA, to: indoorBikeData).notifications(on: indoorBikeData) == [zeros])
    }

    @Test("Then one frame a second, and nothing in between")
    func oneFrameASecond() {
        var session = Session.launched()
        session.subscribe(appA, to: indoorBikeData)
        #expect(session.ride(for: 900).notifications(on: indoorBikeData) == [])
        #expect(session.send(.tick, after: 100).notifications(on: indoorBikeData) == [zeros])
        #expect(session.ride(for: 3000).notifications(on: indoorBikeData).count == 3)
    }

    @Test("A second subscriber doesn't add a frame")
    func secondSubscriber() {
        var session = Session.launched()
        session.subscribe(appA, to: indoorBikeData)
        session.ride(for: 500)
        #expect(session.subscribe(appB, to: indoorBikeData).notifications(on: indoorBikeData) == [])
        #expect(session.ride(for: 500).notifications(on: indoorBikeData) == [zeros])
    }

    @Test("No frames once nobody is subscribed")
    func stopsWhenNobodySubscribed() {
        var session = Session.launched()
        session.subscribe(appA, to: indoorBikeData)
        session.unsubscribe(appA, from: indoorBikeData)
        #expect(session.ride(for: 3000).notifications(on: indoorBikeData) == [])
    }

    @Test("No frames after Bluetooth goes off")
    func stopsWhenBluetoothOff() {
        var session = Session.launched()
        session.subscribe(appA, to: indoorBikeData)
        session.send(.bluetooth(isOn: false))
        #expect(session.ride(for: 3000).notifications(on: indoorBikeData) == [])
    }

    @Test("A tick that sends nothing changes nothing, so the log can skip it")
    func silentTicks() {
        var session = Session.withApp()
        #expect(session.ride(for: 5000) == [])
    }
}
