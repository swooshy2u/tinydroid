import AVFoundation
import CoreGraphics
import Foundation
import UIKit

protocol TinydroidEngineDelegate: AnyObject {
    func beginDevices(_ session:UUID)
    func deviceRequest(_ command:String, session:UUID)
    func endDevices(_ session:UUID)
    func guestStopped(_ message: String)
    func engine(_ engine: TinydroidEngine, didProduceFrame image: GuestFrame)
    func engine(_ engine: TinydroidEngine, didChangeSize width: Int, height: Int)
    func engine(_ engine: TinydroidEngine, editorType: UInt32)
    func engine(_ engine: TinydroidEngine, didToggleKeyboard visible: Bool)
    func engine(_ engine: TinydroidEngine, didRequestFilePicker: Void)
    func engine(_ engine: TinydroidEngine, didRequestLink url: URL)
    func engine(_ engine: TinydroidEngine, didReceiveStatus text: String)
    func engine(_ engine: TinydroidEngine, didAppendLog line: String)
}

enum DeviceProfile: Int, CaseIterable {
    case eco, balanced, fast
    static var current: DeviceProfile {
        get { DeviceProfile(rawValue: UserDefaults.standard.object(forKey: "td.display") as? Int ?? 1) ?? .balanced }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "td.display") }
    }
    var title: String {
        switch self {
        case .eco: return "Экономия · 540p · до 30 FPS"
        case .balanced: return "Баланс · 720p · до 60 FPS"
        case .fast: return "Плавность · 720p · до 120 FPS"
        }
    }
    var width: Int { self == .eco ? 540 : 720 }
    var height: Int { self == .eco ? 960 : 1280 }
    var dpi: Int32 { self == .eco ? 240 : 320 }
    var fps: UInt32 { self == .eco ? 30 : self == .balanced ? 60 : 120 }
}

final class TinydroidEngine {
    weak var delegate: TinydroidEngineDelegate?

    private let sysDir: String
    private let dataDir: String
    private var netEnabled: Bool

    private let gate = NSCondition()
    private var background = false
    private var profile = DeviceProfile.current
    private var powerCheck: TimeInterval = 0
    private var lastLimit: UInt32 = 0
    private let frameLock = NSLock()
    private var nextFrame: GuestFrame?
    private var frameScheduled = false
    private var hardwareSession = UUID()
    func deviceReply(_ session:UUID, _ message:String, _ data:Data?) {
        enqueue { [weak self] in
            guard let self = self, self.hardwareSession == session, let h = self.handle else { return }
            message.withCString { text in
                if let data = data {
                    data.withUnsafeBytes { (bytes:UnsafeRawBufferPointer) in
                        td_device(h,text,bytes.bindMemory(to:UInt8.self).baseAddress,bytes.count)
                    }
                } else { td_device(h,text,nil,0) }
            }
        }
    }
    private var handle: OpaquePointer?
    private var thread: Thread?
    private var active = false
    private var running: Bool {
        get { gate.lock(); defer { gate.unlock() }; return active }
        set { gate.lock(); active = newValue; gate.broadcast(); gate.unlock() }
    }
    private let queueLock = NSLock()
    private let wakeInput = DispatchSemaphore(value: 0)
    private var pendingOps: [() -> Void] = []
    private var pendingSwitch: String?

    private var screenW: Int = 720
    private var screenH: Int = 1280
    private var framebuffer: [UInt8]

