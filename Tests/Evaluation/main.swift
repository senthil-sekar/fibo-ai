import Foundation

let args = Array(CommandLine.arguments.dropFirst())
guard args.count == 5, ["smoke", "full", "benchmark"].contains(args[0]),
      let index = Int(args[1]), let count = Int(args[2]), count > 0, (0..<count).contains(index) else {
    print("Usage: fibo-eval-core smoke|full|benchmark SHARD_INDEX SHARD_COUNT CONTRACTS_JSONL RESULTS_JSONL")
    exit(2)
}
let encoder = JSONEncoder()
encoder.outputFormatting = [.sortedKeys]
let decoder = JSONDecoder()

do {
    let extras = try String(contentsOfFile: args[3], encoding: .utf8)
        .split(whereSeparator: \.isNewline)
        .map { try decoder.decode(EvalContract.self, from: Data($0.utf8)) }
    let all = args[0] == "benchmark" ? extras : extras + EvalCases.generated(full: args[0] == "full")
    guard Set(all.map(\.id)).count == all.count else {
        print("Duplicate case IDs")
        exit(2)
    }
    let cases = all.filter { EvalShard.index(family: $0.family, count: count) == index }
    let path = URL(fileURLWithPath: args[4])
    try Data().write(to: path, options: .withoutOverwriting)
    let output = try FileHandle(forWritingTo: path)
    let start = ProcessInfo.processInfo.systemUptime
    var rows: [EvalRow] = []
    for item in cases {
        let actual = item.observed()
        let issues = actual == item.expected ? [] : ["Expected \(item.expected); received \(actual)"]
        let row = EvalRow(id: item.id, family: item.family, category: item.check.rawValue,
                          critical: item.critical, status: issues.isEmpty ? .pass : .fail, issues: issues)
        try output.write(contentsOf: encoder.encode(row))
        try output.write(contentsOf: Data([10]))
        if !issues.isEmpty { print("\(item.id): \(issues.joined(separator: "; "))") }
        rows.append(row)
    }
    try output.close()
    let verdict = EvalVerdict.evaluate(expected: cases.map(\.id), rows: rows, floors: [:])
    print("Deterministic \(rows.count) cases / \(Set(rows.map(\.family)).count) families in \(ProcessInfo.processInfo.systemUptime - start)s; \(verdict)")
    exit(Int32(verdict.rawValue))
} catch {
    print("Evaluation incomplete: \(error)")
    exit(2)
}
