import Foundation

public struct LoadedContent: Sendable {
    public enum Body: Sendable {
        case text(Data)
        case image(Data)
        /// A temporary file. The receiver owns it.
        case file(URL, size: Int)
    }

    public let url: GeminiURL
    public let type: MIMEType
    public let body: Body
    /// The server didn't end the response properly, so some of it may be missing.
    public let isPossiblyIncomplete: Bool

    public init(url: GeminiURL, type: MIMEType, body: Body, isPossiblyIncomplete: Bool = false) {
        self.url = url
        self.type = type
        self.body = body
        self.isPossiblyIncomplete = isPossiblyIncomplete
    }
}

public enum LoadOutcome: Sendable {
    case content(LoadedContent)
    case input(url: GeminiURL, prompt: String, isSensitive: Bool)
    /// A redirect that leaves Gemini, which needs the user's consent.
    case externalRedirect(URL)
}

/// Fetches a URL, following redirects within Gemini.
public struct GeminiLoader: Sendable {
    public static let maximumRedirects = 5

    public let trust: TrustStore
    public var idleTimeout: Duration = .seconds(30)
    public var memoryLimit = 20_000_000

    public init(trust: TrustStore) { self.trust = trust }

    /// - Parameter progress: Called with the number of body bytes received so far.
    public func load(
        _ url: GeminiURL, progress: @escaping @Sendable (Int) -> Void = { _ in }
    ) async throws -> LoadOutcome {
        var url = url
        for _ in 0...Self.maximumRedirects {
            let exchange = GeminiExchange(url: url, trust: trust, idleTimeout: idleTimeout)
            defer { exchange.close() }
            try await exchange.open()
            var (header, rest) = try await readHeader(exchange)

            switch header.kind {
            case .input:
                return .input(url: url, prompt: header.meta, isSensitive: header.isSensitiveInput)
            case .success:
                return .content(try await readBody(
                    exchange, url: url, type: MIMEType(meta: header.meta), start: &rest, progress: progress))
            case .redirect:
                guard !header.meta.isEmpty, let target = LinkTarget(header.meta, relativeTo: url) else {
                    throw GeminiError.invalidRedirect(header.meta)
                }
                switch target {
                case .gemini(let next):
                    url = next
                case .external(let external):
                    guard LinkTarget.isAllowedExternally(external) else {
                        throw GeminiError.invalidRedirect(header.meta)
                    }
                    return .externalRedirect(external)
                }
            case .temporaryFailure, .permanentFailure, .certificateRequired:
                throw GeminiError.server(status: header.status, message: header.meta)
            }
        }
        throw GeminiError.tooManyRedirects
    }

    private func readHeader(_ exchange: GeminiExchange) async throws -> (GeminiHeader, Data) {
        var buffer = Data()
        while true {
            if let end = buffer.firstRange(of: Data([0x0D, 0x0A])) {
                let header = try GeminiHeader(line: Data(buffer[..<end.lowerBound]))
                return (header, Data(buffer[end.upperBound...]))
            }
            guard buffer.count < GeminiHeader.maximumLength else { throw GeminiError.malformedHeader }
            switch try await exchange.next() {
            case .data(let data): buffer.append(data)
            case .end: throw GeminiError.malformedHeader
            }
        }
    }

    private func readBody(
        _ exchange: GeminiExchange, url: GeminiURL, type: MIMEType, start: inout Data,
        progress: @Sendable (Int) -> Void
    ) async throws -> LoadedContent {
        guard type.isText || type.isDisplayableImage else {
            return try await download(exchange, url: url, type: type, start: start, progress: progress)
        }
        var data = start
        while true {
            guard data.count <= memoryLimit else { throw GeminiError.tooLarge(limit: memoryLimit) }
            progress(data.count)
            switch try await exchange.next() {
            case .data(let chunk): data.append(chunk)
            case .end(let clean):
                return LoadedContent(
                    url: url, type: type, body: type.isText ? .text(data) : .image(data),
                    isPossiblyIncomplete: !clean)
            }
        }
    }

    private func download(
        _ exchange: GeminiExchange, url: GeminiURL, type: MIMEType, start: Data,
        progress: @Sendable (Int) -> Void
    ) async throws -> LoadedContent {
        let file = FileManager.default.temporaryDirectory
            .appending(path: "Agena-\(UUID().uuidString)")
        guard FileManager.default.createFile(atPath: file.path, contents: nil) else {
            throw GeminiError.connection("The download couldn’t be written to disk.")
        }
        do {
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.write(contentsOf: start)
            var size = start.count
            while true {
                progress(size)
                switch try await exchange.next() {
                case .data(let chunk):
                    try handle.write(contentsOf: chunk)
                    size += chunk.count
                case .end(let clean):
                    return LoadedContent(
                        url: url, type: type, body: .file(file, size: size), isPossiblyIncomplete: !clean)
                }
            }
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
    }
}
