import Foundation

/// Splits bytes into lines by hand. URLSession's own line reader drops blank lines, and the blank line is the keep-alive.
public struct LineSplitter: Sendable {
    private var pending = Data()

    public init() {}

    public mutating func feed(_ chunk: Data) -> [String] {
        var lines: [String] = []
        for byte in chunk {
            if byte == 0x0A {
                lines.append(take())
            } else {
                pending.append(byte)
            }
        }
        return lines
    }

    /// The last line, when the stream ended without a newline.
    public mutating func finish() -> String? {
        pending.isEmpty ? nil : take()
    }

    private mutating func take() -> String {
        if pending.last == 0x0D { pending.removeLast() }
        defer { pending.removeAll(keepingCapacity: true) }
        return String(decoding: pending, as: UTF8.self)
    }
}

public struct URLSessionTransport: Transport {
    private let session: URLSession

    public init(session: URLSession = URLSessionTransport.privateSession()) {
        self.session = session
    }

    /// No cookies and no cache, so game positions are never written to disk.
    public static func privateSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }

    public func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw LichessError.transport("No HTTP response") }
            return (data, http)
        } catch let error as LichessError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw LichessError.transport(error.localizedDescription)
        }
    }

    public func lines(for request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<String, Error>) {
        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (bytes, response) = try await session.bytes(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw LichessError.transport(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else { throw LichessError.transport("No HTTP response") }

        let (stream, continuation) = AsyncThrowingStream<String, Error>.makeStream()
        let reader = Task {
            do {
                var splitter = LineSplitter()
                var chunk = Data()
                for try await byte in bytes {
                    chunk.append(byte)
                    if byte == 0x0A {
                        splitter.feed(chunk).forEach { continuation.yield($0) }
                        chunk.removeAll(keepingCapacity: true)
                    }
                }
                splitter.feed(chunk).forEach { continuation.yield($0) }
                if let last = splitter.finish() { continuation.yield(last) }
                continuation.finish()
            } catch is CancellationError {
                continuation.finish()
            } catch {
                continuation.finish(throwing: LichessError.transport(error.localizedDescription))
            }
        }
        continuation.onTermination = { _ in reader.cancel() }
        return (http, stream)
    }
}
