import Foundation

enum Sesame {
    enum Network: String, CaseIterable {
        case direct = "192.168.4.1"
        case home = "sesame-robot.local"
    }

    enum Action: String, CaseIterable, Identifiable {
        case stand, wave, bow, rest, happy, thinking, sleepy, stop
        var id: String { rawValue }
        var isFace: Bool { [.happy, .thinking, .sleepy].contains(self) }

        static func parse(_ input: String) -> Self? {
            let words = input.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: ".!"))
                .split(whereSeparator: { $0.isWhitespace })
            guard words.count == 2, words[0] == "robot" else { return nil }
            return Self(rawValue: String(words[1]))
        }
    }

    struct Status: Decodable {
        let currentFace: String
        let currentCommand: String
    }

    static func request(_ network: Network, _ action: Action?) throws -> URLRequest {
        let path = action == nil ? "status" : "command"
        let url = URL(string: "http://\(network.rawValue)/api/\(path)")!
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 4)
        request.allowsCellularAccess = false
        if let action {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode([action.isFace ? "face" : "command": action.rawValue])
        }
        return request
    }

    static func result(_ data: Data, code: Int, action: Action?) throws -> String {
        guard code == 200 else { throw URLError(.badServerResponse) }
        let decoder = JSONDecoder()
        if let action {
            struct Receipt: Decodable { let status: String }
            guard try decoder.decode(Receipt.self, from: data).status == "ok" else {
                throw URLError(.badServerResponse)
            }
            return "Robot acknowledged \(action.rawValue)."
        }
        let state = try decoder.decode(Status.self, from: data)
        return "Face • \(state.currentFace)   Motion • \(state.currentCommand.isEmpty ? "idle" : state.currentCommand)"
    }
}
