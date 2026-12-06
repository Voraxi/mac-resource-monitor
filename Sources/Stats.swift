import Foundation
import IOKit
import CoreWLAN
import Darwin

// MARK: - Models

struct CPUStats {
    var total = 0.0, user = 0.0, system = 0.0
    var cores: [Double] = []
    var eCores = 0, pCores = 0
    var load: [Double] = [0, 0, 0]
}

struct MemoryStats {
    var total: Double = Double(ProcessInfo.processInfo.physicalMemory)
    var app = 0.0, wired = 0.0, compressed = 0.0, cached = 0.0
    var swapUsed = 0.0, swapTotal = 0.0
    var pressureLevel = 1 // 1 normal, 2 warn, 4 critical
    var used: Double { app + wired + compressed }
    var free: Double { max(0, total - used - cached) }
    var usedFraction: Double { total > 0 ? used / total : 0 }
}

struct BatteryStats {
    var present = false
    var percent = 0
    var isCharging = false
    var externalConnected = false
    var fullyCharged = false
    var minutesRemaining: Int?          // to empty or to full
    var cycleCount = 0
    var designCapacity = 0              // mAh
    var nominalCapacity = 0             // mAh (what macOS calls "maximum capacity")
    var fullChargeCapacity = 0          // mAh
    var currentCapacity = 0             // mAh
    var temperature = 0.0               // °C
    var voltage = 0.0                   // V
    var amperage = 0.0                  // A (negative = discharging)
    var cellVoltages: [Double] = []     // V
    var adapterWatts = 0
    var adapterVoltage = 0.0            // V
    var adapterCurrent = 0.0            // A
    var adapterName = ""
    var systemPowerIn = 0.0             // W (from adapter)
    var systemLoad = 0.0                // W (whole machine)
    var notChargingReason = 0
    var serial = ""
    var deviceName = ""

    var health: Double { designCapacity > 0 ? Double(nominalCapacity) / Double(designCapacity) : 0 }
    var batteryPower: Double { voltage * amperage } // W, negative = draining
    var stateText: String {
        if !present { return "No battery" }
        if fullyCharged { return "Fully charged" }
        if externalConnected && amperage < -0.05 { return "Plugged in · draining (charger too weak)" }
        if isCharging { return "Charging" }
        if externalConnected { return "Plugged in · not charging" }
        return "On battery"
    }
}

struct WiFiStats {
    var interface = ""
    var ssid: String?
    var rssi = 0, noise = 0
    var txRate = 0.0
    var channel = 0
    var band = ""
    var phyMode = ""
    var ip = ""
    var connected = false
    var snr: Int { rssi - noise }
    /// 0…1 signal quality from RSSI
    var quality: Double { connected ? min(1, max(0, Double(rssi + 90) / 60)) : 0 }
}

struct NetStats {
    var down = 0.0, up = 0.0          // bytes/s
    var totalDown = 0.0, totalUp = 0.0 // since boot
    var wifi = WiFiStats()
}

struct DiskStats {
    var total = 0.0, free = 0.0
    var read = 0.0, write = 0.0 // bytes/s
    var usedFraction: Double { total > 0 ? (total - free) / total : 0 }
}

// MARK: - IOKit helpers

func ioProperty(_ svc: io_object_t, _ key: String) -> Any? {
    IORegistryEntryCreateCFProperty(svc, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
}

func forEachService(_ cls: String, _ body: (io_object_t) -> Void) {
    var it: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(cls), &it) == KERN_SUCCESS else { return }
    defer { IOObjectRelease(it) }
    var s = IOIteratorNext(it)
    while s != 0 {
        body(s)
        IOObjectRelease(s)
        s = IOIteratorNext(it)
    }
}

private func num(_ any: Any?) -> Int64? { (any as? NSNumber)?.int64Value }

func sysctlInt(_ name: String) -> Int {
    var v: Int64 = 0
    var size = MemoryLayout<Int64>.size
    guard sysctlbyname(name, &v, &size, nil, 0) == 0 else { return 0 }
    return size == 4 ? Int(Int32(truncatingIfNeeded: v)) : Int(v)
}

// MARK: - Samplers

