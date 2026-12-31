import Foundation

extension URLSession {
    func downloadTask(with convertible: URLRequestConvertible, to saveLocation: URL, maximumBytes: Int64) async throws -> AsyncThrowingStream<DownloadingState, Error> {
        try Task.checkCancellation()
        let request = convertible.request

        return AsyncThrowingStream<DownloadingState, Error> { continuation in
            let task = downloadTask(with: request)
            task.delegate = DownloadProgress(destination: saveLocation, maximumBytes: maximumBytes, stream: continuation)
            continuation.onTermination = { reason in
                if case .cancelled = reason { task.cancel() }
            }
            continuation.yield(.progress(fractionCompleted: 0))
            task.resume()
        }
    }
}

private final class DownloadProgress: NSObject, URLSessionDownloadDelegate {
    let destination: URL
    let maximumBytes: Int64
    let stream: AsyncThrowingStream<DownloadingState, Error>.Continuation

    init(destination: URL, maximumBytes: Int64, stream: AsyncThrowingStream<DownloadingState, Error>.Continuation) {
        self.destination = destination
        self.maximumBytes = maximumBytes
        self.stream = stream
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if totalBytesWritten > maximumBytes || totalBytesExpectedToWrite > maximumBytes {
            stream.finish(throwing: UpdateLimitError.download)
            downloadTask.cancel()
        } else if totalBytesExpectedToWrite > 0 {
            stream.yield(.progress(fractionCompleted: min(1, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))))
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        do {
            guard downloadTask.countOfBytesExpectedToReceive <= maximumBytes,
                  let size = try location.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                  size <= maximumBytes else { throw UpdateLimitError.download }
            guard let response = downloadTask.response else { throw AUError.invalidCallingConvention }
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                let handle = try? FileHandle(forReadingFrom: location)
                defer { try? handle?.close() }
                let body = (try? handle?.read(upToCount: 64 * 1024)) ?? Data()
                throw HTTPError.badStatusCode(http.statusCode, body, http)
            }
            try FileManager.default.moveItem(at: location, to: destination)
            stream.yield(.finished(saveLocation: destination))
            stream.finish()
        } catch {
            stream.finish(throwing: error)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { stream.finish(throwing: error) }
    }
}

public struct URLTaskResult: Sendable {
    let data: Data
    let response: URLResponse
}

public protocol URLRequestConvertible {
    var request: URLRequest { get }
}

extension URLRequest: URLRequestConvertible {
    public var request: URLRequest { return self }
}

extension URL: URLRequestConvertible {
    public var request: URLRequest { return URLRequest(url: self) }
}

extension URLTaskResult {
    func validate() throws -> URLTaskResult {
        guard let response = self.response as? HTTPURLResponse else { return self }

        switch response.statusCode {
        case 200..<300:
            return self
        case let code:
            throw HTTPError.badStatusCode(code, self.data, response)
        }
    }
}

public enum HTTPError: Error, LocalizedError, CustomStringConvertible {
    case badStatusCode(Int, Data, HTTPURLResponse)

    public var errorDescription: String? {
        switch self {
        case .badStatusCode(let code, _, let response):
            let host = response.url?.host ?? "The update server"
            if code == 429 || (code == 403 && response.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0") {
                return "\(host) is limiting update requests. Try again later."
            }
            if (500...599).contains(code) { return "\(host) is temporarily unavailable. Try again later." }
            return "\(host) returned HTTP \(code) (\(HTTPURLResponse.localizedString(forStatusCode: code)))."
        }
    }

    public var failureReason: String? {
        switch self {
        case .badStatusCode(_, let data, _):
            return String(data: data, encoding: .utf8)
        }
    }

    public var description: String {
        switch self {
        case .badStatusCode(let code, let data, let response):
            var dict: [String: Any] = [
                "Status Code": code,
                "Body": String(data: data, encoding: .utf8) ?? "\(data.count) bytes"
            ]
            dict["URL"] = response.url
            dict["Headers"] = response.allHeaderFields
            return "<NSHTTPResponse> \(NSDictionary(dictionary: dict))"
        }
    }
}

public enum DownloadingState: Sendable {
    case progress(fractionCompleted: Double)
    case finished(saveLocation: URL)
}
