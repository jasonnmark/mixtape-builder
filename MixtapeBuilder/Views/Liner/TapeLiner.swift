import SwiftUI

/// Printed cassette liner: request, numbered songs, swipe to remove or ban.
struct TapeLiner: View {
    let record: MixRecord
    let running: Bool
    /// Song being removed right now; its row shows a spinner.
    let busyIndex: Int?
    /// Any tape is mid-removal; swipes wait.
    let locked: Bool
    let onRemove: (Int) -> Void
    /// Asks band-or-song at screen level; a prompt here would clip.
    let onAskBan: (Int) -> Void
    let onRegenerate: () -> Void
    let onRemoveTape: () -> Void

    @State private var openIndex: Int?
    @State private var copied = false

    enum LX {
        static let paper = Color("mxLinerPaper"), ink = Color("mxLinerInk")
        static let secondary = Color("mxLinerSecondary"), rust = Color("mxLinerRust"), rule = Color("mxLinerRule")
        static let heading = Font.custom("CourierNewPS-BoldMT", size: 33, relativeTo: .title)
        static let count = Font.custom("CourierNewPS-BoldMT", size: 11, relativeTo: .caption)
        static let request = Font.custom("Caveat-Bold", size: 14.2, relativeTo: .subheadline)
        static let number = Font.custom("CourierNewPS-BoldMT", size: 12, relativeTo: .caption)
        static let song = Font.custom("Caveat-Bold", size: 22, relativeTo: .body)
        static let artist = Font.custom("Caveat-Bold", size: 14, relativeTo: .subheadline)
        static let footer = Font.custom("Cabin-Regular", size: 14, relativeTo: .subheadline)
    }

    /// "Artist — Title" split at the first spaced em dash.
    static func split(_ label: String) -> (title: String, artist: String?) {
        guard let r = label.range(of: " — ") else { return (label, nil) }
        return (String(label[r.upperBound...]), String(label[..<r.lowerBound]))
    }

    static func number(_ i: Int) -> String { i < 9 ? String(format: "%02d", i + 1) : "\(i + 1)" }

    private var countText: String {
        let n = record.songIDs.count
        return "\(n) \(n == 1 ? "SONG" : "SONGS")"
    }

    /// Widest number, so the title column stays put for long tapes.
    private var numberTemplate: String { String(repeating: "0", count: max(2, String(record.songLabels.count).count)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if !record.requestText.isEmpty {
                Text("“\(record.requestText)”")
                    .font(LX.request)
                    .foregroundStyle(LX.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 16).padding(.trailing, 15)
                    .padding(.top, 8).padding(.bottom, 10)
                    .contextMenu {
                        Button("Copy request", systemImage: "doc.on.doc") { copyRequest() }
                    }
                rule
            }
            ForEach(Array(record.songLabels.enumerated()), id: \.offset) { i, label in
                songRow(i, label)
            }
            footer
        }
        .padding(.top, 22)
        .background { paperStack }
        .clipShape(Rectangle())
    }