final class CPUSampler {
    private var prev: [[UInt32]] = []
    let eCores = sysctlInt("hw.perflevel1.logicalcpu")
    let pCores = sysctlInt("hw.perflevel0.logicalcpu")

    func sample() -> CPUStats {
        var n: natural_t = 0
        var info: processor_info_array_t?
        var cnt: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &n, &info, &cnt) == KERN_SUCCESS,
              let info else { return CPUStats() }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: info)),
                          vm_size_t(Int(cnt) * MemoryLayout<integer_t>.stride))
        }
        var cur: [[UInt32]] = []
        for i in 0..<Int(n) {
            let b = i * Int(CPU_STATE_MAX)
            cur.append([
                UInt32(bitPattern: info[b + Int(CPU_STATE_USER)]),
                UInt32(bitPattern: info[b + Int(CPU_STATE_SYSTEM)]),
                UInt32(bitPattern: info[b + Int(CPU_STATE_IDLE)]),
                UInt32(bitPattern: info[b + Int(CPU_STATE_NICE)]),
            ])
        }
        var s = CPUStats()
        s.eCores = eCores; s.pCores = pCores
        var loads = [Double](repeating: 0, count: 3)
        getloadavg(&loads, 3)
        s.load = loads
        guard prev.count == cur.count else { prev = cur; return s }
        var tu = 0.0, ts = 0.0, tt = 0.0
        for (c, p) in zip(cur, prev) {
            let u = Double(c[0] &- p[0]) + Double(c[3] &- p[3])
            let sy = Double(c[1] &- p[1])
            let id = Double(c[2] &- p[2])
            let t = u + sy + id
            s.cores.append(t > 0 ? (u + sy) / t : 0)
            tu += u; ts += sy; tt += t
        }
        prev = cur
        if tt > 0 { s.user = tu / tt; s.system = ts / tt; s.total = (tu + ts) / tt }
        return s
    }
}

func sampleMemory() -> MemoryStats {
    var m = MemoryStats()
    var stats = vm_statistics64()
    var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
    let r = withUnsafeMutablePointer(to: &stats) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
        }
    }
    if r == KERN_SUCCESS {
        let page = Double(vm_kernel_page_size)
        m.app = Double(Int64(stats.internal_page_count) - Int64(stats.purgeable_count)) * page
        m.wired = Double(stats.wire_count) * page
        m.compressed = Double(stats.compressor_page_count) * page
        m.cached = Double(stats.external_page_count + stats.purgeable_count) * page
    }
    var xsw = xsw_usage()
    var size = MemoryLayout<xsw_usage>.size
    if sysctlbyname("vm.swapusage", &xsw, &size, nil, 0) == 0 {
        m.swapUsed = Double(xsw.xsu_used); m.swapTotal = Double(xsw.xsu_total)
    }
    m.pressureLevel = max(1, sysctlInt("kern.memorystatus_vm_pressure_level"))
    return m
}

func sampleGPU() -> Double {
    var best = 0.0
    forEachService("IOAccelerator") { svc in
        if let perf = ioProperty(svc, "PerformanceStatistics") as? [String: Any],
           let u = num(perf["Device Utilization %"]) {
            best = max(best, Double(u) / 100)
        }
    }
    return best
}

