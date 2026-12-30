import AgenaCore
import SwiftUI
import UniformTypeIdentifiers

/// Lets the user choose which certificate a site gets, if any.
struct IdentityChooser: View {
    struct Request: Identifiable {
        let id = UUID()
        let url: GeminiURL
        let tab: Tab
    }

    let browser: BrowserModel
    let request: Request
    /// Set when this is part of another sheet, which it should close at the end.
    var onFinish: (() -> Void)?
    @State private var usesWholeSite = false
    @State private var name = ""
    @Environment(\.dismiss) private var dismiss

    private var identities: Identities { browser.identities }
    private var current: ClientIdentity? { identities.identity(for: .gemini(request.url)) }
    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Group {
            if onFinish != nil {
                form
            } else {
                NavigationStack {
                    form.toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    }
                }
                #if os(macOS)
                .frame(width: 460, height: 440)
                #endif
            }
        }
        .modifier(IdentityFailureAlert(identities: identities))
    }

    private var form: some View {
        Form {
            Section {
                if request.url.path != "/" {
                    Picker("Use for", selection: $usesWholeSite) {
                        Text("This page and pages below it").tag(false)
                        Text("The whole site").tag(true)
                    }
                }
            } footer: {
                Text("A certificate works like an account without a password. \(request.url.host) can recognise you by it on every visit.")
            }
            if !identities.items.isEmpty {
                Section("Your Certificates") {
                    ForEach(identities.items) { identity in
                        Button { use(identity) } label: { row(identity) }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(identity.id == current?.id ? .isSelected : [])
                    }
                }
            }
            Section {
                TextField("Name", text: $name, prompt: Text("Name"))
                    .accessibilityIdentifier("certificate-name")
                    .onSubmit(create)
                Button("Create and Use", action: create).disabled(trimmedName.isEmpty)
            } header: {
                Text("New Certificate")
            } footer: {
                Text("The site can see this name.")
            }
            if current != nil {
                Section {
                    Button("Stop Using Certificate Here", role: .destructive) {
                        identities.stopUsing(for: request.url)
                        finish()
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Certificate")
            #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
            #endif
    }

    private func row(_ identity: ClientIdentity) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: identity.name)
                Text(verbatim: identity.scopes.map(\.description).joined(separator: ", "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if identity.id == current?.id { Image(systemName: "checkmark").foregroundStyle(.tint) }
        }
        .contentShape(.rect)
    }

    private func create() {
        guard !trimmedName.isEmpty, let identity = identities.create(name: trimmedName) else { return }
        use(identity)
    }

    private func use(_ identity: ClientIdentity) {
        identities.use(identity.id, in: IdentityScope(request.url, wholeSite: usesWholeSite))
        finish()
    }

    private func finish() {
        guard identities.failure == nil else { return }
        if let onFinish { onFinish() } else { dismiss() }
        request.tab.reload()
    }
}

/// A list of certificates, each leading to its details.
struct IdentityRows: View {
    let identities: Identities
    let items: [ClientIdentity]

    var body: some View {
        ForEach(items) { identity in
            NavigationLink {
                IdentityDetail(identities: identities, id: identity.id)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: identity.name).lineLimit(1)
                    Text(verbatim: identity.scopes.isEmpty ? "Not in use"
                         : identity.scopes.map(\.description).joined(separator: ", "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
    }
}

/// Keychain problems are rare, but must not go unnoticed: they can mean a lost account.
struct IdentityFailureAlert: ViewModifier {
    let identities: Identities

    func body(content: Content) -> some View {
        content.alert("Certificate Problem", isPresented: .init(
            get: { identities.failure != nil }, set: { if !$0 { identities.failure = nil } }
        )) {} message: { Text(verbatim: identities.failure ?? "") }
    }
}

/// One certificate: its name, the places that get it, export and deletion.
struct IdentityDetail: View {
    let identities: Identities
    let id: ClientIdentity.ID
    @State private var name = ""
    @State private var confirmsExport = false
    @State private var confirmsDeletion = false
    @State private var exported: ExportDocument?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let identity = identities.items.first(where: { $0.id == id }) {
            Form {
                Section {
                    TextField("Name", text: $name)
                        .onSubmit { identities.rename(id, to: name) }
                    LabeledContent("Added", value: identity.created, format: .dateTime.day().month().year())
                    LabeledContent("Fingerprint") {
                        Text(verbatim: identity.fingerprint).font(.caption.monospaced()).textSelection(.enabled)
                    }
                } footer: {
                    Text("Sites see the name that the certificate was created with, not this one.")
                }
                Section("Used For") {
                    if identity.scopes.isEmpty { Text("Not in use").foregroundStyle(.secondary) }
                    ForEach(identity.scopes, id: \.self) { scope in
                        HStack {
                            Text(verbatim: scope.description)
                            Spacer()
                            Button("Stop Using", systemImage: "minus.circle") { identities.stopUsing(id, in: scope) }
                                .labelStyle(.iconOnly)
                                .buttonStyle(.borderless)
                        }
                    }
                }
                Section {
                    Button("Export…") { confirmsExport = true }
                        .confirmationDialog("Anyone who has the exported file can sign in as you.",
                                            isPresented: $confirmsExport, titleVisibility: .visible) {
                            Button("Export") { exported = ExportDocument(data: Data(identity.pem.utf8)) }
                        }
                    Button("Delete Certificate", role: .destructive) { confirmsDeletion = true }
                        .confirmationDialog("Delete “\(identity.name)”?",
                                            isPresented: $confirmsDeletion, titleVisibility: .visible) {
                            Button("Delete", role: .destructive) {
                                identities.delete(id)
                                dismiss()
                            }
                        } message: {
                            Text(identities.isSynced
                                 ? "You lose the accounts that use it, on all your devices. This can’t be undone."
                                 : "You lose the accounts that use it. This can’t be undone.")
                        }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(Text(verbatim: identity.name))
            .onAppear { name = identity.name }
            .onDisappear { if name != identity.name { identities.rename(id, to: name) } }
            .fileExporter(isPresented: .init(get: { exported != nil }, set: { if !$0 { exported = nil } }),
                          document: exported, contentType: .data,
                          defaultFilename: identity.name.replacing("/", with: "-") + ".pem") { result in
                if case .failure(let error) = result { identities.failure = error.localizedDescription }
            }
        } else {
            ContentUnavailableView("Certificate Deleted", systemImage: "person.crop.circle")
        }
    }
}

/// Adds a certificate from the library, by creating one or from files.
struct AddIdentityMenu: View {
    let identities: Identities
    @State private var isNaming = false
    @State private var isImporting = false
    @State private var name = ""

    var body: some View {
        Menu("Add Certificate", systemImage: "plus") {
            Button("New Certificate…") {
                name = ""
                isNaming = true
            }
            Button("Import Files…") { isImporting = true }
        }
        .alert("New Certificate", isPresented: $isNaming) {
            TextField("Name", text: $name)
            Button("Create") {
                if !name.trimmingCharacters(in: .whitespaces).isEmpty { identities.create(name: name) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Sites that you use it for can see this name.")
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.data], allowsMultipleSelection: true) { result in
            do {
                // The certificate and its key are often two files.
                let pem = try result.get().map(Self.read).joined(separator: "\n")
                try identities.add(pem: pem)
            } catch {
                identities.failure = error.localizedDescription
            }
        }
    }

    private static func read(_ file: URL) throws -> String {
        let isScoped = file.startAccessingSecurityScopedResource()
        defer { if isScoped { file.stopAccessingSecurityScopedResource() } }
        // Certificates are small. Anything else was chosen by mistake.
        let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        return size > 1_000_000 ? "" : String(decoding: try Data(contentsOf: file), as: UTF8.self)
    }
}
