import Foundation
import UIKit

/// The app's Documents folder: everything a check produces is written there and copied to the Mac afterwards.
enum AppFiles {
    static let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]

    /// File-name friendly time stamp, unique to the millisecond.
    static func stamp(_ date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        return formatter.string(from: date)
    }

    /// For example "iPhone16,2 iOS 27.2.1".
    @MainActor static let deviceDescription: String = {
        var info = utsname()
        uname(&info)
        let machine = withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return "\(machine) \(UIDevice.current.systemName) \(UIDevice.current.systemVersion)"
    }()

    /// The device with the build configuration and whether a debugger slows the app down.
    @MainActor static let buildDescription: String = {
        #if DEBUG
        let configuration = "Debug"
        #else
        let configuration = "Release"
        #endif
        return "\(deviceDescription) \(configuration)\(isDebuggerAttached ? " debugger" : "")"
    }()

    /// Apple Technical Q&A QA1361: the kernel marks a process that is being debugged.
    private static var isDebuggerAttached: Bool {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var name = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        return sysctl(&name, UInt32(name.count), &info, &size, nil, 0) == 0 && info.kp_proc.p_flag & P_TRACED != 0
    }
}

/// Appends lines to one file on a serial queue, so that the main thread does no file I/O.
final class LineWriter: @unchecked Sendable {
    let url: URL
    private let queue = DispatchQueue(label: "LifeSize4DAR.lineWriter", qos: .utility)
    private var handle: FileHandle?     // queue only

    init(name: String) {
        url = AppFiles.documents.appendingPathComponent(name)
        queue.async { [self] in
            FileManager.default.createFile(atPath: url.path, contents: nil)
            handle = try? FileHandle(forWritingTo: url)
        }
    }

    func write(_ line: String) {
        queue.async { [self] in try? handle?.write(contentsOf: Data((line + "\n").utf8)) }
    }

    func close() {
        queue.async { [self] in
            try? handle?.close()
            handle = nil
        }
    }
}

/// Text log in Documents (`log-<launch time>.txt`) and on the Xcode console.
enum AppLog {
    private static let writer = LineWriter(name: "log-\(AppFiles.stamp()).txt")

    static func write(_ message: String) {
        let line = "\(AppFiles.stamp()) \(message)"
        print(line)
        writer.write(line)
    }
}
