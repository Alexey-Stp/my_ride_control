/// One BLE log line per input and per output (§4.9), except a tick that
/// sends nothing:
///
///     1234 IN  appWrote A1B2…-… 2AD9 05 31 00
///     1234 OUT reply A1B2…-… 80 05 01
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

    public static func format(_ output: Output, at now: Int64) -> String {
        "\(now) OUT " + describe(output)
    }

    /// The input on an `IN` line, or `nil` for any other line.
    public static func parseInput(_ line: String) -> (at: Int64, input: Input)? {
        let tokens = line.split(separator: " ")
        guard tokens.count >= 3, tokens[1] == "IN", let time = Int64(tokens[0]) else { return nil }
        let fields = Array(tokens.dropFirst(3))
        let input: Input
        switch tokens[2] {
        case "started" where fields.isEmpty:
            input = .started
        case "bluetooth" where fields == ["on"]:
            input = .bluetooth(isOn: true)
        case "bluetooth" where fields == ["off"]:
            input = .bluetooth(isOn: false)
        case "appSubscribed" where fields.count == 2:
            input = .appSubscribed(String(fields[0]), characteristic: String(fields[1]))
        case "appUnsubscribed" where fields.count == 2:
            input = .appUnsubscribed(String(fields[0]), characteristic: String(fields[1]))
        case "appWrote" where fields.count >= 2:
            guard let written = parseBytes(fields.dropFirst(2)) else { return nil }
            input = .appWrote(String(fields[0]), characteristic: String(fields[1]), written)
        case "tick" where fields.isEmpty:
            input = .tick
        default:
            return nil
        }
        return (time, input)
    }

    private static func describe(_ input: Input) -> String {
        switch input {
        case .started:
            return "started"
        case .bluetooth(let isOn):
            return "bluetooth " + onOff(isOn)
        case .appSubscribed(let central, let characteristic):
            return "appSubscribed \(central) \(characteristic)"
        case .appUnsubscribed(let central, let characteristic):
            return "appUnsubscribed \(central) \(characteristic)"
        case .appWrote(let central, let characteristic, let bytes):
            return words("appWrote", central, characteristic, hexString(bytes))
        case .tick:
            return "tick"
        }
    }

    private static func describe(_ output: Output) -> String {
        switch output {
        case .publishVirtualTrainer:
            return "publishVirtualTrainer"
        case .advertise(let isOn):
            return "advertise " + onOff(isOn)
        case .reply(let central, let bytes):
            return words("reply", central, hexString(bytes))
        case .notify(let characteristic, let bytes):
            return words("notify", characteristic, hexString(bytes))
        case .screen(let screen):
            return describe(screen)
        case .log(let text):
            return "log \"\(text)\""
        }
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
        if screen.stopped { parts.append("stopped") }
        return parts.joined(separator: " ")
    }

    private static func onOff(_ value: Bool) -> String {
        value ? "on" : "off"
    }

    /// Joins the non-empty parts, so an empty byte list leaves no trailing space.
    private static func words(_ parts: String...) -> String {
        parts.filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Two-digit hex tokens to bytes; `nil` if any token isn't one.
    private static func parseBytes(_ tokens: ArraySlice<Substring>) -> [UInt8]? {
        var result: [UInt8] = []
        for token in tokens {
            guard token.count == 2, let byte = UInt8(token, radix: 16) else { return nil }
            result.append(byte)
        }
        return result
    }
}
