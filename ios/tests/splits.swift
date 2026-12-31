import Foundation
@main
enum Check {
    static func main() throws {
        let urls = CommandLine.arguments.dropFirst().map { URL(fileURLWithPath: $0) }
        let path = try SplitArchive.build(urls)
        print(path.path)
        do { _ = try SplitArchive.build([urls[0], urls[0]]); fatalError("duplicate accepted") }
        catch SplitArchive.Problem.invalid {}
        do { _ = try SplitArchive.build([urls[1]]); fatalError("single accepted") }
        catch SplitArchive.Problem.selection {}
    }
}
