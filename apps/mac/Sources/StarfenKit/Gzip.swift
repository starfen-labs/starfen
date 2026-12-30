import Foundation

/// Opens what a server packed for the way here, as RFC 1952 has it.
enum Gzip {
    static func open(_ data: Data) throws -> Data {
        let bytes = [UInt8](data)
        // A head of ten bytes, then what the head says is there, the packed words, and eight bytes on what they come to.
        guard bytes.count >= 18, bytes[0] == 0x1F, bytes[1] == 0x8B, bytes[2] == 8 else { throw WireError.notHTTP("a body that isn’t gzip") }
        let flags = bytes[3]
        var start = 10
        if flags & 0x04 != 0 { start += 2 + Int(bytes[10]) + Int(bytes[11]) << 8 }
        for flag in [0x08, 0x10] as [UInt8] where flags & flag != 0 {
            // The name it had, and what is said about it, each up to a zero.
            guard start < bytes.count, let end = bytes[start...].firstIndex(of: 0) else { throw WireError.cutOff }
            start = end + 1
        }
        if flags & 0x02 != 0 { start += 2 }
        guard start <= bytes.count - 8 else { throw WireError.cutOff }
        let size = bytes.suffix(4).reversed().reduce(0) { $0 << 8 | Int($1) }
        guard size > 0 else { return Data() }
        let packed = Data(bytes[start..<(bytes.count - 8)]) as NSData
        guard let whole = try? packed.decompressed(using: .zlib) as Data, whole.count & 0xFFFF_FFFF == size else { throw WireError.cutOff }
        return whole
    }
}

extension WireResponse {
    /// The answer with its body as it was before it was packed.
    func opened() throws -> WireResponse {
        guard headers["content-encoding"]?.lowercased() == "gzip" else { return self }
        var whole = self
        whole.body = try Gzip.open(body)
        whole.headers["content-encoding"] = nil
        whole.headers["content-length"] = "\(whole.body.count)"
        return whole
    }
}
