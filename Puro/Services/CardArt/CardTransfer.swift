import Foundation

struct CardRequest: Hashable, Sendable {
    let url: URL
    let limit: Int
    let wifiOnly: Bool
    var etag: String?
}

struct CardResponse: Sendable {
    let status: Int
    let data: Data
    var etag: String?
    var retryAfter: TimeInterval?
}

protocol CardTransport: Sendable {
    func fetch(_ request: CardRequest) async throws -> CardResponse
}

/// Only generated, same-origin GETs. No cookies, authentication, redirects or secondary HTTP cache.
final class CardHTTPS: NSObject, URLSessionTaskDelegate, CardTransport {
    private let session: URLSession

    override init() {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.httpMaximumConnectionsPerHost = 4
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 60
        session = URLSession(configuration: config)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func fetch(_ request: CardRequest) async throws -> CardResponse {
        var get = URLRequest(url: request.url, cachePolicy: .reloadIgnoringLocalCacheData)
        get.allowsCellularAccess = !request.wifiOnly
        get.allowsExpensiveNetworkAccess = !request.wifiOnly
        get.setValue(request.etag, forHTTPHeaderField: "If-None-Match")
        let (bytes, response) = try await session.bytes(for: get, delegate: self)
        guard let http = response as? HTTPURLResponse, http.url == request.url else {
            throw CardServiceError.invalid
        }
        var result = Data()
        if http.statusCode == 200 {
            guard http.expectedContentLength <= Int64(request.limit) else { throw CardServiceError.invalid }
            result.reserveCapacity(min(request.limit, 1_048_576))
            for try await byte in bytes {
                guard result.count < request.limit else { throw CardServiceError.invalid }
                result.append(byte)
            }
        }
        return CardResponse(status: http.statusCode, data: result, etag: http.value(forHTTPHeaderField: "ETag"),
                            retryAfter: http.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init))
    }
}

/// One download per resource. A disappearing row cancels only its own interest in a shared request.
actor CardTransfers {
    private struct Flight {
        let id = UUID()
        var task: Task<Void, Never>?
        var waiters: [UUID: CheckedContinuation<CardResponse, Error>] = [:]
    }

    private let transport: any CardTransport
    private var flights: [CardRequest: Flight] = [:]
    private var pending: [CardRequest] = []
    private var backoff: [URL: Date] = [:]

    init(_ transport: any CardTransport) { self.transport = transport }

    func fetch(_ request: CardRequest) async throws -> CardResponse {
        try Task.checkCancellation()
        if let date = backoff[request.url], date > Date() { throw CardServiceError.unavailable }
        let waiter = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if flights[request] == nil {
                    flights[request] = Flight()
                    pending.append(request)
                }
                flights[request]?.waiters[waiter] = continuation
                startNext()
            }
        } onCancel: {
            Task { await self.cancel(request, waiter: waiter) }
        }
    }

    private func startNext() {
        while !pending.isEmpty && flights.values.filter({ $0.task != nil }).count < 4 {
            let request = pending.removeFirst()
            guard let id = flights[request]?.id else { continue }
            flights[request]?.task = Task {
                do {
                    let response = try await transport.fetch(request)
                    guard flights[request]?.id == id else { return }
                    if response.status == 429 || response.status >= 500 {
                        backoff[request.url] = Date().addingTimeInterval(max(5, response.retryAfter ?? 30))
                    }
                    finish(request, id: id, result: .success(response))
                } catch {
                    let failure: Error = (error is URLError) ? CardServiceError.disconnected : error
                    finish(request, id: id, result: .failure(failure))
                }
            }
        }
    }

    private func finish(_ request: CardRequest, id: UUID, result: Result<CardResponse, Error>) {
        guard flights[request]?.id == id, let flight = flights.removeValue(forKey: request) else { return }
        for waiter in flight.waiters.values { waiter.resume(with: result) }
        startNext()
    }

    private func cancel(_ request: CardRequest, waiter: UUID) {
        flights[request]?.waiters.removeValue(forKey: waiter)?.resume(throwing: CancellationError())
        if flights[request]?.waiters.isEmpty == true {
            pending.removeAll { $0 == request }
            flights.removeValue(forKey: request)?.task?.cancel()
            startNext()
        }
    }

    func cancelAll() {
        pending.removeAll()
        for flight in flights.values {
            flight.task?.cancel()
            for waiter in flight.waiters.values { waiter.resume(throwing: CancellationError()) }
        }
        flights.removeAll()
        backoff.removeAll()
    }
}
