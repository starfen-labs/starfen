import StarfenKit
import SwiftUI

/// What a computer of the Personal Agent's own begins with, and how large it is: a few sizes at a glance, or the
/// user's own numbers.
struct ComputerChooser: View {
    let offer: ComputerOffer
    @Binding var size: ComputerSize
    /// Whether it is the sizes alone, where what is around them says the rest.
    var isBare = false
    /// Whether the user's own numbers are open, though they may be those of a size that is there at a glance.
    @State private var isOwn = false
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    private var step: ComputerOffer.Step? { isOwn ? nil : offer.step(of: size) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !offer.system.isEmpty, !isBare {
                GroupLabel("System").padding(.bottom, 7)
                HStack(spacing: 12) {
                    Image(systemName: "display").font(.system(size: 15, weight: .medium)).foregroundStyle(theme.text(.violet)).frame(width: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(offer.system).font(.ui(13.5, .semibold)).lineLimit(1)
                        if !offer.about.isEmpty { Text(offer.about).font(.ui(11.5)).foregroundStyle(theme.text3).lineLimit(2) }
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(theme.text(.violet))
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 12)
                .frame(minHeight: 46)
                .background(Lozenge(isOn: true, radius: 13))
                .accessibilityElement(children: .combine)
                .padding(.bottom, 14)
            }
            if !isBare { GroupLabel("Size").padding(.bottom, 7) }
            HStack(spacing: 8) {
                ForEach(offer.steps) { one in
                    SizeTile(title: one.title, note: one.size.words, isOn: step == one) { choose(one.size, own: false) }
                }
                SizeTile(title: "Your own", note: step == nil ? size.words : "Cores, memory, disk", isOn: step == nil) { choose(size, own: true) }
            }
            // All of them are as high as the one that says the most.
            .fixedSize(horizontal: false, vertical: true)
            if step == nil {
                VStack(spacing: 2) {
                    SizeSlider(title: "Cores", told: "\(size.cpus)", value: $size.cpus, among: Array(offer.smallest.cpus...max(offer.smallest.cpus, offer.largest.cpus)))
                    SizeSlider(title: "Memory", told: "\(size.memoryGB) GB", value: $size.memoryGB, among: Array(offer.smallest.memoryGB...max(offer.smallest.memoryGB, offer.largest.memoryGB)))
                    SizeSlider(title: "Disk, at most", told: "\(size.diskGB) GB", value: $size.diskGB, among: offer.disks)
                }
                .padding(.top, 10)
                .transition(.folds)
            }
            if !isBare {
                Text("It takes up to this much of \(model.home), and only while it is on.")
                    .font(.ui(11.5)).foregroundStyle(theme.text3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
            }
        }
        .animation(Motion.fold, value: step == nil)
        .onAppear { isOwn = offer.step(of: size) == nil }
    }

    private func choose(_ new: ComputerSize, own: Bool) {
        guard own != isOwn || new != size else { return }
        Thump.play(0.3)
        isOwn = own
        size = new
    }
}

/// One size among a few: its name, and what it is in numbers.
private struct SizeTile: View {
    let title: String
    let note: String
    let isOn: Bool
    let action: () -> Void
    @Environment(\.theme) private var theme
    @State private var isOver = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.ui(13, .semibold)).foregroundStyle(isOn ? theme.text(.violet) : theme.text).lineLimit(1)
                Text(note).font(.ui(11)).foregroundStyle(theme.text3).lineLimit(1).minimumScaleFactor(0.85)
                    .contentTransition(.numericText())
            }
            .padding(.horizontal, 11).padding(.vertical, 9)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            // One that isn't chosen is still seen to be a choice.
            .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(theme.ink.opacity(isOn ? 0 : isOver ? 0.08 : 0.045)))
            .background(Lozenge(isOn: isOn, radius: 13))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.97))
        .hovers($isOver)
        .animation(Motion.quick, value: isOn)
        .animation(Motion.quick, value: note)
        .accessibilityLabel("\(title), \(note)")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// One number of a size, among those it can be.
private struct SizeSlider: View {
    let title: String
    let told: String
    @Binding var value: Int
    let among: [Int]
    @Environment(\.theme) private var theme

    /// Where the number is among them: the nearest one, if it is none of them.
    private var place: Binding<Double> {
        Binding {
            Double(among.indices.min { abs(among[$0] - value) < abs(among[$1] - value) } ?? 0)
        } set: { new in
            let next = among[min(max(Int(new.rounded()), 0), among.count - 1)]
            guard next != value else { return }
            Thump.play(0)
            value = next
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(title).font(.ui(12.5, .medium)).foregroundStyle(theme.text2).frame(width: 92, alignment: .leading)
            Slider(value: place, in: 0...Double(max(1, among.count - 1)))
                .tint(Brand.violet)
                .disabled(among.count < 2)
                .accessibilityLabel(title)
                .accessibilityValue(told)
            Text(told).font(.round(12.5, .semibold)).monospacedDigit().contentTransition(.numericText())
                .frame(width: 64, alignment: .trailing)
                .animation(Motion.quick, value: told)
        }
        .frame(height: 28)
    }
}

/// How far a computer is that is being made, small, for a row of a list.
struct MakingMark: View {
    let progress: Double?
    @Environment(\.theme) private var theme
    @Environment(\.stillSky) private var stillSky
    @Environment(\.isResting) private var isResting
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// How large the ring is, and how thick: as `ProgressRing` draws one of this size.
    private static let size: CGFloat = 13, thick: CGFloat = 2.6

    /// How much is done, once the server says a number above nothing. A zero only says that it has begun.
    static func part(of progress: Double?) -> Double? { progress.flatMap { $0 > 0 ? $0 : nil } }

    var body: some View {
        let part = Self.part(of: progress)
        HStack(spacing: 6) {
            ZStack {
                if let part {
                    ProgressRing(fraction: max(0.03, part), light: .green, size: Self.size).transition(.opacity)
                    // A soft light goes round it all the while: a long wait at one number doesn't look like a halt. A picture has none.
                    if !stillSky, !reduceMotion {
                        LiveRim(shape: Circle(), lights: [.green, .glacier], pace: 2, width: Self.thick).opacity(0.85).transition(.opacity)
                    }
                } else {
                    // Nobody knows how far it is yet: an arc goes round, and there is no zero that looks like a result.
                    Circle().stroke(theme.ink.opacity(0.16), lineWidth: Self.thick).padding(Self.thick / 2).transition(.opacity)
                    Lights<TurningView>(isStill: stillSky || reduceMotion, isPaused: isResting) { view in
                        view.color = Light.green.layerColor()
                        (view.thick, view.inset) = (Self.thick, Self.thick / 2)
                    }
                    .transition(.opacity)
                }
            }
            .frame(width: Self.size, height: Self.size)
            .allowsHitTesting(false)
            if let part {
                Text(verbatim: "\(Int((part * 100).rounded()))%")
                    .font(.round(11, .medium)).monospacedDigit().foregroundStyle(theme.text3)
                    .contentTransition(.numericText(value: part))
                    .animation(Motion.quick, value: part)
                    .transition(.opacity)
            }
        }
        .animation(Motion.quick, value: part != nil)
        .accessibilityElement()
        .accessibilityLabel("Getting ready")
        .accessibilityValue(part.map { "\(Int(($0 * 100).rounded())) percent" } ?? "")
    }
}
