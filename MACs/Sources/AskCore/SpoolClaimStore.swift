import Foundation

public struct ClaimedSpoolRecord {
    public let url: URL
    public let record: SpoolRecord
}

/// 훅 파일 하나씩 같은 디렉터리에서 원자적으로 점유한다.
public enum SpoolClaimStore {
    public static let recoveryDelay: TimeInterval = 120

    public static func claim(in directory: URL, now: Date = Date(), excluding: Set<URL> = []) -> [ClaimedSpoolRecord] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil)) ?? []
        return files
            .filter { !excluding.contains($0) && ($0.pathExtension == "json" || recoverable($0, now: now)) }
            .compactMap { url in
                let base = url.pathExtension == "json" ? url : url.deletingPathExtension()
                let claimed = base.appendingPathExtension(
                    "claim-\(Int(now.timeIntervalSince1970))-\(UUID().uuidString)")
                guard (try? FileManager.default.moveItem(at: url, to: claimed)) != nil
                else { return nil }
                guard let data = try? Data(contentsOf: claimed) else { return nil }
                guard let record = Spool.record(from: data) else {
                    try? FileManager.default.moveItem(
                        at: claimed, to: base.appendingPathExtension("invalid"))
                    return nil
                }
                return ClaimedSpoolRecord(url: claimed, record: record)
            }
    }

    public static func finish(_ claimed: [ClaimedSpoolRecord]) {
        for item in claimed { try? FileManager.default.removeItem(at: item.url) }
    }

    private static func recoverable(_ url: URL, now: Date) -> Bool {
        let suffix = url.pathExtension
        if suffix == "claimed" { return true }
        let pieces = suffix.split(separator: "-")
        guard suffix.hasPrefix("claim-"), pieces.count >= 3,
              let claimedAt = TimeInterval(pieces[1]),
              now.timeIntervalSince1970 - claimedAt >= recoveryDelay
        else { return false }
        return true
    }
}
