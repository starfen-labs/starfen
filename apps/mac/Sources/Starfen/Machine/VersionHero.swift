import AppKit
import StarfenKit
import SwiftUI

/// Which Starfen this is, at the head of its part: the number large and thin, with the aurora in its strokes.
/// The light goes where the pointer is. Joined to another Mac, that one's number stands beside this app's.
struct VersionHero: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    /// Where the pointer was last over it, as parts of its width and height.
    @State private var pointer = UnitPoint(x: 0.72, y: 0.2)
    @State private var size = CGSize(width: 1, height: 1)
    @State private var isCopied = false
    private static let height: CGFloat = 128

    var body: some View {
        let app = VersionWords(SettingsView.fullVersion)
        // An app that runs its own Starfen is built with it, so one number says both.
        let isJoined = !model.isHere, fit = model.fit
        let other = isJoined ? model.world.machine.version.map { VersionWords($0) } : nil
        HStack(alignment: .center, spacing: 18) {
            if let icon = AppIcon.image {
                Image(nsImage: icon).resizable().interpolation(.high).frame(width: 58, height: 58)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .shadow(color: theme.shadow.opacity(0.6), radius: 10, y: 6)
            }
            number(app, called: isJoined ? "This app" : "Starfen", size: 50, light: fit == .appTooOld || (!isJoined && fit != .fits) ? .ember : nil)
            if let other {
                theme.edge.frame(width: 1, height: 64).padding(.horizontal, 14)
                number(other, called: model.serverPlace, size: 34, light: fit == .serverTooOld ? .ember : .green)
                    .transition(.opacity)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 22)
        .frame(maxWidth: .infinity, minHeight: Self.height, maxHeight: Self.height, alignment: .leading)
        .background { glow }
        .overlay(alignment: .bottom) { theme.edge.frame(height: 1) }
        .overlay(alignment: .topTrailing) {
            if isCopied {
                Text("Copied").font(.ui(11.5)).foregroundStyle(theme.text3).padding(.top, 14).padding(.trailing, 18).transition(.opacity)
            }
        }
        .contentShape(Rectangle())
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .onContinuousHover(coordinateSpace: .local) { phase in
            // The light stays where the pointer left it: nothing here goes by a clock.
            if case .active(let point) = phase { pointer = UnitPoint(x: point.x / max(1, size.width), y: point.y / max(1, size.height)) }
        }
        .onTapGesture(perform: copy)
        .help("Click to copy the whole version")
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private func number(_ words: VersionWords, called name: String, size: CGFloat, light: Light? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                if let light { StatusDot(light: light) }
                Text(name).font(.ui(12, .semibold)).foregroundStyle(theme.text2).lineLimit(1)
            }
            Text(words.release).font(.system(size: size, weight: .light)).monospacedDigit().tracking(-size * 0.04)
                .foregroundStyle(sheen).lineLimit(1).fixedSize()
            if let between = words.between {
                Text(between).font(.ui(11.5)).monospacedDigit().foregroundStyle(theme.text3).lineLimit(1).fixedSize()
            }
        }
    }

    /// The colours of the aurora, more than twice as wide as a number, and moved along as the pointer goes across.
    private var sheen: LinearGradient {
        let along = 1.4 * (1 - pointer.x)
        let lights: [Light] = [.violet, .glacier, .green, .pink, .violet]
        return LinearGradient(colors: lights.map { theme.text($0) }, startPoint: UnitPoint(x: -along, y: 0), endPoint: UnitPoint(x: 2.4 - along, y: 0))
    }

    private var glow: some View {
        ZStack {
            LinearGradient(
                colors: [Brand.violet.opacity(0.16), Brand.glacier.opacity(0.18), Brand.green.opacity(0.1)], startPoint: .leading, endPoint: .trailing
            )
            RadialGradient(colors: [Color.white.opacity(theme.sky == .night ? 0.12 : 0.7), .clear], center: pointer, startRadius: 0, endRadius: 210)
        }
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 16, topTrailingRadius: 16, style: .continuous))
        .allowsHitTesting(false)
    }

    /// Both versions and how each speaks, for where a problem is reported.
    private func copy() {
        let system = ProcessInfo.processInfo.operatingSystemVersion
        let text = Speaking.report(
            app: SettingsView.fullVersion, server: model.world.machine.version, place: model.serverPlace, heard: model.speaks,
            system: "macOS \(system.majorVersion).\(system.minorVersion).\(system.patchVersion)"
        )
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        withAnimation(Motion.quick) { isCopied = true }
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            withAnimation(Motion.quick) { isCopied = false }
        }
    }
}
