import SwiftUI

/// Cassette J-card pieces for Settings, from the MixtapePrint pack.
enum JC {
    static let chassis = Color("mxSetChassis"), stockBase = Color("mxSetStockBase")
    static let ink = Color("mxSetInk"), secondary = Color("mxSetSecondary")
    static let red = Color("mxSetRed"), rule = Color("mxSetRule")

    static let title = Font.custom("DINCondensed-Bold", size: 69, relativeTo: .largeTitle)
    static let done = Font.custom("CourierNewPS-BoldMT", size: 18, relativeTo: .headline)
    static let section = Font.custom("Arvo-Bold", size: 17.5, relativeTo: .headline)
    static let row = Font.custom("CourierNewPS-BoldMT", size: 14.4, relativeTo: .body)
    static let value = Font.custom("CourierNewPS-BoldMT", size: 14, relativeTo: .subheadline)
    static let theme = Font.custom("CourierNewPS-BoldMT", size: 15, relativeTo: .body)
    static let spine = Font.custom("DINCondensed-Bold", size: 22, relativeTo: .caption)
    static let note = Font.custom("Cabin-Regular", size: 13, relativeTo: .footnote)

    static let spineWidth: CGFloat = 39
}

/// Black case, cream card, printed spine and header stripes.
struct JCardPage<Content: View>: View {
    let title: String
    let doneTitle: String
    let onDone: () -> Void
    @ViewBuilder let content: () -> Content
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var pageHeight: CGFloat = 0

