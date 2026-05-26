import Foundation
import JavaScriptCore

// MARK: - Public entry point

/// Orchestrates everything needed to descramble a WEB_REMIX stream URL:
/// fetches YouTube's player base.js, extracts the signature + n-transform
/// functions, and runs them via JavaScriptCore.
@MainActor
final class CipherService {
    static let shared = CipherService()

    private var current: PlayerJsBundle?
    private var inflight: Task<PlayerJsBundle, Error>?

    private init() {}

    /// Returns a cached or freshly-loaded player.js bundle ready to descramble URLs.
    /// May succeed with `runner == nil` if cipher function extraction fails — caller can
    /// still use `signatureTimestamp` to make a more correct player request.
    func obtainBundle(forceRefresh: Bool = false) async throws -> PlayerJsBundle {
        if !forceRefresh, let current { return current }
        if let inflight { return try await inflight.value }

        let task = Task { () throws -> PlayerJsBundle in
            let (playerJs, hash) = try await PlayerJsFetcher.shared.fetch(forceRefresh: forceRefresh)
            let signatureTimestamp = try FunctionExtractor.extractSignatureTimestamp(playerJs)
            // Function extraction may fail when player.js uses heavy Q-array obfuscation;
            // we still return a bundle so the sigTs benefit isn't lost.
            let runner: CipherJSRunner?
            if let sigName = FunctionExtractor.extractSignatureFunctionName(playerJs),
               let nName = FunctionExtractor.extractNFunctionName(playerJs) {
                do {
                    runner = try CipherJSRunner(
                        playerJs: playerJs,
                        sigInfo: FunctionInfo(name: sigName),
                        nFuncInfo: FunctionInfo(name: nName),
                    )
                    NSLog("[MetrolistCipher] runner ready hash=\(hash) sig=\(sigName) n=\(nName) sigTs=\(signatureTimestamp)")
                } catch {
                    NSLog("[MetrolistCipher] runner init failed: \(error.localizedDescription) — sigTs-only bundle")
                    runner = nil
                }
            } else {
                NSLog("[MetrolistCipher] cipher functions not found — sigTs-only bundle (sigTs=\(signatureTimestamp))")
                runner = nil
            }
            return PlayerJsBundle(
                hash: hash,
                signatureTimestamp: signatureTimestamp,
                runner: runner,
            )
        }
        inflight = task

        do {
            let bundle = try await task.value
            current = bundle
            inflight = nil
            return bundle
        } catch {
            inflight = nil
            current = nil
            throw error
        }
    }

    /// Drops the cached bundle. Call when descramble fails so the next attempt re-fetches base.js.
    func invalidate() async {
        current = nil
        await PlayerJsFetcher.shared.invalidateCache()
    }
}

@MainActor
struct PlayerJsBundle {
    let hash: String
    let signatureTimestamp: Int
    let runner: CipherJSRunner?

    var canDescramble: Bool { runner != nil }

    /// Descramble a signatureCipher querystring (`s=…&sp=…&url=…`) into a playable URL.
    func deobfuscateSignatureCipher(_ signatureCipher: String) throws -> String {
        guard let runner else { throw CipherError.sigFunctionNotFound }
        let parts = parseQueryParams(signatureCipher)
        guard let obfuscatedSig = parts["s"],
              let baseUrl = parts["url"] else {
            throw CipherError.invalidSignatureCipher
        }
        let sigParam = parts["sp"] ?? "signature"
        let deciphered = try runner.deobfuscateSignature(obfuscatedSig)
        let separator = baseUrl.contains("?") ? "&" : "?"
        let encoded = deciphered.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? deciphered
        return "\(baseUrl)\(separator)\(sigParam)=\(encoded)"
    }