    private let audioEngine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    private let audioFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: false)!
    private var audioStarted = false // Main thread only.
    private var audioEnabled = false // VM thread only.
    private let audioSlots = DispatchSemaphore(value: 12)

    init(sysDir: String, dataDir: String, width: Int = 720, height: Int = 1280, netEnabled: Bool = true) {
        self.sysDir = sysDir
        self.dataDir = dataDir
        self.screenW = width
        self.screenH = height
        self.netEnabled = netEnabled
        self.framebuffer = [UInt8](repeating: 0, count: width * height * 4)
    }

    deinit {
        stop()
    }

    private var bundledAPK: URL?
    private static let soloPath = "/data/app/Guest.apk"
    private var soloFailure: String?

    func relaunch(_ url: URL) {
        if running { restart(withApk: Self.soloPath) }
        else { start(embedded: url) }
    }

    func start(embedded: URL? = nil) {
        guard !running else { return }
        bundledAPK = embedded
        let initialApk = embedded == nil ? "" : Self.soloPath
        running = true
        let t = Thread { [weak self] in
            self?.runLoop(initialApk: initialApk)
        }
        t.name = "tinydroid.vm"
        t.qualityOfService = .userInteractive
        t.stackSize = 8 * 1024 * 1024
        self.thread = t
        t.start()
    }

    func stop() {
        running = false
        setBackground(false)
        enqueue {}
    }

    func restart(withApk guestPath: String) {
        queueLock.lock()
        pendingSwitch = guestPath
        queueLock.unlock()
        wakeInput.signal()
    }

    func setBackground(_ paused: Bool) {
        gate.lock()
        background = paused
        gate.broadcast()
        gate.unlock()
    }

    private func powerLimit(_ h: OpaquePointer) {
        let info = ProcessInfo.processInfo
        let now = info.systemUptime
        guard now >= powerCheck else { return }
        powerCheck = now + 1
        let warm = info.thermalState == .serious || info.thermalState == .critical
        let limit = min(profile.fps, warm || info.isLowPowerModeEnabled ? 30 : 120)
        if lastLimit != limit {
            lastLimit = limit
            td_set_frame_limit(h, limit)
            appendLog("Display: \(profile.width)×\(profile.height), limit \(limit) FPS")
        }
    }

    func setNetworkEnabled(_ enabled: Bool) {
        enqueue { [weak self] in
            self?.netEnabled = enabled
            if let self = self, self.running {
                self.restart(withApk: self.bundledAPK == nil ? "" : Self.soloPath)
            }
        }
    }

    func enableAudioIfNeeded() {
        guard !audioStarted else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            audioEngine.attach(playerNode)
            audioEngine.connect(playerNode, to: audioEngine.mainMixerNode, format: audioFormat)
            try audioEngine.start()
            playerNode.play()
            audioStarted = true
            enqueue { [weak self] in
                guard let self = self else { return }
                self.audioEnabled = true
                if let h = self.handle { td_set_audio(h, 1) }
            }
        } catch {
            appendLog("audio: \(error.localizedDescription)")
        }
    }

    func turn() {
        enqueue { [weak self] in
            if let h = self?.handle { td_turn(h) }
        }
    }

    func releaseMemory() {
        enqueue { [weak self] in
            if let h = self?.handle { td_gc(h) }
        }
    }

    func sendTouch(slot: Int32, action: Int32, x: Float, y: Float) {
        enqueue { [weak self] in
            guard let h = self?.handle else { return }
            td_pointer(h, slot, action, x, y)
        }
    }

    func sendKey(action: Int32, code: Int32, meta: Int32 = 0) {
        enqueue { [weak self] in
            guard let h = self?.handle else { return }
            td_key(h, action, code, meta)
        }
    }

    func sendText(_ text: String) {
        enqueue { [weak self] in
            guard let h = self?.handle else { return }
            text.withCString { td_text(h, $0) }
        }
    }

    func importAPK(from hostURL: URL, completion: @escaping (Result<String, Error>) -> Void) {
        enqueue { [weak self] in
            guard let self = self, let h = self.handle else {
                DispatchQueue.main.async { completion(.failure(NSError(domain:"Tinydroid",code:-1))) }
                return
            }
            var outBuf = [CChar](repeating: 0, count: 512)
            let rc = hostURL.path.withCString { td_import_apk(h, $0, &outBuf, outBuf.count) }
            if rc == 0 {
                let guestPath = String(cString: outBuf)
                self.restart(withApk: guestPath)
                DispatchQueue.main.async { completion(.success(guestPath)) }
            } else {
                let err = NSError(domain: "Tinydroid", code: Int(rc), userInfo: [NSLocalizedDescriptionKey: "Failed to import APK (code \(rc))"])
                DispatchQueue.main.async { completion(.failure(err)) }
            }
        }
    }

    private func enqueue(_ op: @escaping () -> Void) {
        queueLock.lock()
        let wasEmpty = pendingOps.isEmpty
        pendingOps.append(op)
        queueLock.unlock()
        if wasEmpty { wakeInput.signal() }
    }

    private func drainOps() {
        queueLock.lock()
        _ = wakeInput.wait(timeout: .now())
        let ops = pendingOps
        pendingOps.removeAll(keepingCapacity: true)
        queueLock.unlock()
        for op in ops {
            op()
        }
    }

    private func finishSolo(_ fallback: String) {
        let reason = soloFailure ?? fallback
        queueLock.lock()
        pendingSwitch = nil
        pendingOps.removeAll()
        queueLock.unlock()
        running = false
        DispatchQueue.main.async { [weak self] in
            guard let self = self, !self.running else { return }
            self.delegate?.guestStopped(reason)
        }
    }

    private func runLoop(initialApk: String) {
        var currentApk = initialApk
        while running {
            if bundledAPK != nil && currentApk.isEmpty {
                finishSolo("Приложение закрыто")
                return
            }
            soloFailure = nil
            guard bootMachine(apk: currentApk) else {
                let token = hardwareSession
                DispatchQueue.main.async { [weak self] in self?.delegate?.endDevices(token) }
                if bundledAPK != nil { finishSolo("Ошибка запуска · см. журнал"); return }
                running = false
                return
            }
            while running {
                gate.lock()
                while background && active { gate.wait() }
                gate.unlock()
                autoreleasepool { drainOps() }
                queueLock.lock()
                let nextApk = pendingSwitch
                pendingSwitch = nil
                queueLock.unlock()
                if let next = nextApk {
                    currentApk = next
                    break
                }
                guard let h = handle else { break }
                powerLimit(h)
                let waitMs = autoreleasepool { td_step(h, 8.0) }
                if waitMs < 0 {
                    currentApk = ""
                    break
                }
                if waitMs >= 1.0 {
                    let sleepSec = min(waitMs, 16.0) / 1000.0
                    _ = wakeInput.wait(timeout: .now() + sleepSec)
                }
            }
            if let h = handle {
                td_save(h)
                let token = hardwareSession
                DispatchQueue.main.async { [weak self] in self?.delegate?.endDevices(token) }
                td_destroy(h)
                handle = nil
            }
        }
    }

    private func bootMachine(apk: String) -> Bool {
        let token = UUID()
        hardwareSession = token
        DispatchQueue.main.async { [weak self] in self?.delegate?.beginDevices(token) }
        profile = DeviceProfile.current
        screenW = profile.width
        screenH = profile.height
        powerCheck = 0
        lastLimit = 0
        framebuffer = [UInt8](repeating: 0, count: screenW * screenH * 4)
        let w = screenW, hgt = screenH
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.delegate?.engine(self, didToggleKeyboard: false)
            self.delegate?.engine(self, editorType: 0)
            self.delegate?.engine(self, didChangeSize: w, height: hgt)
        }
        let locale = Locale.preferredLanguages.first ?? "en-US"
        let tz = TimeZone.current.identifier
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        let callbacks = TdCallbacks(
            ctx: ctx,
            on_frame: tdOnFrame,
            on_audio: tdOnAudio,
            on_event: tdOnEvent,
            on_log: tdOnLog
        )
        var errBuf = [CChar](repeating: 0, count: 512)
        let created: OpaquePointer? = sysDir.withCString { sysC in
            dataDir.withCString { dataC in
                locale.withCString { locC in
                    tz.withCString { tzC in
                        td_create(
                            sysC,
                            dataC,
                            Int32(screenW),
                            Int32(screenH),
                            profile.dpi,
                            locC,
                            tzC,
                            netEnabled ? 1 : 0,
                            callbacks,
                            &errBuf,
                            errBuf.count
                        )
                    }
                }
            }
        }
        guard let h = created else {
            let msg = String(cString: errBuf)
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.delegate?.engine(self, didReceiveStatus: "Boot failed: \(msg)")
            }
            appendLog("boot error: \(msg)")
            return false
        }
        handle = h
        if audioEnabled {
            td_set_audio(h, 1)
        }
        if let source = bundledAPK, apk == Self.soloPath {
            let dst = URL(fileURLWithPath: dataDir).appendingPathComponent("data/app/Guest.apk")
            // The standalone IPA gets its own bundle ID on every export.
            if !FileManager.default.fileExists(atPath: dst.path) {
                var out = [CChar](repeating: 0, count: 512)
                let result = source.path.withCString { td_import_apk(h, $0, &out, out.count) }
                guard result == 0, String(cString: out) == Self.soloPath else {
                    appendLog("boot error: APK import failed (\(result))")
                    soloFailure = "Ошибка копирования APK · проверь свободное место"
                    td_destroy(h)
                    handle = nil
                    return false
                }
            }
        }
        let rc = apk.withCString { td_open(h, $0) }
        if rc != 0 {
            appendLog("open \(apk) failed: \(rc)")
            if bundledAPK != nil {
                td_destroy(h)
                handle = nil
                return false
            }
        }
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.delegate?.engine(self, didReceiveStatus: apk.isEmpty ? "Home" : (apk as NSString).lastPathComponent)
        }
        return true
    }

    fileprivate func handleFrame(rgba: UnsafePointer<UInt8>, x: Int, y: Int, w: Int, h: Int, stride: Int, isLast: Bool) {
        let fbBytes = screenW * screenH * 4
        if framebuffer.count != fbBytes {
            framebuffer = [UInt8](repeating: 0, count: fbBytes)
        }
        let copyW = min(w, screenW - x)
        let copyH = min(h, screenH - y)
        if copyW > 0 && copyH > 0 && x >= 0 && y >= 0 && stride >= copyW * 4 {
            framebuffer.withUnsafeMutableBytes { dstRaw in
                guard let dstBase = dstRaw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
                for row in 0..<copyH {
                    let srcRow = rgba.advanced(by: row * stride)
                    let dstRow = dstBase.advanced(by: ((y + row) * screenW + x) * 4)
                    memcpy(dstRow, srcRow, copyW * 4)
                }
            }
        }
        guard isLast else { return }
        let snapshot = GuestFrame(bytes: framebuffer, width: screenW, height: screenH)
        frameLock.lock()
        nextFrame = snapshot
        let schedule = !frameScheduled
        frameScheduled = true
        frameLock.unlock()
        if schedule {
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.frameLock.lock()
                let newest = self.nextFrame
                self.nextFrame = nil
                self.frameScheduled = false
                self.frameLock.unlock()
                if let newest { self.delegate?.engine(self, didProduceFrame: newest) }
            }
        }
    }

    fileprivate func handleAudio(pcm: UnsafePointer<Int16>, samples: Int) {
        guard audioEnabled, samples >= 2 else { return }
        let frames = AVAudioFrameCount(samples / 2)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: audioFormat, frameCapacity: frames) else { return }
        buffer.frameLength = frames
        guard let ch0 = buffer.floatChannelData?[0], let ch1 = buffer.floatChannelData?[1] else { return }
        let scale: Float = 1.0 / 32768.0
        for i in 0..<Int(frames) {
            ch0[i] = Float(pcm[i * 2]) * scale
            ch1[i] = Float(pcm[i * 2 + 1]) * scale
        }
        guard audioSlots.wait(timeout: .now()) == .success else { return }
        playerNode.scheduleBuffer(buffer) { [audioSlots] in audioSlots.signal() }
    }

    fileprivate func handleEvent(kind: String, payload: String) {
        if kind == "other" && payload.hasPrefix("ios-device ") {
            let command = String(payload.dropFirst("ios-device ".count))
            let token = hardwareSession
            DispatchQueue.main.async { [weak self] in self?.delegate?.deviceRequest(command,session:token) }
            return
        }
        appendLog("event[\(kind)] \(payload)")
        switch kind {
        case "home":
            restart(withApk: "")
        case "open":
            restart(withApk: payload)
        case "turned":
            let parts = payload.split(separator: " ").compactMap { Int($0) }
            if parts.count == 2 {
                screenW = parts[0]
                screenH = parts[1]
                framebuffer = [UInt8](repeating: 0, count: screenW * screenH * 4)
                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }
                    self.delegate?.engine(self, didChangeSize: parts[0], height: parts[1])
                }
            }
        case "editor":
            let type = UInt32(payload) ?? 0
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.delegate?.engine(self, editorType: type)
            }
        case "keyboard":
            let visible = payload == "1"
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.delegate?.engine(self, didToggleKeyboard: visible)
            }
        case "other":
            if payload.hasPrefix("toast ") {
                let parts = payload.split(separator: " ", maxSplits: 2)
                if parts.count == 3 {
                    let message = String(parts[2])
                    DispatchQueue.main.async { [weak self] in
                        guard let self = self else { return }
                        self.delegate?.engine(self, didReceiveStatus: message)
                    }
                }
            } else if payload == "pick" {
                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }
                    self.delegate?.engine(self, didRequestFilePicker: ())
                }
            } else if payload.hasPrefix("url "), let u = URL(string: String(payload.dropFirst(4))) {
                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }
                    self.delegate?.engine(self, didRequestLink: u)
                }
            }
        case "crash":
            if bundledAPK != nil {
                soloFailure = "Сбой Android · открой «Ещё» → «Сеть и журнал»"
                restart(withApk: "")
            }
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.delegate?.engine(self, didReceiveStatus: "App stopped: \(payload.prefix(80))")
            }
        default:
            break
        }
    }

    fileprivate func appendLog(_ line: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.delegate?.engine(self, didAppendLog: line)
        }
    }
}

