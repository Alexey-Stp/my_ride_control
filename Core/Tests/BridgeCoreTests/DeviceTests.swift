import Testing
import BridgeCore

/// §4.1, with the recognition rules of §5.2–§5.4.
@Suite("§4.1 Devices")
struct DeviceTests {
    private let otherHubID: DeviceID = "48000000-0000-0000-0000-0000000000FF"
    private let tacxID: DeviceID = "7A000000-0000-0000-0000-000000000004"

    @Test("Rule 1: launch with nothing known scans")
    func launchScans() {
        var session = Session()
        session.send(.started(Kept()))
        let out = session.send(.bluetooth(isOn: true))
        #expect(out.bluetooth == [.publishVirtualTrainer, .advertise(true), .scan(true)])
        #expect(session.screen?.hub == .searching)
    }

    @Test("Rule 1: launch with all three known connects each and doesn't scan")
    func launchConnectsKnown() {
        var session = Session()
        session.send(.started(Kept(known: [.hub: hubID, .click: clickID, .di2: di2ID])))
        let out = session.send(.bluetooth(isOn: true))
        #expect(out.bluetooth == [
            .publishVirtualTrainer, .advertise(true), .connect(hubID), .connect(clickID), .connect(di2ID)
        ])
        #expect(session.screen?.di2 == .waiting)
    }

    @Test("Rule 2: recognised advertisements get a connection request (§5.2 Hub, §5.3 type 0x0A, §5.4 RDR or 18EF)",
          arguments: [
              Input.discovered(hubID, name: "Zwift Hub", services: ["1826"], manufacturerData: []),
              .discovered(clickID, name: "Zwift Click", services: [], manufacturerData: [0x4A, 0x09, 0x0A, 0x01]),
              .discovered(di2ID, name: "RDR8150", services: [], manufacturerData: [0x4A, 0x04]),
              .discovered(di2ID, name: nil, services: [Di2GATT.service], manufacturerData: [])
          ])
    func recognised(advert: Input) {
        var session = Session.launched()
        guard case .discovered(let id, _, _, _) = advert else { return }
        #expect(session.send(advert).bluetooth == [.connect(id)])
    }

    @Test("Rule 2: a Click v1, a left pod and a Shimano power meter are ignored (§5.3 types 0x09, 0x0B; §5.4 18FF)",
          arguments: [
              Input.discovered(clickID, name: "Zwift Click", services: [], manufacturerData: [0x4A, 0x09, 0x0B]),
              .discovered(clickID, name: "Zwift Click", services: [], manufacturerData: [0x4A, 0x09, 0x09]),
              .discovered(di2ID, name: "Shimano PM", services: ["000018FF-5348-494D-414E-4F5F424C4500"],
                          manufacturerData: [0x4A, 0x04])
          ])
    func ignored(advert: Input) {
        var session = Session.launched()
        #expect(session.send(advert).bluetooth.isEmpty)
    }

    @Test("Rule 2: one candidate per kind at a time")
    func oneCandidatePerKind() {
        var session = Session.launched()
        let advert = Input.discovered(hubID, name: "Zwift Hub", services: ["1826"], manufacturerData: [])
        #expect(session.send(advert).bluetooth == [.connect(hubID)])
        #expect(session.send(advert).bluetooth.isEmpty)
        let other = Input.discovered(otherHubID, name: "Zwift Hub", services: ["1826"], manufacturerData: [])
        #expect(session.send(other).bluetooth.isEmpty)
    }

    @Test("Rule 3: on connect, discover and subscribe")
    func connectedDiscovers() {
        var session = Session.launched()
        session.send(.discovered(hubID, name: "Zwift Hub", services: ["1826"], manufacturerData: []))
        #expect(session.send(.connected(hubID)).bluetooth == [.discoverAndSubscribe(hubID, kind: .hub)])
    }

    @Test("Rule 3 and 8: the expected service makes it the Known Device; firmware is read and shown")
    func servicesFoundRemembers() {
        var session = Session.launched()
        let out = session.connectHub()
        #expect(out.contains(.remember(.hub, hubID)))
        #expect(out.contains(.read(hubID, characteristic: "2A26")))
        #expect(session.screen?.hub == .connected(name: "Zwift Hub", firmware: "5.2.2"))
    }

    @Test("§5.2: the Hub's Model Number is read with its firmware, and only logged")
    func hubModelNumberLogged() {
        var session = Session.launched()
        #expect(session.connectHub().contains(.read(hubID, characteristic: "2A24")))
        let out = session.send(.valueRead(hubID, characteristic: "2A24", Array("06".utf8)))
        #expect(out == [.log("hub \(hubID) model number 06")])
    }

    @Test("Rule 8: NUL bytes and spaces around the firmware text are trimmed")
    func firmwareTrimmed() {
        var session = Session.launched()
        session.connectHub(firmware: " 5.2.2\u{0}")
        #expect(session.screen?.hub == .connected(name: "Zwift Hub", firmware: "5.2.2"))
    }

    @Test("Rule 3: scanning stops once all three kinds are known")
    func scanStopsWhenAllKnown() {
        var session = Session.launched()
        #expect(!session.connectHub().contains(.scan(false)))
        #expect(!session.connectClick().contains(.scan(false)))
        let out = session.connectDi2()
        let remember = out.firstIndex(of: .remember(.di2, di2ID))
        let scanOff = out.firstIndex(of: .scan(false))
        #expect(remember != nil && scanOff != nil && remember! < scanOff!)
    }

    /// iOS reports each advertiser once per scan, so the scan restarts
    /// whenever the next device of a kind is wanted.
    @Test("Rule 3: a candidate without its service is cancelled, and a fresh scan tries the next one")
    func wrongServicesCancel() {
        var session = Session.launched()
        session.send(.discovered(hubID, name: "Hub?", services: ["1826"], manufacturerData: []))
        session.send(.connected(hubID))
        let out = session.send(.servicesFound(hubID, ["180A"]))
        #expect(out.bluetooth == [.cancel(hubID), .scan(true)])
        let other = Input.discovered(otherHubID, name: "Zwift Hub", services: ["1826"], manufacturerData: [])
        #expect(session.send(other).bluetooth == [.connect(otherHubID)])
    }

    @Test("A candidate lost before it's remembered isn't reconnected; a fresh scan finds it or the next")
    func candidateLostBeforeRemembered() {
        var session = Session.launched()
        session.send(.discovered(hubID, name: "Zwift Hub", services: ["1826"], manufacturerData: []))
        session.send(.connected(hubID))
        #expect(session.send(.disconnected(hubID)).bluetooth == [.scan(true)])
        #expect(session.screen?.hub == .searching)
        let other = Input.discovered(otherHubID, name: "Zwift Hub", services: ["1826"], manufacturerData: [])
        #expect(session.send(other).bluetooth == [.connect(otherHubID)])
    }

    @Test("Rule 4: a Known Device that drops gets a new connection request at once")
    func knownDeviceReconnects() {
        var session = Session.launched()
        session.connectHub()
        #expect(session.send(.disconnected(hubID)).bluetooth == [.connect(hubID)])
        #expect(session.screen?.hub == .waiting)
    }

    @Test("Rule 5: Forget cancels, clears the Known Device and scans again")
    func forget() {
        var session = Session.launched()
        session.connectHub()
        session.connectClick()
        session.connectDi2()
        #expect(session.send(.forget(.hub)).bluetooth == [.cancel(hubID), .remember(.hub, nil), .scan(true)])
        #expect(session.screen?.hub == .searching)
    }

    @Test("Rules 6 and 7: Bluetooth off shows Searching; on again connects the Known Devices and scans")
    func bluetoothOffAndOn() {
        var session = Session.launched()
        session.connectHub()
        session.connectClick()
        session.send(.bluetooth(isOn: false))
        #expect(session.screen?.hub == .searching)
        #expect(session.screen?.click == .searching)
        let out = session.send(.bluetooth(isOn: true))
        #expect(out.bluetooth == [
            .publishVirtualTrainer, .advertise(true), .connect(hubID), .connect(clickID), .scan(true)
        ])
        #expect(session.screen?.hub == .waiting)
        #expect(session.screen?.di2 == .searching)
    }

    @Test("Back on screen with nothing changed: no repeated connection requests")
    func foregroundAgain() {
        var session = Session()
        session.send(.started(Kept(known: [.hub: hubID, .click: clickID, .di2: di2ID])))
        session.send(.bluetooth(isOn: true))
        #expect(session.send(.bluetooth(isOn: true)).bluetooth == [.publishVirtualTrainer, .advertise(true)])
    }

    @Test("A Known Device's advertisement is left to the app layer")
    func knownAdvertIgnored() {
        var session = Session()
        session.send(.started(Kept(known: [.hub: hubID])))
        session.send(.bluetooth(isOn: true))
        let advert = Input.discovered(hubID, name: "Zwift Hub", services: ["1826"], manufacturerData: [])
        #expect(session.send(advert).bluetooth.isEmpty)
    }

    @Test("Review Focus 1: a Tacx seen first is named on the Hub row, and Forget moves on")
    func tacxSeenFirst() {
        var session = Session.launched()
        session.connectHub(tacxID, name: "Tacx Neo 2T", zwiftService: false)
        #expect(session.screen?.hub == .connected(name: "Tacx Neo 2T", firmware: "5.2.2"))
        session.send(.forget(.hub))
        session.connectHub()
        #expect(session.screen?.hub == .connected(name: "Zwift Hub", firmware: "5.2.2"))
    }

    @Test("Review Focus 1: a forgotten device is ignored, so the Tacx can't be picked again")
    func forgottenStaysForgotten() {
        var session = Session.launched()
        session.connectHub(tacxID, name: "Tacx Neo 2T", zwiftService: false)
        session.send(.forget(.hub))
        let tacxAgain = Input.discovered(tacxID, name: "Tacx Neo 2T", services: ["1826"], manufacturerData: [])
        let out = session.send(tacxAgain)
        #expect(out.bluetooth.isEmpty)
        #expect(out.logs == ["hub \(tacxID) forgotten: ignored until Bluetooth restarts or relaunch"])
        let hub = Input.discovered(hubID, name: "Zwift Hub", services: ["1826"], manufacturerData: [])
        #expect(session.send(hub).bluetooth == [.connect(hubID)])
    }

    @Test("Forget while already scanning for another kind restarts the scan")
    func forgetWhileScanningRestarts() {
        var session = Session.launched()
        session.connectHub(tacxID, name: "Tacx Neo 2T", zwiftService: false)
        #expect(session.send(.forget(.hub)).bluetooth == [.cancel(tacxID), .remember(.hub, nil), .scan(true)])
    }

    @Test("A Known Device that drops doesn't restart the scan: its connection request is pending")
    func knownDropKeepsScan() {
        var session = Session.launched()
        session.connectHub()
        #expect(session.send(.disconnected(hubID)).bluetooth == [.connect(hubID)])
    }

    @Test("A candidate rejected for its services isn't tried again after the fresh scan; others still are")
    func rejectedStaysRejected() {
        var session = Session.launched()
        let impostor = Input.discovered(hubID, name: "Hub?", services: ["1826"], manufacturerData: [])
        session.send(impostor)
        session.send(.connected(hubID))
        session.send(.servicesFound(hubID, ["180A"]))
        #expect(session.send(impostor).bluetooth.isEmpty)
        let other = Input.discovered(otherHubID, name: "Zwift Hub", services: ["1826"], manufacturerData: [])
        #expect(session.send(other).bluetooth == [.connect(otherHubID)])
    }

    @Test("Bluetooth off and on, or forgetting the kind, lets a rejected candidate be tried again")
    func rejectionCleared() {
        var session = Session.launched()
        let impostor = Input.discovered(hubID, name: "Hub?", services: ["1826"], manufacturerData: [])
        session.send(impostor)
        session.send(.connected(hubID))
        session.send(.servicesFound(hubID, ["180A"]))
        session.send(.bluetooth(isOn: false))
        session.send(.bluetooth(isOn: true))
        #expect(session.send(impostor).bluetooth == [.connect(hubID)])
        session.send(.connected(hubID))
        session.send(.servicesFound(hubID, ["180A"]))
        session.connectHub(otherHubID)
        session.send(.forget(.hub))
        #expect(session.send(impostor).bluetooth == [.connect(hubID)])
    }

    @Test("Bluetooth off and on clears the forgotten list, so a forgotten device can be picked again")
    func forgottenClearedByBluetoothOff() {
        var session = Session.launched()
        session.connectHub(tacxID, name: "Tacx Neo 2T", zwiftService: false)
        session.send(.forget(.hub))
        session.send(.bluetooth(isOn: false))
        session.send(.bluetooth(isOn: true))
        let tacxAgain = Input.discovered(tacxID, name: "Tacx Neo 2T", services: ["1826"], manufacturerData: [])
        #expect(session.send(tacxAgain).bluetooth == [.connect(tacxID)])
    }
}