    /// Replace `&n=<scrambled>` in a stream URL with `&n=<descrambled>`.
    func transformN(in url: String) throws -> String {
        guard let runner else { throw CipherError.nFunctionNotFound }
        guard let range = url.range(of: #"[?&]n=([^&]+)"#, options: .regularExpression) else {
            return url
        }
        let matched = String(url[range])
        let value = matched.split(separator: "=", maxSplits: 1).last.map(String.init) ?? ""
        let decoded = value.removingPercentEncoding ?? value
        let transformed = try runner.transformN(decoded)
        let encoded = transformed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? transformed
        let prefix = matched.first.map(String.init) ?? "&"
        return url.replacingCharacters(in: range, with: "\(prefix)n=\(encoded)")
    }
}

enum CipherError: Error, LocalizedError {
    case playerHashNotFound
    case playerJsDownloadFailed(Int)
    case sigFunctionNotFound
    case nFunctionNotFound
    case signatureTimestampNotFound
    case invalidSignatureCipher
    case jsRuntimeFailure(String)

    var errorDescription: String? {
        switch self {
        case .playerHashNotFound: return "Could not locate player hash in iframe_api"
        case .playerJsDownloadFailed(let code): return "player.js download HTTP \(code)"
        case .sigFunctionNotFound: return "Could not locate signature function in player.js"
        case .nFunctionNotFound: return "Could not locate n-transform function in player.js"
        case .signatureTimestampNotFound: return "Could not locate signatureTimestamp in player.js"
        case .invalidSignatureCipher: return "signatureCipher missing s/url"
        case .jsRuntimeFailure(let msg): return "JavaScriptCore: \(msg)"
        }
    }
}

private func parseQueryParams(_ query: String) -> [String: String] {
    var out: [String: String] = [:]
    for pair in query.split(separator: "&") {
        guard let eq = pair.firstIndex(of: "=") else { continue }
        let key = String(pair[..<eq]).removingPercentEncoding ?? String(pair[..<eq])
        let value = String(pair[pair.index(after: eq)...]).removingPercentEncoding ?? String(pair[pair.index(after: eq)...])
        out[key] = value
    }
    return out
}

// MARK: - PlayerJsFetcher

/// Downloads (and disk-caches) YouTube's player base.js.
@MainActor
final class PlayerJsFetcher {
    static let shared = PlayerJsFetcher()

    private static let iframeApiUrl = URL(string: "https://www.youtube.com/iframe_api")!
    private static let cacheTtl: TimeInterval = 6 * 60 * 60 // 6 hours
    private static let webUserAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.3"

    private init() {}

    /// Returns `(playerJs, hash)`.
    func fetch(forceRefresh: Bool) async throws -> (String, String) {
        if !forceRefresh, let cached = readCache() {
            NSLog("[MetrolistCipher] using cached base.js hash=\(cached.1) length=\(cached.0.count)")
            return cached
        }
        let hash = try await fetchPlayerHash()
        NSLog("[MetrolistCipher] discovered player hash=\(hash)")
        let playerJs = try await downloadPlayerJs(hash: hash)
        writeCache(hash: hash, playerJs: playerJs)
        NSLog("[MetrolistCipher] fetched base.js hash=\(hash) length=\(playerJs.count)")
        return (playerJs, hash)
    }

    func invalidateCache() async {
        let dir = cacheDirectory()
        guard FileManager.default.fileExists(atPath: dir.path) else { return }
        try? FileManager.default.removeItem(at: dir)
    }

    // MARK: - Network

    private func fetchPlayerHash() async throws -> String {
        var request = URLRequest(url: Self.iframeApiUrl)
        request.setValue(Self.webUserAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw CipherError.playerJsDownloadFailed((response as? HTTPURLResponse)?.statusCode ?? -1)
        }
        let body = String(decoding: data, as: UTF8.self)
        // Patterns: /s/player/<hash>/  or  jsUrl: "/s/player/<hash>/..."
        let patterns = [
            #"\/s\\?\/player\\?\/([a-f0-9]{8})\\?\/"#,
            #"player_ias\.vflset\\?/[^/]+\\?\/([a-f0-9]{8})\\?\/"#,
            #"\/s\/player\/([a-f0-9]{8})\/"#,
        ]
        for pattern in patterns {
            if let hash = firstMatchGroup(in: body, pattern: pattern) {
                return hash
            }
        }
        throw CipherError.playerHashNotFound
    }

