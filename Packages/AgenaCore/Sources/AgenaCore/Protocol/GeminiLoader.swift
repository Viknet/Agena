import Foundation

public struct LoadedContent: Sendable {
    public enum Body: Sendable {
        case text(Data)
        case image(Data)
        /// A temporary file. The receiver owns it.
        case file(URL, size: Int)
    }

    public let url: PageURL
    public let type: MIMEType
    public let body: Body
    /// The server didn't end the response properly, so some of it may be missing.
    public let isPossiblyIncomplete: Bool
    /// Nil for pages that came without encryption.
    public var connection: ConnectionInfo?

    public init(url: PageURL, type: MIMEType, body: Body, isPossiblyIncomplete: Bool = false,
                connection: ConnectionInfo? = nil) {
        self.url = url
        self.type = type
        self.body = body
        self.isPossiblyIncomplete = isPossiblyIncomplete
        self.connection = connection
    }
}

public enum LoadOutcome: Sendable {
    case content(LoadedContent)
    case input(url: PageURL, prompt: String, isSensitive: Bool)
    /// A redirect that leaves the protocol, which needs the user's consent.
    case externalRedirect(URL)
}

/// Fetches a URL, following redirects within Gemini.
public struct GeminiLoader: Sendable {
    public static let maximumRedirects = 5

    public let trust: TrustStore
    /// Finds the certificate that the user chose for an address, if any.
    public var identity: @Sendable (GeminiURL) -> ClientIdentity? = { _ in nil }
    public var idleTimeout: Duration = .seconds(30)
    public var memoryLimit = 20_000_000

    public init(trust: TrustStore) { self.trust = trust }

    /// - Parameter progress: Called with the number of body bytes received so far.
    public func load(
        _ url: GeminiURL, progress: @escaping @Sendable (Int) -> Void = { _ in }
    ) async throws -> LoadOutcome {
        var url = url
        for _ in 0...Self.maximumRedirects {
            // Looked up again after every redirect, so a certificate never leaves its place.
            let exchange = Exchange(
                host: url.host, port: url.port, security: .tls(trust, identity: try credential(for: url)),
                idleTimeout: idleTimeout)
            defer { exchange.close() }
            try await exchange.open(sending: Data((url.string + "\r\n").utf8))
            var (header, rest) = try await readHeader(exchange)

            switch header.kind {
            case .input:
                return .input(url: .gemini(url), prompt: header.meta, isSensitive: header.isSensitiveInput)
            case .success:
                let connection = exchange.info
                var content = try await exchange.readBody(
                    url: .gemini(url), type: MIMEType(meta: header.meta), start: &rest,
                    memoryLimit: memoryLimit, progress: progress)
                content.connection = connection
                return .content(content)
            case .redirect:
                guard !header.meta.isEmpty, let target = LinkTarget(header.meta, relativeTo: .gemini(url)) else {
                    throw GeminiError.invalidRedirect(header.meta)
                }
                switch target {
                case .page(.gemini(let next)):
                    url = next
                case .page(let other):
                    // Leaving encryption behind needs consent as well.
                    return .externalRedirect(other.url)
                case .external(let external):
                    guard LinkTarget.isAllowedExternally(external) else {
                        throw GeminiError.invalidRedirect(header.meta)
                    }
                    return .externalRedirect(external)
                }
            case .certificateRequired:
                throw GeminiError.identity(url, status: header.status, message: header.meta)
            case .temporaryFailure, .permanentFailure:
                throw GeminiError.server(status: header.status, message: header.meta)
            }
        }
        throw GeminiError.tooManyRedirects
    }

    private func credential(for url: GeminiURL) throws -> Exchange.Credential? {
        guard let identity = identity(url) else { return nil }
        guard let secIdentity = identity.makeSecIdentity() else {
            throw GeminiError.connection("The certificate “\(identity.name)” can’t be used on this device.")
        }
        return Exchange.Credential(
            identity: secIdentity,
            allowsOldEncryption: identity.scope(for: url)?.allowsOldEncryption ?? false, url: url)
    }

    private func readHeader(_ exchange: Exchange) async throws -> (GeminiHeader, Data) {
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
}

extension Exchange {
    /// Reads the rest of the response. Text and images stay in memory, anything else goes to a file.
    func readBody(
        url: PageURL, type: MIMEType, start: inout Data, memoryLimit: Int,
        progress: @Sendable (Int) -> Void
    ) async throws -> LoadedContent {
        guard type.isText || type == .gopherMenu || type.isDisplayableImage else {
            return try await download(url: url, type: type, start: start, progress: progress)
        }
        var data = start
        while true {
            guard data.count <= memoryLimit else { throw GeminiError.tooLarge(limit: memoryLimit) }
            progress(data.count)
            switch try await next() {
            case .data(let chunk): data.append(chunk)
            case .end(let clean):
                return LoadedContent(
                    url: url, type: type, body: type.isDisplayableImage ? .image(data) : .text(data),
                    isPossiblyIncomplete: !clean)
            }
        }
    }

    private func download(
        url: PageURL, type: MIMEType, start: Data,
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
                switch try await next() {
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
