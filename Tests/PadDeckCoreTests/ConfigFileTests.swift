import XCTest
@testable import PadDeckCore

final class ConfigFileTests: XCTestCase {
    private let fm = FileManager.default
    // Inside the package's build folder, so tests write nowhere else.
    private let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent(".build/test-files/\(UUID().uuidString)")
    private var url: URL { dir.appendingPathComponent("sub/config.json") }

    override func setUpWithError() throws { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
    override func tearDownWithError() throws { try fm.removeItem(at: dir) }

    private func write(_ s: String, to u: URL) throws { try Data(s.utf8).write(to: u) }
    private func message(_ r: Result<Config, ConfigError>?) -> String {
        if case .failure(let e)? = r { return e.description }
        return ""
    }

    func testCreatesOnceAndNeverOverwrites() throws {
        let f = ConfigFile(url: url)
        f.createIfMissing()
        XCTAssertEqual(try f.loadIfChanged()?.get(), .default)
        XCTAssertNil(f.loadIfChanged())
        try write(#"{"hud":false}"#, to: url)
        f.createIfMissing()
        XCTAssertEqual(try f.loadIfChanged()?.get().hud, false)
    }

    func testFollowsSymlink() throws {
        let real = dir.appendingPathComponent("real.json"), link = dir.appendingPathComponent("link.json")
        try write(#"{"hud":true}"#, to: real)
        try fm.createSymbolicLink(at: link, withDestinationURL: real)
        let f = ConfigFile(url: link)
        XCTAssertEqual(try f.loadIfChanged()?.get().hud, true)
        try write(#"{"hud":false}"#, to: real)
        XCTAssertEqual(try f.loadIfChanged()?.get().hud, false)
    }

    func testCreationErrorIsKeptUntilTheFileLoads() throws {
        try write("", to: dir.appendingPathComponent("sub"))     // a file where the folder should be
        let f = ConfigFile(url: url)
        f.createIfMissing()
        for _ in 0..<2 { XCTAssertTrue(message(f.loadIfChanged()).contains("만들 수 없습니다")) }
        try fm.removeItem(at: dir.appendingPathComponent("sub"))
        try fm.createDirectory(at: dir.appendingPathComponent("sub"), withIntermediateDirectories: true)
        try write("{}", to: url)
        XCTAssertEqual(try f.loadIfChanged()?.get(), .default)
    }

    func testRetriesAfterReadFailure() throws {
        let u = dir.appendingPathComponent("c.json")
        try write("{}", to: u)
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: u.path)
        let f = ConfigFile(url: u)
        XCTAssertTrue(message(f.loadIfChanged()).contains("읽을 수 없습니다"))
        // chmod changes neither date nor size, so only a retry can notice it
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: u.path)
        XCTAssertNoThrow(try XCTUnwrap(f.loadIfChanged()).get())
    }

    func testSaysWhenDefaultsAreInUse() throws {
        let u = dir.appendingPathComponent("c.json")
        try write("{", to: u)
        let f = ConfigFile(url: u)
        XCTAssertTrue(message(f.loadIfChanged()).contains("기본값 사용 중"))
        XCTAssertNil(f.loadIfChanged(), "a syntax error is reported once per change")
        try write("{}", to: u); _ = f.loadIfChanged()
        try write(#"{"hud":1}"#, to: u)
        let m = message(f.loadIfChanged())
        XCTAssertTrue(m.hasPrefix("hud: "), m)
        XCTAssertFalse(m.contains("기본값 사용 중"))
    }
}
