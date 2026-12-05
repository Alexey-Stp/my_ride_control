/// Zwift's own service and characteristics, shared by the Hub (§5.2) and
/// the Click (§5.3).
public enum ZwiftGATT {
    public static let service: UUIDString = "00000001-19CA-4651-86E5-FA29DCDD09D1"
    /// Newer Zwift hardware may host the characteristics under this one.
    public static let service16: UUIDString = "FC82"
    /// Notify: riding data, Click button frames, read-back replies.
    public static let async: UUIDString = "00000002-19CA-4651-86E5-FA29DCDD09D1"
    /// Write without response: every native command.
    public static let syncRX: UUIDString = "00000003-19CA-4651-86E5-FA29DCDD09D1"
    /// Indicate: the RideOn reply and read-back replies.
    public static let syncTX: UUIDString = "00000004-19CA-4651-86E5-FA29DCDD09D1"
}

/// The Hub's FTMS characteristics the Bridge uses (§5.2).
public enum HubGATT {
    public static let ftms: UUIDString = "1826"
    public static let indoorBikeData: UUIDString = "2AD2"
    public static let controlPoint: UUIDString = "2AD9"
}

/// The derailleur's D-FLY service and channel characteristic (§5.4). Built
/// from Shimano's full 128-bit base, never from a 16-bit form.
public enum Di2GATT {
    public static let service: UUIDString = "000018EF-5348-494D-414E-4F5F424C4500"
    public static let dfly: UUIDString = "00002AC2-5348-494D-414E-4F5F424C4500"
}

/// Device Information: the firmware revision of each device (§4.1 rule 8).
public enum DeviceInformation {
    public static let service: UUIDString = "180A"
    public static let firmwareRevision: UUIDString = "2A26"
}

public extension DeviceKind {
    /// The characteristics to subscribe to once every service and
    /// characteristic is discovered (§5.2–§5.4). The app matches them by
    /// UUID across all services, so a Click hosting them under `FC82` works.
    var subscriptions: [UUIDString] {
        switch self {
        case .hub: [ZwiftGATT.async, ZwiftGATT.syncTX, HubGATT.indoorBikeData, HubGATT.controlPoint]
        case .click: [ZwiftGATT.async, ZwiftGATT.syncTX]
        case .di2: [Di2GATT.dfly]
        }
    }
}
