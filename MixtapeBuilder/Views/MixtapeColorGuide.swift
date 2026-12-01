import SwiftUI

/// The guide uses the same ink definitions and resolver as the live tape strips.
struct MixtapeColorGuide: View {
    @AppStorage("deck.stripePalette") private var selection = 0
    private let families: [StripeFamily] = [.hipHop, .folk, .pop, .rock, .punkMetal, .soulFunk,
                                           .country, .reggae, .latin, .electronic, .jazzBlues, .classical, .unclassified]
    private let examples: [(String, [String], [Int], [String])] = [
        ("’90s rap classics", ["rap"], [1990], []),
        ("Upbeat modern rap", ["rap"], [2020], ["upbeat"]),
        ("Moody rap", ["rap"], [1990], ["moody"]),
        ("Moody folk", ["folk"], [], ["moody"]),
        ("’60s–’70s favorites", [], [1960, 1970], []),
        ("Irish traditional", ["Irish traditional"], [], []),
        ("Irish punk", ["Irish punk"], [], []),
        ("Upbeat pop", ["pop"], [], ["upbeat"]),
        ("Moody pop", ["pop"], [], ["moody"]),
        ("All genres party mix", ["rock", "rap", "folk"], [], ["party"])
    ]

    var body: some View {
        List {
            Section("Color style") {
                Picker("Style", selection: $selection) {
                    Text("Dynamic · genre, decade & mood").tag(0)
                    ForEach(DeckInkPalette.names.indices, id: \.self) { index in
                        Text("P\(index + 1) · \(DeckInkPalette.names[index])").tag(index + 1)
                    }
                }
                if selection != 0 {
                    Text("A fixed palette is selected. Choose Dynamic to use the genre families and variations below.")
                        .font(.footnote)
                }
            }
            Section("How to read the colors") {
                Text("Genre sets the color family. Decade gently shifts the supporting shades. Moody mixes use deeper inks; upbeat mixes use brighter inks; mellow mixes use softer inks.")
                Text("A substantial second genre adds an accent. Broad mixed-genre playlists get a contrasting trio. Each tape also has a tiny, stable variation, so similar collections look related without being identical.")
                Text("Colors use saved song genres and release years, with your request as a fallback. Mood comes only from the request’s mood words. Unknown information stays neutral. No extra AI calls are made.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("Genre families · base inks") {
                ForEach(families, id: \.self) { family in
                    swatches(MixtapeColorStory.name(family), inks: MixtapeColorStory.base(family))
                }
            }
            Section("Decade, mood & tradition examples") {
                ForEach(examples.indices, id: \.self) { index in
                    let example = examples[index]
                    let result = MixtapeColorStory.make(tally: [:], genres: example.1,
                        decades: example.2, medianYear: nil, moods: example.3,
                        request: example.0, id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!)
                    swatches(example.0, inks: result.inks)
                }
            }
            Section {
                Text("Irish and Celtic accents apply to the requested musical tradition—not an artist’s nationality. Explicit ’60s–’70s requests without a named genre use period colors. Electronic stays cool gray; jazz/blues and classical use subtle sepia and taupe.")
                    .font(.footnote)
                Text("These are base inks. The tape labels add a subtle worn texture.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Mixtape colors")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func swatches(_ title: String, inks: [UInt32]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline)
            HStack(spacing: 0) {
                ForEach(inks.indices, id: \.self) { index in
                    let hex = inks[index]
                    Rectangle().fill(Color(red: Double((hex >> 16) & 255) / 255,
                                           green: Double((hex >> 8) & 255) / 255,
                                           blue: Double(hex & 255) / 255))
                }
            }
            .frame(height: 30)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .accessibilityHidden(true)
        }
        .padding(.vertical, 3)
    }
}
