import Foundation

/// A temporary, stored ZIP feeds the normal Android installer. It chooses the
/// applicable splits and checks package identity and signatures. APK bytes are
/// never edited. Only one chunk plus the central directory is held in memory.
enum SplitArchive {
    enum Problem: LocalizedError {
        case selection, size, invalid
        var errorDescription: String? {
            switch self {
            case .selection: return "Выбери base.apk и части одного приложения."
            case .size: return "Для набора от 4 ГБ выбери готовый архив APKS."
            case .invalid: return "Проверь, что все части — разные APK одного приложения."
            }
        }
    }

    static func build(_ urls: [URL]) throws -> URL {
        let names = urls.map { $0.lastPathComponent.lowercased() }
        guard urls.count > 1, urls.count <= 1024, names.contains("base.apk"),
              names.allSatisfy({ $0.hasSuffix(".apk") }) else { throw Problem.selection }
        guard Set(names).count == names.count else { throw Problem.invalid }

        return try write(urls)
    }

    struct Seed {
        let start: UInt64
        let count: UInt16
        let data: Data
    }

    static func write(_ urls: [URL], seed: Seed? = nil, template: FileHandle? = nil,
                      progress: (Double) -> Void = { _ in }) throws -> URL {
        let fm = FileManager.default
        let path = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString + (seed == nil ? ".apks" : ".ipa"))
        guard fm.createFile(atPath: path.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        var completed = false
        defer { if !completed { try? fm.removeItem(at: path) } }
        let file = try FileHandle(forWritingTo: path)
        defer { try? file.close() }
        var directory = seed?.data ?? Data()
        var offset: UInt64 = seed?.start ?? 0
        let entries = Int(seed?.count ?? 0) + urls.count
        guard entries < 65535 else { throw Problem.size }
        if let template = template {
            try template.seek(toOffset: 0)
            var left = offset
            while left > 0 {
                guard let part = try template.read(upToCount: Int(min(left, 524288))), !part.isEmpty else { throw Problem.invalid }
                try file.write(contentsOf: part)
                left -= UInt64(part.count)
                progress(0.25 * (1 - Double(left)/Double(offset)))
            }
        }
        for (index,url) in urls.enumerated() {
            let leaf = index == 0 && seed != nil ? "Guest.apk" : url.lastPathComponent
            let name = Data((seed == nil ? leaf : "Payload/Tinydroid.app/" + leaf).utf8)
            guard name.count < 1024, !url.lastPathComponent.contains("\\") else { throw Problem.invalid }
            let source = try FileHandle(forReadingFrom: url)
            defer { try? source.close() }
            let length = try source.seekToEnd()
            guard length > 0 else { throw Problem.invalid }
            guard length < UInt32.max, offset + length + UInt64(name.count) + 30 < UInt32.max else { throw Problem.size }
            try source.seek(toOffset: 0)
            let start = offset
            var common = Data()
            common.put16(20)
            common.put16(0x800)
            common.put16(0)
            common.put16(0)
            common.put16(0x21)
            common.put32(0)
            common.put32(UInt32(length))
            common.put32(UInt32(length))
            common.put16(UInt16(name.count))
            common.put16(0)
            var header = Data()
            header.put32(0x04034b50)
            header.append(common)
            header.append(name)
            try file.write(contentsOf: header)
            offset += UInt64(header.count)
            var checksum: UInt32 = 0
            var left = length
            while left > 0 {
                let size = Int(min(left, 512 * 1024))
                guard let block = try source.read(upToCount: size), !block.isEmpty else { throw Problem.invalid }
                checksum = block.withUnsafeBytes {
                    UInt32(crc32(UInt(checksum), $0.bindMemory(to: UInt8.self).baseAddress, UInt32(block.count)))
                }
                try file.write(contentsOf: block)
                left -= UInt64(block.count)
                if seed != nil && index == 0 { progress(0.25 + 0.74 * (1 - Double(left)/Double(length))) }
            }
            offset += length
            var sum = Data()
            sum.put32(checksum)
            try file.seek(toOffset: start + 14)
            try file.write(contentsOf: sum)
            try file.seek(toOffset: offset)
            common.replaceSubrange(10..<14, with: sum)
            directory.put32(0x02014b50)
            directory.put16(20)
            directory.append(common)
            directory.put16(0)
            directory.put16(0)
            directory.put16(0)
            directory.put32(0)
            directory.put32(UInt32(start))
            directory.append(name)
        }
        guard offset + UInt64(directory.count) + 22 < UInt32.max else { throw Problem.size }
        var end = Data()
        end.put32(0x06054b50)
        end.put32(0)
        end.put16(UInt16(entries))
        end.put16(UInt16(entries))
        end.put32(UInt32(directory.count))
        end.put32(UInt32(offset))
        end.put16(0)
        try file.write(contentsOf: directory)
        try file.write(contentsOf: end)
        try file.synchronize()
        completed = true
        progress(1)
        return path
    }
}

private extension Data {
    mutating func put16(_ n: UInt16) {
        Swift.withUnsafeBytes(of: n.littleEndian) { append(contentsOf: $0) }
    }
    mutating func put32(_ n: UInt32) {
        Swift.withUnsafeBytes(of: n.littleEndian) { append(contentsOf: $0) }
    }
}
