import Foundation
import IOKit

/// Minimal read-only AppleSMC client (used for battery temperature, which
/// newer macOS no longer publishes in the AppleSmartBattery registry entry).
final class SMC {
    static let shared = SMC()

    private struct Version { var major: UInt8 = 0, minor: UInt8 = 0, build: UInt8 = 0, reserved: UInt8 = 0; var release: UInt16 = 0 }
    private struct PLimit { var version: UInt16 = 0, length: UInt16 = 0; var cpu: UInt32 = 0, gpu: UInt32 = 0, mem: UInt32 = 0 }
    private struct KeyInfo { var dataSize: UInt32 = 0, dataType: UInt32 = 0; var attributes: UInt8 = 0 }
    private struct Param {
        var key: UInt32 = 0
        var vers = Version()
        var pLimit = PLimit()
        var keyInfo = KeyInfo()
        var padding: UInt16 = 0
        var result: UInt8 = 0, status: UInt8 = 0, data8: UInt8 = 0
        var data32: UInt32 = 0
        var bytes: (UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                    UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                    UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                    UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8) =
            (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
    }

    private var conn: io_connect_t = 0
    private var infoCache: [UInt32: KeyInfo] = [:]

    private init() {
        guard MemoryLayout<Param>.size == 80 else { return }
        let svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard svc != 0 else { return }
        IOServiceOpen(svc, mach_task_self_, 0, &conn)
        IOObjectRelease(svc)
    }

    private static func fourCC(_ s: String) -> UInt32 { s.utf8.reduce(0) { $0 << 8 | UInt32($1) } }

    private func call(_ input: inout Param) -> Param? {
        var output = Param()
        var outSize = MemoryLayout<Param>.stride
        let r = IOConnectCallStructMethod(conn, 2, &input, MemoryLayout<Param>.stride, &output, &outSize)
        return r == KERN_SUCCESS && output.result == 0 ? output : nil
    }

    /// Reads a numeric SMC key (supports `flt ` and `sp78`). Returns nil if missing.
    func read(_ key: String) -> Double? {
        guard conn != 0 else { return nil }
        let k = Self.fourCC(key)
        var info = infoCache[k]
        if info == nil {
            var p = Param(); p.key = k; p.data8 = 9
            guard let o = call(&p) else { return nil }
            info = o.keyInfo; infoCache[k] = info
        }
        guard let info else { return nil }
        var p = Param(); p.key = k; p.keyInfo.dataSize = info.dataSize; p.data8 = 5
        guard let o = call(&p) else { return nil }
        let b = o.bytes
        switch info.dataType {
        case Self.fourCC("flt "):
            let bits = UInt32(b.0) | UInt32(b.1) << 8 | UInt32(b.2) << 16 | UInt32(b.3) << 24
            return Double(Float(bitPattern: bits))
        case Self.fourCC("sp78"):
            return Double(Int16(bitPattern: UInt16(b.0) << 8 | UInt16(b.1))) / 256
        default:
            return nil
        }
    }

    /// Battery temperature in °C (first sensor that reports a sane value).
    func batteryTemperature() -> Double? {
        for key in ["TB0T", "TB1T", "TB2T"] {
            if let v = read(key), v > 0, v < 100 { return v }
        }
        return nil
    }
}
