import Foundation

/// 仅在设置 ST_LOG=1 时写日志，正常使用不产生任何文件。
enum STLog {
    static let enabled = ProcessInfo.processInfo.environment["ST_LOG"] != nil
    private static let queue = DispatchQueue(label: "com.merryhong.screentranslator.log")
    private static let path = "/tmp/screen-translator.log"

    static func log(_ message: String) {
        guard enabled else { return }
        let stamp = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
        queue.async {
            let line = "[\(stamp)] \(message)\n"
            if let data = line.data(using: .utf8) {
                if FileManager.default.fileExists(atPath: path), let handle = FileHandle(forWritingAtPath: path) {
                    handle.seekToEndOfFile()
                    handle.write(data)
                    try? handle.close()
                } else {
                    try? data.write(to: URL(fileURLWithPath: path))
                }
            }
        }
    }
}

enum STDump {
    static let enabled = ProcessInfo.processInfo.environment["ST_DUMP"] != nil
}