func sampleBattery() -> BatteryStats {
    var b = BatteryStats()
    let svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
    guard svc != 0 else { return b }
    defer { IOObjectRelease(svc) }
    var props: Unmanaged<CFMutableDictionary>?
    guard IORegistryEntryCreateCFProperties(svc, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
          let d = props?.takeRetainedValue() as? [String: Any] else { return b }
    let bd = d["BatteryData"] as? [String: Any] ?? [:]
    func i(_ k: String) -> Int64? { num(d[k]) ?? num(bd[k]) }

    b.present = (d["BatteryInstalled"] as? Bool) ?? true
    b.percent = Int(i("CurrentCapacity") ?? 0)
    b.isCharging = (d["IsCharging"] as? Bool) ?? false
    b.externalConnected = (d["ExternalConnected"] as? Bool) ?? false
    b.fullyCharged = (d["FullyCharged"] as? Bool) ?? false
    b.cycleCount = Int(i("CycleCount") ?? 0)
    b.designCapacity = Int(i("DesignCapacity") ?? 0)
    b.nominalCapacity = Int(num(d["NominalChargeCapacity"]) ?? num(bd["NominalChargeCapacity"]) ?? num(d["AppleRawMaxCapacity"]) ?? 0)
    b.fullChargeCapacity = Int(num(bd["FullChargeCapacity"]) ?? num(d["AppleRawMaxCapacity"]) ?? 0)
    b.currentCapacity = Int(num(d["AppleRawCurrentCapacity"]) ?? num(bd["RemainingCapacity"]) ?? 0)
    b.temperature = Double(i("Temperature") ?? i("VirtualTemperature") ?? 0) / 100
    if b.temperature == 0 { b.temperature = SMC.shared.batteryTemperature() ?? 0 }
    b.voltage = Double(num(d["AppleRawBatteryVoltage"]) ?? i("Voltage") ?? 0) / 1000
    b.amperage = Double(num(d["InstantAmperage"]) ?? i("Amperage") ?? 0) / 1000
    b.cellVoltages = ((bd["CellVoltage"] as? [Any]) ?? []).compactMap { num($0) }.map { Double($0) / 1000 }
    b.serial = d["Serial"] as? String ?? ""
    b.deviceName = d["DeviceName"] as? String ?? ""

    let toFull = i("AvgTimeToFull") ?? 65535, toEmpty = i("AvgTimeToEmpty") ?? 65535
    if b.isCharging, b.amperage > 0, toFull < 65535 { b.minutesRemaining = Int(toFull) }
    else if !b.externalConnected, toEmpty < 65535 { b.minutesRemaining = Int(toEmpty) }

    if let a = d["AdapterDetails"] as? [String: Any], b.externalConnected {
        b.adapterWatts = Int(num(a["Watts"]) ?? 0)
        b.adapterVoltage = Double(num(a["AdapterVoltage"]) ?? 0) / 1000
        b.adapterCurrent = Double(num(a["Current"]) ?? 0) / 1000
        b.adapterName = (a["Name"] as? String) ?? (a["Description"] as? String) ?? ""
    }
    if let t = d["PowerTelemetryData"] as? [String: Any] {
        b.systemPowerIn = Double(num(t["SystemPowerIn"]) ?? 0) / 1000
        b.systemLoad = Double(num(t["SystemLoad"]) ?? 0) / 1000
    }
    if !b.externalConnected { b.systemPowerIn = 0 }
    if b.systemLoad == 0 { b.systemLoad = max(0, b.systemPowerIn - b.batteryPower) }
    if let c = d["ChargerData"] as? [String: Any] { b.notChargingReason = Int(num(c["NotChargingReason"]) ?? 0) }
    return b
}

final class NetSampler {
    private var last: (Date, UInt64, UInt64)?

    private func counters() -> (UInt64, UInt64, [String: String]) {
        var down: UInt64 = 0, up: UInt64 = 0
        var ips: [String: String] = [:]
        var ifa: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifa) == 0, let first = ifa else { return (0, 0, ips) }
        defer { freeifaddrs(ifa) }
        var p: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = p {
            let name = String(cString: cur.pointee.ifa_name)
            if let addr = cur.pointee.ifa_addr {
                if addr.pointee.sa_family == UInt8(AF_LINK), name.hasPrefix("en"),
                   let data = cur.pointee.ifa_data?.assumingMemoryBound(to: if_data.self) {
                    down += UInt64(data.pointee.ifi_ibytes)
                    up += UInt64(data.pointee.ifi_obytes)
                } else if addr.pointee.sa_family == UInt8(AF_INET) {
                    var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                        ips[name] = String(cString: host)
                    }
                }
            }
            p = cur.pointee.ifa_next
        }
        return (down, up, ips)
    }

    func sample() -> NetStats {
        var n = NetStats()
        let (d, u, ips) = counters()
        let now = Date()
        n.totalDown = Double(d); n.totalUp = Double(u)
        if let (t, ld, lu) = last {
            let dt = now.timeIntervalSince(t)
            // if_data counters are 32-bit per interface and can wrap; ignore negative deltas
            if dt > 0 {
                n.down = d >= ld ? Double(d - ld) / dt : 0
                n.up = u >= lu ? Double(u - lu) / dt : 0
            }
        }
        last = (now, d, u)

        if let iface = CWWiFiClient.shared().interface() {
            var w = WiFiStats()
            w.interface = iface.interfaceName ?? "en0"
            w.ssid = iface.ssid()
            w.rssi = iface.rssiValue()
            w.noise = iface.noiseMeasurement()
            w.txRate = iface.transmitRate()
            w.connected = w.rssi != 0
            if let ch = iface.wlanChannel() {
                w.channel = ch.channelNumber
                switch ch.channelBand {
                case .band2GHz: w.band = "2.4 GHz"
                case .band5GHz: w.band = "5 GHz"
                case .band6GHz: w.band = "6 GHz"
                default: w.band = ""
                }
            }
            switch iface.activePHYMode() {
            case .mode11ax: w.phyMode = "Wi-Fi 6"
            case .mode11ac: w.phyMode = "Wi-Fi 5"
            case .mode11n: w.phyMode = "Wi-Fi 4"
            default: w.phyMode = ""
            }
            w.ip = ips[w.interface] ?? ""
            n.wifi = w
        }
        return n
    }
}

