import Foundation

/// Unpacks a downloaded `.tar.bz2` voice pack in one streaming pass
/// (bzip2 via the system libbz2, then a small tar reader), so the
/// uncompressed tar never has to sit on disk or in memory.
enum VoicePackArchive {
    enum Failure: Error, LocalizedError {
        case bzip2(Int32), truncated, badPath(String)
        var errorDescription: String? {
            switch self {
            case .bzip2(let code): return "the download was damaged (bzip2 error \(code))"
            case .truncated: return "the download was cut short"
            case .badPath(let p): return "unexpected file in the voice pack: \(p)"
            }
        }
    }

    static func extract(tarBz2 src: URL, to dest: URL) throws {
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        let tar = TarReader(dest: dest)
        try bunzip(src) { try tar.feed($0) }
        try tar.finish()
    }

    private static func bunzip(_ src: URL, sink: (Data) throws -> Void) throws {
        let input = try FileHandle(forReadingFrom: src)
        defer { try? input.close() }
        let outCap = 1 << 20
        var out = [UInt8](repeating: 0, count: outCap)
        var strm = bz_stream()
        var rc = BZ2_bzDecompressInit(&strm, 0, 0)
        guard rc == BZ_OK else { throw Failure.bzip2(rc) }
        defer { BZ2_bzDecompressEnd(&strm) }
        var streamEnded = false

        while true {
            let chunk = try input.read(upToCount: 1 << 20) ?? Data()
            if chunk.isEmpty {
                if streamEnded { return }
                throw Failure.truncated
            }
            try chunk.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                strm.next_in = UnsafeMutablePointer(mutating: raw.bindMemory(to: CChar.self).baseAddress!)
                strm.avail_in = UInt32(raw.count)
                while true {
                    if streamEnded {
                        // Some tools write several bzip2 streams back to back: start the next one.
                        let pending = strm.avail_in, next = strm.next_in
                        BZ2_bzDecompressEnd(&strm)
                        strm = bz_stream()
                        rc = BZ2_bzDecompressInit(&strm, 0, 0)
                        guard rc == BZ_OK else { throw Failure.bzip2(rc) }
                        strm.next_in = next
                        strm.avail_in = pending
                        streamEnded = false
                    }
                    rc = out.withUnsafeMutableBytes { ob -> Int32 in
                        strm.next_out = ob.bindMemory(to: CChar.self).baseAddress
                        strm.avail_out = UInt32(outCap)
                        return BZ2_bzDecompress(&strm)
                    }
                    let produced = outCap - Int(strm.avail_out)
                    if produced > 0 { try sink(Data(out[0..<produced])) }
                    if rc == BZ_STREAM_END {
                        streamEnded = true
                        if strm.avail_in == 0 { break }
                        continue
                    }
                    guard rc == BZ_OK else { throw Failure.bzip2(rc) }
                    if strm.avail_in == 0 && strm.avail_out != 0 { break }  // needs more input
                }
            }
        }
    }
}

/// Streaming reader for the ustar/pax/GNU tar files the sherpa-onnx voice packs use.
/// Only regular files and folders are written; anything else is skipped.
private final class TarReader {
    private let dest: URL
    private var buf: [UInt8] = []
    private var pos = 0
    private var remaining = 0      // body bytes left in the current entry
    private var padding = 0        // zero bytes after the body, up to a 512-byte boundary
    private var out: FileHandle?
    private var meta: Data?        // body of a pax ('x') or GNU long-name ('L') entry
    private var metaType: UInt8 = 0
    private var longName: String?
    private var ended = false

    init(dest: URL) { self.dest = dest }

    func feed(_ data: Data) throws {
        buf.append(contentsOf: data)
        while true {
            let avail = buf.count - pos
            if remaining > 0 {
                let n = min(remaining, avail)
                if n == 0 { break }
                let slice = Data(buf[pos..<pos + n])
                if let out { try out.write(contentsOf: slice) } else if meta != nil { meta!.append(slice) }
                pos += n
                remaining -= n
                if remaining == 0 { try endEntry() }
                continue
            }
            if padding > 0 {
                let n = min(padding, avail)
                if n == 0 { break }
                pos += n
                padding -= n
                continue
            }
            if ended || avail < 512 { break }
            let header = Array(buf[pos..<pos + 512])
            pos += 512
            if header.allSatisfy({ $0 == 0 }) { ended = true; break }
            try beginEntry(header)
        }
        if pos > 4 << 20 || pos == buf.count {   // drop consumed bytes now and then
            buf.removeFirst(pos)
            pos = 0
        }
    }

    func finish() throws {
        try endEntry()
    }

    private func beginEntry(_ h: [UInt8]) throws {
        let size = Self.number(h[124..<136])
        let type = h[156]
        var name = Self.string(h[0..<100])
        if Self.string(h[257..<262]) == "ustar" {
            let prefix = Self.string(h[345..<500])
            if !prefix.isEmpty { name = prefix + "/" + name }
        }
        if let long = longName { name = long; longName = nil }
        remaining = size
        padding = (512 - size % 512) % 512

        switch type {
        case UInt8(ascii: "0"), 0, UInt8(ascii: "7"):
            let url = try safeURL(name)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: url.path, contents: nil)
            out = try FileHandle(forWritingTo: url)
        case UInt8(ascii: "5"):
            try FileManager.default.createDirectory(at: try safeURL(name), withIntermediateDirectories: true)
        case UInt8(ascii: "x"), UInt8(ascii: "L"):
            meta = Data()
            metaType = type
        default:
            break  // links, global pax headers, etc.: skip the body
        }
        if remaining == 0 { try endEntry() }
    }

    private func endEntry() throws {
        if let out { try out.close(); self.out = nil }
        if let meta {
            if metaType == UInt8(ascii: "L") {
                longName = String(decoding: meta, as: UTF8.self).trimmingCharacters(in: CharacterSet(charactersIn: "\0"))
            } else {
                // pax records: "<len> key=value\n"
                for line in String(decoding: meta, as: UTF8.self).split(separator: "\n") {
                    guard let sp = line.firstIndex(of: " ") else { continue }
                    let kv = line[line.index(after: sp)...]
                    if kv.hasPrefix("path=") { longName = String(kv.dropFirst(5)) }
                }
            }
            self.meta = nil
        }
    }

    private func safeURL(_ name: String) throws -> URL {
        let parts = name.split(separator: "/").filter { $0 != "." && !$0.isEmpty }
        guard !name.hasPrefix("/"), !parts.isEmpty, !parts.contains("..") else { throw VoicePackArchive.Failure.badPath(name) }
        return parts.reduce(dest) { $0.appendingPathComponent(String($1)) }
    }

    private static func string(_ bytes: ArraySlice<UInt8>) -> String {
        String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }

    private static func number(_ bytes: ArraySlice<UInt8>) -> Int {
        if let first = bytes.first, first & 0x80 != 0 {   // GNU base-256 for big files
            return bytes.dropFirst().reduce(Int(first & 0x7f)) { $0 << 8 | Int($1) }
        }
        let s = string(bytes).trimmingCharacters(in: .whitespaces)
        return Int(s, radix: 8) ?? 0
    }
}
