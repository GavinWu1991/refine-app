import Foundation

/// Long-lived session shared by polish, syntax-fix, and connection warmup.
public enum PolishTransport {
    /// One session for the process. Cancelling a request does not invalidate this session.
    public static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.waitsForConnectivity = false
        configuration.httpMaximumConnectionsPerHost = 4
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        return URLSession(configuration: configuration)
    }()

    /// A single warmup. `cancel()` stops only this task.
    public struct Warmup: Sendable {
        fileprivate let box: TaskBox

        public func cancel() {
            box.cancel()
        }
    }

    /// Request that opens the provider origin and carries no draft. Nil when the URL has no host.
    public static func warmupRequest(for baseURL: URL) -> URLRequest? {
        guard let origin = origin(of: baseURL) else { return nil }
        var request = URLRequest(url: origin)
        request.httpMethod = "GET"
        request.timeoutInterval = 2
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.httpBody = nil
        return request
    }

    /// Starts a warmup on `session` unless another session is supplied (tests). The response is discarded.
    @discardableResult
    public static func warm(baseURL: URL, session: URLSession = PolishTransport.session) -> Warmup {
        let box = TaskBox()
        let warmup = Warmup(box: box)
        guard let request = warmupRequest(for: baseURL) else { return warmup }
        let task = session.dataTask(with: request) { _, _, _ in }
        box.store(task)
        return warmup
    }

    /// Scheme, host, and port only.
    public static func origin(of baseURL: URL) -> URL? {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false),
              components.scheme != nil,
              components.host != nil
        else { return nil }
        components.user = nil
        components.password = nil
        components.path = ""
        components.query = nil
        components.fragment = nil
        return components.url
    }
}

private final class TaskBox: @unchecked Sendable {
    private let lock = NSLock()
    private var task: URLSessionTask?
    private var cancelled = false

    func store(_ task: URLSessionTask) {
        lock.lock()
        let alreadyCancelled = cancelled
        self.task = task
        lock.unlock()
        if alreadyCancelled {
            task.cancel()
        } else {
            task.resume()
        }
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let task = task
        lock.unlock()
        task?.cancel()
    }
}