    private func downloadPlayerJs(hash: String) async throws -> String {
        let url = URL(string: "https://www.youtube.com/s/player/\(hash)/player_ias.vflset/en_US/base.js")!
        var request = URLRequest(url: url)
        request.setValue(Self.webUserAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw CipherError.playerJsDownloadFailed((response as? HTTPURLResponse)?.statusCode ?? -1)
        }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: - Cache

    private func cacheDirectory() -> URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("metrolist-player-js", isDirectory: true)
    }

    private func cacheFile(hash: String) -> URL {
        cacheDirectory().appendingPathComponent("player_\(hash).js")
    }

    private func cacheMetaFile() -> URL {
        cacheDirectory().appendingPathComponent("current_hash.txt")
    }

    private func readCache() -> (String, String)? {
        let meta = cacheMetaFile()
        guard let text = try? String(contentsOf: meta, encoding: .utf8) else { return nil }
        let parts = text.split(separator: "\n").map(String.init)
        guard parts.count >= 2,
              let timestamp = TimeInterval(parts[1]) else { return nil }
        let age = Date().timeIntervalSince1970 - timestamp
        if age > Self.cacheTtl { return nil }
        let hash = parts[0]
        guard let body = try? String(contentsOf: cacheFile(hash: hash), encoding: .utf8),
              !body.isEmpty else { return nil }
        return (body, hash)
    }

    private func writeCache(hash: String, playerJs: String) {
        let dir = cacheDirectory()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // Clean stale cache files for other hashes.
        if let entries = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            for entry in entries where entry.lastPathComponent.hasPrefix("player_") {
                try? FileManager.default.removeItem(at: entry)
            }
        }
        try? playerJs.write(to: cacheFile(hash: hash), atomically: true, encoding: .utf8)
        let meta = "\(hash)\n\(Date().timeIntervalSince1970)"
        try? meta.write(to: cacheMetaFile(), atomically: true, encoding: .utf8)
    }
}

private func firstMatchGroup(in body: String, pattern: String) -> String? {
    guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
    let range = NSRange(body.startIndex..<body.endIndex, in: body)
    guard let match = regex.firstMatch(in: body, options: [], range: range),
          match.numberOfRanges >= 2,
          let r = Range(match.range(at: 1), in: body) else { return nil }
    return String(body[r])
}

// MARK: - Function extraction

struct FunctionInfo {
    let name: String
}

enum FunctionExtractor {
    /// Sequentially apply these patterns to the player.js. Patterns rot every few weeks;
    /// add new ones at the top as YouTube ships updates.
    private static let sigPatterns = [
        // Modern 2025+: &&(VAR=FUNC(NUM,decodeURIComponent(VAR.s))
        #"&&\s*\(\s*[a-zA-Z0-9$]+\s*=\s*([a-zA-Z0-9$]+)\s*\(\s*\d+\s*,\s*decodeURIComponent\s*\(\s*[a-zA-Z0-9$]+\s*\.\s*[a-z]\s*\)"#,
        #"&&\s*\(\s*[a-zA-Z0-9$]+\s*=\s*([a-zA-Z0-9$]+)\s*\(\s*\d+\s*,\s*decodeURIComponent\s*\(\s*[a-zA-Z0-9$]+\s*\)"#,
        #"\bm=([a-zA-Z0-9$]{2,})\(decodeURIComponent\(h\.s\)\)"#,
        #"\bc\s*&&\s*[a-z]\.set\([^,]+\s*,\s*encodeURIComponent\(([a-zA-Z0-9$]+)\("#,
    ]

