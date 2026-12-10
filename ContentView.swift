import SwiftUI
import WebKit

struct ContentView: View {
    @AppStorage("serverUrl") private var serverUrl = "https://only-devalue-lyricism.ngrok-free.dev"
    @AppStorage("studentId") private var studentId = "STU_01"
    @AppStorage("apiToken") private var apiToken = ""

    @State private var urlInput = "https://www.google.com"
    @State private var currentUrl = URL(string: "https://www.google.com")!
    @State private var isRegistered = false
    @State private var statusText = "Enter Student ID & tap Grant Permission"
    @State private var activeSessionId: Int? = nil
    @State private var lastTick = Date()

    let timer = Timer.publish(every: 3, on: .main, in: .common).autoconnect()

    var body: some View {
        NavigationView {
            VStack(spacing: 10) {
                if !isRegistered {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Student Text-Only Study Browser (iOS)")
                            .font(.headline)
                        Text("Logs visited URLs, search queries, open time & duration. No screenshots.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        TextField("Server URL", text: $serverUrl)
                            .textFieldStyle(RoundedBorderTextFieldStyle())
                            .autocapitalization(.none)
                        TextField("Student ID (e.g. STU_01)", text: $studentId)
                            .textFieldStyle(RoundedBorderTextFieldStyle())
                            .autocapitalization(.allCharacters)
                        Button("Grant Permission & Start") {
                            registerStudent()
                        }
                        .buttonStyle(.borderedProminent)
                        Text(statusText).font(.footnote).foregroundColor(.blue)
                    }
                    .padding()
                } else {
                    HStack {
                        TextField("Search or enter URL", text: $urlInput)
                            .textFieldStyle(RoundedBorderTextFieldStyle())
                            .autocapitalization(.none)
                            .onSubmit { navigateToInput() }
                        Button("Go") { navigateToInput() }
                    }
                    .padding(.horizontal)

                    TrackedWebView(url: currentUrl) { loadedUrl in
                        startUrlSession(rawUrl: loadedUrl)
                    }
                }
            }
            .navigationTitle("EduMonitor iOS")
            .onReceive(timer) { _ in
                sendHeartbeat()
            }
        }
    }

    private func navigateToInput() {
        let trimmed = urlInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://"), let u = URL(string: trimmed) {
            currentUrl = u
        } else if let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
                  let u = URL(string: "https://www.google.com/search?q=\(encoded)") {
            currentUrl = u
        }
    }

    private func extractSearchQuery(from rawUrl: String) -> String? {
        guard let components = URLComponents(string: rawUrl),
              let host = components.host else { return nil }
        if host.contains("google.") || host.contains("bing.com") || host.contains("duckduckgo.com") {
            return components.queryItems?.first(where: { $0.name == "q" })?.value
        }
        return nil
    }

    private func registerStudent() {
        let base = serverUrl.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let cleanId = studentId.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard let endpoint = URL(string: "\(base)/api/register") else { return }
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("true", forHTTPHeaderField: "ngrok-skip-browser-warning")
        let body: [String: Any] = ["student_id": cleanId, "platform": "iOS"]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        URLSession.shared.dataTask(with: req) { data, _, _ in
            guard let data = data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let token = json["api_token"] as? String else {
                DispatchQueue.main.async { statusText = "Failed to connect to server" }
                return
            }
            DispatchQueue.main.async {
                studentId = cleanId
                apiToken = token
                isRegistered = true
                startUrlSession(rawUrl: currentUrl.absoluteString)
            }
        }.resume()
    }

    private func startUrlSession(rawUrl: String) {
        let base = serverUrl.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let endpoint = URL(string: "\(base)/api/session/start") else { return }
        lastTick = Date()
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("true", forHTTPHeaderField: "ngrok-skip-browser-warning")
        let body: [String: Any] = [
            "student_id": studentId,
            "platform": "iOS",
            "app_name": "EduMonitor Browser",
            "url": rawUrl,
            "search_query": extractSearchQuery(from: rawUrl) ?? NSNull()
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        URLSession.shared.dataTask(with: req) { data, _, _ in
            if let data = data,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let sid = json["session_id"] as? Int {
                DispatchQueue.main.async { activeSessionId = sid }
            }
        }.resume()
    }

    private func sendHeartbeat() {
        guard isRegistered, let sid = activeSessionId else { return }
        let elapsed = Int(Date().timeIntervalSince(lastTick))
        lastTick = Date()
        guard elapsed > 0 else { return }

        let base = serverUrl.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let endpoint = URL(string: "\(base)/api/session/heartbeat") else { return }
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("true", forHTTPHeaderField: "ngrok-skip-browser-warning")
        let body: [String: Any] = ["session_id": sid, "elapsed_seconds": elapsed]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        URLSession.shared.dataTask(with: req).resume()
    }
}

struct TrackedWebView: UIViewRepresentable {
    let url: URL
    let onUrlChanged: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onUrlChanged: onUrlChanged) }

    func makeUIView(context: Context) -> WKWebView {
        let webView = WKWebView()
        webView.navigationDelegate = context.coordinator
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        if uiView.url != url {
            uiView.load(URLRequest(url: url))
        }
    }

    class Coordinator: NSObject, WKNavigationDelegate {
        let onUrlChanged: (String) -> Void
        init(onUrlChanged: @escaping (String) -> Void) { self.onUrlChanged = onUrlChanged }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            if let current = webView.url?.absoluteString {
                onUrlChanged(current)
            }
        }
    }
}
