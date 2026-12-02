import Foundation
import IOKit
import IOKit.hid
import Darwin

private let targetVID = 0x373B        // 14139
private let wiredPID = 0x119B         // 4507 (USB wired, 64-byte HID)
private let wireless24gPID = 0x11FF   // 4607 (2.4G dongle, 32-byte HID)
private let targetUsagePage = 0xFF60  // 65376
private let targetUsage = 0x0061      // 97

private let configPath: String = {
    if let env = ProcessInfo.processInfo.environment["YOGO_BRIDGE_HOME"], !env.isEmpty {
        return ((env as NSString).expandingTildeInPath as NSString).appendingPathComponent("led-config.json")
    }
    return (NSHomeDirectory() as NSString).appendingPathComponent("Library/Application Support/YogoAIBridge/led-config.json")
}()
private let logsDir = (NSHomeDirectory() as NSString).appendingPathComponent("Library/Logs")
private let pidFilePath = (logsDir as NSString).appendingPathComponent("YogoLED.pid")
private let stateFilePath = (logsDir as NSString).appendingPathComponent("YogoLED.state")

private var shouldStopFlag: sig_atomic_t = 0

private struct LedConfig: Decodable {
    var successIdleSec: Int = 180
    var alertIdleSec: Int = 600
    var runningMaxSec: Int = 1800
    var fps: Int = 8
}

private func loadConfig() -> LedConfig {
    guard let data = try? Data(contentsOf: URL(fileURLWithPath: configPath)),
          var cfg = try? JSONDecoder().decode(LedConfig.self, from: data) else {
        return LedConfig()
    }
    cfg.fps = max(1, min(20, cfg.fps))
    cfg.successIdleSec = max(1, cfg.successIdleSec)
    cfg.alertIdleSec = max(1, cfg.alertIdleSec)
    cfg.runningMaxSec = max(1, cfg.runningMaxSec)
    return cfg
}

// Captured fallback 56-byte lighting block (indexes 8..63 of wired write packet, where dot-matrix lives at [30..37])
private let defaultConfig56: [UInt8] = [
    // [0..1] reserved
    0x00, 0x00,
    // [2..29] backlight & sidelight config (28 bytes -> wired [10..37])
    0x03, 0x5A, 0x03, 0x00, 0x00, 0x2F, 0x54, 0xEB, 0x00, 0x00,
    0x01, 0x22, 0x01, 0x01, 0x00, 0xFF, 0x00, 0x00, 0x00,
    0x01, 0x5A, 0x03, 0x01, 0x00, 0xFF, 0x00, 0x00, 0x00,
    // [30..37] dot-matrix section placeholder (8 bytes -> wired [38..45])
    0x06, 0x5A, 0x02, 0x00, 0x01, 0x00, 0x78, 0xFF,
    // [38..55] tail (18 bytes -> wired [46..63])
    0x01, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0xFF, 0xFF, 0x00, 0x08, 0x07, 0x00, 0x00, 0x00, 0x00, 0x00,
]

private struct HIDError: Error {
    let message: String
}

private final class ReportCollector {
    var expectedCmd: UInt8 = 0
    var expectedSeq: UInt8 = 0
    var matchedReport: [UInt8]?
}

private let inputReportCallback: IOHIDReportCallback = { context, _, _, _, _, report, len in
    guard let context = context else { return }
    let collector = Unmanaged<ReportCollector>.fromOpaque(context).takeUnretainedValue()
    var bytes = Array(UnsafeBufferPointer(start: report, count: len))
    // Normalize optional report-ID prefix on 2.4G / macOS HID reports
    if bytes.count >= 9 && bytes[0] != 0xAA && bytes[1] == 0xAA {
        bytes = Array(bytes.dropFirst())
    }
    if bytes.count >= 8 && bytes[0] == 0xAA && bytes[1] == collector.expectedCmd && bytes[5] == collector.expectedSeq {
        collector.matchedReport = bytes
    }
}

private struct DetectedDevice {
    let device: IOHIDDevice
    let pid: Int
    let isWireless: Bool
    let reportSize: Int
    let maxDataLen: Int
    let outputReportId: CFIndex
    var transportName: String { isWireless ? "2.4g" : "wired" }
}

