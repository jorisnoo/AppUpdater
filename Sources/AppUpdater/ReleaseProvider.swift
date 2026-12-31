import Foundation

public protocol ReleaseProvider: Sendable {
    func fetchReleases(owner: String, repo: String) async throws -> [Release]
    func download(asset: Release.Asset, to saveLocation: URL) async throws -> AsyncThrowingStream<DownloadingState, Error>
    func download(asset: Release.Asset, to saveLocation: URL, maximumBytes: Int64) async throws -> AsyncThrowingStream<DownloadingState, Error>
}

public extension ReleaseProvider {
    // Existing providers remain source-compatible. AppUpdater also checks the
    // completed file before extraction.
    func download(asset: Release.Asset, to saveLocation: URL, maximumBytes: Int64) async throws -> AsyncThrowingStream<DownloadingState, Error> {
        try await download(asset: asset, to: saveLocation)
    }
}

public struct GithubReleaseProvider: ReleaseProvider, Sendable {
    @usableFromInline
    static let defaultSession: URLSession = {
        let configuration = URLSessionConfiguration.default
        // Unlike the request (idle) timeout, this also bounds a continually trickling download.
        configuration.timeoutIntervalForResource = 15 * 60
        return URLSession(configuration: configuration)
    }()

    let session: URLSession

    public init(session: URLSession = GithubReleaseProvider.defaultSession) {
        self.session = session
    }

    public func fetchReleases(owner: String, repo: String) async throws -> [Release] {
        let slug = "\(owner)/\(repo)"
        let urlString = "https://api.github.com/repos/\(slug)/releases?per_page=100"
        guard let url = URL(string: urlString) else {
            throw AppUpdater.Error.invalidURL(urlString)
        }
        var releases: [Release] = []
        var visited = Set<URL>()
        var next: URL? = url
        while let page = next {
            try Task.checkCancellation()
            guard visited.insert(page).inserted else { throw URLError(.httpTooManyRedirects) }
            let (data, response) = try await session.data(from: page)
            try Task.checkCancellation()
            let result = try URLTaskResult(data: data, response: response).validate()
            releases += try JSONDecoder().decode([Release].self, from: result.data)
            next = try nextPage(in: response as? HTTPURLResponse)
        }
        return releases
    }

    private func nextPage(in response: HTTPURLResponse?) throws -> URL? {
        guard let links = response?.value(forHTTPHeaderField: "Link") else { return nil }
        for link in links.split(separator: ",") {
            let parts = link.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.dropFirst().contains(#"rel="next""#) else { continue }
            guard let target = parts.first, target.hasPrefix("<"), target.hasSuffix(">"),
                  let url = URL(string: String(target.dropFirst().dropLast())),
                  url.scheme == "https", url.host == "api.github.com", url.port == nil else {
                throw URLError(.badServerResponse)
            }
            return url
        }
        return nil
    }

    public func download(asset: Release.Asset, to saveLocation: URL) async throws -> AsyncThrowingStream<DownloadingState, Error> {
        try await download(asset: asset, to: saveLocation, maximumBytes: UpdateLimits().maximumDownloadBytes)
    }

    public func download(asset: Release.Asset, to saveLocation: URL, maximumBytes: Int64) async throws -> AsyncThrowingStream<DownloadingState, Error> {
        try await session.downloadTask(with: asset.downloadUrl, to: saveLocation, maximumBytes: maximumBytes)
    }
}
