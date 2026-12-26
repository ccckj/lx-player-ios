import Foundation
import JavaScriptCore

/// 单个洛雪音源脚本的运行时。
///
/// 用 JavaScriptCore 沙盒执行脚本，注入 `globalThis.lx` API
/// （EVENT_NAMES / on / send / request / utils / currentScriptInfo），
/// 与洛雪桌面/移动版的自定义源协议保持一致：
/// - 脚本注册 `lx.on('request', handler)`，handler 返回 Promise<直链>
/// - 脚本调用 `lx.send('inited', { sources: {...} })` 声明平台与音质
/// - 脚本只能通过 `lx.request` 发网络请求（桥接到 URLSession）
///
/// 所有 JSContext 访问都串行化在专用队列上（JSContext 非线程安全）。
final class LXSourceEngine {

    let metadata: ScriptMetadata
    private let script: String
    private let queue = DispatchQueue(label: "com.bin.lxplayer.source-engine")
    private var context: JSContext?
    private var session: URLSession?

    private(set) var declared: [DeclaredSource] = []
    private(set) var updateAlertMessage: String?
    private var inited = false
    private var initContinuation: CheckedContinuation<[DeclaredSource], Error>?
    private var initTimeout: DispatchWorkItem?
    private var lastException: String?

    private var requestTasks: [Int: URLSessionDataTask] = [:]
    private var timers: [Int: DispatchWorkItem] = [:]

    init(script: String, metadata: ScriptMetadata) {
        self.script = script
        self.metadata = metadata
    }

    deinit {
        session?.invalidateAndCancel()
    }

    // MARK: - 初始化

