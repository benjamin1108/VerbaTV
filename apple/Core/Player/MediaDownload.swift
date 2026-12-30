import Foundation

/// Stream a single response into a bounded buffer. A session is shared so a
/// batch doesn't open a new connection. The delegate queue serializes callbacks.
final class MediaDownload: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private static let shared = MediaDownload()
    private static let session = URLSession(configuration: .ephemeral, delegate: shared, delegateQueue: nil)
    private static let limit = 48 * 1024 * 1024
    private final class Pending {
        let continuation: CheckedContinuation<Data, Error>
        var data = Data()
        var failure: Error?
        init(_ continuation: CheckedContinuation<Data, Error>) { self.continuation = continuation }
    }
    private var requests: [Int: Pending] = [:]
    private let lock = NSLock()

    static func fetch(_ request: URLRequest) async throws -> Data {
        try Task.checkCancellation()
        let task = session.dataTask(with: request)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { result in
                shared.lock.lock()
                shared.requests[task.taskIdentifier] = Pending(result)
                shared.lock.unlock()
                task.resume()
                if Task.isCancelled { task.cancel() }
            }
        } onCancel: {
            // Before registration, cancellation is handled by the check after resume().
            if shared.response(task) != nil { task.cancel() }
        }
    }

    private func response(_ task: URLSessionTask) -> Pending? {
        lock.lock()
        defer { lock.unlock() }
        return requests[task.taskIdentifier]
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection reply: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let state = self.response(dataTask), let http = response as? HTTPURLResponse else {
            completionHandler(.cancel)
            return
        }
        if !(200..<300).contains(http.statusCode) {
            state.failure = HTTPFailure(status: http.statusCode,
                retry: Int(http.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 0)
        } else if response.expectedContentLength > Int64(Self.limit) {
            state.failure = StreamFault.truncated
        }
        completionHandler(state.failure == nil ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let state = response(dataTask), state.failure == nil else { return }
        guard data.count <= Self.limit - state.data.count else {
            state.failure = StreamFault.truncated
            dataTask.cancel()
            return
        }
        state.data.append(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let state = requests.removeValue(forKey: task.taskIdentifier)
        lock.unlock()
        guard let state else { return }
        if let cause = state.failure ?? error { state.continuation.resume(throwing: cause) }
        else { state.continuation.resume(returning: state.data) }
    }
    #if STREAM_LAB
    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        if let m = metrics.transactionMetrics.last, let begin = m.requestStartDate, let end = m.responseStartDate {
            Lab.log("timing \(task.taskIdentifier) \(end.timeIntervalSince(begin)) \((m.response as? HTTPURLResponse)?.statusCode ?? 0)")
        }
    }
    #endif
}
