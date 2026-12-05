import Foundation

extension RegistrationCSV {
    private static let fileLock = NSLock()
    private static let lineFeed: UInt8 = 0x0A
    private static let carriageReturn: UInt8 = 0x0D
    private static let fileName = "registration.csv"
    private static let alternateFilePrefix = "registration-"

    /// Appends to the current CSV schema and returns the file used. An incompatible file is left intact.
    public static func append(_ record: RegistrationRecord, in directory: URL, at now: Date = Date()) throws -> URL {
        try fileLock.withLock {
            let defaultURL = directory.appendingPathComponent(fileName)
            let files = FileManager.default
            let encodedRow = row(record) + "\n"

            if !files.fileExists(atPath: defaultURL.path) {
                try writeNewFile(at: defaultURL, row: encodedRow)
                return defaultURL
            }
            if try hasCurrentHeader(at: defaultURL) {
                try appendRow(encodedRow, to: defaultURL)
                return defaultURL
            }

            let alternatives = try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                .filter { $0.lastPathComponent.hasPrefix(alternateFilePrefix) && $0.pathExtension == "csv" }
                .sorted { $0.lastPathComponent > $1.lastPathComponent }
            if let compatibleURL = alternatives.first(where: { (try? hasCurrentHeader(at: $0)) == true }) {
                try appendRow(encodedRow, to: compatibleURL)
                return compatibleURL
            }

            let stamp = ISO8601DateFormatter.string(from: now, timeZone: .gmt,
                                                     formatOptions: [.withInternetDateTime, .withFractionalSeconds])
                .replacingOccurrences(of: ":", with: "")
            let stem = alternateFilePrefix + stamp
            var url = directory.appendingPathComponent(stem + ".csv")
            var suffix = 1
            while files.fileExists(atPath: url.path) {
                url = directory.appendingPathComponent("\(stem)-\(suffix).csv")
                suffix += 1
            }
            try writeNewFile(at: url, row: encodedRow)
            return url
        }
    }

    private static func hasCurrentHeader(at url: URL) throws -> Bool {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let expected = Data(header.utf8)
        let prefix = try handle.read(upToCount: expected.count + 2) ?? Data()
        let line = prefix.prefix { $0 != lineFeed }
        return (line.last == carriageReturn ? line.dropLast() : line).elementsEqual(expected)
    }

    private static func writeNewFile(at url: URL, row: String) throws {
        try Data((header + "\n" + row).utf8).write(to: url, options: .atomic)
    }

    private static func appendRow(_ row: String, to url: URL) throws {
        let handle = try FileHandle(forUpdating: url)
        defer { try? handle.close() }
        let end = try handle.seekToEnd()
        var bytes = Data()
        if end > 0 {
            try handle.seek(toOffset: end - 1)
            if try handle.read(upToCount: 1)?.first != lineFeed {
                bytes.append(lineFeed)
            }
        }
        bytes.append(contentsOf: row.utf8)
        try handle.write(contentsOf: bytes)
    }
}
