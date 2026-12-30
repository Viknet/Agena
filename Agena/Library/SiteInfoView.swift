import AgenaCore
import SwiftUI

/// How the connection to a site is protected: the server's certificate and the user's own.
struct SiteInfoView: View {
    struct Request: Identifiable {
        let id = UUID()
        let url: PageURL
        let tab: Tab
        /// Known only for a page that was loaded since the app started.
        let connection: ConnectionInfo?
        /// The certificate that is remembered for the server.
        let trusted: ServerCertificate?
        let change: CertificateChange?
    }

    let browser: BrowserModel
    let request: Request
    @Environment(\.dismiss) private var dismiss

    private var identity: ClientIdentity? { browser.identities.identity(for: request.url) }
    private var certificate: ServerCertificate? { request.connection?.certificate ?? request.trusted }

    var body: some View {
        NavigationStack {
            Form {
                summary
                // The account symbol in the address field leads here, so an account comes first.
                if identity != nil { ownCertificate }
                if request.url.isEncrypted, certificate != nil { serverCertificate }
                if identity == nil { ownCertificate }
            }
            .formStyle(.grouped)
            .navigationTitle(Text(verbatim: request.url.host))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
                }
            }
        }
        #if os(macOS)
        .frame(width: 460, height: request.url.isEncrypted ? 600 : 220)
        #endif
    }

    private var summary: some View {
        Section {
            if request.change != nil {
                row("The Certificate Has Changed", "lock.trianglebadge.exclamationmark", .orange,
                    "The server showed a different certificate than before, so Agena sent nothing. Below is the one it remembers.")
            } else if !request.url.isEncrypted {
                row("Not Encrypted", "lock.open", .orange,
                    "Gopher sends everything in the open. Others on the network can read the pages and what you search for.")
            } else if certificate != nil {
                row("Encrypted", "lock", .green,
                    "Others on the network can’t read what you and this server send each other.")
            } else {
                row("Not Connected", "lock", .secondary, "Agena hasn’t seen a certificate from this server yet.")
            }
        }
    }

    private func row(_ title: LocalizedStringKey, _ symbol: String, _ color: Color, _ text: LocalizedStringKey) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(text).font(.callout).foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: symbol).foregroundStyle(color)
        }
        .accessibilityElement(children: .combine)
    }

    private var serverCertificate: some View {
        Section {
            if let name = request.connection?.name { LabeledContent("Name") { Text(verbatim: name) } }
            if let date = certificate?.trustedSince { LabeledContent("Trusted Since", value: date, format: Self.date) }
            if let date = request.connection?.validFrom { LabeledContent("Valid From", value: date, format: Self.date) }
            if let date = certificate?.expiry, date < .distantFuture {
                LabeledContent(date < .now ? "Expired" : "Valid Until", value: date, format: Self.date)
            }
            if let version = request.connection?.tlsVersion { LabeledContent("Encryption") { Text(verbatim: version) } }
            if let fingerprint = certificate?.fingerprint {
                LabeledContent("Fingerprint") {
                    Text(verbatim: fingerprint).font(.caption.monospaced()).textSelection(.enabled)
                }
            }
        } header: {
            Text("Server Certificate")
        } footer: {
            Text("Gemini servers usually make their own certificates. Agena remembers each one and warns you if it changes before it expires.")
        }
    }

    @ViewBuilder private var ownCertificate: some View {
        if case .gemini(let url) = request.url {
            Section {
                NavigationLink {
                    IdentityChooser(browser: browser, request: .init(url: url, tab: request.tab)) { dismiss() }
                } label: {
                    LabeledContent(identity == nil ? "Choose Certificate" : "Signed In With") {
                        Text(verbatim: identity?.name ?? "")
                    }
                }
                .accessibilityIdentifier("own-certificate")
            } header: {
                Text("Your Certificate")
            } footer: {
                Text(identity == nil ? "This page doesn’t get a certificate from you."
                     : "The site can recognise you by it on every visit.")
            }
        }
    }

    private static let date = Date.FormatStyle.dateTime.day().month().year()
}
