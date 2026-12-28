import Foundation

/// Normalized trackpad position: x runs left to right, y bottom to top, both 0...1.
public struct Point: Equatable, Sendable {
    public var x, y: Double
    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
}

public struct ConfigError: Error, Equatable, CustomStringConvertible {
    public let path, reason: String
    public init(path: String, reason: String) { self.path = path; self.reason = reason }
    public var description: String { path.isEmpty ? reason : "\(path): \(reason)" }
}

public enum MediaCommand: String, CaseIterable, Sendable { case playPause, next, previous, mute }

public enum Action: Hashable, Sendable {
    case media(MediaCommand)
    case shortcut(KeyCombo)
    case open(String)
    case shell(String)
    case missionControl
}

public struct KeyCombo: Hashable, Sendable {
    public enum Modifier: String, Sendable { case cmd, shift, opt, ctrl }
    public let keyCode: UInt16
    public let modifiers: Set<Modifier>

    public init(keyCode: UInt16, modifiers: Set<Modifier>) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// Parses "cmd+shift+4". Letters and digits mean ANSI key positions.
    public init?(_ text: String) {
        let parts = text.lowercased().components(separatedBy: "+")
        guard let key = parts.last, let code = Self.keyCodes[key] else { return nil }
        var mods = Set<Modifier>()
        for part in parts.dropLast() {
            guard let m = Modifier(rawValue: part), mods.insert(m).inserted else { return nil }
        }
        self.init(keyCode: code, modifiers: mods)
    }

    static let keyCodes: [String: UInt16] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13,
        "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25,
        "7": 26, "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "return": 36,
        "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47,
        "tab": 48, "space": 49, "`": 50, "delete": 51, "esc": 53,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100, "f9": 101, "f10": 109,
        "f11": 103, "f12": 111, "home": 115, "pageup": 116, "forwarddelete": 117, "end": 119, "pagedown": 121,
        "left": 123, "right": 124, "down": 125, "up": 126,
    ]
}

public struct Config: Equatable, Sendable {
    public enum ActivationKey: String, CaseIterable, Sendable {
        case rightCommand, rightOption, rightControl, rightShift
        case fn, leftControl, leftOption
    }
    public struct Zones: Equatable, Sendable {
        public var sideWidth, topHeight: Double
    }
    public struct Slider: Equatable, Sendable {
        public enum Kind: String, CaseIterable, Sendable { case volume, brightness, scroll, none }
        public var kind: Kind
        public var sensitivity: Double
    }
    public struct Button: Equatable, Sendable {
        public var label: String
        public var action: Action
    }
    public struct Shape: Equatable, Sendable {
        public var name: String
        /// nil for a built-in shape.
        public var points: [Point]?
        public var action: Action
        public init(name: String, points: [Point]? = nil, action: Action) {
            self.name = name; self.points = points; self.action = action
        }
    }

    public var activationKeys: [ActivationKey]
    public var zones: Zones
    public var hud, haptics: Bool
    public var shapeThreshold: Double
    public var left, right: Slider
    public var buttons: [Button]
    public var shapes: [Shape]
    /// Works without the activation key. nil turns it off.
    public var fourFingerTap: Action?

    public static let `default` = Config(
        activationKeys: [.rightCommand],
        zones: Zones(sideWidth: 0.12, topHeight: 0.20),
        hud: true, haptics: true, shapeThreshold: 0.75,
        left: Slider(kind: .brightness, sensitivity: 1),
        right: Slider(kind: .volume, sensitivity: 1),
        buttons: [
            Button(label: "이전", action: .media(.previous)),
            Button(label: "재생", action: .media(.playPause)),
            Button(label: "다음", action: .media(.next)),
        ],
        shapes: [
            Shape(name: "circle", action: .missionControl),
            Shape(name: "check", action: .shortcut(KeyCombo(keyCode: 1, modifiers: [.cmd]))),
            Shape(name: "z", action: .shortcut(KeyCombo(keyCode: 6, modifiers: [.cmd]))),
        ])

