import StarfenKit
import SwiftUI

/// Where work goes, with those folders to choose from that are likely: a temporary one, one it was in lately, or any other.
struct FolderMenu: View {
    /// The folder as the user reads it, or an empty text for a temporary one.
    let place: String
    let known: [String]
    let choose: (String) -> Void
    let browse: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        Menu {
            Toggle("Temporary Folder", isOn: Binding(get: { place.isEmpty }, set: { _ in choose("") }))
            if !known.isEmpty {
                Divider()
                ForEach(known, id: \.self) { one in
                    Toggle(one, isOn: Binding(get: { place == one }, set: { _ in choose(one) }))
                }
            }
            Divider()
            Button("Choose a Folder…", action: browse)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: place.isEmpty ? "folder.badge.plus" : "folder").font(.system(size: 11.5, weight: .medium))
                    .contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(theme.text(.glacier))
                Group {
                    if place.isEmpty {
                        Text("Temporary folder").font(.ui(12, .semibold))
                    } else {
                        Text(place.briefPath(54)).font(.code(12, .medium)).lineLimit(1).truncationMode(.middle)
                    }
                }
                .foregroundStyle(theme.text)
                .turns(place)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 8.5, weight: .bold)).foregroundStyle(theme.text3)
            }
            .padding(.leading, 10).padding(.trailing, 9).frame(height: 28)
            .background(Capsule().fill(Brand.glacier.opacity(theme.sky == .day ? 0.16 : 0.14)))
            .overlay(Capsule().strokeBorder(Brand.glacier.opacity(0.42), lineWidth: 1))
            .contentShape(Capsule())
            .animation(Motion.quick, value: place)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .help(place.isEmpty ? "Where the work begins: Starfen makes a new, empty folder for it" : "Where the work begins: \(place)")
        .accessibilityLabel("Where the work begins: \(place.isEmpty ? "a temporary folder" : place)")
    }
}
