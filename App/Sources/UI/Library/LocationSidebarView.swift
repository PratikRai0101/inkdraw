import SwiftUI

/// Monochrome Library sidebar: All, Recents, Favorites, Default Location,
/// Mounted Locations and "Mount Folder…".
struct LocationSidebarView: View {
    @Environment(AppEnvironment.self) private var environment
    @Binding var section: LibrarySection
    @Binding var currentLocationID: String
    @Binding var relativePath: [String]
    var onMountFolder: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Library")
                    .font(.system(size: 24, weight: .semibold, design: .rounded))
                    .foregroundStyle(MonochromeTheme.ink)
                Text("Boards, Notebooks & Locations")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(MonochromeTheme.inkSecondary)
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 14)

            sidebarRow(icon: "square.grid.2x2", title: "All", isSelected: section == .all) {
                section = .all
            }
            sidebarRow(icon: "clock", title: "Recents", isSelected: section == .recents) {
                section = .recents
            }
            sidebarRow(icon: "star", title: "Favorites", isSelected: section == .favorites) {
                section = .favorites
            }

            Text("LOCATIONS")
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .tracking(0.8)
                .foregroundStyle(MonochromeTheme.inkTertiary)
                .padding(.horizontal, 8)
                .padding(.top, 16)
                .padding(.bottom, 4)

            ForEach(environment.locations.locations) { location in
                sidebarRow(
                    icon: location.kind == .default ? "icloud" : "externaldrive",
                    title: location.name,
                    isSelected: section == .location(location.id)
                ) {
                    currentLocationID = location.id
                    relativePath = []
                    section = .location(location.id)
                }
                .contextMenu {
                    if location.kind == .mounted {
                        Button(role: .destructive) {
                            environment.locations.removeLocation(location)
                            if section == .location(location.id) {
                                let fallback = environment.locations.defaultLocation
                                currentLocationID = fallback.id
                                relativePath = []
                                section = .location(fallback.id)
                            }
                        } label: {
                            Label("Unmount Location", systemImage: "eject")
                        }
                    }
                }
            }

            Button(action: onMountFolder) {
                HStack(spacing: 9) {
                    Image(systemName: "plus.rectangle.on.folder")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(MonochromeTheme.inkSecondary)
                        .frame(width: 20)
                    Text("Mount Folder…")
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(MonochromeTheme.inkSecondary)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .frame(height: 36)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.clear)
                )
            }
            .buttonStyle(.plain)
            .padding(.top, 6)

            Spacer(minLength: 0)

            Text("Files live in iCloud Drive or mounted folders and stay editable outside InkDraw.")
                .font(.system(size: 10, weight: .regular))
                .foregroundStyle(MonochromeTheme.inkTertiary)
                .padding(.horizontal, 8)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 18)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(MonochromeTheme.chipSurface.opacity(0.55).ignoresSafeArea())
    }

    private func sidebarRow(
        icon: String,
        title: String,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(isSelected ? MonochromeTheme.invertedInk : MonochromeTheme.inkSecondary)
                    .frame(width: 20)
                Text(title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium, design: .rounded))
                    .foregroundStyle(isSelected ? MonochromeTheme.invertedInk : MonochromeTheme.ink)
                    .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 10)
            .frame(height: 36)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? MonochromeTheme.activeInk : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
