import SwiftUI

private final class SesameTransport: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    static func send(_ network: Sesame.Network, _ action: Sesame.Action?) async throws -> String {
        try PrivacyPolicy.requireConnection()
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 6
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(for: Sesame.request(network, action), delegate: SesameTransport())
        return try Sesame.result(data, code: (response as? HTTPURLResponse)?.statusCode ?? 0, action: action)
    }
}

struct SesameView: View {
    let suggestion: Sesame.Action?
    @Environment(\.dismiss) private var dismiss
    @AppStorage("sesameNetwork") private var network = Sesame.Network.direct
    @State private var connected = false
    @State private var message = "Check the connection before sending a pose."
    @State private var pending: Task<Void, Never>?
    @State private var stopping = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Wi-Fi", selection: $network) {
                        Text("Sesame-Controller").tag(Sesame.Network.direct)
                        Text("Home").tag(Sesame.Network.home)
                    }
                    .disabled(pending != nil)
                    .onChange(of: network) {
                        connected = false
                        message = "Check the new connection."
                    }
                    Button("Check connection") { send(nil) }.disabled(pending != nil)
                    Text(message).font(.callout).accessibilityLabel(message)
                } footer: {
                    Text("Join the robot’s Wi-Fi or use the same trusted home network. Fibo sends only the selected action over unencrypted HTTP to \(network.rawValue).")
                }
                Section {
                    Button("Stop", systemImage: "stop.fill", role: .destructive) { send(.stop) }
                        .disabled(stopping)
                }
                if let suggestion, suggestion != .stop {
                    Section("From chat") {
                        Button("Send \(suggestion.rawValue)") { send(suggestion) }
                            .disabled(!connected || pending != nil)
                    }
                }
                actions("OLED face", faces: true)
                actions("One-time pose", faces: false)
            }
            .navigationTitle("Sesame robot")
            .toolbar { Button("Done") { dismiss() } }
            .onDisappear { pending?.cancel() }
        }
    }

    private func actions(_ title: String, faces: Bool) -> some View {
        Section(title) {
            ForEach(Sesame.Action.allCases.filter { $0 != .stop && $0.isFace == faces }) { action in
                Button(action.rawValue.capitalized) { send(action) }
            }
        }.disabled(!connected || pending != nil)
    }

    private func send(_ action: Sesame.Action?) {
        pending?.cancel()
        stopping = action == .stop
        message = action == nil ? "Checking…" : "Sending…"
        pending = Task { @MainActor in
            do {
                let reply = try await SesameTransport.send(network, action)
                guard !Task.isCancelled else { return }
                message = reply
                if action == nil { connected = true }
            } catch {
                guard !Task.isCancelled else { return }
                connected = false
                message = action == .stop ? "Stop unconfirmed. Use the robot’s power switch." : error.localizedDescription
            }
            stopping = false
            pending = nil
        }
    }
}