private func resolveOutputReportId(device: IOHIDDevice) -> CFIndex {
    let match = [kIOHIDElementTypeKey as String: kIOHIDElementTypeOutput] as CFDictionary
    guard let elements = IOHIDDeviceCopyMatchingElements(device, match, 0) as? [IOHIDElement] else {
        return 0
    }
    for el in elements {
        let rid = IOHIDElementGetReportID(el)
        if rid != 0 {
            return CFIndex(rid)
        }
    }
    return 0
}

private func findYogoHIDDevice(manager: IOHIDManager) -> DetectedDevice? {
    guard let devSet = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> else { return nil }
    var wiredMatch: DetectedDevice?
    var wirelessMatch: DetectedDevice?

    for dev in devSet {
        let vid = (IOHIDDeviceGetProperty(dev, kIOHIDVendorIDKey as CFString) as? NSNumber)?.intValue ?? 0
        let pid = (IOHIDDeviceGetProperty(dev, kIOHIDProductIDKey as CFString) as? NSNumber)?.intValue ?? 0
        let up = (IOHIDDeviceGetProperty(dev, kIOHIDPrimaryUsagePageKey as CFString) as? NSNumber)?.intValue ?? 0
        let u = (IOHIDDeviceGetProperty(dev, kIOHIDPrimaryUsageKey as CFString) as? NSNumber)?.intValue ?? 0
        guard vid == targetVID, up == targetUsagePage, u == targetUsage,
              (pid == wiredPID || pid == wireless24gPID) else {
            continue
        }
        let isWireless = (pid == wireless24gPID)
        let devMaxOut = (IOHIDDeviceGetProperty(dev, kIOHIDMaxOutputReportSizeKey as CFString) as? NSNumber)?.intValue ?? 0
        let reportSize = (devMaxOut == 32 || devMaxOut == 64) ? devMaxOut : (isWireless ? 32 : 64)
        let maxDataLen = reportSize - 8
        let rid = resolveOutputReportId(device: dev)
        let cand = DetectedDevice(
            device: dev,
            pid: pid,
            isWireless: isWireless,
            reportSize: reportSize,
            maxDataLen: maxDataLen,
            outputReportId: rid
        )
        if isWireless {
            wirelessMatch = cand
        } else {
            wiredMatch = cand
        }
    }
    // Prefer wired USB if both wired & 2.4G dongle are connected simultaneously
    return wiredMatch ?? wirelessMatch
}

// MARK: - Protocol Packet Builders (Shared Between Live HID & --self-test)

private func makeWriteConfigPackets(
    buf64: [UInt8],
    maxDataLen: Int,
    reportSize: Int,
    nextSeq: () -> UInt8
) -> [[UInt8]] {
    let total = 64
    let step = max(8, maxDataLen)
    var out: [[UInt8]] = []
    var offset = 0
    while offset < total {
        let chunkLen = min(step, total - offset)
        var pkt = [UInt8](repeating: 0, count: reportSize)
        pkt[0] = 0xAA
        pkt[1] = 0x15
        pkt[2] = UInt8(offset & 0xFF)
        pkt[3] = UInt8((offset >> 8) & 0xFF)
        pkt[4] = UInt8(chunkLen & 0xFF)
        pkt[5] = nextSeq()
        pkt[6] = 0x00
        pkt[7] = 0x00
        for i in 0..<chunkLen {
            pkt[8 + i] = buf64[offset + i]
        }
        out.append(pkt)
        offset += chunkLen
    }
    return out
}

private func makeReadConfigPackets(
    maxDataLen: Int,
    reportSize: Int,
    nextSeq: () -> UInt8
) -> [(offset: Int, len: Int, packet: [UInt8])] {
    let specs: [(Int, Int)] = (maxDataLen <= 24)
        ? [(0, 24), (24, 24), (48, 16)]
        : [(0, 56)]
    return specs.map { (offset, len) in
        var pkt = [UInt8](repeating: 0, count: reportSize)
        pkt[0] = 0xAA
        pkt[1] = 0x14
        pkt[2] = UInt8(offset & 0xFF)
        pkt[3] = UInt8((offset >> 8) & 0xFF)
        pkt[4] = UInt8(len & 0xFF)
        pkt[5] = nextSeq()
        return (offset, len, pkt)
    }
}