    /// Accessibility sizes give the spine's width back to the text.
    private var spine: CGFloat { typeSize.isAccessibilitySize ? 0 : JC.spineWidth }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header.padding(.leading, spine + 14).padding(.trailing, 16).padding(.top, 18)
                Image("mxSetHeaderStripes")
                    .resizable(capInsets: EdgeInsets(top: 0, leading: JC.spineWidth, bottom: 0, trailing: 6))
                    .frame(height: 42)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0, content: content)
                    .padding(.leading, spine + 14).padding(.trailing, 16)
                    .padding(.top, 10).padding(.bottom, 28)
            }
            // Short pages still fill the case.
            .frame(maxWidth: .infinity, minHeight: max(0, pageHeight - 16), alignment: .topLeading)
            .background(alignment: .topLeading) { spineArt }
            .background { stock }
            .clipShape(RoundedRectangle(cornerRadius: 3))
            .overlay {
                Image("mxSetCaseRim")
                    .resizable(capInsets: EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { pageHeight = $0 }
        .background(JC.chassis.ignoresSafeArea())
        .foregroundStyle(JC.ink)
        .tint(JC.red)
        .toolbar(.hidden, for: .navigationBar)
        .preferredColorScheme(.dark)
    }

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                titleText
                Spacer(minLength: 8)
                doneButton
            }
            VStack(alignment: .leading, spacing: 4) {
                doneButton
                titleText
            }
        }
    }

    private var titleText: some View {
        Text(title).font(JC.title).foregroundStyle(JC.ink)
            .lineLimit(2).minimumScaleFactor(0.6)
            .accessibilityAddTraits(.isHeader)
    }

    private var doneButton: some View {
        Button(action: onDone) {
            Text(doneTitle).font(JC.done).foregroundStyle(JC.red)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var stock: some View {
        ZStack {
            JC.stockBase
            Image("mxSetStock").resizable(resizingMode: .tile)
        }
        .accessibilityHidden(true)
    }

    /// Fold rule plus the rotated "Mixtape Builder" at the foot.
    @ViewBuilder private var spineArt: some View {
        if spine > 0 {
            ZStack(alignment: .bottomLeading) {
                Rectangle().fill(JC.rule.opacity(0.7)).frame(width: 1)
                    .frame(maxHeight: .infinity)
                    .padding(.leading, JC.spineWidth - 1)
                VStack(spacing: 10) {
                    Text("Mixtape Builder").font(JC.spine).foregroundStyle(JC.ink)
                        .fixedSize()
                        .rotationEffect(.degrees(-90))
                        .frame(width: JC.spineWidth, height: 160)
                    Image("mxSetSpineCassette").renderingMode(.original)
                        .resizable().scaledToFit()
                        .frame(width: 20, height: 14)
                        .rotationEffect(.degrees(-90))
                }
                .padding(.bottom, 18)
                .frame(width: JC.spineWidth)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

/// Mustard band with a live heading.
struct JCSection: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View {
        Text(title).font(JC.section).foregroundStyle(JC.ink)
            .padding(.leading, 10).padding(.trailing, 18).padding(.vertical, 3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                Image("mxSetSectionBand")
                    .resizable(capInsets: EdgeInsets(top: 2, leading: 2, bottom: 2, trailing: 12))
                    .accessibilityHidden(true)
            }
            .padding(.top, 22).padding(.bottom, 6)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Label, optional red value, optional ▸, then a fine rule.
struct JCRow: View {
    let label: String
    var value: String? = nil
    var disclosure = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    labelText
                    Spacer(minLength: 8)
                    valueText
                    arrow
                }
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 4) { labelText; valueText }
                    Spacer(minLength: 0)
                    arrow
                }
            }
            .frame(minHeight: 44)
            .padding(.vertical, 3)
            JCRule()
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var labelText: some View {
        Text(label).font(JC.row).foregroundStyle(JC.ink).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var valueText: some View {
        if let value {
            Text(value).font(JC.value).foregroundStyle(JC.red)
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var arrow: some View {
        if disclosure {
            Image("mxSetDisclosure").renderingMode(.original).resizable().scaledToFit()
                .frame(width: 9, height: 11).accessibilityHidden(true)
        }
    }
}

struct JCRule: View {
    var body: some View {
        Rectangle().fill(JC.rule).frame(height: 1).accessibilityHidden(true)
    }
}

/// Printed switch art; the whole row toggles.
struct JCToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { withAnimation(.snappy) { configuration.isOn.toggle() } } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    configuration.label.font(JC.row).foregroundStyle(JC.ink)
                    Spacer(minLength: 8)
                    Image(configuration.isOn ? "mxSetSwitchOn" : "mxSetSwitchOff")
                        .renderingMode(.original).resizable().scaledToFit()
                        .frame(width: 44, height: 24)
                }
                .frame(minHeight: 44)
                .padding(.vertical, 3)
                JCRule()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

/// Deck / Forge / Neon on printed tabs.
struct JCTabs<V: Hashable & Identifiable>: View {
    let options: [V]
    @Binding var selection: V
    let label: (V) -> String
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                VStack(spacing: 6) { tabs }
            } else {
                HStack(spacing: 4) { tabs }
            }
        }
        .padding(.vertical, 6)
    }

    @ViewBuilder private var tabs: some View {
        ForEach(options) { o in
            let on = o == selection
            Button { selection = o } label: {
                Text(label(o)).font(JC.theme).foregroundStyle(JC.ink)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background {
                        Image(on ? "mxSetTabOn" : "mxSetTabOff")
                            .resizable(capInsets: EdgeInsets(top: 4, leading: 12, bottom: 8, trailing: 12))
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(on ? .isSelected : [])
        }
    }
}

/// Typed entry on the card: field plus an action word.
struct JCEntry: View {
    let placeholder: String
    @Binding var text: String
    let action: String
    let onSubmit: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            TextField(text: $text, prompt: Text(placeholder).foregroundStyle(JC.secondary.opacity(0.7))) { Text(placeholder) }
                .font(JC.row).foregroundStyle(JC.ink)
                .submitLabel(.done)
                .onSubmit(onSubmit)
                .padding(.horizontal, 8)
                .frame(minHeight: 44)
                .background(RoundedRectangle(cornerRadius: 3).strokeBorder(JC.rule, lineWidth: 1))
            Button(action: onSubmit) {
                Text(action).font(JC.value).foregroundStyle(JC.red)
                    .padding(.horizontal, 10).frame(minHeight: 44)
                    .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(JC.red, lineWidth: 1.2))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
            .opacity(text.trimmingCharacters(in: .whitespaces).isEmpty ? 0.45 : 1)
        }
        .padding(.vertical, 6)
    }
}

/// Removable list line: small kind tag, text, ✕.
struct JCListLine: View {
    let tag: String
    let text: String
    let onRemove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(tag).font(JC.value).foregroundStyle(JC.secondary)
                    .frame(minWidth: 56, alignment: .leading)
                Text(text).font(JC.row).foregroundStyle(JC.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button(action: onRemove) {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(JC.red)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove \(text)")
            }
            .frame(minHeight: 44)
            JCRule()
        }
    }
}
