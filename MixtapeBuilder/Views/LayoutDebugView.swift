import SwiftUI

/// Development appearance controls, kept off the main deck screen.
struct LayoutDebugView: View {
    @AppStorage("deck.controlsMaterial") private var controlsMaterial = 2
    @AppStorage("deck.mixtapesMaterial") private var mixtapesMaterial = 3
    @AppStorage("deck.stripePalette") private var stripePalette = 0
    @AppStorage("deck.labelMaterial") private var labelMaterial = 5
    @AppStorage("deck.icon") private var cassetteIcon = 4
    var body: some View {
        Form {
            Section("Layout & materials") {
                Picker("Controls", selection: $controlsMaterial) {
                    Text("Plain").tag(0)
                    ForEach(Array(DeckScreen.controlMaterials.enumerated()), id: \.offset) { index, name in
                        Text("C\(index + 1) · \(name)").tag(index + 1)
                    }
                }.pickerStyle(.menu)
                Picker("Mixtapes", selection: $mixtapesMaterial) {
                    Text("Plain").tag(0)
                    ForEach(Array(DeckScreen.tapeMaterials.enumerated()), id: \.offset) { index, name in
                        Text("M\(index + 1) · \(name)").tag(index + 1)
                    }
                }.pickerStyle(.menu)
                Picker("Stripe colors", selection: $stripePalette) {
                    Text("Dynamic · genre, decade & mood").tag(0)
                    ForEach(0..<DeckInkPalette.names.count, id: \.self) { index in
                        Text("P\(index + 1) · \(DeckInkPalette.names[index])").tag(index + 1)
                    }
                }.pickerStyle(.menu)
                if stripePalette == 0 {
                    Text("Colors vary by genre, decade and mood. See the color cheat sheet in Settings.")
                        .font(.caption2).foregroundStyle(.secondary)
                } else {
                    HStack(spacing: 3) {
                        ForEach(0..<5, id: \.self) { index in
                            Rectangle().fill(DeckInkPalette.colors(stripePalette)[index])
                        }
                    }.frame(height: 18).accessibilityLabel("Five ink colors in the selected palette")
                }
                Picker("Label paper", selection: $labelMaterial) {
                    ForEach(0..<DeckScreen.labelMaterials.count, id: \.self) { index in
                        Text("L\(index + 1) · \(DeckScreen.labelMaterials[index])").tag(index + 1)
                    }
                }.pickerStyle(.menu)
                Picker("App icon", selection: $cassetteIcon) {
                    Text("Choose cassette icon…").tag(0)
                    ForEach(0..<AppIconController.names.count, id: \.self) { index in
                        Text("I\(index + 1) · \(AppIconController.names[index])").tag(index + 1)
                    }
                }.pickerStyle(.menu)
                Text("Icon changes on your Home Screen. Neon restores the original.")
                    .font(.caption2).foregroundStyle(.secondary)
                if let error = AppIconController.shared.error {
                    Text(error).font(.caption2).foregroundStyle(.red)
                }
            }
            Section {
                Text("Changes are saved immediately. Return to the deck to compare them in place.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Layout & materials")
        .navigationBarTitleDisplayMode(.inline)
    }
}
