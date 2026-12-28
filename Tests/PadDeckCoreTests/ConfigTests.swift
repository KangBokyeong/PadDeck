import XCTest
@testable import PadDeckCore

final class ConfigTests: XCTestCase {
    private func load(_ json: String) throws -> Config { try Config.load(Data(json.utf8)) }

    private func assertError(_ json: String, path: String, file: StaticString = #filePath, line: UInt = #line) {
        do {
            _ = try load(json)
            XCTFail("expected an error at \(path)", file: file, line: line)
        } catch let e as ConfigError {
            XCTAssertEqual(e.path, path, e.reason, file: file, line: line)
            XCTAssertFalse(e.reason.isEmpty, file: file, line: line)
        } catch { XCTFail("\(error)", file: file, line: line) }
    }

    private func buttons(_ n: Int) -> String {
        let one = #"{"label":"a","action":{"type":"missionControl"}}"#
        return #"{"buttons":["# + Array(repeating: one, count: n).joined(separator: ",") + "]}"
    }

    func testDefault() throws {
        let c = try load(Config.defaultJSON)
        XCTAssertEqual(c.activationKeys, [.rightCommand])
        XCTAssertEqual(c.zones, .init(sideWidth: 0.12, topHeight: 0.20))
        XCTAssertTrue(c.hud)
        XCTAssertTrue(c.haptics)
        XCTAssertEqual(c.left.kind, .brightness)
        XCTAssertEqual(c.right.kind, .volume)
        XCTAssertEqual(c.buttons.map(\.label), ["이전", "재생", "다음"])
        XCTAssertEqual(c.buttons.map(\.action), [.media(.previous), .media(.playPause), .media(.next)])
        XCTAssertEqual(c.shapes.map(\.name), ["circle", "check", "z"])
        XCTAssertEqual(c.shapes[0].action, .missionControl)
        XCTAssertEqual(c.shapes[1].action, .shortcut(KeyCombo(keyCode: 1, modifiers: [.cmd])))
        XCTAssertEqual(c.shapes[2].action, .shortcut(KeyCombo(keyCode: 6, modifiers: [.cmd])))
    }

    func testOmittedKeysUseDefaults() throws {
        let c = try load(#"{"hud": false}"#)
        XCTAssertFalse(c.hud)
        XCTAssertEqual(c.buttons.count, 3)
        XCTAssertEqual(c, { var d = Config.default; d.hud = false; return d }())
    }

    func testActions() throws {
        let c = try load(#"""
        {"shapes":[
          {"name":"circle","action":{"type":"open","target":"https://example.com"}},
          {"name":"check","action":{"type":"open","target":"~/Documents"}},
          {"name":"z","action":{"type":"shell","command":"true"}}]}
        """#)
        XCTAssertEqual(c.shapes.map(\.action), [.open("https://example.com"), .open("~/Documents"), .shell("true")])
    }

    func testShortcuts() throws {
        XCTAssertEqual(KeyCombo("ctrl+right"), KeyCombo(keyCode: 124, modifiers: [.ctrl]))
        XCTAssertEqual(KeyCombo("Cmd+Shift+4"), KeyCombo(keyCode: 21, modifiers: [.cmd, .shift]))
        XCTAssertEqual(KeyCombo("f5"), KeyCombo(keyCode: 96, modifiers: []))
        for bad in ["", "cmd", "cmd+", "cmd+nope", "hyper+a", "a+cmd", "cmd+cmd+a"] {
            XCTAssertNil(KeyCombo(bad), bad)
        }
    }

    func testButtonCount() throws {
        XCTAssertEqual(try load(buttons(1)).buttons.count, 1)
        XCTAssertEqual(try load(buttons(8)).buttons.count, 8)
        assertError(buttons(9), path: "buttons")
        assertError(buttons(0), path: "buttons")
    }

    func testCustomPoints() throws {
        let c = try load(#"{"shapes":[{"name":"L","points":[[0.2,0.8],[0.2,0.2],[0.6,0.2]],"action":{"type":"missionControl"}}]}"#)
        XCTAssertEqual(c.shapes[0].points, [Point(0.2, 0.8), Point(0.2, 0.2), Point(0.6, 0.2)])
    }

    func testErrorsNameTheLocation() {
        assertError(#"{"activationKeys":[]}"#, path: "activationKeys")
        XCTAssertEqual(try Config.load(Data(#"{"activationKeys":["fn","leftControl","leftOption"]}"#.utf8)).activationKeys,
                       [.fn, .leftControl, .leftOption])
        assertError(#"{"activationKeys":["rightCommand","banana"]}"#, path: "activationKeys[1]")
        assertError(#"{"zones":{"sideWidth":0.9}}"#, path: "zones.sideWidth")
        assertError(#"{"zones":{"topHeight":0}}"#, path: "zones.topHeight")
        assertError(#"{"hud":1}"#, path: "hud")
        assertError(#"{"haptics":"yes"}"#, path: "haptics")
        assertError(#"{"shapeThreshold":1.5}"#, path: "shapeThreshold")
        assertError(#"{"shapeThreshold":true}"#, path: "shapeThreshold")
        assertError(#"{"left":{"type":"warp"}}"#, path: "left.type")
        assertError(#"{"left":{}}"#, path: "left.type")
        assertError(#"{"right":{"type":"volume","sensitivity":0}}"#, path: "right.sensitivity")
        assertError(#"{"hudd":true}"#, path: "hudd")
        assertError(#"{"buttons":[{"action":{"type":"missionControl"}}]}"#, path: "buttons[0].label")
        assertError(#"{"buttons":[{"label":"a","action":{"type":"fly"}}]}"#, path: "buttons[0].action.type")
        assertError(#"{"buttons":[{"label":"a","action":{"type":"media","command":"rewind"}}]}"#, path: "buttons[0].action.command")
        assertError(#"{"shapes":[{"name":"z","action":{"type":"shortcut","keys":"cmd+??"}}]}"#, path: "shapes[0].action.keys")
        assertError(#"{"shapes":[{"name":"z","action":{"type":"open","target":"Calculator"}}]}"#, path: "shapes[0].action.target")
        assertError(#"{"shapes":[{"name":"z","action":{"type":"shell","command":" "}}]}"#, path: "shapes[0].action.command")
        assertError("[]", path: "")
    }

    func testShapeErrors() {
        let a = #""action":{"type":"missionControl"}"#
        assertError(#"{"shapes":[{"name":"star",\#(a)}]}"#, path: "shapes[0].points")
        assertError(#"{"shapes":[{"name":"z",\#(a)},{"name":"z",\#(a)}]}"#, path: "shapes[1].name")
        assertError(#"{"shapes":[{"name":"q","points":[[0,0],[2,0],[1,1]],\#(a)}]}"#, path: "shapes[0].points[1]")
        assertError(#"{"shapes":[{"name":"q","points":[[0,0],[1],[1,1]],\#(a)}]}"#, path: "shapes[0].points[1]")
        // A straight line could never be recognized, so it is refused up front.
        assertError(#"{"shapes":[{"name":"q","points":[[0,0],[0.5,0.5],[1,1]],\#(a)}]}"#, path: "shapes[0].points")
    }

    func testSyntaxErrorHasLine() {
        XCTAssertThrowsError(try load("{\n  \"hud\": true,\n  oops\n}")) { e in
            XCTAssertTrue("\(e)".contains("3"), "\(e)")
        }
    }
}