private func makeLiveFramePackets(
    pixels: [(UInt8, UInt8, UInt8)],
    maxDataLen: Int,
    reportSize: Int,
    nextSeq: () -> UInt8
) -> [[UInt8]] {
    var payload = [UInt8]()
    payload.reserveCapacity(72)
    for i in 0..<36 {
        let (r, g, b) = i < pixels.count ? pixels[i] : (0, 0, 0)
        let v = (UInt16(r >> 3) << 11) | (UInt16(g >> 2) << 5) | UInt16(b >> 3)
        payload.append(UInt8(v & 0xFF))
        payload.append(UInt8((v >> 8) & 0xFF))
    }

    let step = max(8, maxDataLen)
    var packets: [[UInt8]] = []
    var offset = 0
    while offset < 72 {
        let chunkLen = min(step, 72 - offset)
        var pkt = [UInt8](repeating: 0, count: reportSize)
        pkt[0] = 0xAA
        pkt[1] = 0x3C
        pkt[2] = UInt8(offset & 0xFF)
        pkt[3] = UInt8((offset >> 8) & 0xFF)
        pkt[4] = UInt8(chunkLen & 0xFF)
        pkt[5] = nextSeq()
        pkt[6] = 0x00
        pkt[7] = 0x00
        for i in 0..<chunkLen {
            pkt[8 + i] = payload[offset + i]
        }
        packets.append(pkt)
        offset += chunkLen
    }
    return packets
}

private final class YogoHIDConnection {
    private var manager: IOHIDManager?
    private var detected: DetectedDevice?
    private let collector = ReportCollector()
    private var inBuf = [UInt8](repeating: 0, count: 64)
    private var seq: UInt8 = UInt8(truncatingIfNeeded: Int(Date().timeIntervalSince1970 * 100) & 0xFF)

    var isWireless: Bool { detected?.isWireless ?? false }
    var transportName: String { detected?.transportName ?? "unknown" }