final class DiskSampler {
    private var last: (Date, Double, Double)?

    func sample() -> DiskStats {
        var s = DiskStats()
        if let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]) {
            s.total = Double(v.volumeTotalCapacity ?? 0)
            s.free = Double(v.volumeAvailableCapacityForImportantUsage ?? 0)
        }
        var r = 0.0, w = 0.0
        forEachService("IOBlockStorageDriver") { svc in
            if let st = ioProperty(svc, "Statistics") as? [String: Any] {
                r += Double(num(st["Bytes (Read)"]) ?? 0)
                w += Double(num(st["Bytes (Write)"]) ?? 0)
            }
        }
        let now = Date()
        if let (t, lr, lw) = last, now.timeIntervalSince(t) > 0 {
            let dt = now.timeIntervalSince(t)
            s.read = max(0, (r - lr) / dt); s.write = max(0, (w - lw) / dt)
        }
        last = (now, r, w)
        return s
    }
}

func systemUptime() -> TimeInterval {
    var tv = timeval()
    var size = MemoryLayout<timeval>.size
    var mib: [Int32] = [CTL_KERN, KERN_BOOTTIME]
    guard sysctl(&mib, 2, &tv, &size, nil, 0) == 0 else { return 0 }
    return Date().timeIntervalSince1970 - Double(tv.tv_sec)
}

// MARK: - Formatting

enum Fmt {
    static func bytes(_ b: Double, decimals: Int = 1) -> String {
        let units = ["B", "KB", "MB", "GB", "TB"]
        var v = b, i = 0
        while v >= 1000 && i < units.count - 1 { v /= 1000; i += 1 }
        return i == 0 ? "\(Int(v)) B" : String(format: "%.\(decimals)f %@", v, units[i])
    }
    static func gib(_ b: Double) -> String { String(format: "%.1f GB", b / 1_073_741_824) }
    static func rate(_ b: Double) -> String { bytes(b) + "/s" }
    static func shortRate(_ b: Double) -> String {
        let units = ["B", "K", "M", "G"]
        var v = b, i = 0
        while v >= 1000 && i < units.count - 1 { v /= 1000; i += 1 }
        return v < 10 && i > 0 ? String(format: "%.1f%@", v, units[i]) : "\(Int(v))\(units[i])"
    }
    static func pct(_ f: Double) -> String { "\(Int((f * 100).rounded()))%" }
    static func duration(minutes m: Int) -> String { m >= 60 ? "\(m / 60)h \(m % 60)m" : "\(m)m" }
    static func duration(_ s: TimeInterval) -> String {
        let m = Int(s) / 60
        return m >= 1440 ? "\(m / 1440)d \(m % 1440 / 60)h" : duration(minutes: m)
    }
    static func tokens(_ n: Double) -> String {
        if n >= 1_000_000_000 { return String(format: "%.2fB", n / 1e9) }
        if n >= 1_000_000 { return String(format: "%.1fM", n / 1e6) }
        if n >= 1_000 { return String(format: "%.1fK", n / 1e3) }
        return "\(Int(n))"
    }
}
