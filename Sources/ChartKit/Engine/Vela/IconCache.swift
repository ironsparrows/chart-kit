import CryptoKit
import Foundation
import OSLog

/// Fetches and keeps the symbol icons the chart page shows, which loads them from `chartkit://icons/<hash>`.
///
/// The page can load no other address: only an `http` or `https` URL registered here is ever fetched, under the hash
/// `register` returned for it. An icon is accepted only from a successful `image/*` response of at most 512 KB; it
/// is then kept in memory and on disk in `directory`, so each URL is fetched once. Every refusal and failed fetch is
/// logged.
final actor IconCache {
    /// Why an icon is not served.
    enum Refusal: Error, Equatable {
        /// No URL was registered under the hash.
        case unregistered
        /// The server answered with this status instead of success.
        case status(Int)
        /// The response is not an image.
        case notAnImage
        /// The response is larger than 512 KB.
        case tooLarge

        /// Why the icon was refused, in words.
        fileprivate var reason: String {
            switch self {
            case .unregistered: "no URL is registered under its hash"
            case .status(let status): "status \(status)"
            case .notAnImage: "not an image"
            case .tooLarge: "larger than 512 KB"
            }
        }
    }

    /// Where icons are kept by default: `ChartKit/Icons` inside the app's own folder of the caches directory, named
    /// after its bundle identifier, or after the process without one. Apps that share a caches directory, as
    /// unsandboxed Mac apps do, never read each other's icons.
    static var defaultDirectory: URL {
        let owner = Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName
        return URL.cachesDirectory
            .appending(path: owner, directoryHint: .isDirectory)
            .appending(path: "ChartKit/Icons", directoryHint: .isDirectory)
    }

    private let session: URLSession
    private let directory: URL
    private let logger = Logger(subsystem: "ChartKit", category: "icons")
    private var urls: [String: URL] = [:]
    private var icons: [String: Icon] = [:]
    private var fetches: [String: Task<Icon, any Error>] = [:]

    /// Creates a cache that fetches with `session` and keeps icons in `directory`, which it creates when needed.
    init(session: URLSession = .shared, directory: URL) {
        self.session = session
        self.directory = directory
    }

    /// Lets `url` be served and returns the hash the page loads it by: the SHA-256 of the URL, in hex. Returns `nil`
    /// and registers nothing for a URL whose scheme is not `http` or `https`, such as a file or data URL.
    func register(_ url: URL) -> String? {
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) else {
            logger.error("Ignored an icon URL with the scheme \(url.scheme ?? "none", privacy: .public).")
            return nil
        }
        let hash = SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
        urls[hash] = url
        return hash
    }

    /// The icon registered under `hash`, and its MIME type, fetched on first use. Calls that overlap share one fetch.
    ///
    /// Throws `Refusal` for a hash no URL was registered under or a response that is not a successful image of at
    /// most 512 KB, and the session's error when the fetch fails.
    func data(forHash hash: String) async throws -> (Data, mimeType: String) {
        guard let url = urls[hash] else {
            logger.error("No icon is registered under \(hash, privacy: .public).")
            throw Refusal.unregistered
        }
        if let icon = icons[hash] ?? stored(hash) {
            icons[hash] = icon
            return (icon.data, icon.mimeType)
        }
        let fetch = fetches[hash] ?? Task { [session, logger] in
            do {
                return try await Self.fetch(url, with: session)
            } catch {
                logger.error("\(Self.fetchFailure(at: url, error), privacy: .public)")
                throw error
            }
        }
        fetches[hash] = fetch
        defer { fetches[hash] = nil }
        let icon = try await fetch.value
        if icons[hash] == nil {
            icons[hash] = icon
            store(icon, as: hash)
        }
        return (icon.data, icon.mimeType)
    }

    /// The line logged when fetching `url` failed with `error`: the URL's host and path, and why it failed, as
    /// `reason(for:)` gives it. The query, fragment and credentials are left out, since they can carry tokens.
    static func fetchFailure(at url: URL, _ error: any Error) -> String {
        "The icon at \(url.host ?? "")\(url.path) was not fetched: \(reason(for: error))"
    }

    /// Why a fetch failed, leaving out what the error carries about its request, such as the full URL: the case of a
    /// `Refusal`, the code of a `URLError`, or else only the error's type.
    static func reason(for error: any Error) -> String {
        if let refusal = error as? Refusal { return refusal.reason }
        if let error = error as? URLError { return "URLError \(error.code.rawValue)" }
        return String(describing: type(of: error))
    }

    /// Downloads `url`, refusing a response that fails, is not an image or grows past the largest icon before
    /// reading the rest of it.
    @concurrent
    private nonisolated static func fetch(_ url: URL, with session: URLSession) async throws -> Icon {
        let (bytes, response) = try await session.bytes(from: url)
        if let status = (response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(status) {
            throw Refusal.status(status)
        }
        guard let mimeType = response.mimeType?.lowercased(), Icon.isImage(mimeType) else { throw Refusal.notAnImage }
        guard response.expectedContentLength <= Icon.maximumSize else { throw Refusal.tooLarge }
        var data = Data()
        for try await byte in bytes {
            guard data.count < Icon.maximumSize else { throw Refusal.tooLarge }
            data.append(byte)
        }
        return Icon(data: data, mimeType: mimeType)
    }

    // MARK: - Disk

    private func file(_ hash: String) -> URL {
        directory.appending(path: hash, directoryHint: .notDirectory)
    }

    /// The icon kept on disk under `hash`. An entry that cannot be read, or is not an image of at most 512 KB, is
    /// deleted and reads as none, so the icon is fetched again.
    private func stored(_ hash: String) -> Icon? {
        let file = file(hash)
        guard let data = try? Data(contentsOf: file) else { return nil }
        if let icon = try? PropertyListDecoder().decode(Icon.self, from: data), icon.isAcceptable { return icon }
        logger.error("Deleted the unreadable icon \(hash, privacy: .public) from the cache.")
        try? FileManager.default.removeItem(at: file)
        return nil
    }

    /// Keeps `icon` on disk with its MIME type. A failed write leaves it in memory only.
    private func store(_ icon: Icon, as hash: String) {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        guard let data = try? encoder.encode(icon) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: file(hash), options: .atomic)
    }
}

/// An icon's bytes and MIME type, as fetched and as kept on disk.
private struct Icon: Codable, Sendable {
    /// The largest icon accepted, in bytes.
    static let maximumSize = 512 * 1024

    let data: Data
    let mimeType: String

    /// Whether `mimeType` names an image.
    static func isImage(_ mimeType: String) -> Bool {
        mimeType.lowercased().hasPrefix("image/")
    }

    /// Whether this is an image of at most `maximumSize`.
    var isAcceptable: Bool {
        Self.isImage(mimeType) && data.count <= Self.maximumSize
    }
}
