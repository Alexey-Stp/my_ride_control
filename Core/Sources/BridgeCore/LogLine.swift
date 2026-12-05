/// One BLE log line per input and per output (§4.9), except a tick that
/// sends nothing:
///
///     1234 IN  appWrote A1B2…-… 2AD9 05 31 00
///     1234 OUT reply A1B2…-… 80 05 01
///     1240 OUT write 48…-… 00000003-19CA-4651-86E5-FA29DCDD09D1 04 2A 04 10 C0 BB 01 noResponse
///     1300 OUT log "External App left: advertising again, flat road"
///
/// Replay reads the `IN` lines back with `parseInput`, feeds them to a fresh
/// core at their times, and expects the same `OUT` lines. Any other line,
/// such as the app layer's `APP` notes, is skipped.
public enum LogLine {
    /// The lines for one `BridgeCore.handle` call: the input, then each
    /// output in order. A tick that sent nothing changed nothing
    /// (`Input.tick`), so it gets no line and replay still matches.
    public static func lines(for input: Input, at now: Int64, outputs: [Output]) -> [String] {
        let inputLine: [String] = input == .tick && outputs.isEmpty ? [] : [format(input, at: now)]
        return inputLine + outputs.map { format($0, at: now) }
    }

    public static func format(_ input: Input, at now: Int64) -> String {
        "\(now) IN  " + describe(input)
    }

    /// Free text (a model number, a firmware revision) can hold a line
    /// break, so CR and LF are escaped: one output, one line.
    public static func format(_ output: Output, at now: Int64) -> String {
        "\(now) OUT " + oneLine(describe(output))
    }

    /// The input on an `IN` line, or `nil` for any other line.
    public static func parseInput(_ line: String) -> (at: Int64, input: Input)? {
        let tokens = line.split(separator: " ")
        guard tokens.count >= 3, tokens[1] == "IN", let time = Int64(tokens[0]) else { return nil }
        let fields = Array(tokens.dropFirst(3))
        guard let input = parse(String(tokens[2]), fields) else { return nil }
        return (time, input)
    }

    // MARK: - Parsing

    private static func parse(_ name: String, _ fields: [Substring]) -> Input? {
        switch name {
        case "started": return parseStarted(fields)
        case "bluetooth" where fields == ["on"]: return .bluetooth(isOn: true)
        case "bluetooth" where fields == ["off"]: return .bluetooth(isOn: false)
        case "discovered": return parseDiscovered(fields)
        case "connected" where fields.count == 1: return .connected(String(fields[0]))
        case "disconnected" where fields.count == 1: return .disconnected(String(fields[0]))
        case "servicesFound" where !fields.isEmpty:
            return .servicesFound(String(fields[0]), fields.dropFirst().map(String.init))
        case "subscriptionFailed" where fields.count == 2:
            return .subscriptionFailed(String(fields[0]), characteristic: String(fields[1]))
        case "valueRead" where fields.count >= 2:
            guard let bytes = parseBytes(fields.dropFirst(2)) else { return nil }
            return .valueRead(String(fields[0]), characteristic: String(fields[1]), bytes)
        case "valueChanged" where fields.count >= 2:
            guard let bytes = parseBytes(fields.dropFirst(2)) else { return nil }
            return .valueChanged(String(fields[0]), characteristic: String(fields[1]), bytes)
        case "appSubscribed" where fields.count == 2:
            return .appSubscribed(String(fields[0]), characteristic: String(fields[1]))
        case "appUnsubscribed" where fields.count == 2:
            return .appUnsubscribed(String(fields[0]), characteristic: String(fields[1]))
        case "appWrote" where fields.count >= 2:
            guard let bytes = parseBytes(fields.dropFirst(2)) else { return nil }
            return .appWrote(String(fields[0]), characteristic: String(fields[1]), bytes)
        case "tapped" where fields == ["up"]: return .tapped(up: true)
        case "tapped" where fields == ["down"]: return .tapped(up: false)
        case "weightsChanged": return parseWeights(fields).map { .weightsChanged($0) }
        case "forget" where fields.count == 1:
            return DeviceKind(rawValue: String(fields[0])).map { .forget($0) }
        case "tick" where fields.isEmpty: return .tick
        default: return nil
        }
    }

