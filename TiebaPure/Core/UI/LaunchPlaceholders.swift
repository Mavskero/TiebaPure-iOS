import SwiftUI

/// Static shapes for a first install or an evicted cache. They avoid a
/// spinning indicator and don't instantiate media or interactive rows.
struct HomeLoadingPlaceholder: View {
    var body: some View {
        VStack(spacing: TiebaPureTheme.Spacing.sm) {
            ForEach(0..<3, id: \.self) { _ in
                VStack(alignment: .leading, spacing: TiebaPureTheme.Spacing.sm) {
                    HStack {
                        Circle().frame(width: 32, height: 32)
                        Capsule().frame(width: 92, height: 12)
                    }
                    Capsule().frame(height: 16)
                    Capsule().frame(height: 12)
                    Capsule().frame(width: 150, height: 12)
                }
                .foregroundStyle(.quaternary)
                .padding()
                .background(TiebaPureTheme.ColorToken.readerSecondarySurface,
                            in: RoundedRectangle(cornerRadius: TiebaPureTheme.Radius.card))
            }
        }
        .padding(TiebaPureTheme.Spacing.sm)
        .readableWidth()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("正在加载帖子")
        .accessibilityIdentifier("home-loading-placeholder")
    }
}

struct ForumLoadingPlaceholder: View {
    var body: some View {
        HStack {
            ForEach(0..<3, id: \.self) { _ in
                VStack(spacing: TiebaPureTheme.Spacing.xs) {
                    Circle().frame(width: 52, height: 52)
                    Capsule().frame(width: 56, height: 12)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .foregroundStyle(.quaternary)
        .padding(.vertical, TiebaPureTheme.Spacing.xs)
        .readableWidth()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("正在加载关注贴吧")
        .accessibilityIdentifier("forums-loading-placeholder")
    }
}
