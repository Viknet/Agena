import SwiftUI

struct AboutView: View {
    @Environment(\.dismiss) private var dismiss

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Version", value: version)
                } footer: {
                    Text("Agena is a browser for Gemini and Gopher, two small, text-first alternatives to the web. It collects no data.")
                }
                Section {
                    Link("Privacy Policy", destination: URL(string: "https://github.com/Viknet/Agena/blob/main/PRIVACY.md")!)
                    Link("Source Code", destination: URL(string: "https://github.com/Viknet/Agena")!)
                    Link("Report a Problem", destination: URL(string: "https://github.com/Viknet/Agena/issues")!)
                }
            }
            .formStyle(.grouped)
            .navigationTitle("About Agena")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
                }
            }
        }
        .presentationDetents([.medium, .large])
        #if os(macOS)
        .frame(width: 400, height: 300)
        #endif
    }
}
