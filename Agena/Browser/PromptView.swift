import AgenaCore
import SwiftUI

/// Asks for the input a server requested.
struct PromptView: View {
    let tab: Tab
    @Bindable var prompt: Tab.Prompt
    @FocusState private var isFocused: Bool
    @Environment(\.dismiss) private var dismiss

    private var canSend: Bool { prompt.remainingBytes >= 0 }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Group {
                        if prompt.isSensitive {
                            SecureField("Answer", text: $prompt.answer)
                                .focused($isFocused)
                                .onSubmit(send)
                        } else {
                            TextField("Answer", text: $prompt.answer, axis: .vertical)
                                .lineLimit(1...8)
                                .focused($isFocused)
                                .onSubmit(send)
                        }
                    }
                    .accessibilityLabel("Answer")
                    .accessibilityIdentifier("answer")
                } header: {
                    Text(verbatim: prompt.message.isEmpty ? "The server asks for input." : prompt.message)
                        .textCase(nil)
                } footer: {
                    HStack {
                        Text(verbatim: prompt.url.host)
                        Spacer()
                        if prompt.remainingBytes < 200 {
                            Text(canSend ? "\(prompt.remainingBytes) bytes left"
                                 : "\(-prompt.remainingBytes) bytes too long")
                                .foregroundStyle(canSend ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(prompt.isSensitive ? "Private Input" : "Input")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Send", action: send).disabled(!canSend)
                }
            }
        }
        .presentationDetents([.medium, .large])
        #if os(macOS)
        .frame(width: 440, height: 240)
        #endif
        .onAppear { isFocused = true }
    }

    private func send() {
        if canSend { tab.submit(prompt) }
    }
}
