import Foundation

struct SonyPTPObjectInfo: Sendable, Equatable {
    let objectFormat: UInt16
    let compressedSize: UInt32
    let fileName: String
}

enum SonyPTP {
    // Opcodes
    static let opGetObjectInfo: UInt16 = 0x1008
    static let opGetObject: UInt16 = 0x1009
    static let opSDIOConnect: UInt16 = 0x9201
    static let opSDIOGetExtDeviceInfo: UInt16 = 0x9202

    // Events
    static let eventSonyObjectAdded: UInt16 = 0xC201
    static let eventStandardObjectAdded: UInt16 = 0x4002

    // Responses
    static let responseOK: UInt16 = 0x2001

    // Container Types (ISO 15740)
    static let containerCommand: UInt16 = 0x0001
    static let containerData: UInt16 = 0x0002
    static let containerResponse: UInt16 = 0x0003
    static let containerEvent: UInt16 = 0x0004

    // Pemegang objek RAM Sony PC Remote
    static let inMemoryObjectHandle: UInt32 = 0xFFFF_C001

    /// Bina paket arahan PTP (Little-Endian).
    static func buildCommand(opcode: UInt16, transactionID: UInt32, params: [UInt32] = []) -> Data {
        let totalLength = UInt32(12 + (params.count * 4))
        var data = Data(capacity: Int(totalLength))
        data.appendLittleEndian(totalLength)
        data.appendLittleEndian(containerCommand)
        data.appendLittleEndian(opcode)
        data.appendLittleEndian(transactionID)
        for param in params {
            data.appendLittleEndian(param)
        }
        return data
    }

    /// Semak kod jawapan PTP (0x2001 = OK).
    static func isResponseOK(_ responseData: Data?) -> Bool {
        guard let responseData, !responseData.isEmpty else {
            return true
        }
        if responseData.count >= 8 {
            let code = responseData.readUInt16LE(at: 6)
            return code == responseOK
        }
        if responseData.count >= 2 {
            return responseData.readUInt16LE(at: 0) == responseOK
        }
        return false
    }

    /// Buang pengepala bekas PTP 12 bait jika ada pada data masuk.
    static func stripContainerHeaderIfPresent(_ data: Data, expectedOpcode: UInt16) -> Data {
        guard data.count >= 12 else { return data }
        let length = data.readUInt32LE(at: 0)
        let type = data.readUInt16LE(at: 4)
        let code = data.readUInt16LE(at: 6)

        if type == containerData && (code == expectedOpcode || length == UInt32(data.count)) {
            return Data(data.dropFirst(12))
        }
        return data
    }

    /// Ekstrak kod acara PTP daripada paket didReceivePTPEvent.
    static func parseEventCode(_ eventData: Data) -> UInt16? {
        if eventData.count >= 8 {
            let type = eventData.readUInt16LE(at: 4)
            let code = eventData.readUInt16LE(at: 6)
            if type == containerEvent || code == eventSonyObjectAdded || code == eventStandardObjectAdded {
                return code
            }
        }
        if eventData.count >= 2 {
            return eventData.readUInt16LE(at: 0)
        }
        return nil
    }

    /// Huraikan dataset PTP ObjectInfo (nama fail UTF-16LE bermula pada ofset 52).
    static func parseObjectInfo(_ rawData: Data) -> SonyPTPObjectInfo? {
        let payload = stripContainerHeaderIfPresent(rawData, expectedOpcode: opGetObjectInfo)
        guard payload.count > 52 else { return nil }

        let objectFormat = payload.readUInt16LE(at: 4)
        let compressedSize = payload.readUInt32LE(at: 8)
        let charCount = Int(payload[payload.startIndex + 52])

        guard charCount > 0 else {
            return nil
        }

        let byteOffset = 53
        let maxAvailableBytes = payload.count - byteOffset
        let utf16ByteLength = min(charCount * 2, maxAvailableBytes)
        guard utf16ByteLength >= 2 else { return nil }

        let stringSlice = payload.subdata(in: (payload.startIndex + byteOffset)..<(payload.startIndex + byteOffset + utf16ByteLength))
        guard let decoded = String(data: stringSlice, encoding: .utf16LittleEndian) else {
            return nil
        }

        let cleanName = decoded.trimmingCharacters(in: CharacterSet(charactersIn: "\0").union(.whitespacesAndNewlines))
        guard !cleanName.isEmpty else { return nil }

        return SonyPTPObjectInfo(
            objectFormat: objectFormat,
            compressedSize: compressedSize,
            fileName: cleanName
        )
    }
}

private extension Data {
    mutating func appendLittleEndian(_ value: UInt16) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }

    mutating func appendLittleEndian(_ value: UInt32) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }

    func readUInt16LE(at offset: Int) -> UInt16 {
        let idx = startIndex + offset
        return UInt16(self[idx]) | (UInt16(self[idx + 1]) << 8)
    }

    func readUInt32LE(at offset: Int) -> UInt32 {
        let idx = startIndex + offset
        let b0 = UInt32(self[idx])
        let b1 = UInt32(self[idx + 1]) << 8
        let b2 = UInt32(self[idx + 2]) << 16
        let b3 = UInt32(self[idx + 3]) << 24
        return b0 | b1 | b2 | b3
    }
}
