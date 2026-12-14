import AppKit
import FlowstayCore
import SwiftUI

/// Sheet for creating or editing a custom persona.
struct PersonaEditorView: View {
    enum Mode: Identifiable {
        case create
        case edit(Persona)

        var id: String {
            switch self {
            case .create: "create"
            case let .edit(persona): persona.id
            }
        }
    }

    let mode: Mode
    let appState: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var instruction: String
    @State private var emoji: String
    @State private var showingDiscardConfirmation = false
    @FocusState private var emojiFieldFocused: Bool

    init(mode: Mode, appState: AppState) {
        self.mode = mode
        self.appState = appState
        if case let .edit(persona) = mode {
            _name = State(initialValue: persona.name)
            _instruction = State(initialValue: persona.instruction)
            _emoji = State(initialValue: persona.emoji ?? "")
        } else {
            _name = State(initialValue: "")
            _instruction = State(initialValue: "")
            _emoji = State(initialValue: "")
        }
    }

    private var original: (name: String, instruction: String, emoji: String) {
        if case let .edit(persona) = mode {
            return (persona.name, persona.instruction, persona.emoji ?? "")
        }
        return ("", "", "")
    }

    private var hasChanges: Bool {
        name != original.name || instruction != original.instruction || emoji != original.emoji
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && !instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    HStack(spacing: 12) {
                        ZStack {
                            // Receives the emoji from the character palette.
                            TextField("", text: $emoji)
                                .textFieldStyle(.plain)
                                .opacity(0.001)
                                .focused($emojiFieldFocused)
                                .onChange(of: emoji) { _, newValue in
                                    if newValue.count > 1 {
                                        emoji = String(newValue.suffix(1))
                                    }
                                }
                            Button {
                                emojiFieldFocused = true
                                NSApp.orderFrontCharacterPalette(nil)
                            } label: {
                                Text(emoji.isEmpty ? "😀" : emoji)
                                    .font(.system(size: 28))
                                    .opacity(emoji.isEmpty ? 0.45 : 1)
                                    .frame(width: 52, height: 52)
                                    .background(.quaternary, in: .rect(cornerRadius: 12, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .help("Choose an emoji")
                        }
                        .frame(width: 52, height: 52)

                        TextField("Name", text: $name, prompt: Text("e.g. Friendly email"))
                    }
                }

                Section {
                    TextEditor(text: $instruction)
                        .font(.body)
                        .frame(minHeight: 120)
                        .scrollContentBackground(.hidden)
                } header: {
                    Text("Instruction")
                } footer: {
                    Text("Tell the AI how to rewrite your dictation, for example “Make it concise and polite, and fix grammar.”")
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .toggleStyle(.switch)

            HStack {
                Button("Cancel", action: cancel)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button(isEditing ? "Save" : "Create", action: save)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(!canSave)
            }
            .padding([.horizontal, .bottom], 20)
        }
        .frame(width: 480, height: 420)
        .navigationTitle(isEditing ? "Edit Persona" : "New Persona")
        .interactiveDismissDisabled(hasChanges)
        .confirmationDialog("Discard your changes?", isPresented: $showingDiscardConfirmation) {
            Button("Discard Changes", role: .destructive) { dismiss() }
        }
        .dialogSuppressionToggle(isSuppressed: Binding(
            get: { !appState.showPersonaDiscardConfirmation },
            set: { appState.showPersonaDiscardConfirmation = !$0 }
        ))
    }

    private var isEditing: Bool {
        if case .edit = mode {
            return true
        }
        return false
    }

    private func cancel() {
        if hasChanges, appState.showPersonaDiscardConfirmation {
            showingDiscardConfirmation = true
        } else {
            dismiss()
        }
    }

    private func save() {
        let trimmedName = name.trimmingCharacters(in: .whitespaces)
        let trimmedInstruction = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        switch mode {
        case .create:
            appState.addPersona(Persona(
                id: UUID().uuidString,
                name: trimmedName,
                instruction: trimmedInstruction,
                emoji: emoji.isEmpty ? nil : emoji,
                isBuiltIn: false
            ))
        case let .edit(persona):
            appState.updatePersona(Persona(
                id: persona.id,
                name: trimmedName,
                instruction: trimmedInstruction,
                emoji: emoji.isEmpty ? nil : emoji,
                isBuiltIn: false
            ))
        }
        dismiss()
    }
}
