import Foundation

@main
enum ComposeTest {
    static func main() throws {
        let args = CommandLine.arguments
        guard args.count == 6 else { print("compose TEMPLATE APK ICON_DIR NAME OUTPUT"); exit(2) }
        let template = URL(fileURLWithPath:args[1]), apk = URL(fileURLWithPath:args[2])
        var icons = [Int:Data]()
        for n in [120,180] {
            icons[n] = try Data(contentsOf: URL(fileURLWithPath:args[3]).appendingPathComponent("Icon\(n).png"))
        }
        var last = 0.0
        let ipa = try Composer.make(template:template, apk:apk, title:args[4], icons:icons) { value in
            precondition(value >= last && value <= 1)
            last = value
        }
        precondition(last == 1)
        try FileManager.default.moveItem(at:ipa,to:URL(fileURLWithPath:args[5]))
        for invalid in ["  ",String(repeating:"n",count:33)] {
            do {
                _ = try Composer.make(template:template,apk:apk,title:invalid,icons:icons){ _ in }
                fatalError("invalid title accepted")
            } catch Composer.Issue.title {}
        }
        let bad = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".apk")
        defer { try? FileManager.default.removeItem(at: bad) }
        for data in [Data(), Data(repeating:1,count:190), Data([0x50,0x4b,5,6])+Data(repeating:0,count:18)] {
            try data.write(to:bad)
            do { try Composer.validate(bad); fatalError("invalid APK accepted") } catch Composer.Issue.apk {}
        }
        print("IPA generated and negative tests passed")
    }
}
