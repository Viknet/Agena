import AgenaCore
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// Hands a downloaded file or image to the system’s save panel.
nonisolated struct ExportDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.data]
    /// Files are mapped rather than read, so large downloads don't fill memory.
    private let data: Data

    init(data: Data) { self.data = data }
    init(file: URL) throws { data = try Data(contentsOf: file, options: .alwaysMapped) }
    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

private struct SaveButton: View {
    let name: String
    let type: MIMEType
    let document: () throws -> ExportDocument
    @State private var pending: ExportDocument?
    @State private var isPresented = false
    @State private var failure: String?

    var body: some View {
        Button("Save…", systemImage: "square.and.arrow.down") {
            do {
                pending = try document()
                isPresented = true
            } catch {
                failure = error.localizedDescription
            }
        }
        .fileExporter(isPresented: $isPresented, document: pending, contentType: .data,
                      defaultFilename: name) { result in
            if case .failure(let error) = result { failure = error.localizedDescription }
            pending = nil
        }
        .alert("Can’t Save", isPresented: .init(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
        } message: {
            Text(verbatim: failure ?? "")
        }
    }
}

struct FilePage: View {
    let file: TemporaryFile
    let size: Int
    let type: MIMEType

    var body: some View {
        ContentUnavailableView {
            Label { Text(verbatim: file.url.lastPathComponent) } icon: { Image(systemName: "doc") }
        } description: {
            Text("\(type.essence), \(size.formatted(.byteCount(style: .file)))")
        } actions: {
            SaveButton(name: file.url.lastPathComponent, type: type) { try ExportDocument(file: file.url) }
                .buttonStyle(.borderedProminent)
            ShareLink(item: file.url)
        }
    }
}

struct ImagePage: View {
    let data: Data
    let type: MIMEType
    let name: String

    @State private var image: CGImage?
    @State private var didFail = false
    @State private var zoom: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1

    var body: some View {
        Group {
            if let image {
                GeometryReader { proxy in
                    let scale = min(max(zoom * pinch, 1), 8)
                    let fit = min(proxy.size.width / CGFloat(image.width),
                                  proxy.size.height / CGFloat(image.height), 1)
                    ScrollView([.horizontal, .vertical]) {
                        Image(decorative: image, scale: 1)
                            .resizable()
                            .frame(width: CGFloat(image.width) * fit * scale,
                                   height: CGFloat(image.height) * fit * scale)
                            .frame(minWidth: proxy.size.width, minHeight: proxy.size.height)
                    }
                    .scrollBounceBehavior(.basedOnSize, axes: [.horizontal, .vertical])
                    .gesture(MagnifyGesture()
                        .updating($pinch) { value, state, _ in state = value.magnification }
                        .onEnded { zoom = min(max(zoom * $0.magnification, 1), 8) })
                    .onTapGesture(count: 2) { withAnimation { zoom = zoom > 1 ? 1 : 2.5 } }
                }
                .accessibilityElement()
                .accessibilityLabel(Text(verbatim: name))
                .accessibilityAddTraits(.isImage)
            } else if didFail {
                ContentUnavailableView("This image can’t be displayed", systemImage: "photo",
                                       description: Text(verbatim: type.essence))
            } else {
                ProgressView()
            }
        }
        .safeAreaInset(edge: .bottom) {
            SaveButton(name: name, type: type) { ExportDocument(data: data) }
                .buttonStyle(.glass)
                .padding(8)
        }
        .task {
            image = await Self.decode(data)
            didFail = image == nil
        }
    }

    /// Limits the decoded size, so a small file can't expand to fill memory.
    @concurrent
    private static func decode(_ data: Data) async -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 6000,
        ] as [CFString: Any]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