@Suite("§4.1 Devices: a refused subscription")
struct RefusedSubscriptionTests {
    @Test("A Known Device whose subscription fails is cancelled and held until the app is back on screen")
    func subscriptionFailedKnown() {
        var session = Session.launched()
        session.connectDi2()
        session.send(.disconnected(di2ID))
        session.send(.connected(di2ID))
        session.send(.subscriptionFailed(di2ID, characteristic: Di2GATT.dfly))
        let out = session.send(.servicesFound(di2ID, [Di2GATT.service]))
        #expect(out.bluetooth == [.cancel(di2ID)])
        #expect(out.logs == ["di2 \(di2ID): subscription failed; held until the app is back on screen"])
        #expect(session.screen?.di2 == .subscriptionFailed)
        #expect(session.send(.disconnected(di2ID)).bluetooth.isEmpty)
        #expect(session.send(.bluetooth(isOn: true)).bluetooth.contains(.connect(di2ID)))
    }

    @Test("A candidate whose subscription fails isn't remembered or picked again until the app is back on screen")
    func subscriptionFailedCandidate() {
        var session = Session.launched()
        let advert = Input.discovered(di2ID, name: "RDR8150", services: [], manufacturerData: [])
        session.send(advert)
        session.send(.connected(di2ID))
        session.send(.subscriptionFailed(di2ID, characteristic: Di2GATT.dfly))
        let out = session.send(.servicesFound(di2ID, [Di2GATT.service]))
        #expect(out.bluetooth == [.cancel(di2ID), .scan(true)])
        #expect(session.send(.disconnected(di2ID)).bluetooth.isEmpty)
        #expect(session.send(advert).bluetooth.isEmpty)
        session.send(.bluetooth(isOn: true))
        #expect(session.send(advert).bluetooth == [.connect(di2ID)])
    }

