import Foundation
import Libmpv

/// libmpv reads two seekable files through its input callbacks. Keep HTTPS,
/// response validation and cancellation with the app's existing URLSession.
/// Only opaque, session-local names reach the demuxer.
final class MPVInput: @unchecked Sendable {
    private let pair: HighDefinition.Pair
    private let fetch: IndexedMedia.Fetch?
    private let lock = NSLock()
    private var failure: Error?
    private var readers = [ObjectIdentifier: Reader]()
    private var stopped = false
    let picture: String
    let sound: String

    init(_ pair: HighDefinition.Pair, fetch: IndexedMedia.Fetch? = nil) {
        self.pair = pair
        self.fetch = fetch
        let prefix = "verba://\(UUID().uuidString)/"
        picture = prefix + "image." + pair.video.file.container
        sound = prefix + "sound." + pair.audio.file.container
    }

    var error: Error? { lock.withLock { failure } }

    func close(error: Error? = nil) {
        let active = lock.withLock { () -> [Reader] in
            if !stopped { failure = error }
            stopped = true
            return Array(readers.values)
        }
        active.forEach { $0.cancel() }
    }

    func register(_ handle: OpaquePointer) -> Bool {
        mpv_stream_cb_add_ro(handle, "verba", Unmanaged.passUnretained(self).toOpaque()) { context, path, info in
            guard let context, let path, let info else { return -1 }
            let source = Unmanaged<MPVInput>.fromOpaque(context).takeUnretainedValue()
            guard let reader = source.open(String(cString: path)) else { return -1 }
            info.pointee.cookie = Unmanaged.passRetained(reader).toOpaque()
            info.pointee.read_fn = { ptr, buffer, count in
                guard let ptr, let buffer else { return -1 }
                return Unmanaged<Reader>.fromOpaque(ptr).takeUnretainedValue().read(buffer, count)
            }
            info.pointee.seek_fn = { ptr, offset in
                guard let ptr else { return -1 }
                return Unmanaged<Reader>.fromOpaque(ptr).takeUnretainedValue().seek(offset)
            }
            info.pointee.size_fn = { ptr in
                guard let ptr else { return -1 }
                return Int64(Unmanaged<Reader>.fromOpaque(ptr).takeUnretainedValue().file.size)
            }
            info.pointee.cancel_fn = { ptr in
                if let ptr { Unmanaged<Reader>.fromOpaque(ptr).takeUnretainedValue().cancel() }
            }
            info.pointee.close_fn = { ptr in
                guard let ptr else { return }
                let reader = Unmanaged<Reader>.fromOpaque(ptr).takeRetainedValue()
                reader.cancel()
                reader.owner?.remove(reader)
            }
            return 0
        } >= 0
    }

    private func open(_ path: String) -> Reader? {
        lock.withLock {
            guard !stopped, path == picture || path == sound else { return nil }
            let reader = Reader(path == picture ? pair.video.file : pair.audio.file, owner: self)
            readers[ObjectIdentifier(reader)] = reader
            return reader
        }
    }

    private func remove(_ reader: Reader) {
        lock.withLock { readers[ObjectIdentifier(reader)] = nil }
    }

    /// Each handle has an independent cursor. libmpv serializes read and seek
    /// per handle. Cancel may arrive on a different thread during an HTTP read.
    private final class Reader: @unchecked Sendable {
        weak var owner: MPVInput?
        let file: HighDefinition.File
        private var position = 0
        private var start = 0
        private var data = Data()
        private let condition = NSCondition()
        private var pending: Task<Void, Never>?
        private var result: Result<Data, Error>?
        private var cancelled = false

        init(_ file: HighDefinition.File, owner: MPVInput) {
            self.file = file
            self.owner = owner
        }

        func cancel() {
            condition.lock()
            cancelled = true
            let task = pending
            condition.broadcast()
            condition.unlock()
            task?.cancel()
        }

        func seek(_ next: Int64) -> Int64 {
            guard next >= 0 && next <= file.size else { return -1 }
            position = Int(next)
            return next
        }

        func read(_ out: UnsafeMutablePointer<CChar>, _ count: UInt64) -> Int64 {
            guard position < file.size && count > 0 else { return 0 }
            guard let owner, owner.error == nil else { return -1 }
            if position < start || position >= start + data.count {
                let end = position + min(1_048_576, file.size - position)
                do {
                    data = try load(position..<end, fetch: owner.fetch)
                    start = position
                } catch {
                    if !(error is CancellationError) { owner.close(error: error) }
                    return -1
                }
            }
            let offset = position - start
            let size = min(Int(clamping: count), data.count - offset)
            guard size > 0 else { return -1 }
            data.withUnsafeBytes { bytes in
                UnsafeMutableRawPointer(out).copyMemory(from: bytes.baseAddress!.advanced(by: offset), byteCount: size)
            }
            position += size
            return Int64(size)
        }

        private func load(_ range: Range<Int>, fetch: IndexedMedia.Fetch?) throws -> Data {
            condition.lock()
            defer { condition.unlock() }
            guard !cancelled else { throw CancellationError() }
            result = nil
            pending = Task.detached(priority: .userInitiated) { [weak self, file] in
                do {
                    let data = try await IndexedMedia.read(range, from: file.url, length: file.size, fetch: fetch)
                    self?.finish(.success(data))
                } catch { self?.finish(.failure(error)) }
            }
            while result == nil && !cancelled { condition.wait() }
            pending = nil
            guard !cancelled, let result else { throw CancellationError() }
            return try result.get()
        }

        private func finish(_ value: Result<Data, Error>) {
            condition.lock()
            result = value
            condition.signal()
            condition.unlock()
        }
    }
}
