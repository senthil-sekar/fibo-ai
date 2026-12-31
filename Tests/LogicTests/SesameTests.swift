import Foundation

func testSesame() throws {
    precondition(Sesame.Action.parse(" Robot wave! ") == .wave)
    for invalid in ["robot forward", "robot left", "wave", "robot wave then dance", "robot stop now"] {
        precondition(Sesame.Action.parse(invalid) == nil)
    }
    let status = try Sesame.request(.home, nil)
    precondition(status.httpMethod == "GET" && status.url?.absoluteString == "http://sesame-robot.local/api/status")
    let reply = try Sesame.result(Data(#"{"currentCommand":"","currentFace":"happy"}"#.utf8), code: 200, action: nil)
    precondition(reply.contains("happy") && reply.contains("idle"))
    for action in Sesame.Action.allCases {
        let request = try Sesame.request(.direct, action)
        precondition(request.httpMethod == "POST" && request.url?.absoluteString == "http://192.168.4.1/api/command")
        let key = ["happy", "thinking", "sleepy"].contains(action.rawValue) ? "face" : "command"
        precondition(request.httpBody == Data("{\"\(key)\":\"\(action.rawValue)\"}".utf8))
        let data = Data(#"{"status":"ok"}"#.utf8)
        _ = try Sesame.result(data, code: 200, action: action)
        precondition((try? Sesame.result(data, code: 409, action: action)) == nil)
        precondition((try? Sesame.result(Data("{}".utf8), code: 200, action: action)) == nil)
    }
}
