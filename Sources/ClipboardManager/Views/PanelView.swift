import ClipCore
import SwiftUI

struct PanelView: View {
    @EnvironmentObject private var c: Controller

    var body: some View {
        ZStack {
            if c.isSnapshot { Theme.solidBackground } else { GlassBackground() }
            Theme.glassTint
            switch c.screen {
            case .list: ListScreen()
            case .settings: SettingsScreen()
            case .detail:
                if let item = c.openedItem { DetailScreen(item: item) } else { ListScreen() }
            }
        }
        .frame(width: Theme.panelWidth, height: Theme.panelHeight)
        .clipShape(RoundedRectangle(cornerRadius: Theme.panelRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.panelRadius, style: .continuous).strokeBorder(Theme.strokeStrong))
    }
}

struct ListScreen: View {
    @EnvironmentObject private var c: Controller
    @EnvironmentObject private var store: ClipStore
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var updates: UpdateChecker
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            searchBar
            if !store.items.isEmpty {
                tabs
                filters
            }
            Divider1()
            if c.filter == .colors && c.tab == .history && !store.items.isEmpty { pickRow }
            if store.items.isEmpty {
                EmptyStateView()
            } else if c.tab == .favorites && c.query.isEmpty && c.filter == .all && c.visibleItems.isEmpty {
                noFavorites
            } else if c.visibleItems.isEmpty && c.filter == .colors && c.query.isEmpty {
                Text("Colors you copy or pick show up here").font(.system(size: 13)).foregroundStyle(Theme.textTertiary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if c.visibleItems.isEmpty {
                Text("No matches").font(.system(size: 13)).foregroundStyle(Theme.textTertiary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                history
            }
            if let title = c.toastTitle { toast(title) }
            if c.needsAccessibility { accessibilityBanner }
            if let release = updates.available { updateBanner(release) }
            Divider1()
            footer
        }
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").font(.system(size: 14)).foregroundStyle(c.query.isEmpty ? Theme.textTertiary : Theme.textSecondary)
            TextField("Search clipboard", text: $c.query)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .foregroundStyle(Theme.textPrimary)
                .focused($searchFocused)
            Text(c.query.isEmpty ? settings.hotKey.symbols.joined() : "esc")
                .font(Theme.label(11))
                .foregroundStyle(Theme.textSecondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Theme.selected, in: RoundedRectangle(cornerRadius: 5))
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .onAppear { searchFocused = true }
        .onChange(of: c.openCount) { searchFocused = true }
        .onChange(of: c.renamingID) { _, id in if id == nil { searchFocused = true } }
    }

    /// History and Favorites, switched with a click or the tab key.
    private var tabs: some View {
        let favorites = store.items.filter(\.favorite).count
        return HStack(spacing: 18) {
            tabButton("History", count: nil, tab: .history)
            tabButton("Favorites", count: favorites, tab: .favorites)
            Spacer()
            Text("tab").font(Theme.label(10)).foregroundStyle(Theme.textTertiary)
                .padding(.horizontal, 5).padding(.vertical, 1)
                .background(Theme.selected, in: RoundedRectangle(cornerRadius: 4))
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }

    private func tabButton(_ title: String, count: Int?, tab: Controller.Tab) -> some View {
        let on = c.tab == tab
        return Button { c.tab = tab } label: {
            VStack(spacing: 5) {
                HStack(spacing: 5) {
                    if tab == .favorites { Image(systemName: on ? "star.fill" : "star").font(.system(size: 10)) }
                    Text(title).font(.system(size: 13, weight: on ? .semibold : .medium))
                    if let count, count > 0 { Text("\(count)").font(Theme.label(11)).opacity(0.7) }
                }
                .foregroundStyle(on ? Theme.textPrimary : Theme.textTertiary)
                Capsule().fill(on ? Theme.accent : .clear).frame(height: 2)
            }
            .fixedSize()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var noFavorites: some View {
        VStack(spacing: 10) {
            Image(systemName: "star").font(.system(size: 28, weight: .light)).foregroundStyle(Theme.textTertiary)
            Text("No favorites yet").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.textPrimary)
            Text("Hover over anything you copied and click ☆, or select it and press ⌘D. Favorites are kept forever.")
                .font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center).frame(width: 260)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var filters: some View {
        let matching = History.filtered(store.items, filter: .all, query: c.query)
        return HStack(spacing: 6) {
            ForEach(ClipFilter.allCases) { f in
                let count = c.query.isEmpty ? nil : matching.filter { f.matches($0) }.count
                if f == .all || count != 0 {
                    Chip(title: f.title, count: count, selected: c.filter == f) { c.filter = f }
                }
            }
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
    }

    private var history: some View {
        let sections = c.sections
        let content = LazyVStack(alignment: .leading, spacing: 2) {
            ForEach(sections) { section in
                HStack {
                    SectionLabel(title: section.title)
                    Spacer()
                    if section.id == "pinned" { Image(systemName: "pin.fill").font(.system(size: 10)).foregroundStyle(Theme.accent) }
                }
                .padding(.horizontal, 10)
                .padding(.top, 10)
                .padding(.bottom, 4)
                ForEach(section.items) { item in RowView(item: item).id(item.id) }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)

        return Group {
            if c.isSnapshot {
                content.frame(minHeight: 0, maxHeight: .infinity, alignment: .top).clipped()
            } else {
                ScrollViewReader { proxy in
                    ScrollView { content }
                        .scrollIndicators(.never)
                        .onChange(of: c.scrollTarget) { _, id in
                            if let id { withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo(id) } }
                        }
                }
            }
        }
    }

    private func toast(_ title: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "trash").font(.system(size: 12)).foregroundStyle(Theme.textTertiary)
            Text("Deleted “\(title)”").font(.system(size: 12)).foregroundStyle(Theme.textSecondary).lineLimit(1)
            Spacer(minLength: 6)
            Button { c.undoDelete() } label: {
                HStack(spacing: 6) {
                    Text("Undo").font(.system(size: 12, weight: .semibold))
                    Text("⌘Z").font(.system(size: 11))
                }
                .foregroundStyle(Theme.accent)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Theme.accentSoft, in: RoundedRectangle(cornerRadius: 7))
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.strokeStrong))
        .padding(10)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private var accessibilityBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "hand.raised").font(.system(size: 12)).foregroundStyle(Theme.accent)
            Text("Copied. Allow Accessibility so ⏎ pastes for you.").font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
            Spacer(minLength: 6)
            Button("Allow") { Paster.requestAccess() }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.accent)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Theme.accentSoft)
    }

    /// Starts the screen colour picker. Shown above the history when the Colors filter is on.
    private var pickRow: some View {
        Button { c.pickColor() } label: {
            HStack(spacing: 12) {
                Image(systemName: "eyedropper").font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.accent)
                    .frame(width: 36, height: 36)
                    .background(Theme.accentSoft, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Pick a color").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.accent)
                    Text("From anywhere on screen").font(.system(size: 11)).foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                Text("⌃⌘C").font(Theme.label(11)).foregroundStyle(Theme.textSecondary)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Theme.selected, in: RoundedRectangle(cornerRadius: 5))
            }
            .padding(8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 8)
        .padding(.top, 8)
    }

    /// Shown when a newer version is on GitHub. "How to update" opens the release page.
    private func updateBanner(_ release: UpdateChecker.Release) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.down.circle").font(.system(size: 12)).foregroundStyle(Theme.accent)
            Text("Version \(release.version) is available").font(.system(size: 12)).foregroundStyle(Theme.textSecondary).lineLimit(1)
            Spacer(minLength: 6)
            Button("How to update") {
                NSWorkspace.shared.open(release.url)
                c.hidePanel()
            }
            .buttonStyle(.plain)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Theme.accent)
            Button { updates.dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.textTertiary).frame(width: 16, height: 16).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Hide until the next version")
        }
        .padding(.leading, 16)
        .padding(.trailing, 12)
        .padding(.vertical, 10)
        .background(Theme.accentSoft)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if c.filter == .colors {
                let n = c.visibleItems.count
                Text("\(n) \(n == 1 ? "color" : "colors")").font(Theme.label(11)).foregroundStyle(Theme.textTertiary)
            }
            Spacer()
            Button { c.screen = .settings } label: {
                Image(systemName: "gearshape").font(.system(size: 13)).foregroundStyle(Theme.textTertiary)
            }
            .buttonStyle(.plain)
            .help("Settings  ⌘,")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

struct EmptyStateView: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            PixelClipboard()
            Text("Nothing copied yet").font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.textPrimary).padding(.top, 6)
            Text("Copy text, screenshots, links or files and they show up here. Everything is kept for \(settings.retentionDays) \(settings.retentionDays == 1 ? "day" : "days").")
                .font(.system(size: 13))
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .frame(width: 280)
            HStack(spacing: 6) {
                Text("Open anytime with").font(.system(size: 12)).foregroundStyle(Theme.textTertiary)
                ForEach(settings.hotKey.symbols, id: \.self) { Keycap(label: $0) }
            }
            .padding(.top, 8)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}
