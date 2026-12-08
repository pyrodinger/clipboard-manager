import ClipCore
import SwiftUI

struct RowView: View {
    let item: ClipItem
    @EnvironmentObject private var c: Controller
    @EnvironmentObject private var settings: AppSettings
    @FocusState private var nameFocused: Bool
    private var renaming: Bool { c.renamingID == item.id }

    private var selected: Bool { c.selectedID == item.id }
    private var hovered: Bool { c.hoveredID == item.id }
    private var monospaced: Bool { item.kind == .code || item.kind == .color }
    /// Like Dock magnification: the row under the pointer grows.
    private var magnified: Bool { hovered && settings.magnification > 1.05 }
    private var thumbSize: CGFloat { magnified ? 36 * settings.magnification : 36 }
    private var showsMoreText: Bool { magnified && [.text, .code, .link].contains(item.kind) }

    var body: some View {
        HStack(alignment: magnified ? .top : .center, spacing: 12) {
            ItemThumb(item: item, size: thumbSize)
            VStack(alignment: .leading, spacing: 2) {
                if renaming {
                    TextField(c.displayTitle(item), text: $c.renameText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Theme.accent))
                        .focused($nameFocused)
                        .onAppear { nameFocused = true }
                        .onChange(of: nameFocused) { _, focused in if !focused && renaming { c.commitRename() } }
                } else {
                // Magnified text rows show the copied text itself, not just its first line.
                Text(highlighted(showsMoreText && item.kind != .link ? (item.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines) : c.displayTitle(item)))
                    .font(.system(size: 13, weight: .medium, design: monospaced ? .monospaced : .default))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(showsMoreText ? 4 : 1)
                }
                HStack(spacing: 4) {
                    if item.isRenamed {
                        Image(systemName: "pencil").font(.system(size: 8, weight: .semibold)).foregroundStyle(Theme.textTertiary)
                    }
                    if item.favorite && c.tab == .history {
                        Image(systemName: "star.fill").font(.system(size: 8)).foregroundStyle(Theme.accent)
                    }
                    Text(c.meta(item))
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textTertiary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .animation(.spring(response: 0.28, dampingFraction: 0.78), value: magnified)
        .background(selected || hovered ? Theme.selected : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(Rectangle())
        .onHover { inside in
            // The row under the pointer is the selection, so space, ⏎ and shortcuts act on what you're pointing at.
            if inside {
                c.hoveredID = item.id
                if c.renamingID == nil { c.selectedID = item.id }
            } else if c.hoveredID == item.id {
                c.hoveredID = nil
            }
        }
        // Colours open their details (formats, contrast); everything else pastes. ⏎ always pastes.
        .onTapGesture { if !renaming { [.color, .image, .link].contains(item.kind) ? c.openDetail(item) : c.paste(item) } }
        .contextMenu {
            Button("Open") { c.openDetail(item) }
            Divider()
            Button("Paste") { c.paste(item) }
            Button("Paste as plain text") { c.paste(item, plainText: true) }
            Button("Copy") {
                c.willWritePasteboard()
                Paster.write(item, plainText: false, store: c.store)
                c.willWritePasteboard()
            }
            Button(item.pinned ? "Unpin" : "Pin") { c.togglePin(item) }
            Button(item.favorite ? "Remove from Favorites" : "Add to Favorites") { c.toggleFavorite(item) }
            Button("Rename…") { c.startRename(item) }
            if item.kind == .link, let url = URL(string: item.text ?? "") {
                Button("Open link") { NSWorkspace.shared.open(url) }
            }
            if item.kind == .file, let url = item.fileURLs?.first {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
            Divider()
            Button("Delete", role: .destructive) { c.delete(item) }
        }
    }

    @ViewBuilder private var trailing: some View {
        if renaming {
            Text("⏎ save · esc").font(.system(size: 10)).foregroundStyle(Theme.textTertiary)
        } else if hovered {
            HStack(spacing: 4) {
                iconButton("pencil", tint: Theme.textSecondary, fill: Theme.selected, help: "Rename  ⌘R") { c.startRename(item) }
                iconButton(item.pinned ? "pin.slash" : "pin", tint: Theme.textSecondary, fill: Theme.selected, help: item.pinned ? "Unpin  ⌘P" : "Pin  ⌘P") { c.togglePin(item) }
                iconButton(item.favorite ? "star.fill" : "star", tint: item.favorite ? Theme.accent : Theme.textSecondary, fill: Theme.selected, help: item.favorite ? "Remove from Favorites  ⌘D" : "Add to Favorites  ⌘D") { c.toggleFavorite(item) }
                iconButton("trash", tint: Theme.danger, fill: Theme.dangerSoft, help: "Delete  ⌫") { c.delete(item) }
            }
        } else if selected {
            Text("⏎").font(.system(size: 11)).foregroundStyle(Theme.textTertiary)
        } else if let i = c.shortcutIndex(of: item) {
            Text("⌘\(i + 1)").font(.system(size: 11)).foregroundStyle(Theme.textTertiary)
        }
    }

    private func iconButton(_ symbol: String, tint: Color, fill: Color, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 28, height: 28)
                .background(fill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(help)
    }

    /// The title with every match of the search query in the accent color.
    private func highlighted(_ title: String) -> AttributedString {
        var text = AttributedString(title)
        let q = c.query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return text }
        var searchStart = text.startIndex
        while searchStart < text.endIndex,
              let range = text[searchStart...].range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) {
            text[range].foregroundColor = Theme.accent
            searchStart = range.upperBound
        }
        return text
    }
}
