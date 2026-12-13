import Foundation

enum RedirectResolverError: LocalizedError {
    case httpStatus(Int)

    var errorDescription: String? {
        switch self {
        case .httpStatus(let status):
            return "GitHub ответил \(status) вместо ссылки на артефакт."
        }
    }
}

final class RedirectResolver: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<URL, Error>?
    private var session: URLSession?

    func resolve(_ request: URLRequest) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            self.continuation = continuation
            lock.unlock()

            let session = URLSession(
                configuration: .ephemeral,
                delegate: self,
                delegateQueue: nil
            )
            lock.lock()
            self.session = session
            lock.unlock()
            session.dataTask(with: request).resume()
        }
    }

    private func finish(_ result: Result<URL, Error>) {
        lock.lock()
        let continuation = self.continuation
        self.continuation = nil
        let session = self.session
        self.session = nil
        lock.unlock()

        session?.finishTasksAndInvalidate()
        continuation?.resume(with: result)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        if let value = response.value(forHTTPHeaderField: "Location"),
           let url = URL(string: value, relativeTo: response.url) {
            completionHandler(nil)
            finish(.success(url))
        } else {
            completionHandler(request)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            finish(.failure(error))
            return
        }
        let status = (task.response as? HTTPURLResponse)?.statusCode ?? 0
        finish(.failure(RedirectResolverError.httpStatus(status)))
    }
}