    func open() -> Result<Void, HIDError> {
        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matchDict: [String: Any] = [
            kIOHIDVendorIDKey as String: targetVID,
            kIOHIDPrimaryUsagePageKey as String: targetUsagePage,
            kIOHIDPrimaryUsageKey as String: targetUsage,
        ]
        IOHIDManagerSetDeviceMatching(mgr, matchDict as CFDictionary)
        let mgrOpen = IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        if mgrOpen != kIOReturnSuccess {
            return .failure(HIDError(message: "IOHIDManagerOpen returned 0x\(String(mgrOpen, radix: 16))"))
        }
        guard let found = findYogoHIDDevice(manager: mgr) else {
            IOHIDManagerClose(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
            return .failure(HIDError(message: "ATK Yogo75 PRO raw HID interface (0xFF60/0x0061, wired 0x119B or 2.4G 0x11FF) not found"))
        }
        let openRes = IOHIDDeviceOpen(found.device, IOOptionBits(kIOHIDOptionsTypeNone))
        if openRes != kIOReturnSuccess {
            IOHIDManagerClose(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
            return .failure(HIDError(message: "IOHIDDeviceOpen returned 0x\(String(openRes, radix: 16))"))
        }

        let ctx = Unmanaged.passUnretained(collector).toOpaque()
        IOHIDDeviceRegisterInputReportCallback(found.device, &inBuf, inBuf.count, inputReportCallback, ctx)
        IOHIDDeviceScheduleWithRunLoop(found.device, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)

        self.manager = mgr
        self.detected = found
        return .success(())
    }

    func close() {
        if let det = detected {
            IOHIDDeviceUnscheduleFromRunLoop(det.device, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
            IOHIDDeviceClose(det.device, IOOptionBits(kIOHIDOptionsTypeNone))
            detected = nil
        }
        if let mgr = manager {
            IOHIDManagerClose(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
            manager = nil
        }
    }

    private func nextSeq() -> UInt8 {
        let s = seq
        seq &+= 1
        return s
    }

    func sendAndWaitAck(packet: [UInt8], timeoutSec: TimeInterval? = nil) -> Result<[UInt8], HIDError> {
        guard let det = detected else {
            return .failure(HIDError(message: "HID device not opened"))
        }
        let waitSec = timeoutSec ?? (det.isWireless ? 0.60 : 0.20)
        let maxAttempts = det.isWireless ? 2 : 1

        var pkt = packet
        if pkt.count < det.reportSize {
            pkt.append(contentsOf: repeatElement(0, count: det.reportSize - pkt.count))
        } else if pkt.count > det.reportSize {
            pkt = Array(pkt.prefix(det.reportSize))
        }

        for attempt in 0..<maxAttempts {
            collector.expectedCmd = pkt[1]
            collector.expectedSeq = pkt[5]
            collector.matchedReport = nil

            let res = pkt.withUnsafeMutableBytes { raw -> IOReturn in
                guard let ptr = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return kIOReturnError }
                return IOHIDDeviceSetReport(det.device, kIOHIDReportTypeOutput, det.outputReportId, ptr, det.reportSize)
            }
            if res != kIOReturnSuccess {
                if attempt + 1 < maxAttempts {
                    usleep(15_000)
                    continue
                }
                return .failure(HIDError(message: "IOHIDDeviceSetReport(\(det.transportName)) cmd=0x\(String(pkt[1], radix: 16)) returned 0x\(String(res, radix: 16))"))
            }

            let deadline = Date().addingTimeInterval(waitSec)
            while collector.matchedReport == nil && Date() < deadline {
                CFRunLoopRunInMode(CFRunLoopMode.defaultMode, 0.01, true)
            }

            guard let reply = collector.matchedReport else {
                if attempt + 1 < maxAttempts {
                    pkt[5] = nextSeq()
                    continue
                }
                return .failure(HIDError(message: "Timeout(\(det.transportName)) waiting ACK for cmd=0x\(String(pkt[1], radix: 16)) seq=0x\(String(pkt[5], radix: 16))"))
            }
            if reply.count < 8 || reply[7] != 0x55 {
                let statusByte = reply.count >= 8 ? String(format: "0x%02x", reply[7]) : "short(\(reply.count))"
                return .failure(HIDError(message: "HID NAK(\(det.transportName)) for cmd=0x\(String(pkt[1], radix: 16)) seq=0x\(String(pkt[5], radix: 16)) status=\(statusByte)"))
            }
            return .success(reply)
        }
        return .failure(HIDError(message: "Unexpected retry fallthrough"))
    }

    func unlockSession() -> Result<Void, HIDError> {
        guard let det = detected else {
            return .failure(HIDError(message: "HID device not opened"))
        }
        var pkt = [UInt8](repeating: 0, count: det.reportSize)
        pkt[0] = 0xAA; pkt[1] = 0x10; pkt[5] = nextSeq()
        return sendAndWaitAck(packet: pkt).map { _ in () }
    }

    func readLiveConfig64() -> [UInt8] {
        var buf64 = defaultConfig56 + [UInt8](repeating: 0, count: 8)
        guard let det = detected else { return buf64 }

        let reqs = makeReadConfigPackets(maxDataLen: det.maxDataLen, reportSize: det.reportSize, nextSeq: nextSeq)
        for req in reqs {
            guard case .success(let reply) = sendAndWaitAck(packet: req.packet),
                  reply.count >= 8 + req.len else {
                return defaultConfig56 + [UInt8](repeating: 0, count: 8)
            }
            for i in 0..<req.len where (req.offset + i) < 64 {
                buf64[req.offset + i] = reply[8 + i]
            }
        }
        return buf64
    }

    func setPresetMode(
        mode: UInt8,
        brightness: UInt8,
        speed: UInt8,
        r: UInt8,
        g: UInt8,
        b: UInt8,
        preserveModeColors: Bool = false
    ) -> Result<Void, HIDError> {
        guard let det = detected else {
            return .failure(HIDError(message: "HID device not opened"))
        }
        if case .failure(let err) = unlockSession() { return .failure(err) }
        var buf64 = readLiveConfig64()

        // end_sync_dot / prepare (0x3D)
        var pPrep = [UInt8](repeating: 0, count: det.reportSize)
        pPrep[0] = 0xAA; pPrep[1] = 0x3D; pPrep[5] = nextSeq()
        if case .failure(let err) = sendAndWaitAck(packet: pPrep) { return .failure(err) }

        if preserveModeColors {
            buf64[30] = mode
            buf64[31] = max(buf64[31], 0x5A)
        } else {
            buf64[30] = mode
            buf64[31] = brightness
            buf64[32] = speed
            buf64[33] = 0x00
            buf64[34] = 0x01 // custom RGB enabled
            buf64[35] = r
            buf64[36] = g
            buf64[37] = b
        }

        let writePkts = makeWriteConfigPackets(buf64: buf64, maxDataLen: det.maxDataLen, reportSize: det.reportSize, nextSeq: nextSeq)
        for pkt in writePkts {
            if case .failure(let err) = sendAndWaitAck(packet: pkt) { return .failure(err) }
        }
        return .success(())
    }

    func sendLiveFrame(_ pixels: [(UInt8, UInt8, UInt8)]) -> Result<Void, HIDError> {
        guard let det = detected else {
            return .failure(HIDError(message: "HID device not opened"))
        }
        let packets = makeLiveFramePackets(pixels: pixels, maxDataLen: det.maxDataLen, reportSize: det.reportSize, nextSeq: nextSeq)
        for pkt in packets {
            if case .failure(let err) = sendAndWaitAck(packet: pkt) { return .failure(err) }
        }
        return .success(())
    }
}

private func scaleRGB(_ rgb: (Double, Double, Double), _ factor: Double) -> (UInt8, UInt8, UInt8) {
    let f = max(0.0, min(1.0, factor))
    return (
        UInt8(max(0, min(255, Int((rgb.0 * f).rounded())))),
        UInt8(max(0, min(255, Int((rgb.1 * f).rounded())))),
        UInt8(max(0, min(255, Int((rgb.2 * f).rounded()))))
    )
}

private func renderFrame(state: String, phase: Double) -> [(UInt8, UInt8, UInt8)] {
    var pixels = [(UInt8, UInt8, UInt8)]()
    pixels.reserveCapacity(36)

    switch state {
    case "running":
        let grid = [
            "..tt..",
            ".dBBd.",
            "tBWWBt",
            "tBWWBt",
            ".dBBd.",
            "..tt..",
        ]
        let breath = 0.28 + 0.72 * (0.5 - 0.5 * cos(phase))
        let twinkle = 0.35 + 0.65 * (0.5 + 0.5 * sin(phase * 2.0))
        for row in grid {
            for ch in row {
                switch ch {
                case "W": pixels.append(scaleRGB((90, 210, 255), 0.55 + 0.45 * breath))
                case "B": pixels.append(scaleRGB((0, 120, 255), breath))
                case "t": pixels.append(scaleRGB((60, 220, 255), breath * twinkle))
                case "d": pixels.append(scaleRGB((0, 70, 230), breath * 0.55))
                default:  pixels.append((0, 0, 0))
                }
            }
        }
    case "confirm":
        let grid = [
            ".YYYY.",
            "Y....Y",
            "...YY.",
            "..Y...",
            "......",
            "..Y...",
        ]
        let pulse = 0.45 + 0.55 * (0.5 - 0.5 * cos(phase))
        for row in grid {
            for ch in row {
                pixels.append(ch == "Y" ? scaleRGB((255, 200, 0), pulse) : (0, 0, 0))
            }
        }
    case "error":
        let grid = [
            "R....R",
            ".R..R.",
            "..RR..",
            "..RR..",
            ".R..R.",
            "R....R",
        ]
        let pulse = 0.30 + 0.70 * (0.5 - 0.5 * cos(phase))
        for row in grid {
            for ch in row {
                pixels.append(ch == "R" ? scaleRGB((255, 20, 20), pulse) : (0, 0, 0))
            }
        }
    default:
        pixels = Array(repeating: (0, 0, 0), count: 36)
    }
    return pixels
}

private func animationPeriodSec(for state: String) -> Double {
    switch state {
    case "running": return 1.8
    case "confirm": return 1.6
    case "error":   return 1.1
    default:        return 1.6
    }
}

private func maxTimeoutSec(for state: String, cfg: LedConfig) -> Double {
    switch state {
    case "running": return Double(cfg.runningMaxSec)
    case "confirm", "error": return Double(cfg.alertIdleSec)
    default: return Double(cfg.alertIdleSec)
    }
}

private func writeStateFile(_ state: String) {
    try? FileManager.default.createDirectory(atPath: logsDir, withIntermediateDirectories: true)
    try? state.write(toFile: stateFilePath, atomically: true, encoding: .utf8)
}

private func writePidFile() {
    try? FileManager.default.createDirectory(atPath: logsDir, withIntermediateDirectories: true)
    try? "\(getpid())\n".write(toFile: pidFilePath, atomically: true, encoding: .utf8)
}

private func removePidFileIfSelf() {
    guard let raw = try? String(contentsOfFile: pidFilePath, encoding: .utf8),
          let pid = Int32(raw.trimmingCharacters(in: .whitespacesAndNewlines)),
          pid == getpid() else {
        return
    }
    try? FileManager.default.removeItem(atPath: pidFilePath)
}

private func stopExistingDaemon() {
    if let raw = try? String(contentsOfFile: pidFilePath, encoding: .utf8),
       let pid = Int32(raw.trimmingCharacters(in: .whitespacesAndNewlines)),
       pid > 1, pid != getpid(), kill(pid, 0) == 0 {
        kill(pid, SIGTERM)
        for _ in 0..<13 {
            usleep(20_000)
            if kill(pid, 0) != 0 { break }
        }
    }
    try? FileManager.default.removeItem(atPath: pidFilePath)
}

private func installSignalHandlers() {
    signal(SIGPIPE, SIG_IGN)
    signal(SIGTERM) { _ in shouldStopFlag = 1 }
    signal(SIGINT) { _ in shouldStopFlag = 1 }
}

private func spawnDetached(args: [String]) {
    let exePath = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.path
    let argvStrings = [exePath] + args
    var cArgs: [UnsafeMutablePointer<CChar>?] = argvStrings.map { strdup($0) }
    cArgs.append(nil)
    defer {
        for ptr in cArgs where ptr != nil { free(ptr) }
    }

    let envStrings = ["HOME=\(NSHomeDirectory())", "PATH=/usr/bin:/bin:/usr/sbin:/sbin"]
    var cEnv: [UnsafeMutablePointer<CChar>?] = envStrings.map { strdup($0) }
    cEnv.append(nil)
    defer {
        for ptr in cEnv where ptr != nil { free(ptr) }
    }

    var fileActions: posix_spawn_file_actions_t?
    posix_spawn_file_actions_init(&fileActions)
    posix_spawn_file_actions_addopen(&fileActions, STDIN_FILENO, "/dev/null", O_RDONLY, 0)
    posix_spawn_file_actions_addopen(&fileActions, STDOUT_FILENO, "/dev/null", O_WRONLY, 0)
    posix_spawn_file_actions_addopen(&fileActions, STDERR_FILENO, "/dev/null", O_WRONLY, 0)
    defer { posix_spawn_file_actions_destroy(&fileActions) }

    var attr: posix_spawnattr_t?
    posix_spawnattr_init(&attr)
    posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETSID))
    defer { posix_spawnattr_destroy(&attr) }

    var childPid: pid_t = 0
    _ = posix_spawn(&childPid, exePath, &fileActions, &attr, &cArgs, &cEnv)
}

private func runDaemon(state: String) -> Int32 {
    installSignalHandlers()
    writePidFile()
    defer { removePidFileIfSelf() }

    let cfg = loadConfig()
    let conn = YogoHIDConnection()
    if case .failure = conn.open() {
        return 1
    }
    defer { conn.close() }

    guard case .success = conn.unlockSession() else {
        return 1
    }
    var lastUnlock = Date()
    let startTime = Date()
    let period = animationPeriodSec(for: state)
    let effectiveFps = conn.isWireless ? min(cfg.fps, 6) : cfg.fps
    let frameInterval = 1.0 / Double(max(1, effectiveFps))
    let maxSec = maxTimeoutSec(for: state, cfg: cfg)

    var timedOut = false
    while shouldStopFlag == 0 {
        let now = Date()
        let elapsed = now.timeIntervalSince(startTime)
        if elapsed >= maxSec {
            timedOut = true
            break
        }
        if now.timeIntervalSince(lastUnlock) >= 2.5 {
            _ = conn.unlockSession()
            lastUnlock = now
        }
        let phase = (2.0 * Double.pi * elapsed / period).truncatingRemainder(dividingBy: 2.0 * Double.pi)
        _ = conn.sendLiveFrame(renderFrame(state: state, phase: phase))

        let stepEnd = now.addingTimeInterval(frameInterval)
        while shouldStopFlag == 0 && Date() < stepEnd {
            let rem = stepEnd.timeIntervalSinceNow
            if rem <= 0 { break }
            let slice = min(rem, 0.025)
            usleep(UInt32(max(1, Int(slice * 1_000_000))))
        }
    }

    if timedOut && shouldStopFlag == 0 {
        if case .success = conn.setPresetMode(mode: 0x06, brightness: 0x5A, speed: 0x02, r: 0, g: 0, b: 0, preserveModeColors: true) {
            writeStateFile("idle")
        }
    }
    return 0
}

private func runWaitIdle(seconds: Int) -> Int32 {
    installSignalHandlers()
    writePidFile()
    defer { removePidFileIfSelf() }

    let deadline = Date().addingTimeInterval(TimeInterval(max(1, seconds)))
    while shouldStopFlag == 0 && Date() < deadline {
        usleep(250_000)
    }

    if shouldStopFlag == 0 {
        let conn = YogoHIDConnection()
        if case .success = conn.open() {
            defer { conn.close() }
            if case .success = conn.setPresetMode(mode: 0x06, brightness: 0x5A, speed: 0x02, r: 0, g: 0, b: 0, preserveModeColors: true) {
                writeStateFile("idle")
            }
        }
    }
    return 0
}

private func runSelfTest() -> Int32 {
    var s: UInt8 = 0x10
    let next: () -> UInt8 = { let v = s; s &+= 1; return v }

    var buf64 = defaultConfig56 + [UInt8](repeating: 0, count: 8)
    buf64[30] = 0x0A; buf64[31] = 0x5A; buf64[32] = 0x02; buf64[33] = 0x00
    buf64[34] = 0x01; buf64[35] = 0x00; buf64[36] = 0xE6; buf64[37] = 0x5A

    let wiredWrite = makeWriteConfigPackets(buf64: buf64, maxDataLen: 56, reportSize: 64, nextSeq: next)
    assert(wiredWrite.count == 2 && wiredWrite[0].count == 64 && wiredWrite[1].count == 64)
    assert(wiredWrite[0][1] == 0x15 && wiredWrite[0][2] == 0 && wiredWrite[0][4] == 56)
    assert(wiredWrite[0][38] == 0x0A && wiredWrite[0][39] == 0x5A && wiredWrite[0][43] == 0x00 && wiredWrite[0][44] == 0xE6 && wiredWrite[0][45] == 0x5A)
    assert(wiredWrite[1][1] == 0x15 && wiredWrite[1][2] == 0x38 && wiredWrite[1][4] == 8)

    let wifiWrite = makeWriteConfigPackets(buf64: buf64, maxDataLen: 24, reportSize: 32, nextSeq: next)
    assert(wifiWrite.count == 3 && wifiWrite.allSatisfy { $0.count == 32 })
    assert(wifiWrite[0][2] == 0 && wifiWrite[0][4] == 24)
    assert(wifiWrite[1][2] == 24 && wifiWrite[1][4] == 24)
    assert(wifiWrite[1][8 + 6] == 0x0A && wifiWrite[1][8 + 7] == 0x5A && wifiWrite[1][8 + 13] == 0x5A)
    assert(wifiWrite[2][2] == 48 && wifiWrite[2][4] == 16)

    let frame = renderFrame(state: "running", phase: .pi)
    let wiredLive = makeLiveFramePackets(pixels: frame, maxDataLen: 56, reportSize: 64, nextSeq: next)
    assert(wiredLive.count == 2 && wiredLive[0][4] == 56 && wiredLive[1][2] == 56 && wiredLive[1][4] == 16)

    let wifiLive = makeLiveFramePackets(pixels: frame, maxDataLen: 24, reportSize: 32, nextSeq: next)
    assert(wifiLive.count == 3 && wifiLive.allSatisfy { $0.count == 32 })
    assert(wifiLive[0][2] == 0 && wifiLive[0][4] == 24)
    assert(wifiLive[1][2] == 24 && wifiLive[1][4] == 24)
    assert(wifiLive[2][2] == 48 && wifiLive[2][4] == 24)

    let wiredRead = makeReadConfigPackets(maxDataLen: 56, reportSize: 64, nextSeq: next)
    let wifiRead = makeReadConfigPackets(maxDataLen: 24, reportSize: 32, nextSeq: next)
    assert(wiredRead.count == 1 && wiredRead[0].len == 56)
    assert(wifiRead.count == 3 && wifiRead.map(\.len) == [24, 24, 16])

    print("SELF_TEST_OK wired=(64B,2pkts) wireless24g=(32B,3pkts)")
    return 0
}

// Entry point
let args = CommandLine.arguments
if args.contains("--self-test") {
    exit(runSelfTest())
}
if args.count >= 3 && args[1] == "--daemon" {
    let st = args[2].lowercased()
    guard st == "running" || st == "confirm" || st == "error" else { exit(2) }
    exit(runDaemon(state: st))
}
if args.count >= 3 && args[1] == "--wait-idle" {
    let sec = Int(args[2]) ?? loadConfig().successIdleSec
    exit(runWaitIdle(seconds: sec))
}

let stateName = (args.count > 1 ? args[1] : "running").lowercased()
let validStates = Set(["running", "confirm", "success", "error", "idle", "off"])
guard validStates.contains(stateName) else {
    fputs("Usage: yogo-led <running|confirm|success|error|idle|off|--self-test>\n", stderr)
    exit(2)
}

stopExistingDaemon()

private let cfg = loadConfig()
private let conn = YogoHIDConnection()
if case .failure(let err) = conn.open() {
    fputs("ERR: \(err.message)\n", stderr)
    exit(1)
}
private let tr = conn.transportName

switch stateName {
case "running", "confirm", "error":
    if case .failure(let err) = conn.unlockSession() {
        conn.close()
        fputs("ERR: \(err.message)\n", stderr)
        exit(1)
    }
    if case .failure(let err) = conn.sendLiveFrame(renderFrame(state: stateName, phase: Double.pi)) {
        conn.close()
        fputs("ERR: \(err.message)\n", stderr)
        exit(1)
    }
    conn.close()
    spawnDetached(args: ["--daemon", stateName])
    print("OK ack=0x55 transport=\(tr) state=\(stateName) live=6x6 daemon=spawned")

case "success":
    let res = conn.setPresetMode(mode: 0x0A, brightness: 0x5A, speed: 0x02, r: 0x00, g: 0xE6, b: 0x5A)
    conn.close()
    if case .failure(let err) = res {
        fputs("ERR: \(err.message)\n", stderr)
        exit(1)
    }
    spawnDetached(args: ["--wait-idle", "\(cfg.successIdleSec)"])
    print("OK ack=0x55 transport=\(tr) state=success mode=0xa bright=90 rgb=(0,230,90) idleIn=\(cfg.successIdleSec)s")

case "idle":
    let res = conn.setPresetMode(mode: 0x06, brightness: 0x5A, speed: 0x02, r: 0, g: 0, b: 0, preserveModeColors: true)
    conn.close()
    if case .failure(let err) = res {
        fputs("ERR: \(err.message)\n", stderr)
        exit(1)
    }
    print("OK ack=0x55 transport=\(tr) state=idle mode=0x6 restored=custom")

case "off":
    let res = conn.setPresetMode(mode: 0x00, brightness: 0x00, speed: 0x02, r: 0, g: 0, b: 0)
    conn.close()
    if case .failure(let err) = res {
        fputs("ERR: \(err.message)\n", stderr)
        exit(1)
    }
    print("OK ack=0x55 transport=\(tr) state=off mode=0x0 bright=0")

default:
    conn.close()
    exit(2)
}