private func tdOnFrame(
    ctx: UnsafeMutableRawPointer?,
    rgba: UnsafePointer<UInt8>?,
    x: Int32,
    y: Int32,
    w: Int32,
    h: Int32,
    stride: Int,
    isLast: Int32
) {
    guard let ctx = ctx, let rgba = rgba else { return }
    let engine = Unmanaged<TinydroidEngine>.fromOpaque(ctx).takeUnretainedValue()
    engine.handleFrame(rgba: rgba, x: Int(x), y: Int(y), w: Int(w), h: Int(h), stride: stride, isLast: isLast != 0)
}

private func tdOnAudio(ctx: UnsafeMutableRawPointer?, pcm: UnsafePointer<Int16>?, samples: Int) {
    guard let ctx = ctx, let pcm = pcm else { return }
    let engine = Unmanaged<TinydroidEngine>.fromOpaque(ctx).takeUnretainedValue()
    engine.handleAudio(pcm: pcm, samples: samples)
}

private func tdOnEvent(ctx: UnsafeMutableRawPointer?, kind: UnsafePointer<CChar>?, payload: UnsafePointer<CChar>?) {
    guard let ctx = ctx, let kind = kind, let payload = payload else { return }
    let engine = Unmanaged<TinydroidEngine>.fromOpaque(ctx).takeUnretainedValue()
    engine.handleEvent(kind: String(cString: kind), payload: String(cString: payload))
}

private func tdOnLog(ctx: UnsafeMutableRawPointer?, prio: Int32, tag: UnsafePointer<CChar>?, msg: UnsafePointer<CChar>?) {
    guard let ctx = ctx, let tag = tag, let msg = msg else { return }
    let engine = Unmanaged<TinydroidEngine>.fromOpaque(ctx).takeUnretainedValue()
    engine.appendLog("[\(prio)] \(String(cString: tag)): \(String(cString: msg))")
}