    /// `started rider=7500 bike=830 hub=<id|-> click=<id|-> di2=<id|->`
    private static func parseStarted(_ fields: [Substring]) -> Input? {
        guard fields.count == 5, let weights = parseWeights(Array(fields[0...1])) else { return nil }
        var known: [DeviceKind: DeviceID] = [:]
        for (kind, field) in zip(DeviceKind.allCases, fields[2...]) {
            guard let value = value(of: kind.rawValue, in: field) else { return nil }
            if value != "-" { known[kind] = value }
        }
        return .started(Kept(weights: weights, known: known))
    }

    /// `discovered <id> services=<a,b> mfr=<hex>[ name=<escaped>]`
    private static func parseDiscovered(_ fields: [Substring]) -> Input? {
        guard fields.count == 3 || fields.count == 4,
              let services = value(of: "services", in: fields[1]),
              let manufacturer = value(of: "mfr", in: fields[2]),
              let manufacturerData = parseCompactBytes(manufacturer) else { return nil }
        var name: String?
        if fields.count == 4 {
            guard let escaped = value(of: "name", in: fields[3]), let unescaped = unescape(escaped) else { return nil }
            name = unescaped
        }
        return .discovered(
            String(fields[0]),
            name: name,
            services: services.split(separator: ",").map(String.init),
            manufacturerData: manufacturerData)
    }

    /// `rider=7500 bike=830`
    private static func parseWeights(_ fields: [Substring]) -> Weights? {
        guard fields.count == 2,
              let rider = value(of: "rider", in: fields[0]).flatMap({ UInt32($0) }),
              let bike = value(of: "bike", in: fields[1]).flatMap({ UInt32($0) }) else { return nil }
        return Weights(riderKgX100: rider, bikeKgX100: bike)
    }

    /// The text after `key=`, or `nil` if the field is another key.
    private static func value(of key: String, in field: Substring) -> String? {
        let prefix = key + "="
        guard field.hasPrefix(prefix) else { return nil }
        return String(field.dropFirst(prefix.count))
    }

    // MARK: - Describing

    private static func describe(_ input: Input) -> String {
        switch input {
        case .started(let kept):
            let known = DeviceKind.allCases.map { "\($0.rawValue)=\(kept.known[$0] ?? "-")" }
            return (["started", describe(kept.weights)] + known).joined(separator: " ")
        case .bluetooth(let isOn):
            return "bluetooth " + onOff(isOn)
        case .discovered(let id, let name, let services, let manufacturerData):
            let serviceList = services.joined(separator: ",")
            var line = "discovered \(id) services=\(serviceList) mfr=\(compactHex(manufacturerData))"
            if let name { line += " name=" + escape(name) }
            return line
        case .connected(let id):
            return "connected \(id)"
        case .disconnected(let id):
            return "disconnected \(id)"
        case .servicesFound(let id, let services):
            return words(["servicesFound", id] + services)
        case .subscriptionFailed(let id, let characteristic):
            return "subscriptionFailed \(id) \(characteristic)"
        case .valueRead(let id, let characteristic, let bytes):
            return words(["valueRead", id, characteristic, hexString(bytes)])
        case .valueChanged(let id, let characteristic, let bytes):
            return words(["valueChanged", id, characteristic, hexString(bytes)])
        case .appSubscribed(let central, let characteristic):
            return "appSubscribed \(central) \(characteristic)"
        case .appUnsubscribed(let central, let characteristic):
            return "appUnsubscribed \(central) \(characteristic)"
        case .appWrote(let central, let characteristic, let bytes):
            return words(["appWrote", central, characteristic, hexString(bytes)])
        case .tapped(let isUp):
            return "tapped " + (isUp ? "up" : "down")
        case .weightsChanged(let weights):
            return "weightsChanged " + describe(weights)
        case .forget(let kind):
            return "forget \(kind.rawValue)"
        case .tick:
            return "tick"
        }
    }

    private static func describe(_ output: Output) -> String {
        switch output {
        case .scan(let isOn):
            return "scan " + onOff(isOn)
        case .connect(let id):
            return "connect \(id)"
        case .cancel(let id):
            return "cancel \(id)"
        case .discoverAndSubscribe(let id, let kind):
            return "discoverAndSubscribe \(id) \(kind.rawValue)"
        case .read(let id, let characteristic):
            return "read \(id) \(characteristic)"
        case .write(let id, let characteristic, let bytes, let withResponse):
            return words(["write", id, characteristic, hexString(bytes), withResponse ? "response" : "noResponse"])
        case .publishVirtualTrainer:
            return "publishVirtualTrainer"
        case .advertise(let isOn):
            return "advertise " + onOff(isOn)
        case .reply(let central, let bytes):
            return words(["reply", central, hexString(bytes)])
        case .notify(let characteristic, let bytes):
            return words(["notify", characteristic, hexString(bytes)])
        case .remember(let kind, let id):
            return "remember \(kind.rawValue) \(id ?? "-")"
        case .screen(let screen):
            return describe(screen)
        case .log(let text):
            return "log \"\(text)\""
        case .wake(let time):
            return "wake \(time)"
        }
    }

