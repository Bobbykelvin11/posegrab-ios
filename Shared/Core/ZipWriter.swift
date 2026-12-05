import Foundation

/// Minimal ZIP writer (store method, no compression: photos are already compressed).
public enum ZipWriter {
    public static func write(files: [(name: String, url: URL)], to dest: URL) throws {
        try? FileManager.default.removeItem(at: dest)
        FileManager.default.createFile(atPath: dest.path, contents: nil)
        let h = try FileHandle(forWritingTo: dest)
        defer { try? h.close() }

        struct Entry { var name: [UInt8]; var crc: UInt32; var size: UInt32; var offset: UInt32 }
        var entries: [Entry] = []
        var offset: UInt64 = 0
        let (dosTime, dosDate) = dosStamp(Date())

        for f in files {
            let data = try Data(contentsOf: f.url)
            let name = Array(f.name.utf8)
            let crc = crc32([UInt8](data))
            var header: [UInt8] = []
            header += le32(0x04034b50)
            header += le16(20) + le16(0x0800) + le16(0)
            header += le16(dosTime) + le16(dosDate)
            header += le32(crc) + le32(UInt32(data.count)) + le32(UInt32(data.count))
            header += le16(UInt16(name.count)) + le16(0)
            header += name
            try h.write(contentsOf: Data(header))
            try h.write(contentsOf: data)
            entries.append(Entry(name: name, crc: crc, size: UInt32(data.count), offset: UInt32(offset)))
            offset += UInt64(header.count) + UInt64(data.count)
        }

        let cdStart = offset
        var cd: [UInt8] = []
        for e in entries {
            cd += le32(0x02014b50)
            cd += le16(20) + le16(20) + le16(0x0800) + le16(0)
            cd += le16(dosTime) + le16(dosDate)
            cd += le32(e.crc) + le32(e.size) + le32(e.size)
            cd += le16(UInt16(e.name.count)) + le16(0) + le16(0)
            cd += le16(0) + le16(0) + le32(0)
            cd += le32(e.offset)
            cd += e.name
        }
        var end: [UInt8] = []
        end += le32(0x06054b50)
        end += le16(0) + le16(0)
        end += le16(UInt16(entries.count)) + le16(UInt16(entries.count))
        end += le32(UInt32(cd.count)) + le32(UInt32(cdStart))
        end += le16(0)
        try h.write(contentsOf: Data(cd + end))
    }

    static func le16(_ v: UInt16) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8)] }
    static func le32(_ v: UInt32) -> [UInt8] { [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8(v >> 24)] }

    static func dosStamp(_ d: Date) -> (UInt16, UInt16) {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute, .second], from: d)
        let year = max(1980, c.year ?? 1980) - 1980
        let hour = c.hour ?? 0, minute = c.minute ?? 0, second = (c.second ?? 0) / 2
        let month = c.month ?? 1, day = c.day ?? 1
        let timeValue: Int = (hour << 11) | (minute << 5) | second
        let dateValue: Int = (year << 9) | (month << 5) | day
        let time = UInt16(timeValue)
        let date = UInt16(dateValue)
        return (time, date)
    }

    static let table: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
        return c
    }

    public static func crc32(_ bytes: [UInt8]) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for b in bytes { crc = table[Int((crc ^ UInt32(b)) & 0xFF)] ^ (crc >> 8) }
        return crc ^ 0xFFFFFFFF
    }
}
