import Foundation

/// 各平台公开 web 接口共用的 HTTP 工具（常规浏览器 UA + Referer）
enum HTTPClient {

    static let userAgent =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.httpShouldSetCookies = true
        return URLSession(configuration: config)
    }()

    static func getJSON(
        _ urlString: String,
        query: [String: String] = [:],
        headers: [String: String] = [:]
    ) async throws -> [String: Any] {
        let data = try await getData(urlString, query: query, headers: headers)
        return try parseJSON(data)
    }

    static func getData(
        _ urlString: String,
        query: [String: String] = [:],
        headers: [String: String] = [:]
    ) async throws -> Data {
        guard var components = URLComponents(string: urlString) else {
            throw LXError.network("无效的接口地址")
        }
        if !query.isEmpty {
            var items = components.queryItems ?? []
            items.append(contentsOf: query.map { URLQueryItem(name: $0.key, value: $0.value) })
            components.queryItems = items
        }
        guard let url = components.url else {
            throw LXError.network("无效的接口地址")
        }
        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        return try await perform(request)
    }

    static func postFormJSON(
        _ urlString: String,
        form: [String: String],
        headers: [String: String] = [:]
    ) async throws -> [String: Any] {
        guard let url = URL(string: urlString) else {
            throw LXError.network("无效的接口地址")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/x-www-form-urlencoded",
                         forHTTPHeaderField: "Content-Type")
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        request.httpBody = Data(formEncode(form).utf8)
        let data = try await perform(request)
        return try parseJSON(data)
    }

    private static func perform(_ request: URLRequest) async throws -> Data {
        do {
            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse,
               !(200...299).contains(http.statusCode) {
                throw LXError.network("接口返回 HTTP \(http.statusCode)")
            }
            return data
        } catch let error as LXError {
            throw error
        } catch {
            throw LXError.network(error.localizedDescription)
        }
    }

    static func parseJSON(_ data: Data) throws -> [String: Any] {
        // 个别接口会返回 JSONP 或带前缀，做一次容错截取
        var text = String(data: data, encoding: .utf8) ?? ""
        if let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}") {
            text = String(text[start...end])
        }
        guard let jsonData = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: jsonData),
              let dict = object as? [String: Any]
        else {
            throw LXError.network("接口返回数据无法解析")
        }
        return dict
    }

    static func formEncode(_ dict: [String: String]) -> String {
        dict.map { key, value in
            let k = key.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? key
            let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
            let v = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
            return "\(k)=\(v)"
        }.joined(separator: "&")
    }

    static func stripHTML(_ string: String) -> String {
        string.replacingOccurrences(
            of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - JSON 字典便捷访问

extension Dictionary where Key == String, Value == Any {
    func dict(_ key: String) -> [String: Any]? { self[key] as? [String: Any] }
    func array(_ key: String) -> [[String: Any]] {
        (self[key] as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
    }
    func str(_ key: String) -> String? {
        if let value = self[key] as? String, !value.isEmpty { return value }
        if let value = self[key] as? NSNumber { return value.stringValue }
        return nil
    }
    func int(_ key: String) -> Int? {
        if let value = self[key] as? NSNumber { return value.intValue }
        if let value = self[key] as? String { return Int(value) }
        return nil
    }
    func int64(_ key: String) -> Int64? {
        if let value = self[key] as? NSNumber { return value.int64Value }
        if let value = self[key] as? String { return Int64(value) }
        return nil
    }
}
