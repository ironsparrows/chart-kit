import CryptoKit
import Foundation

/// Fetches and keeps the symbol icons the chart page shows, which loads them from `chartkit://icons/<hash>`.
///
/// The page can load no other address: only a URL registered here is ever fetched, under the hash `register`
/// returned for it. An icon is accepted only from a successful `image/*` response of at most 512 KB; it is then
/// kept in memory and on disk in `directory`, so each URL is fetched once.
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
    }

    /// The largest icon accepted, in bytes.
    private static let maximumSize = 512 * 1024

    private let session: URLSession
    private let directory: URL
    private var urls: [String: URL] = [:]
    private var icons: [String: Icon] = [:]
    private var fetches: [String: Task<Icon, any Error>] = [:]

    /// Creates a cache that fetches with `session` and keeps icons in `directory`, which it creates when needed.
    init(session: URLSession = .shared, directory: URL) {
        self.session = session
        self.directory = directory
    }

    /// Lets `url` be served and returns the hash the page loads it by: the SHA-256 of the URL, in hex.
    func register(_ url: URL) -> String {
        let hash = SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
        urls[hash] = url
        return hash
    }

    /// The icon registered under `hash`, and its MIME type, fetched on first use.
    ///
    /// Throws `Refusal` for a hash no URL was registered under or a response that is not a successful image of at
    /// most 512 KB, and the session's error when the fetch fails.
    func data(forHash hash: String) async throws -> (Data, mimeType: String) {
        guard let url = urls[hash] else { throw Refusal.unregistered }
        if let icon = icons[hash] ?? stored(hash) {
            icons[hash] = icon
            return (icon.data, icon.mimeType)
        }
        let fetch = fetches[hash] ?? Task { [session] in try await Self.fetch(url, with: session) }
        fetches[hash] = fetch
        defer { fetches[hash] = nil }
        let icon = try await fetch.value
        if icons[hash] == nil {
            icons[hash] = icon
            store(icon, as: hash)
        }
        return (icon.data, icon.mimeType)
    }

    /// Downloads `url`, refusing a response that fails, is not an image or grows past `maximumSize` before
    /// reading the rest of it.
    @concurrent
    private nonisolated static func fetch(_ url: URL, with session: URLSession) async throws -> Icon {
        let (bytes, response) = try await session.bytes(from: url)
        if let status = (response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(status) {
            throw Refusal.status(status)
        }
        guard let mimeType = response.mimeType?.lowercased(), mimeType.hasPrefix("image/") else {
            throw Refusal.notAnImage
        }
        guard response.expectedContentLength <= maximumSize else { throw Refusal.tooLarge }
        var data = Data()
        for try await byte in bytes {
            guard data.count < maximumSize else { throw Refusal.tooLarge }
            data.append(byte)
        }
        return Icon(data: data, mimeType: mimeType)
    }

    // MARK: - Disk

    private func file(_ hash: String) -> URL {
        directory.appending(path: hash, directoryHint: .notDirectory)
    }

    /// The icon kept on disk under `hash`, if a readable one is there.
    private func stored(_ hash: String) -> Icon? {
        guard let data = try? Data(contentsOf: file(hash)) else { return nil }
        return try? PropertyListDecoder().decode(Icon.self, from: data)
    }

    /// Keeps `icon` on disk. A failed write leaves it in memory only.
    private func store(_ icon: Icon, as hash: String) {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        guard let data = try? encoder.encode(icon) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: file(hash), options: .atomic)
    }
}

/// An accepted icon.
private struct Icon: Codable, Sendable {
    let data: Data
    let mimeType: String
}
