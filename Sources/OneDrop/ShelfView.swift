import SwiftUI

private struct RenderingKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// True in `--render`, where AppKit-backed views (drag sources) are left out.
    var isRendering: Bool {
        get { self[RenderingKey.self] }
        set { self[RenderingKey.self] = newValue }
    }
}

struct ShelfView: View {
    @ObservedObject var store: ShelfStore
    @Environment(\.isRendering) private var isRendering
    var onHide: () -> Void

    var body: some View {
        Group {
            if store.items.isEmpty {
                EmptyShelf(targeted: store.isTargeted, onHide: onHide)
            } else {
                filled
            }
        }
        .frame(width: T.panelWidth)
        .frame(maxHeight: .infinity, alignment: .top)
        .animation(.easeOut(duration: T.mid), value: store.items)
    }

    private var filled: some View {
        VStack(spacing: 0) {
            header
            list
            if store.items.count >= 2 {
                DragAllHandle(store: store)
                    .padding(.horizontal, T.edge)
                    .frame(height: T.footerHeight)
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: T.panelRadius, style: .continuous)
                .strokeBorder(T.dropStrokeActive, lineWidth: 2)
                .opacity(store.isTargeted ? 1 : 0)
                .animation(.easeOut(duration: T.fast), value: store.isTargeted)
        )
    }

    private var header: some View {
        HStack(spacing: T.xs) {
            Text(store.isTargeted ? "Drop to add" : countLabel)
                .font(T.label)
                .contentTransition(.opacity)
            Spacer(minLength: T.s)
            IconButton(symbol: "trash", help: "Clear shelf") { store.clear() }
            IconButton(symbol: "minus", help: "Hide shelf", action: onHide)
        }
        .padding(.leading, T.edge)
        .padding(.trailing, T.s)
        .frame(height: T.headerHeight)
        .background { if !isRendering { WindowMover() } }
    }

    private var countLabel: String {
        store.items.count == 1 ? "1 item" : "\(store.items.count) items"
    }

    @ViewBuilder private var list: some View {
        let rows = ForEach(store.items) { item in
            ItemRow(item: item, store: store)
                .transition(.opacity.combined(with: .move(edge: .top)))
        }
        if store.items.count > T.maxVisibleRows {
            ScrollView { VStack(spacing: 0) { rows } }
                .frame(height: CGFloat(T.maxVisibleRows) * T.rowHeight)
        } else {
            VStack(spacing: 0) { rows }
        }
    }
}

struct EmptyShelf: View {
    let targeted: Bool
    var onHide: () -> Void
    @Environment(\.isRendering) private var isRendering

    var body: some View {
        VStack(spacing: T.s) {
            Image(systemName: "tray.and.arrow.down")
                .font(.system(size: T.emptyIcon, weight: .regular))
                .foregroundStyle(targeted ? .primary : .secondary)
            Text(targeted ? "Release to keep it here" : "Drop files, links or text")
                .font(T.body)
                .foregroundStyle(targeted ? .primary : .secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { if !isRendering { WindowMover() } }
        .background(
            RoundedRectangle(cornerRadius: T.radius, style: .continuous)
                .fill(targeted ? T.quietFill : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: T.radius, style: .continuous)
                .strokeBorder(targeted ? T.dropStrokeActive : T.dropStroke,
                              style: StrokeStyle(lineWidth: targeted ? 2 : 1.5, dash: targeted ? [] : [6, 5]))
        )
        .overlay(alignment: .topTrailing) {
            IconButton(symbol: "minus", help: "Hide shelf", action: onHide)
                .padding(T.xs)
                .opacity(targeted ? 0 : 1)
        }
        .padding(T.m)
        .frame(height: T.emptyHeight)
        .animation(.easeOut(duration: T.fast), value: targeted)
    }
}

struct ItemRow: View {
    let item: ShelfItem
    @ObservedObject var store: ShelfStore
    @Environment(\.isRendering) private var isRendering

    var body: some View {
        let missing = !store.exists(item)
        ZStack {
            if !isRendering { DragSource(ids: [item.id], store: store) }
            HStack(spacing: T.m) {
                Thumb(image: store.picture(item), framed: item.kind != .file)
                    .opacity(missing ? 0.4 : 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.displayName)
                        .font(T.name)
                        .foregroundStyle(missing ? AnyShapeStyle(T.missing) : AnyShapeStyle(.primary))
                        .lineLimit(1)
                        .truncationMode(item.kind == .file ? .middle : .tail)
                    Text(store.detail(item))
                        .font(T.body)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: T.iconButton + T.xs)
            }
            .padding(.horizontal, T.edge)
            .allowsHitTesting(false)

            HStack {
                Spacer()
                IconButton(symbol: "xmark", help: "Remove from shelf", quiet: true) { store.remove([item.id]) }
            }
            .padding(.trailing, T.s)
        }
        .frame(height: T.rowHeight)
        .help(item.kind == .file ? (item.path ?? "") : (item.link ?? ""))
    }
}

struct Thumb: View {
    let image: NSImage
    let framed: Bool

    var body: some View {
        Group {
            if framed {
                Image(nsImage: image)
                    .foregroundStyle(.secondary)
                    .frame(width: T.thumb, height: T.thumb)
                    .background(RoundedRectangle(cornerRadius: T.thumbRadius, style: .continuous).fill(T.quietFill))
            } else {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: T.thumb, height: T.thumb)
                    .clipShape(RoundedRectangle(cornerRadius: T.thumbRadius, style: .continuous))
            }
        }
    }
}

/// The one ink element: drag it to take everything on the shelf at once.
struct DragAllHandle: View {
    @ObservedObject var store: ShelfStore
    @Environment(\.isRendering) private var isRendering

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: T.radius, style: .continuous).fill(Color.primary)
            if !isRendering { DragSource(ids: store.items.map(\.id), store: store, menu: false) }
            HStack(spacing: T.s) {
                Image(systemName: "square.stack.3d.up").font(T.icon)
                Text("Drag all \(store.items.count)").font(T.label)
            }
            .foregroundStyle(Color(nsColor: .windowBackgroundColor))
            .allowsHitTesting(false)
        }
        .frame(height: T.buttonHeight)
        .help("Drag everything on the shelf into another app")
    }
}

struct IconButton: View {
    let symbol: String
    let help: String
    var quiet = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(quiet ? T.smallIcon : T.icon)
                .foregroundStyle(quiet ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.secondary))
                .frame(width: T.iconButton, height: T.iconButton)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressFade())
        .help(help)
        .accessibilityLabel(help)
    }
}

struct PressFade: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(RoundedRectangle(cornerRadius: T.thumbRadius, style: .continuous)
                .fill(configuration.isPressed ? T.pressedFill : Color.clear))
            .animation(.easeOut(duration: T.fast), value: configuration.isPressed)
    }
}
