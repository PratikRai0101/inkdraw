import SwiftUI
import InkCore

/// Non-destructive sync conflict banner: Keep Local / Load External / Duplicate Both.
struct ConflictBannerView: View {
    let conflict: DocumentConflict
    let onResolve: (ConflictResolution) -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(MonochromeTheme.ink)

            VStack(alignment: .leading, spacing: 2) {
                Text("“\(conflict.documentTitle)” changed on disk")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(MonochromeTheme.ink)
                    .lineLimit(1)
                Text("You have unsaved local edits. Choose how to resolve them — nothing is discarded silently.")
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(MonochromeTheme.inkSecondary)
                    .lineLimit(2)
            }

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                ForEach(ConflictResolution.allCases) { resolution in
                    Button {
                        onResolve(resolution)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: resolution.systemImage)
                                .font(.system(size: 10, weight: .semibold))
                            Text(resolution.title)
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                        }
                        .foregroundStyle(
                            resolution == .duplicateBoth
                                ? MonochromeTheme.invertedInk
                                : MonochromeTheme.ink
                        )
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .background(
                            Capsule().fill(
                                resolution == .duplicateBoth
                                    ? MonochromeTheme.activeInk
                                    : MonochromeTheme.chipSurface
                            )
                        )
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            MonochromeTheme.pillBackground(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
            )
        )
        .padding(.horizontal, 20)
        .frame(maxWidth: 780)
    }
}
