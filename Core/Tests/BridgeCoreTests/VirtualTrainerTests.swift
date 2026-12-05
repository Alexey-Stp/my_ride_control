import Testing
@testable import BridgeCore

@Suite("§5.1 Virtual Trainer: advertising and subscriptions")
struct VirtualTrainerTests {
    @Test("Launch: nothing is published until Bluetooth is on")
    func launchWaitsForBluetooth() {
        var session = Session()
        #expect(session.send(.started(Kept())).bluetooth == [])
    }

    @Test("Bluetooth on: publish the service and advertise, with or without the Hub")
    func bluetoothOnPublishesAndAdvertises() {
        var session = Session()
        session.send(.started(Kept()))
        // Then the scan for devices (§4.1 rule 1).
        let out = session.send(.bluetooth(isOn: true))
        #expect(out.bluetooth == [.publishVirtualTrainer, .advertise(true), .scan(true)])
    }

    @Test("didSubscribeTo 0x2AD9: stop advertising")
    func controlPointSubscriptionStopsAdvertising() {
        var session = Session.launched()
        #expect(session.subscribe(appA, to: controlPoint).bluetooth == [.advertise(false)])
    }

    @Test("A second app subscribing changes nothing")
    func secondAppChangesNothing() {
        var session = Session.withApp()
        #expect(session.subscribe(appB, to: controlPoint).bluetooth == [])
    }

    @Test("Subscribing to Indoor Bike Data alone doesn't stop advertising")
    func bikeDataSubscriptionKeepsAdvertising() {
        var session = Session.launched()
        #expect(session.subscribe(appA, to: indoorBikeData).bluetooth.contains(.advertise(false)) == false)
    }

    @Test("didUnsubscribeFrom 0x2AD9 leaving nobody: advertise again")
    func lastAppLeavingAdvertises() {
        var session = Session.withApp()
        #expect(session.unsubscribe(appA, from: controlPoint).bluetooth == [.advertise(true)])
    }

    @Test("While another app is still subscribed, advertising stays off")
    func firstOfTwoLeavingKeepsAdvertisingOff() {
        var session = Session.withApp()
        session.subscribe(appB, to: controlPoint)
        #expect(session.unsubscribe(appA, from: controlPoint).bluetooth == [])
        #expect(session.unsubscribe(appB, from: controlPoint).bluetooth == [.advertise(true)])
    }

    @Test("Bluetooth off and on: publish again, advertise, and the old app counts as gone")
    func bluetoothCycle() {
        var session = Session.withApp()
        session.send(.bluetooth(isOn: false))
        #expect(session.screen?.externalAppConnected == false)
        let out = session.send(.bluetooth(isOn: true))
        #expect(out.bluetooth == [.publishVirtualTrainer, .advertise(true), .scan(true)])
        #expect(session.write([0x00]).allReplies == [])
    }

    @Test("Back on screen with an app connected: publish if cleared, don't advertise")
    func foregroundWithAppConnected() {
        var session = Session.withApp()
        #expect(session.send(.bluetooth(isOn: true)).bluetooth == [.publishVirtualTrainer])
    }

    @Test("§3.1: subscriptions iOS kept while only the central was off, reported before Bluetooth on: no advertising")
    func keptSubscriptionsAfterCentralOutage() {
        var session = Session.withApp()
        session.send(.bluetooth(isOn: false))
        session.subscribe(appA, to: controlPoint)
        session.subscribe(appA, to: machineStatus)
        let out = session.send(.bluetooth(isOn: true))
        #expect(out.contains(.publishVirtualTrainer))
        #expect(!out.contains(.advertise(true)))
        #expect(session.screen?.externalAppConnected == true)
    }

    @Test("The screen shows Bluetooth and the External App")
    func screenShowsConnection() {
        var session = Session()
        session.send(.started(Kept()))
        let idle = Screen(bluetoothOn: false, externalAppConnected: false, command: .sim(.flatRoad), stopped: false)
        #expect(session.screen == idle)
        session.send(.bluetooth(isOn: true))
        #expect(session.screen?.bluetoothOn == true)
        session.subscribe(appA, to: controlPoint)
        #expect(session.screen?.externalAppConnected == true)
    }
}