    private static let nPatterns = [
        #"\.get\("n"\)\)&&\(b=([a-zA-Z0-9$]+)(?:\[\d+\])?\([a-zA-Z0-9]\)"#,
        #"\.get\("n"\)\)\s*&&\s*\(([a-zA-Z0-9$]+)\s*=\s*([a-zA-Z0-9$]+)(?:\[\d+\])?\(\1\)"#,
        #"\(\s*([a-zA-Z0-9$]+)\s*=\s*String\.fromCharCode\(110\)"#,
        #"([a-zA-Z0-9$]+)\s*=\s*function\([a-zA-Z0-9]\)\s*\{[^}]*?enhanced_except_"#,
    ]

    static func extractSignatureTimestamp(_ playerJs: String) throws -> Int {
        let patterns = [
            #"signatureTimestamp:(\d+)"#,
            #"sts:(\d+)"#,
        ]
        for pattern in patterns {
            if let match = firstMatchGroup(in: playerJs, pattern: pattern),
               let value = Int(match) {
                return value
            }
        }
        throw CipherError.signatureTimestampNotFound
    }

    static func extractSignatureFunctionName(_ playerJs: String) -> String? {
        for pattern in sigPatterns {
            if let name = firstMatchGroup(in: playerJs, pattern: pattern) {
                return name
            }
        }
        return nil
    }

    static func extractNFunctionName(_ playerJs: String) -> String? {
        for pattern in nPatterns {
            if let name = firstMatchGroup(in: playerJs, pattern: pattern) {
                return name
            }
        }
        return nil
    }
}

// MARK: - JavaScriptCore runner

/// Holds a long-lived JSContext with the player.js loaded and wrappers exposed
/// for signature + n descrambling. JSContext is NOT thread-safe; this class is
/// MainActor-scoped and callers must hop to MainActor before invoking.
@MainActor
final class CipherJSRunner {
    private let context: JSContext

    init(playerJs: String, sigInfo: FunctionInfo, nFuncInfo: FunctionInfo) throws {
        guard let ctx = JSContext() else {
            throw CipherError.jsRuntimeFailure("Could not create JSContext")
        }
        // Stub out browser APIs the player.js touches at top level so it doesn't crash.
        let preamble = """
        var window = {};
        var document = { documentElement: { style: {} }, createElement: function(){ return { style: {} }; } };
        var navigator = { userAgent: 'Mozilla/5.0' };
        var location = { hostname: 'www.youtube.com', href: 'https://www.youtube.com', protocol: 'https:' };
        """
        ctx.evaluateScript(preamble)
        var capturedError: String?
        ctx.exceptionHandler = { _, exception in
            capturedError = exception?.toString()
        }
        ctx.evaluateScript(playerJs)
        if let err = capturedError {
            throw CipherError.jsRuntimeFailure("player.js eval: \(err)")
        }
        // Expose wrappers so we don't have to look up obfuscated names every call.
        ctx.evaluateScript("""
        function __metrolistDecipher(s) { return \(sigInfo.name)(s); }
        function __metrolistN(n) { return \(nFuncInfo.name)(n); }
        """)
        if let err = capturedError {
            throw CipherError.jsRuntimeFailure("wrapper eval: \(err)")
        }
        self.context = ctx
    }

    func deobfuscateSignature(_ s: String) throws -> String {
        guard let wrapper = context.objectForKeyedSubscript("__metrolistDecipher"),
              let result = wrapper.call(withArguments: [s]),
              !result.isUndefined,
              let text = result.toString() else {
            throw CipherError.jsRuntimeFailure("signature wrapper returned undefined")
        }
        return text
    }

    func transformN(_ n: String) throws -> String {
        guard let wrapper = context.objectForKeyedSubscript("__metrolistN"),
              let result = wrapper.call(withArguments: [n]),
              !result.isUndefined,
              let text = result.toString() else {
            throw CipherError.jsRuntimeFailure("n wrapper returned undefined")
        }
        return text
    }
}
