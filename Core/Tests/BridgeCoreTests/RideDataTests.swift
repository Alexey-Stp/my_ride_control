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

/// §4.6 and §5.2: the Hub's Indoor Bike Data feeds the Virtual Trainer's frame.
@Suite("§4.6 Ride data from the Hub")
struct HubRideDataTests {
    /// §5.2 example from S1 line 73: 23.60 km/h, 38 rpm, 120 W.
    private let frame0264: [UInt8] = [0x64, 0x02, 0x38, 0x09, 0x4C, 0x00, 0x14, 0x00, 0x78, 0x00, 0x00]

    private func riding() -> Session {
        var session = Session.launched()
        session.connectHub()
        session.subscribe(appA, to: indoorBikeData)
        return session
    }

    private func nextFrame(after hubFrame: [UInt8], on session: inout Session) -> [UInt8]? {
        session.send(.valueChanged(hubID, characteristic: HubGATT.indoorBikeData, hubFrame))
        return session.ride(for: 1000).notifications(on: indoorBikeData).last
    }

    @Test("Flags 0x0264 (before an FTMS Start): speed, cadence, power")
    func hubFrame0264() {
        var session = riding()
        #expect(nextFrame(after: frame0264, on: &session) == [0x44, 0x00, 0x38, 0x09, 0x4C, 0x00, 0x78, 0x00])
    }

    @Test("Flags 0x02FE (after an FTMS Start): offsets 2, 6 and 15")
    func hubFrame02FE() {
        var session = riding()
        let frame: [UInt8] = [
            0xFE, 0x02, 0xEA, 0x0B, 0x00, 0x00, 0xB4, 0x00, 0x00, 0x00,
            0x00, 0x00, 0x00, 0x14, 0x00, 0xC8, 0x00, 0x00, 0x00, 0x00
        ]
        #expect(nextFrame(after: frame, on: &session) == [0x44, 0x00, 0xEA, 0x0B, 0xB4, 0x00, 0xC8, 0x00])
    }

    @Test("Fields after power still count toward the length the flags need")
    func skippedFieldsCountTowardLength() {
        var session = riding()
        // Flags 0x0144: cadence, power, Expended Energy (5 bytes): 13 bytes in all.
        let full: [UInt8] = [0x44, 0x01, 0x10, 0x00, 0xB4, 0x00, 0xC8, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]
        #expect(nextFrame(after: full, on: &session) == [0x44, 0x00, 0x10, 0x00, 0xB4, 0x00, 0xC8, 0x00])
        let cut = [0x44, 0x01, 0x20, 0x00, 0x10, 0x00, 0x64, 0x00, 0x00, 0x00] as [UInt8]
        #expect(nextFrame(after: cut, on: &session) == [0x44, 0x00, 0x10, 0x00, 0xB4, 0x00, 0xC8, 0x00])
    }

    @Test("Review Focus 2: a frame shorter than its flags need is dropped")
    func shortFrameDropped() {
        var session = riding()
        _ = nextFrame(after: frame0264, on: &session)
        #expect(nextFrame(after: [0x64, 0x02, 0x38, 0x09], on: &session)
            == [0x44, 0x00, 0x38, 0x09, 0x4C, 0x00, 0x78, 0x00])
    }

    @Test("Zeros again once the Hub is lost")
    func zerosWhenHubLost() {
        var session = riding()
        _ = nextFrame(after: frame0264, on: &session)
        session.send(.disconnected(hubID))
        #expect(session.ride(for: 1000).notifications(on: indoorBikeData).last == [0x44, 0, 0, 0, 0, 0, 0, 0])
    }
}
