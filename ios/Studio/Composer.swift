import Foundation

// No guest code is executed during an export. Read the central directory only,
// check ZIP structure and common split filenames, and stream the original APK unchanged.
enum Composer {
    enum Issue: LocalizedError {
        case apk, large, runtime, title, icon, split
        var errorDescription: String? {
            switch self {
            case .apk: return "Нужен отдельный APK с AndroidManifest.xml."
            case .large: return "Размер IPA должен быть меньше 4 ГБ."
            case .runtime: return "Шаблон Tinydroid повреждён."
            case .title: return "Введи название длиной от 1 до 32 символов."
            case .icon: return "Не удалось подготовить иконку."
            case .split: return "Выбери единый APK. Отдельные модули устанавливаются через Tinydroid 3."
            }
        }
    }

    struct Directory {
        let start: UInt64
        let count: UInt16
        let data: Data
        let names: Set<String>
    }

    static func directory(_ file: FileHandle) throws -> Directory {
        let length = try file.seekToEnd()
        guard length >= 22, length < UInt32.max else { throw Issue.apk }
        let base = length - min(65557, length)
        try file.seek(toOffset: base)
        guard let tail = try file.read(upToCount: Int(length-base)), tail.count == Int(length-base),
              let e = stride(from: tail.count-22, through: 0, by: -1).first(where: {
                tail.u32($0) == 0x06054b50 && $0+22+Int(tail.u16($0+20)) == tail.count
              }) else { throw Issue.apk }
        let count = tail.u16(e+10), size = Int(tail.u32(e+12)), start = UInt64(tail.u32(e+16))
        guard tail.u32(e+4) == 0, count == tail.u16(e+8), count > 0, size <= 16*1024*1024,
              start + UInt64(size) == base + UInt64(e) else { throw Issue.apk }
        try file.seek(toOffset: start)
        guard let table = try file.read(upToCount: size), table.count == size else { throw Issue.apk }
        var offset = 0
        var names = Set<String>()
        for _ in 0..<count {
            guard offset+46 <= size, table.u32(offset) == 0x02014b50,
                  table.u16(offset+8) & 1 == 0, UInt64(table.u32(offset+42)) < start else { throw Issue.apk }
            let a = offset+46, b = a+Int(table.u16(offset+28))
            offset = b+Int(table.u16(offset+30))+Int(table.u16(offset+32))
            guard b > a, offset <= size else { throw Issue.apk }
            let name = String(decoding: table[a..<b], as: UTF8.self)
            names.insert(name)
        }
        guard offset == size else { throw Issue.apk }
        return Directory(start: start, count: count, data: table, names: names)
    }

    static func validate(_ url: URL) throws {
        guard url.pathExtension.lowercased() == "apk" else { throw Issue.apk }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let table = try directory(handle)
        guard table.names.contains("AndroidManifest.xml") else { throw Issue.apk }
        if url.lastPathComponent.lowercased().hasPrefix("split_config.") { throw Issue.split }
    }

    static func make(template: URL, apk: URL, title: String, icons: [Int:Data],
                     progress: @escaping (Double) -> Void) throws -> URL {
        let label = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...32).contains(label.count), label.rangeOfCharacter(from: .controlCharacters) == nil else { throw Issue.title }
        try validate(apk)
        let runtime = try FileHandle(forReadingFrom: template)
        defer { try? runtime.close() }
        let prefix = "Payload/Tinydroid.app/"
        guard let seed = try? directory(runtime), seed.count < 65000,
              seed.names.contains(prefix+"Tinydroid"), seed.names.contains(prefix+"image/system/framework/tinydroid.dex"),
              !seed.names.contains(prefix+"Info.plist"), !seed.names.contains(prefix+"Guest.apk") else { throw Issue.runtime }
        let uid = UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "")
        let spec: [String:Any] = [
            "CFBundleDisplayName":label, "CFBundleName":label, "CFBundleExecutable":"Tinydroid",
            "CFBundleIdentifier":"io.tinydroid.solo.a"+uid, "CFBundleDevelopmentRegion":"en",
            "CFBundlePackageType":"APPL", "CFBundleInfoDictionaryVersion":"6.0", "CFBundleVersion":"5",
            "NSCameraUsageDescription":"Сделать снимок и передать его открытому Android-приложению после подтверждения.",
            "NSBluetoothAlwaysUsageDescription":"Поиск BLE-устройств и подключение к выбранному устройству для открытого Android-приложения.",
            "NSBluetoothPeripheralUsageDescription":"Подключение к BLE-устройствам для открытого Android-приложения.",
            "CFBundleShortVersionString":"1.0", "MinimumOSVersion":"16.0", "UILaunchScreen":[String:String](),
            "CFBundleSupportedPlatforms":["iPhoneOS"], "UIDeviceFamily":[1], "LSRequiresIPhoneOS":true,
            "UIRequiredDeviceCapabilities":["arm64"], "CADisableMinimumFrameDurationOnPhone":true,
            "UISupportedInterfaceOrientations":["UIInterfaceOrientationPortrait","UIInterfaceOrientationLandscapeLeft","UIInterfaceOrientationLandscapeRight"],
            "CFBundleIcons":["CFBundlePrimaryIcon":["CFBundleIconFiles":["AppIcon60x60"],"UIPrerenderedIcon":true] as [String:Any]],
            "CFBundleIconFiles":["AppIcon60x60@2x.png","AppIcon60x60@3x.png"]
        ]
        let fm = FileManager.default
        let staging = fm.temporaryDirectory.appendingPathComponent(uid, isDirectory:true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: staging) }
        let info = staging.appendingPathComponent("Info.plist")
        try PropertyListSerialization.data(fromPropertyList: spec, format:.binary, options:0).write(to:info)
        var files = [apk,info]
        for scale in [2,3] {
            let file = staging.appendingPathComponent("AppIcon60x60@\(scale)x.png")
            guard let contents = icons[60*scale], !contents.isEmpty else { throw Issue.icon }
            try contents.write(to:file)
            files.append(file)
        }
        return try SplitArchive.write(files, seed:.init(start:seed.start, count:seed.count, data:seed.data), template:runtime, progress:progress)
    }
}

private extension Data {
    func u16(_ i:Int) -> UInt16 { UInt16(self[i]) | UInt16(self[i+1]) << 8 }
    func u32(_ i:Int) -> UInt32 { UInt32(u16(i)) | UInt32(u16(i+2)) << 16 }
}