    /// Written to disk on first launch. Must describe the same settings as `default`.
    public static let defaultJSON = """
    {
      "activationKeys": ["rightCommand"],
      "zones": { "sideWidth": 0.12, "topHeight": 0.20 },
      "hud": true,
      "haptics": true,
      "shapeThreshold": 0.75,
      "left":  { "type": "brightness", "sensitivity": 1.0 },
      "right": { "type": "volume", "sensitivity": 1.0 },
      "buttons": [
        { "label": "이전", "action": { "type": "media", "command": "previous" } },
        { "label": "재생", "action": { "type": "media", "command": "playPause" } },
        { "label": "다음", "action": { "type": "media", "command": "next" } }
      ],
      "shapes": [
        { "name": "circle", "action": { "type": "missionControl" } },
        { "name": "check", "action": { "type": "shortcut", "keys": "cmd+s" } },
        { "name": "z", "action": { "type": "shortcut", "keys": "cmd+z" } }
      ]
    }

    """

    /// Strict: unknown keys and out-of-range values are errors. Omitted top-level keys take their default.
    public static func load(_ data: Data) throws -> Config {
        let json: JSON
        do {
            json = try JSONDecoder().decode(JSON.self, from: data)
        } catch {
            throw ConfigError(path: "", reason: "JSON 문법 오류 (\(syntaxDetail(error)))")
        }
        let root = try Node(json, "").object(allowed: [
            "activationKeys", "zones", "hud", "haptics", "shapeThreshold", "left", "right", "buttons", "shapes",
            "fourFingerTap",
        ])
        var c = Config.default
        if let n = root["activationKeys"] {
            c.activationKeys = try n.array().map { try $0.choice() }
            if c.activationKeys.isEmpty { throw n.error("키를 하나 이상 지정하세요") }
        }
        if let n = root["zones"] {
            let z = try n.object(allowed: ["sideWidth", "topHeight"])
            if let v = z["sideWidth"] { c.zones.sideWidth = try v.number(in: 0.05...0.4) }
            if let v = z["topHeight"] { c.zones.topHeight = try v.number(in: 0.05...0.5) }
        }
        if let n = root["hud"] { c.hud = try n.bool() }
        if let n = root["haptics"] { c.haptics = try n.bool() }
        if let n = root["shapeThreshold"] { c.shapeThreshold = try n.number(in: 0.5...0.99) }
        if let n = root["fourFingerTap"] { c.fourFingerTap = try action(n) }
        if let n = root["left"] { c.left = try slider(n) }
        if let n = root["right"] { c.right = try slider(n) }
        if let n = root["buttons"] {
            let items = try n.array()
            guard (1...8).contains(items.count) else { throw n.error("버튼은 1~8개여야 합니다 (현재 \(items.count)개)") }
            c.buttons = try items.map {
                let b = try $0.object(allowed: ["label", "action"])
                return Button(label: try $0.require("label", in: b).text(), action: try action($0.require("action", in: b)))
            }
        }
        if let n = root["shapes"] {
            c.shapes = []
            for item in try n.array() {
                let s = try item.object(allowed: ["name", "points", "action"])
                let nameNode = try item.require("name", in: s)
                let name = try nameNode.text()
                if c.shapes.contains(where: { $0.name == name }) { throw nameNode.error("이름 \"\(name)\"이(가) 겹칩니다") }
                let points = try s["points"].map(shapePoints)
                if points == nil, ShapeRecognizer.builtIn[name] == nil {
                    throw ConfigError(path: item.path + ".points", reason: "내장 도형(circle, check, z)이 아니면 points가 필요합니다")
                }
                c.shapes.append(Shape(name: name, points: points, action: try action(item.require("action", in: s))))
            }
        }
        return c
    }

    private static func slider(_ n: Node) throws -> Slider {
        let o = try n.object(allowed: ["type", "sensitivity"])
        return Slider(kind: try n.require("type", in: o).choice(),
                      sensitivity: try o["sensitivity"]?.number(in: 0.1...5) ?? 1)
    }

    private static func shapePoints(_ n: Node) throws -> [Point] {
        let points = try n.array().map { item -> Point in
            guard case .array(let xy) = item.value, xy.count == 2,
                  case .number(let x) = xy[0], case .number(let y) = xy[1],
                  (0...1).contains(x), (0...1).contains(y)
            else { throw item.error("[x, y] 형식이고 각각 0~1이어야 합니다") }
            return Point(x, y)
        }
        guard ShapeRecognizer.isUsable(points) else { throw n.error("점이 부족하거나 직선에 가까워 인식할 수 없는 모양입니다") }
        return points
    }

