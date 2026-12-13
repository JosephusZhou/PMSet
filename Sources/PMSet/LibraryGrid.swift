import SwiftUI

enum LibraryTileLayout {
    static let inset: CGFloat = 14
    static let iconSize: CGFloat = 36
    /// 卡片统一高度：图标 + 名称 + 一行摘要刚好放满，不留底部空白。
    static let cardHeight: CGFloat = 112
}

struct LibraryGrid<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        let spacing: CGFloat = 16
        let columns = Array(repeating: GridItem(.flexible(minimum: 0), spacing: spacing), count: 3)
        LazyVGrid(columns: columns, alignment: .leading, spacing: spacing, content: content)
    }
}

struct LibraryTileIcon: View {
    let systemImage: String
    let color: Color

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 18, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: LibraryTileLayout.iconSize, height: LibraryTileLayout.iconSize)
            .background(color, in: RoundedRectangle(cornerRadius: 9))
            .accessibilityHidden(true)
    }
}

struct LibraryCreateTile: View {
    let title: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 10) {
                Image(systemName: "plus")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 32, height: 32)
                    .background(Color.accentColor.opacity(0.12), in: Circle())
                    .accessibilityHidden(true)
                Text(title).font(.callout.weight(.medium))
            }
            .foregroundStyle(Color.accentColor)
            .modifier(LibraryTileSurface(isCreation: true))
        }
        .buttonStyle(.plain)
    }
}

struct LibraryCardBackground: View {
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        shape
            .fill(Color(nsColor: .controlBackgroundColor))
            .overlay { shape.strokeBorder(Color.primary.opacity(0.09), lineWidth: 1) }
            .shadow(color: .black.opacity(0.05), radius: 2, y: 1)
    }
}

struct LibraryTileSurface: ViewModifier {
    var isCreation = false
    var isDropTarget = false
    @State private var hovering = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let emphasized = hovering || isDropTarget
        let fill = isCreation
            ? Color.accentColor.opacity(hovering ? 0.06 : 0)
            : Color(nsColor: .controlBackgroundColor)
        let border = isDropTarget || (isCreation && hovering)
            ? Color.accentColor.opacity(0.75)
            : Color.primary.opacity(isCreation ? 0.22 : (emphasized ? 0.18 : 0.09))
        let stroke = StrokeStyle(lineWidth: isCreation || isDropTarget ? 1.5 : 1, dash: isCreation ? [5, 4] : [])
        content
            .padding(LibraryTileLayout.inset)
            .frame(maxWidth: .infinity,
                   minHeight: LibraryTileLayout.cardHeight,
                   maxHeight: LibraryTileLayout.cardHeight,
                   alignment: isCreation ? .center : .topLeading)
            .background(fill, in: shape)
            .overlay { shape.strokeBorder(border, style: stroke) }
            .shadow(color: .black.opacity(isCreation ? 0 : 0.05), radius: 2, y: 1)
            .contentShape(shape)
            .onHover { hovering = $0 }
    }
}