    private static func describe(_ weights: Weights) -> String {
        "rider=\(weights.riderKgX100) bike=\(weights.bikeKgX100)"
    }

    private static func describe(_ screen: Screen) -> String {
        var parts = [
            "screen",
            "bluetooth=" + onOff(screen.bluetoothOn),
            "app=" + (screen.externalAppConnected ? "connected" : "none")
        ]
        switch screen.command {
        case .erg(let watts):
            parts.append("erg=\(watts)")
        case .sim(let simulation):
            parts += [
                "sim",
                "wind=\(simulation.wind)",
                "grade=\(simulation.grade)",
                "crr=\(simulation.crr)",
                "cw=\(simulation.cw)"
            ]
        }
        parts.append("gear=\(screen.gear)")
        if screen.gearFlashing { parts.append("flash") }
        parts += [
            "hub=" + describe(screen.hub),
            "click=" + describe(screen.click),
            "di2=" + describe(screen.di2)
        ]
        switch screen.path {
        case .native: parts.append("path=native")
        case .gearsOff: parts.append("path=gearsOff")
        case nil: break
        }
        switch screen.readBack {
        case .matches: parts.append("readBack=match")
        case .differs: parts.append("readBack=differ")
        case nil: break
        }
        if screen.hubProblem != nil { parts.append("problem") }
        if screen.stopped { parts.append("stopped") }
        return parts.joined(separator: " ")
    }

    private static func describe(_ status: DeviceStatus) -> String {
        switch status {
        case .searching: "searching"
        case .waiting: "waiting"
        case .subscriptionFailed: "failed"
        case .connected(_, let firmware): firmware.map { "connected:" + $0 } ?? "connected"
        }
    }

    private static func onOff(_ value: Bool) -> String {
        value ? "on" : "off"
    }

    /// Joins the non-empty parts, so an empty byte list leaves no trailing space.
    private static func words(_ parts: [String]) -> String {
        parts.filter { !$0.isEmpty }.joined(separator: " ")
    }

}

// MARK: - Bytes and names

extension LogLine {
    /// Two-digit hex tokens to bytes; `nil` if any token isn't one.
    fileprivate static func parseBytes(_ tokens: ArraySlice<Substring>) -> [UInt8]? {
        var result: [UInt8] = []
        for token in tokens {
            guard token.count == 2, let byte = UInt8(token, radix: 16) else { return nil }
            result.append(byte)
        }
        return result
    }

    /// Hex with no spaces, for one-token fields: `4A090A`.
    fileprivate static func compactHex(_ bytes: [UInt8]) -> String {
        hexString(bytes).split(separator: " ").joined()
    }

    fileprivate static func parseCompactBytes(_ text: String) -> [UInt8]? {
        let characters = Array(text)
        guard characters.count.isMultiple(of: 2) else { return nil }
        var result: [UInt8] = []
        for index in stride(from: 0, to: characters.count, by: 2) {
            guard let byte = UInt8(String(characters[index...index + 1]), radix: 16) else { return nil }
            result.append(byte)
        }
        return result
    }

    /// A device name as one token: `%` and space escaped as `%25` and `%20`.
    fileprivate static func escape(_ name: String) -> String {
        // By scalar, so "\r\n" (one Character) is caught: a name stays on one line.
        var result = ""
        for scalar in name.unicodeScalars {
            switch scalar {
            case "%": result += "%25"
            case " ": result += "%20"
            case "\n": result += "%0A"
            case "\r": result += "%0D"
            default: result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    fileprivate static func oneLine(_ text: String) -> String {
        var result = ""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\n": result += "%0A"
            case "\r": result += "%0D"
            default: result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    fileprivate static func unescape(_ token: String) -> String? {
        var result = ""
        var rest = Substring(token)
        while let first = rest.first {
            if first == "%" {
                switch rest.prefix(3) {
                case "%25": result += "%"
                case "%20": result += " "
                case "%0A": result += "\n"
                case "%0D": result += "\r"
                default: return nil
                }
                rest = rest.dropFirst(3)
            } else {
                result.append(first)
                rest = rest.dropFirst()
            }
        }
        return result
    }
}