    /// 执行脚本并等待其发送 inited 事件，返回声明的平台能力
    func initialize(timeout: TimeInterval = 15) async throws -> [DeclaredSource] {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                if self.inited {
                    continuation.resume(returning: self.declared)
                    return
                }
                self.initContinuation = continuation
                let work = DispatchWorkItem { [weak self] in
                    guard let self, let cont = self.initContinuation else { return }
                    self.initContinuation = nil
                    cont.resume(throwing: LXError.scriptInitFailed(
                        self.lastException ?? "脚本未在 \(Int(timeout)) 秒内发送 inited 事件"))
                }
                self.initTimeout = work
                self.queue.asyncAfter(deadline: .now() + timeout, execute: work)
                self.startContext()
            }
        }
    }

    private func startContext() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 60
        config.httpShouldSetCookies = true
        session = URLSession(configuration: config)

        guard let ctx = JSContext() else {
            failInit("无法创建 JavaScript 上下文")
            return
        }
        context = ctx
        ctx.name = "LXSource-\(metadata.name)"
        ctx.exceptionHandler = { [weak self] _, exception in
            let message = exception?.toString() ?? "未知脚本错误"
            self?.queue.async {
                self?.lastException = message
                if self?.inited == false {
                    self?.failInit(message)
                }
            }
        }
        installNativeBridges(ctx)
        let info: [String: Any] = [
            "name": metadata.name,
            "description": metadata.description,
            "version": metadata.version,
            "author": metadata.author,
            "homepage": metadata.homepage,
            "rawScript": script,
        ]
        let infoJSON = Self.jsonString(info)
        ctx.setObject(infoJSON, forKeyedSubscript: "__lx_scriptInfoJSON" as NSString)
        _ = ctx.evaluateScript(Self.bootstrapJS, withSourceURL: URL(string: "lx://bootstrap.js"))
        if let exception = ctx.exception {
            failInit(exception.toString() ?? "引导脚本执行失败")
            ctx.exception = nil
            return
        }
        _ = ctx.evaluateScript(script, withSourceURL: URL(string: "lx://source.js"))
        if let exception = ctx.exception {
            let message = exception.toString() ?? "脚本执行失败"
            ctx.exception = nil
            if !inited { failInit(message) }
        }
    }

    private func failInit(_ message: String) {
        initTimeout?.cancel()
        if let cont = initContinuation {
            initContinuation = nil
            cont.resume(throwing: LXError.scriptInitFailed(message))
        }
    }

    private func handleInited(_ data: [String: Any]) {
        guard !inited else { return }
        inited = true
        initTimeout?.cancel()
        var result: [DeclaredSource] = []
        if let sources = data["sources"] as? [String: Any] {
            for (key, value) in sources {
                guard let platform = Platform(rawValue: key),
                      let dict = value as? [String: Any] else { continue }
                let actions = (dict["actions"] as? [Any])?.compactMap { $0 as? String } ?? ["musicUrl"]
                let qualityStrings = (dict["qualitys"] as? [Any])?.compactMap { $0 as? String } ?? []
                let qualities = qualityStrings.compactMap { Quality(rawValue: $0) }
                result.append(DeclaredSource(
                    platform: platform,
                    name: (dict["name"] as? String) ?? platform.displayName,
                    actions: actions,
                    qualities: qualities.isEmpty ? [.k128] : qualities
                ))
            }
        }
        declared = result.sorted { $0.platform.rawValue < $1.platform.rawValue }
        if let cont = initContinuation {
            initContinuation = nil
            if declared.isEmpty {
                cont.resume(throwing: LXError.scriptInitFailed("脚本未声明任何支持的平台"))
            } else {
                cont.resume(returning: declared)
            }
        }
    }

    // MARK: - 取链

    /// 向脚本请求某首歌指定音质的播放直链（20 秒超时，与洛雪宿主一致）
    func resolveMusicURL(song: Song, quality: Quality, timeout: TimeInterval = 20) async throws -> URL {
        let payload: [String: Any] = [
            "source": song.platform.rawValue,
            "action": "musicUrl",
            "info": [
                "type": quality.rawValue,
                "musicInfo": song.lxMusicInfo(),
            ],
        ]
        let payloadJSON = Self.jsonString(payload)
        return try await withCheckedThrowingContinuation { continuation in
            queue.async {
                guard self.inited, let ctx = self.context else {
                    continuation.resume(throwing: LXError.scriptInitFailed("音源尚未初始化"))
                    return
                }
                var finished = false
                let finish: (Result<URL, Error>) -> Void = { result in
                    guard !finished else { return }
                    finished = true
                    continuation.resume(with: result)
                }
                let timeoutWork = DispatchWorkItem {
                    finish(.failure(LXError.timeout))
                }
                self.queue.asyncAfter(deadline: .now() + timeout, execute: timeoutWork)

                guard let hostRequest = ctx.objectForKeyedSubscript("__lx_hostRequest"),
                      let promise = hostRequest.call(withArguments: [payloadJSON])
                else {
                    timeoutWork.cancel()
                    finish(.failure(LXError.resolveFailed("脚本未注册 request 处理器")))
                    return
                }
                let onSuccess: @convention(block) (JSValue) -> Void = { value in
                    timeoutWork.cancel()
                    if let urlString = Self.extractURLString(value),
                       let url = URL(string: urlString),
                       let scheme = url.scheme?.lowercased(),
                       scheme == "http" || scheme == "https" {
                        finish(.success(url))
                    } else {
                        finish(.failure(LXError.resolveFailed("脚本返回的不是有效直链")))
                    }
                }
                let onFailure: @convention(block) (JSValue) -> Void = { value in
                    timeoutWork.cancel()
                    let message = value.objectForKeyedSubscript("message")?.toString()
                        ?? value.toString() ?? "脚本拒绝了请求"
                    finish(.failure(LXError.resolveFailed(message)))
                }
                promise.invokeMethod("then", withArguments: [onSuccess, onFailure])
            }
        }
    }

    private static func extractURLString(_ value: JSValue) -> String? {
        if value.isString { return value.toString() }
        if value.isObject {
            for key in ["url", "data", "link"] {
                if let field = value.objectForKeyedSubscript(key), field.isString {
                    return field.toString()
                }
            }
        }
        return nil
    }

    // MARK: - 原生桥

    private static func ints(from value: JSValue) -> [UInt8] {
        guard value.isArray, let array = value.toArray() else { return [] }
        return array.map { UInt8(truncatingIfNeeded: ($0 as? NSNumber)?.intValue ?? 0) }
    }

    private func installNativeBridges(_ ctx: JSContext) {
        let md5: @convention(block) (String) -> String = { LXCrypto.md5Hex($0) }
        ctx.setObject(md5, forKeyedSubscript: "__lx_md5" as NSString)

        let randomBytes: @convention(block) (Int) -> [Int] = {
            LXCrypto.randomBytes($0).map { Int($0) }
        }
        ctx.setObject(randomBytes, forKeyedSubscript: "__lx_randomBytes" as NSString)

        let aes: @convention(block) (JSValue, String, JSValue, JSValue) -> [Int]? = { data, mode, key, iv in
            LXCrypto.aesEncrypt(
                data: Self.ints(from: data),
                mode: mode,
                key: Self.ints(from: key),
                iv: Self.ints(from: iv)
            )?.map { Int($0) }
        }
        ctx.setObject(aes, forKeyedSubscript: "__lx_aes" as NSString)

        let rsa: @convention(block) (JSValue, String) -> [Int]? = { data, key in
            LXCrypto.rsaEncrypt(
                data: Self.ints(from: data), pemKey: key
            )?.map { Int($0) }
        }
        ctx.setObject(rsa, forKeyedSubscript: "__lx_rsa" as NSString)

        let zlib: @convention(block) (JSValue, Bool) -> [Int]? = { data, inflate in
            let bytes = Self.ints(from: data)
            let result = inflate ? LXCrypto.zlibInflate(bytes) : LXCrypto.zlibDeflate(bytes)
            return result?.map { Int($0) }
        }
        ctx.setObject(zlib, forKeyedSubscript: "__lx_zlib" as NSString)

        let bufferFrom: @convention(block) (JSValue, JSValue) -> [Int] = { value, encoding in
            let enc = encoding.isString ? encoding.toString() ?? "utf8" : "utf8"
            if value.isString {
                return LXCrypto.bufferFrom(string: value.toString() ?? "", encoding: enc)
                    .map { Int($0) }
            }
            if value.isArray, let array = value.toArray() {
                return array.map { ($0 as? NSNumber)?.intValue ?? 0 }
            }
            if value.isObject {
                // { type: 'Buffer', data: [...] }
                if let data = value.objectForKeyedSubscript("data"), data.isArray,
                   let array = data.toArray() {
                    return array.map { ($0 as? NSNumber)?.intValue ?? 0 }
                }
            }
            if value.isNumber {
                return [UInt8](repeating: 0, count: max(0, Int(value.toInt32()))).map { Int($0) }
            }
            return []
        }
        ctx.setObject(bufferFrom, forKeyedSubscript: "__lx_bufferFrom" as NSString)

        let bufToString: @convention(block) (JSValue, String) -> String = { bytes, format in
            LXCrypto.bufToString(bytes: Self.ints(from: bytes), format: format)
        }
        ctx.setObject(bufToString, forKeyedSubscript: "__lx_bufToString" as NSString)

        let log: @convention(block) (String) -> Void = { [weak self] message in
            print("[LXSource \(self?.metadata.name ?? "?")] \(message)")
        }
        ctx.setObject(log, forKeyedSubscript: "__lx_log" as NSString)

        // lx.send(event, dataJSON) -> 错误信息字符串或 nil
        let send: @convention(block) (String, String) -> String? = { [weak self] event, dataJSON in
            guard let self else { return "engine released" }
            let data = Self.parseJSONObject(dataJSON)
            switch event {
            case "inited":
                if self.inited { return "Script is inited" }
                self.queue.async { self.handleInited(data) }
                return nil
            case "updateAlert":
                if self.updateAlertMessage != nil {
                    return "The update alert can only be called once."
                }
                let logText = (data["log"] as? String) ?? ""
                let updateURL = (data["updateUrl"] as? String) ?? ""
                self.updateAlertMessage = [logText, updateURL]
                    .filter { !$0.isEmpty }.joined(separator: " ")
                return nil
            default:
                return "The event is not supported: \(event)"
            }
        }
        ctx.setObject(send, forKeyedSubscript: "__lx_send" as NSString)

        let request: @convention(block) (Int, String, String) -> Void = { [weak self] id, url, optionsJSON in
            self?.performRequest(id: id, urlString: url, optionsJSON: optionsJSON)
        }
        ctx.setObject(request, forKeyedSubscript: "__lx_request" as NSString)

        let cancelRequest: @convention(block) (Int) -> Void = { [weak self] id in
            self?.queue.async {
                self?.requestTasks[id]?.cancel()
                self?.requestTasks[id] = nil
            }
        }
        ctx.setObject(cancelRequest, forKeyedSubscript: "__lx_cancelRequest" as NSString)

        let setTimer: @convention(block) (Int, Double, Bool) -> Void = { [weak self] id, delayMs, repeats in
            guard let self else { return }
            self.scheduleTimer(id: id, delayMs: delayMs, repeats: repeats)
        }
        ctx.setObject(setTimer, forKeyedSubscript: "__lx_setTimer" as NSString)

        let clearTimer: @convention(block) (Int) -> Void = { [weak self] id in
            self?.queue.async {
                self?.timers[id]?.cancel()
                self?.timers[id] = nil
            }
        }
        ctx.setObject(clearTimer, forKeyedSubscript: "__lx_clearTimer" as NSString)
    }

    private func scheduleTimer(id: Int, delayMs: Double, repeats: Bool) {
        queue.async { [weak self] in
            guard let self else { return }
            let delay = max(0, min(delayMs, 600_000)) / 1000
            var work: DispatchWorkItem!
            work = DispatchWorkItem { [weak self] in
                guard let self, !work.isCancelled else { return }
                self.context?.objectForKeyedSubscript("__lx_timerFire")?
                    .call(withArguments: [id])
                if repeats {
                    self.scheduleTimer(id: id, delayMs: delayMs, repeats: true)
                } else {
                    self.timers[id] = nil
                }
            }
            self.timers[id] = work
            self.queue.asyncAfter(deadline: .now() + delay, execute: work)
        }
    }

    // MARK: - lx.request 桥接

    private func performRequest(id: Int, urlString: String, optionsJSON: String) {
        queue.async { [weak self] in
            guard let self else { return }
            let options = Self.parseJSONObject(optionsJSON)
            guard let url = URL(string: urlString) else {
                self.deliverRequestCallback(id: id, error: "Invalid URL: \(urlString)", payload: nil)
                return
            }
            var request = URLRequest(url: url)
            request.httpMethod = ((options["method"] as? String) ?? "get").uppercased()
            if let timeout = (options["timeout"] as? NSNumber)?.doubleValue, timeout > 0 {
                request.timeoutInterval = min(timeout / 1000, 60)
            } else {
                request.timeoutInterval = 60
            }
            var headers: [String: String] = [:]
            if let rawHeaders = options["headers"] as? [String: Any] {
                for (key, value) in rawHeaders {
                    headers[key] = "\(value)"
                }
            }
            if headers.keys.allSatisfy({ $0.lowercased() != "user-agent" }) {
                headers["User-Agent"] =
                    "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15"
            }
            for (key, value) in headers {
                request.setValue(value, forHTTPHeaderField: key)
            }
            request.httpBody = Self.requestBody(options: options, headers: headers, request: &request)

            let task = self.session?.dataTask(with: request) { [weak self] data, response, error in
                guard let self else { return }
                self.queue.async {
                    self.requestTasks[id] = nil
                    if let error {
                        let nsError = error as NSError
                        if nsError.code == NSURLErrorCancelled { return }
                        self.deliverRequestCallback(
                            id: id, error: error.localizedDescription, payload: nil)
                        return
                    }
                    let http = response as? HTTPURLResponse
                    var responseHeaders: [String: String] = [:]
                    http?.allHeaderFields.forEach { key, value in
                        responseHeaders["\(key)".lowercased()] = "\(value)"
                    }
                    let bodyData = data ?? Data()
                    let payload: [String: Any] = [
                        "statusCode": http?.statusCode ?? 0,
                        "statusMessage": HTTPURLResponse.localizedString(
                            forStatusCode: http?.statusCode ?? 0),
                        "headers": responseHeaders,
                        "bytes": bodyData.count,
                        "bodyText": String(data: bodyData, encoding: .utf8) ?? "",
                        "rawBytes": [UInt8](bodyData).map { Int($0) },
                    ]
                    self.deliverRequestCallback(id: id, error: nil, payload: payload)
                }
            }
            if let task {
                self.requestTasks[id] = task
                task.resume()
            } else {
                self.deliverRequestCallback(id: id, error: "网络会话不可用", payload: nil)
            }
        }
    }

    private func deliverRequestCallback(id: Int, error: String?, payload: [String: Any]?) {
        // 调用方已在 engine 队列上
        let payloadJSON = payload.map { Self.jsonString($0) } ?? "null"
        context?.objectForKeyedSubscript("__lx_onRequest")?
            .call(withArguments: [id, error ?? NSNull(), payloadJSON])
    }

    private static func requestBody(
        options: [String: Any], headers: [String: String], request: inout URLRequest
    ) -> Data? {
        let contentType = headers.first { $0.key.lowercased() == "content-type" }?.value ?? ""

        func encodeValue(_ value: Any) -> Data? {
            if let string = value as? String { return Data(string.utf8) }
            if let dict = value as? [String: Any] {
                if let bytes = dict["__lx_bytes"] as? [Any] {
                    return Data(bytes.map { UInt8(truncatingIfNeeded: ($0 as? NSNumber)?.intValue ?? 0) })
                }
                if contentType.lowercased().contains("application/json") {
                    return try? JSONSerialization.data(withJSONObject: dict)
                }
                return Data(formEncode(dict).utf8)
            }
            if let array = value as? [Any] {
                if contentType.lowercased().contains("application/json") {
                    return try? JSONSerialization.data(withJSONObject: array)
                }
                return nil
            }
            if let number = value as? NSNumber {
                return Data("\(number)".utf8)
            }
            return nil
        }

        if let body = options["body"], !(body is NSNull) {
            if request.value(forHTTPHeaderField: "Content-Type") == nil,
               body is [String: Any] {
                request.setValue(
                    contentType.isEmpty
                        ? "application/x-www-form-urlencoded"
                        : contentType,
                    forHTTPHeaderField: "Content-Type")
            }
            return encodeValue(body)
        }
        if let form = options["form"] as? [String: Any] {
            if request.value(forHTTPHeaderField: "Content-Type") == nil {
                request.setValue("application/x-www-form-urlencoded",
                                 forHTTPHeaderField: "Content-Type")
            }
            return Data(formEncode(form).utf8)
        }
        if let formData = options["formData"] as? [String: Any] {
            // 洛雪宿主的 formData 实际也是 urlencoded；这里用真正的 multipart 兼容更多接口
            let boundary = "LXPlayerBoundary\(UUID().uuidString)"
            request.setValue("multipart/form-data; boundary=\(boundary)",
                             forHTTPHeaderField: "Content-Type")
            var data = Data()
            for (key, value) in formData {
                data.append(Data("--\(boundary)\r\n".utf8))
                data.append(Data(
                    "Content-Disposition: form-data; name=\"\(key)\"\r\n\r\n".utf8))
                data.append(Data("\(value)\r\n".utf8))
            }
            data.append(Data("--\(boundary)--\r\n".utf8))
            return data
        }
        return nil
    }

    private static func formEncode(_ dict: [String: Any]) -> String {
        dict.map { key, value in
            let k = key.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? key
            let v = "\(value)".addingPercentEncoding(
                withAllowedCharacters: CharacterSet.alphanumerics.union(
                    CharacterSet(charactersIn: "-._~"))) ?? "\(value)"
            return "\(k)=\(v)"
        }.joined(separator: "&")
    }

    // MARK: - JSON 工具

    static func jsonString(_ object: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let string = String(data: data, encoding: .utf8)
        else { return "{}" }
        return string
    }

    static func parseJSONObject(_ json: String) -> [String: Any] {
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let dict = object as? [String: Any]
        else { return [:] }
        return dict
    }

    // MARK: - 引导脚本

    private static let bootstrapJS = """
    (function () {
      'use strict';
      var g = globalThis;
      g.window = g;
      g.self = g;

      function utf8Bytes(str) {
        var encoded = unescape(encodeURIComponent(String(str)));
        var out = [];
        for (var i = 0; i < encoded.length; i++) out.push(encoded.charCodeAt(i) & 0xff);
        return out;
      }
      function bytesToUtf8(bytes) {
        var s = '';
        for (var i = 0; i < bytes.length; i += 8192) {
          s += String.fromCharCode.apply(null, bytes.slice(i, i + 8192));
        }
        try { return decodeURIComponent(escape(s)); } catch (e) { return s; }
      }
      function toByteArray(value) {
        if (value == null) return [];
        if (typeof value === 'string') return utf8Bytes(value);
        if (value instanceof Uint8Array) return Array.from(value);
        if (Array.isArray(value)) return value.map(function (n) { return n & 0xff; });
        if (value && Array.isArray(value.data)) return value.data.map(function (n) { return n & 0xff; });
        return utf8Bytes(String(value));
      }

      // ---- Buffer 兼容层 ----
      class LXBuffer extends Uint8Array {
        toString(encoding) {
          return __lx_bufToString(Array.from(this), encoding || 'utf8');
        }
        static from(value, encoding) {
          if (typeof value === 'string') {
            return new LXBuffer(__lx_bufferFrom(value, encoding || 'utf8'));
          }
          return new LXBuffer(toByteArray(value));
        }
        static alloc(size, fill) {
          var buf = new LXBuffer(size || 0);
          if (fill != null) buf.fill(typeof fill === 'number' ? fill : 0);
          return buf;
        }
        static allocUnsafe(size) { return new LXBuffer(size || 0); }
        static concat(list, totalLength) {
          var arrays = list.map(toByteArray);
          var total = totalLength != null ? totalLength
            : arrays.reduce(function (sum, a) { return sum + a.length; }, 0);
          var out = new LXBuffer(total);
          var offset = 0;
          arrays.forEach(function (a) {
            out.set(a.slice(0, total - offset), offset);
            offset += a.length;
          });
          return out;
        }
        static isBuffer(value) { return value instanceof LXBuffer; }
        static byteLength(value, encoding) {
          if (typeof value === 'string') return __lx_bufferFrom(value, encoding || 'utf8').length;
          return toByteArray(value).length;
        }
      }
      g.Buffer = LXBuffer;

      g.atob = function (str) {
        return bytesToUtf8(__lx_bufferFrom(String(str), 'base64'));
      };
      g.btoa = function (str) {
        return __lx_bufToString(utf8Bytes(String(str)), 'base64');
      };

      // ---- console ----
      function logLine(args) {
        return Array.prototype.map.call(args, function (a) {
          if (typeof a === 'string') return a;
          try { return JSON.stringify(a); } catch (e) { return String(a); }
        }).join(' ');
      }
      g.console = {
        log: function () { __lx_log(logLine(arguments)); },
        info: function () { __lx_log(logLine(arguments)); },
        warn: function () { __lx_log('[warn] ' + logLine(arguments)); },
        error: function () { __lx_log('[error] ' + logLine(arguments)); },
        debug: function () { __lx_log(logLine(arguments)); },
        group: function () {}, groupEnd: function () {}, clear: function () {}
      };

      // ---- 定时器 ----
      var timerCallbacks = {};
      var nextTimerId = 1;
      g.setTimeout = function (fn, delay) {
        var id = nextTimerId++;
        var args = Array.prototype.slice.call(arguments, 2);
        timerCallbacks[id] = function () { fn.apply(null, args); };
        __lx_setTimer(id, Number(delay) || 0, false);
        return id;
      };
      g.setInterval = function (fn, delay) {
        var id = nextTimerId++;
        var args = Array.prototype.slice.call(arguments, 2);
        timerCallbacks[id] = function () { fn.apply(null, args); };
        __lx_setTimer(id, Number(delay) || 0, true);
        return id;
      };
      g.clearTimeout = function (id) { delete timerCallbacks[id]; __lx_clearTimer(id); };
      g.clearInterval = g.clearTimeout;
      g.__lx_timerFire = function (id) {
        var fn = timerCallbacks[id];
        if (fn) fn();
      };

      // ---- URLSearchParams 最小实现 ----
      g.URLSearchParams = class URLSearchParams {
        constructor(init) {
          this._pairs = [];
          if (typeof init === 'string') {
            var query = init.charAt(0) === '?' ? init.slice(1) : init;
            query.split('&').forEach(function (part) {
              if (!part) return;
              var idx = part.indexOf('=');
              var k = idx >= 0 ? part.slice(0, idx) : part;
              var v = idx >= 0 ? part.slice(idx + 1) : '';
              this._pairs.push([decodeURIComponent(k.replace(/\\+/g, ' ')),
                                decodeURIComponent(v.replace(/\\+/g, ' '))]);
            }, this);
          } else if (init && typeof init === 'object') {
            Object.keys(init).forEach(function (k) { this._pairs.push([k, String(init[k])]); }, this);
          }
        }
        append(k, v) { this._pairs.push([String(k), String(v)]); }
        set(k, v) { this.delete(k); this.append(k, v); }
        get(k) {
          var found = this._pairs.find(function (p) { return p[0] === k; });
          return found ? found[1] : null;
        }
        has(k) { return this._pairs.some(function (p) { return p[0] === k; }); }
        delete(k) { this._pairs = this._pairs.filter(function (p) { return p[0] !== k; }); }
        toString() {
          return this._pairs.map(function (p) {
            return encodeURIComponent(p[0]) + '=' + encodeURIComponent(p[1]);
          }).join('&');
        }
      };

      // ---- lx API ----
      var requestCallbacks = {};
      var nextRequestId = 1;
      var requestHandler = null;

      function serializeOptions(options) {
        return JSON.stringify(options || {}, function (key, value) {
          if (value instanceof Uint8Array) return { __lx_bytes: Array.from(value) };
          return value;
        });
      }

      var lx = {
        EVENT_NAMES: { request: 'request', inited: 'inited', updateAlert: 'updateAlert' },
        version: '2.0.0',
        env: 'mobile',
        currentScriptInfo: JSON.parse(__lx_scriptInfoJSON),
        on: function (eventName, handler) {
          if (eventName !== 'request') {
            return Promise.reject(new Error('The event is not supported: ' + eventName));
          }
          requestHandler = handler;
          return Promise.resolve();
        },
        send: function (eventName, data) {
          var error = __lx_send(eventName, JSON.stringify(data || {}));
          if (error) return Promise.reject(new Error(error));
          return Promise.resolve();
        },
        request: function (url, options, callback) {
          if (typeof options === 'function') { callback = options; options = {}; }
          var id = nextRequestId++;
          requestCallbacks[id] = callback;
          __lx_request(id, String(url), serializeOptions(options));
          return function () {
            delete requestCallbacks[id];
            __lx_cancelRequest(id);
          };
        },
        utils: {
          crypto: {
            md5: function (str) { return __lx_md5(String(str)); },
            randomBytes: function (size) { return new LXBuffer(__lx_randomBytes(size | 0)); },
            aesEncrypt: function (buffer, mode, key, iv) {
              var result = __lx_aes(toByteArray(buffer), String(mode),
                                    toByteArray(key), toByteArray(iv));
              if (!result) throw new Error('aesEncrypt failed');
              return new LXBuffer(result);
            },
            rsaEncrypt: function (buffer, key) {
              var result = __lx_rsa(toByteArray(buffer), String(key));
              if (!result) throw new Error('rsaEncrypt failed');
              return new LXBuffer(result);
            }
          },
          buffer: {
            from: function (value, encoding) { return LXBuffer.from(value, encoding); },
            bufToString: function (buf, format) {
              return __lx_bufToString(toByteArray(buf), format || 'utf8');
            }
          },
          zlib: {
            inflate: function (buf) {
              var result = __lx_zlib(toByteArray(buf), true);
              if (!result) return Promise.reject(new Error('inflate failed'));
              return Promise.resolve(new LXBuffer(result));
            },
            deflate: function (data) {
              var result = __lx_zlib(toByteArray(data), false);
              if (!result) return Promise.reject(new Error('deflate failed'));
              return Promise.resolve(new LXBuffer(result));
            }
          }
        }
      };
      g.lx = lx;

      // fetch 兼容（部分脚本会用，底层走 lx.request）
      g.fetch = function (url, options) {
        options = options || {};
        return new Promise(function (resolve, reject) {
          lx.request(String(url), {
            method: options.method || 'get',
            headers: options.headers || {},
            body: options.body
          }, function (err, resp) {
            if (err) { reject(err); return; }
            var text = typeof resp.body === 'string' ? resp.body : JSON.stringify(resp.body);
            resolve({
              ok: resp.statusCode >= 200 && resp.statusCode < 300,
              status: resp.statusCode,
              headers: {
                get: function (name) { return resp.headers[String(name).toLowerCase()] || null; }
              },
              text: function () { return Promise.resolve(text); },
              json: function () {
                return Promise.resolve(typeof resp.body === 'string' ? JSON.parse(resp.body) : resp.body);
              }
            });
          });
        });
      };

      if (!g.crypto) g.crypto = {};
      if (!g.crypto.getRandomValues) {
        g.crypto.getRandomValues = function (array) {
          var bytes = __lx_randomBytes(array.length);
          for (var i = 0; i < array.length; i++) array[i] = bytes[i];
          return array;
        };
      }

      g.__lx_onRequest = function (id, error, payloadJSON) {
        var callback = requestCallbacks[id];
        delete requestCallbacks[id];
        if (!callback) return;
        if (error) { callback.call(lx, new Error(error), null, null); return; }
        var payload = JSON.parse(payloadJSON);
        var body = payload.bodyText;
        try { body = JSON.parse(payload.bodyText); } catch (e) {}
        var resp = {
          statusCode: payload.statusCode,
          statusMessage: payload.statusMessage,
          headers: payload.headers,
          bytes: payload.bytes,
          raw: new LXBuffer(payload.rawBytes),
          body: body
        };
        callback.call(lx, null, resp, body);
      };

      g.__lx_hostRequest = function (payloadJSON) {
        if (!requestHandler) {
          return Promise.reject(new Error('request handler is not registered'));
        }
        var payload = JSON.parse(payloadJSON);
        return Promise.resolve().then(function () {
          return requestHandler.call(lx, payload);
        });
      };
    })();
    """
}
