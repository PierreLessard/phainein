import Foundation
import PhaineinCore

// Usage: phainein-rules <filter-list.txt> [--max N] [--out DIR]
// Compiles an Adblock-syntax list the same way the app does, prints stats and timing,
// and optionally writes the WebKit JSON chunks for inspection.
var args = Array(CommandLine.arguments.dropFirst())
@MainActor func take(_ flag: String) -> String? {
    guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
    defer { args.removeSubrange(i...(i + 1)) }
    return args[i + 1]
}
let max = take("--max").flatMap(Int.init) ?? ContentRuleCompiler.webKitRuleLimit
let outDir = take("--out")
guard let path = args.first, let text = try? String(contentsOfFile: path, encoding: .utf8) else {
    FileHandle.standardError.write(Data("usage: phainein-rules <list.txt> [--max N] [--out DIR]\n".utf8))
    exit(2)
}
let start = Date()
let result = try ContentRuleCompiler(maxRulesPerList: max).compile(text)
let elapsed = Date().timeIntervalSince(start)
print(result.stats)
print(String(format: "compiled in %.0f ms, %d bytes of JSON", elapsed * 1000, result.chunks.reduce(0) { $0 + $1.utf8.count }))
if let outDir {
    try FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
    for (i, chunk) in result.chunks.enumerated() {
        try chunk.write(toFile: "\(outDir)/chunk-\(i).json", atomically: true, encoding: .utf8)
    }
}
