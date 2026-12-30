import Foundation
import Network

enum APIError: LocalizedError {
    case server(Int, String)
    case network(String)

    var errorDescription: String? {
        switch self {
        case .server(let code, let msg): return "\(msg) (\(code))"
        case .network(let msg): return "网络连接失败：\(msg)"
        }
    }
}

final class APIClient {
    static let shared = APIClient()
    private let defaults = UserDefaults.standard
    private let monitor = NWPathMonitor()
    private var pathStatus: NWPath.Status = .requiresConnection
    private var decoder: JSONDecoder { JSONDecoder() }

    init() {
        monitor.pathUpdateHandler = { [weak self] path in self?.pathStatus = path.status }
        monitor.start(queue: DispatchQueue(label: "berrychic.network"))
    }

    var baseURL: String {
        get {
            let raw = defaults.string(forKey: "base_url") ?? "https://berrychic.site"
            return raw.isEmpty ? "https://berrychic.site" : raw.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        }
        set { defaults.set(newValue.trimmingCharacters(in: CharacterSet(charactersIn: "/")), forKey: "base_url") }
    }

    var token: String {
        get { defaults.string(forKey: "token") ?? "" }
        set { defaults.set(newValue, forKey: "token") }
    }

    var userName: String {
        get { defaults.string(forKey: "user_name") ?? "" }
        set { defaults.set(newValue, forKey: "user_name") }
    }

    var isLoggedIn: Bool { !token.isEmpty }
    var isOnline: Bool { pathStatus == .satisfied }

    var lastSync: String {
        get { defaults.string(forKey: "last_sync") ?? "尚未同步" }
        set { defaults.set(newValue, forKey: "last_sync") }
    }

    var orderSeq: Int {
        get { defaults.integer(forKey: "order_seq") }
        set { defaults.set(newValue, forKey: "order_seq") }
    }

    func request(_ method: String, _ path: String, body: Any? = nil) async throws -> Any {
        guard let url = URL(string: baseURL + path) else { throw APIError.network("服务器地址无效") }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 25
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        if !token.isEmpty { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body = body {
            req.httpBody = try JSONSerialization.data(withJSONObject: body, options: [])
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: req)
        } catch {
            throw APIError.network(error.localizedDescription)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let fallback: Any = [String: Any]()
        let obj = (try? JSONSerialization.jsonObject(with: data)) ?? fallback
        if status >= 400 {
            let msg = (obj as? [String: Any])?["error"] as? String ?? "请求失败(\(status))"
            throw APIError.server(status, msg)
        }
        return obj
    }

    func login(username: String, password: String) async throws {
        let res = try await request("POST", "/api/auth/login",
                                    body: ["username": username, "password": password]) as? [String: Any] ?? [:]
        guard let token = res["token"] as? String, !token.isEmpty else {
            throw APIError.server(401, "登录返回缺少凭据")
        }
        self.token = token
        let user = res["user"] as? [String: Any] ?? [:]
        self.userName = (user["name"] as? String) ?? (user["username"] as? String) ?? "已登录"
    }

    func logout() async {
        try? await request("POST", "/api/auth/logout")
        token = ""
        userName = ""
    }

    func fetchProducts() async throws -> [Product] {
        let arr = try await request("GET", "/api/products") as? [[String: Any]] ?? []
        return arr.compactMap { dict in
            guard let data = try? JSONSerialization.data(withJSONObject: dict) else { return nil }
            return try? decoder.decode(Product.self, from: data)
        }
    }

    func fetchCustomers() async throws -> [Customer] {
        let arr = try await request("GET", "/api/customers") as? [[String: Any]] ?? []
        return arr.compactMap { dict in
            guard let data = try? JSONSerialization.data(withJSONObject: dict) else { return nil }
            return try? decoder.decode(Customer.self, from: data)
        }
    }

    func createOrder(_ order: SalesOrder) async throws {
        let dict = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(order))) as? [String: Any] ?? [:]
        _ = try await request("POST", "/api/orders", body: dict)
    }

    func createProductsBatch(payload: [String: Any]) async throws -> [Product] {
        let res = try await request("POST", "/api/products/batch", body: payload) as? [String: Any] ?? [:]
        let arr = res["products"] as? [[String: Any]] ?? []
        return arr.compactMap { dict in
            guard let data = try? JSONSerialization.data(withJSONObject: dict) else { return nil }
            return try? decoder.decode(Product.self, from: data)
        }
    }
}
