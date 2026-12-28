import Foundation

/// config.json: created once, never overwritten, re-read whenever it changes on disk.
public final class ConfigFile {
    public let url: URL
    private var seen: [AnyHashable?]?
    private var creationError: String?
    private var hasLoaded = false

    public init(url: URL) { self.url = url }

    /// A failure is reported by `loadIfChanged` until the file can be read.
    public func createIfMissing() {
        guard !FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(Config.defaultJSON.utf8).write(to: url, options: .withoutOverwriting)
        } catch { creationError = "설정 파일을 만들 수 없습니다: \(error.localizedDescription)" }
    }

    /// nil when the file has not changed since the last call. Unreadable files are retried every time.
    public func loadIfChanged() -> Result<Config, ConfigError>? {
        // Taken before reading, so a write during the read is picked up next time.
        let a = try? FileManager.default.attributesOfItem(atPath: url.resolvingSymlinksInPath().path)
        let stamp: [AnyHashable?] = [a?[.modificationDate] as? Date, a?[.size] as? Int, a?[.systemFileNumber] as? Int]
        guard stamp != seen else { return nil }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            seen = nil
            return failure("", creationError ?? "읽을 수 없습니다: \(error.localizedDescription)")
        }
        seen = stamp
        creationError = nil
        do {
            let config = try Config.load(data)
            hasLoaded = true
            return .success(config)
        } catch {
            let e = error as? ConfigError
            return failure(e?.path ?? "", e?.reason ?? error.localizedDescription)
        }
    }

    private func failure(_ path: String, _ reason: String) -> Result<Config, ConfigError> {
        .failure(ConfigError(path: path, reason: reason + (hasLoaded ? "" : " (기본값 사용 중)")))
    }
}