    // MARK: Pieces

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .lastTextBaseline) {
                    Text("Tracklist").font(LX.heading).foregroundStyle(LX.ink).lineLimit(1).minimumScaleFactor(0.5)
                    Spacer(minLength: 8)
                    Text(countText).font(LX.count).foregroundStyle(LX.rust)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Tracklist").font(LX.heading).foregroundStyle(LX.ink).lineLimit(1).minimumScaleFactor(0.5)
                    Text(countText).font(LX.count).foregroundStyle(LX.rust)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Rectangle().fill(LX.ink).frame(height: 2)
                .accessibilityHidden(true)
        }
        .padding(.leading, 15).padding(.trailing, 15)
        .padding(.top, 6)
    }

    private var rule: some View {
        Rectangle().fill(LX.rule).frame(height: 1)
            .padding(.leading, 16).padding(.trailing, 15)
            .accessibilityHidden(true)
    }

    private func songRow(_ i: Int, _ label: String) -> some View {
        let parts = Self.split(label)
        let busy = busyIndex == i
        // The last song can't go; a tape needs at least one.
        let canEdit = !running && !locked && record.songLabels.count > 1
        return LinerSwipeRow(isOpen: openIndex == i, enabled: canEdit,
                             onOpen: { openIndex = i },
                             onClose: { if openIndex == i { openIndex = nil } },
                             onRemove: { openIndex = nil; onRemove(i) },
                             onBan: { openIndex = nil; onAskBan(i) }) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    ZStack(alignment: .leading) {
                        Text(numberTemplate).hidden()
                        Text(Self.number(i))
                    }
                    .font(LX.number)
                    .foregroundStyle(LX.rust)
                    .padding(.trailing, 16)
                    VStack(alignment: .leading, spacing: -4) {
                        Text(parts.title).font(LX.song).foregroundStyle(LX.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        if let a = parts.artist {
                            Text(a).font(LX.artist).foregroundStyle(LX.rust)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 0)
                    if busy { ProgressView().tint(LX.rust).padding(.leading, 6) }
                }
                .padding(.leading, 16).padding(.trailing, 15)
                .padding(.top, -2).padding(.bottom, 3)
                rule
            }
            .opacity(busy ? 0.5 : 1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(i + 1). \(parts.title)\(parts.artist.map { ", \($0)" } ?? "")")
        .accessibilityValue(busy ? "Removing" : "")
        .accessibilityActions {
            if canEdit {
                Button("Remove from tape") { onRemove(i) }
                Button("Remove and ban") { onAskBan(i) }
            }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Swipe a song left to remove or ban it.")
                .font(LX.footer).foregroundStyle(LX.secondary)
            Text("Model: \(record.modelUsed)")
                .font(LX.number).foregroundStyle(LX.secondary)
            if !record.requestText.isEmpty {
                linerButton(copied ? "Copied ✓" : "Copy the request", action: copyRequest)
            }
            linerButton("Make a new one from this request", action: onRegenerate)
                .disabled(running || record.requestText.isEmpty)
            linerButton("Remove from history", action: onRemoveTape)
        }
        .padding(.leading, 16).padding(.trailing, 15)
        .padding(.top, 12).padding(.bottom, 16)
    }

    /// Request words to the clipboard, to paste into a new tape.
    private func copyRequest() {
        UIPasteboard.general.string = record.requestText
        copied = true
        Task { try? await Task.sleep(for: .seconds(2)); copied = false }
    }

    private func linerButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(LX.number)
                .foregroundStyle(LX.rust)
                .multilineTextAlignment(.leading)
                .padding(.horizontal, 10)
                .frame(minHeight: 44)
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(LX.rust, lineWidth: 1.2))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Paper, grain, fold strip and top stripe; height comes from the rows.
    private var paperStack: some View {
        ZStack(alignment: .topLeading) {
            LX.paper
            Image("mxLinerStock").resizable(resizingMode: .tile)
            Image("mxLinerFold").resizable(resizingMode: .tile).frame(width: 14)
            Image("mxLinerStripeCap")
                .resizable(capInsets: EdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 14))
                .frame(height: 22)
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

/// Swipe a liner row left for Remove and Remove & ban.
/// Uses the Deck's sideways-only pan, so vertical drags still scroll.
private struct LinerSwipeRow<Content: View>: View {
    let isOpen: Bool
    let enabled: Bool
    let onOpen: () -> Void
    let onClose: () -> Void
    let onRemove: () -> Void
    let onBan: () -> Void
    @ViewBuilder let content: () -> Content

    static var revealWidth: CGFloat { 176 }
    @State private var dx: CGFloat = 0

    private var base: CGFloat { isOpen ? -Self.revealWidth : 0 }
    private var offset: CGFloat {
        let raw = base + dx
        if raw < -Self.revealWidth { return -Self.revealWidth + (raw + Self.revealWidth) / 3 }
        return min(0, raw)
    }

    var body: some View {
        content()
            // Whole row catches the swipe, not just the drawn text.
            .contentShape(Rectangle())
            // Opaque only while moving, so resting rows keep the grain.
            .background {
                if offset < 0 {
                    ZStack {
                        TapeLiner.LX.paper
                        Image("mxLinerStock").resizable(resizingMode: .tile)
                    }
                }
            }
            .offset(x: offset)
            .overlay {
                if isOpen {
                    Color.clear.contentShape(Rectangle())
                        .offset(x: offset)
                        .onTapGesture { withAnimation(.snappy) { onClose() } }
                        .accessibilityHidden(true)
                }
            }
            .background(alignment: .trailing) {
                HStack(spacing: 3) {
                    key("REMOVE", icon: "minus.circle", fill: Color("mxLinerSecondary"), action: onRemove)
                    key("BAN", icon: "nosign", fill: Color("mxLinerRust"), action: onBan)
                }
                .padding(.vertical, 4).padding(.trailing, 4)
                .frame(width: Self.revealWidth)
                .opacity(offset < 0 ? 1 : 0)
                .accessibilityHidden(true)
            }
            .clipShape(Rectangle())
            .gesture(SideSwipe(enabled: enabled,
                               onChange: { dx = $0 },
                               onEnd: { t, v in
                                   let landing = base + t + v * 0.15
                                   withAnimation(.snappy) {
                                       dx = 0
                                       if landing < -Self.revealWidth / 2 { onOpen() } else { onClose() }
                                   }
                               }))
            .onChange(of: enabled) { _, on in if !on { dx = 0; onClose() } }
    }

    private func key(_ title: String, icon: String, fill: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 14, weight: .semibold))
                Text(title).font(.custom("CourierNewPS-BoldMT", size: 12)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(TapeLiner.LX.paper)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 4).fill(fill))
            .contentShape(Rectangle())
        }
        .buttonStyle(DeckPressStyle())
    }
}