    @Test("The app back on screen restarts the scan, so a held candidate seen in this scan is reported again")
    func releasedCandidateRestartsScan() {
        var session = Session.launched()
        let advert = Input.discovered(di2ID, name: "RDR8150", services: [], manufacturerData: [])
        session.send(advert)
        session.send(.connected(di2ID))
        session.send(.subscriptionFailed(di2ID, characteristic: Di2GATT.dfly))
        session.send(.servicesFound(di2ID, [Di2GATT.service]))
        session.send(.disconnected(di2ID))
        session.send(advert)
        #expect(session.send(.bluetooth(isOn: true)).bluetooth.contains(.scan(true)))
    }

    @Test("A candidate with no services (discovery failed) is held, not rejected: tried again once back on screen")
    func noServicesHeldNotRejected() {
        var session = Session.launched()
        let advert = Input.discovered(clickID, name: "Zwift Click", services: [], manufacturerData: [0x4A, 0x09, 0x0A])
        session.send(advert)
        session.send(.connected(clickID))
        let out = session.send(.servicesFound(clickID, []))
        #expect(out.bluetooth == [.cancel(clickID), .scan(true)])
        #expect(out.logs == ["click \(clickID): no services found; held until the app is back on screen"])
        session.send(.disconnected(clickID))
        #expect(session.send(advert).bluetooth.isEmpty)
        session.send(.bluetooth(isOn: true))
        #expect(session.send(advert).bluetooth == [.connect(clickID)])
    }
}