    private static func action(_ n: Node) throws -> Action {
        enum Kind: String, CaseIterable { case media, shortcut, open, shell, missionControl }
        guard case .object(let raw) = n.value else { throw n.error("{ } 객체여야 합니다") }
        guard let type = raw["type"] else { throw ConfigError(path: n.path + ".type", reason: "값이 없습니다") }
        let kind: Kind = try Node(type, n.path + ".type").choice()
        func field(_ key: String) throws -> Node { try n.require(key, in: n.object(allowed: ["type", key])) }
        switch kind {
        case .media:
            return .media(try field("command").choice())
        case .shortcut:
            let k = try field("keys"), s = try k.text()
            guard let combo = KeyCombo(s) else { throw k.error("알 수 없는 단축키 \"\(s)\" (예: cmd+shift+4)") }
            return .shortcut(combo)
        case .open:
            let t = try field("target"), s = try t.text()
            guard s.hasPrefix("/") || s.hasPrefix("~/") || URL(string: s)?.scheme != nil else {
                throw t.error("/ 또는 ~/ 로 시작하는 경로나 URL이어야 합니다")
            }
            return .open(s)
        case .shell:
            return .shell(try field("command").text())
        case .missionControl:
            _ = try n.object(allowed: ["type"])
            return .missionControl
        }
    }

    private static func syntaxDetail(_ error: Error) -> String {
        guard case DecodingError.dataCorrupted(let ctx) = error else { return error.localizedDescription }
        let detail = (ctx.underlyingError as NSError?)?.userInfo[NSDebugDescriptionErrorKey] as? String
        return detail ?? ctx.debugDescription
    }
}

// MARK: - JSON with locations

private enum JSON: Decodable {
    case null, bool(Bool), number(Double), string(String), array([JSON]), object([String: JSON])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([JSON].self) { self = .array(v) }
        else { self = .object(try c.decode([String: JSON].self)) }
    }
}

private struct Node {
    let value: JSON
    let path: String
    init(_ value: JSON, _ path: String) { self.value = value; self.path = path }

    func error(_ reason: String) -> ConfigError { ConfigError(path: path, reason: reason) }
    private func child(_ key: String) -> String { path.isEmpty ? key : "\(path).\(key)" }

    func object(allowed: Set<String>) throws -> [String: Node] {
        guard case .object(let o) = value else { throw error("{ } 객체여야 합니다") }
        if let extra = o.keys.filter({ !allowed.contains($0) }).min() {
            throw ConfigError(path: child(extra), reason: "알 수 없는 항목입니다")
        }
        return Dictionary(uniqueKeysWithValues: o.map { ($0.key, Node($0.value, child($0.key))) })
    }
    func require(_ key: String, in o: [String: Node]) throws -> Node {
        guard let n = o[key] else { throw ConfigError(path: child(key), reason: "값이 없습니다") }
        return n
    }
    func array() throws -> [Node] {
        guard case .array(let a) = value else { throw error("[ ] 배열이어야 합니다") }
        return a.enumerated().map { Node($0.element, "\(path)[\($0.offset)]") }
    }
    func bool() throws -> Bool {
        guard case .bool(let v) = value else { throw error("true 또는 false여야 합니다") }
        return v
    }
    func number(in range: ClosedRange<Double>) throws -> Double {
        guard case .number(let v) = value, range.contains(v) else {
            throw error("\(range.lowerBound)~\(range.upperBound) 사이의 숫자여야 합니다")
        }
        return v
    }
    func text() throws -> String {
        guard case .string(let v) = value, !v.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw error("비어 있지 않은 문자열이어야 합니다")
        }
        return v
    }
    func choice<T: RawRepresentable & CaseIterable>() throws -> T where T.RawValue == String {
        guard case .string(let s) = value, let v = T(rawValue: s) else {
            throw error("다음 중 하나여야 합니다: " + T.allCases.map(\.rawValue).joined(separator: ", "))
        }
        return v
    }
}
