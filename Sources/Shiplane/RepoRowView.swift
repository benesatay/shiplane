import SwiftUI

struct RepoRowView: View {
    let state: RepoState
    let isExpanded: Bool
    let onToggle: () -> Void

    private var tint: Color { RepoTint.color(for: state.summary.ref) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: onToggle) { summaryLine }
                .buttonStyle(.plain)
                .accessibilityLabel(accessibilitySummary)
                .accessibilityHint(isExpanded ? "Ayrıntıları kapat" : "Ayrıntıları aç")
                .accessibilityAddTraits(isExpanded ? .isSelected : [])
            if isExpanded {
                RepoDetailView(state: state, tint: tint)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 10)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .background(RoundedRectangle(cornerRadius: 8).fill(isExpanded ? Color.primary.opacity(0.05) : .clear))
    }

    private var summaryLine: some View {
        HStack(spacing: 8) {
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.tertiary)
                .rotationEffect(.degrees(isExpanded ? 90 : 0))
            Circle().fill(tint).frame(width: 7, height: 7)
            Text(state.summary.ref.name)
                .fontWeight(state.activeCount > 0 ? .semibold : .regular)
                .lineLimit(1)
            if state.summary.isPrivate {
                Image(systemName: "lock.fill").font(.system(size: 9)).foregroundStyle(.tertiary)
            }
            Spacer(minLength: 6)
            badges
            if let activity = state.lastActivity {
                Text(RelativeTime.text(activity)).foregroundStyle(.tertiary).monospacedDigit()
            }
        }
        .font(.callout)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .contentShape(Rectangle())
    }

    @ViewBuilder private var badges: some View {
        if let release = state.release, release.isStale {
            Image(systemName: "shippingbox.fill").foregroundStyle(.orange).help(release.title)
        }
        if state.stalledCount > 0 {
            Badge(text: "\(state.stalledCount)", symbol: "pause.fill", color: .red)
        } else if state.activeCount > 0 {
            Badge(text: "\(state.activeCount)", symbol: "shippingbox", color: tint)
        }
    }

    private var accessibilitySummary: String {
        var parts = [state.summary.ref.name]
        if state.activeCount > 0 { parts.append("\(state.activeCount) iş yolda") }
        if state.stalledCount > 0 { parts.append("\(state.stalledCount) iş durdu") }
        if let activity = state.lastActivity { parts.append("son hareket \(RelativeTime.text(activity))") }
        return parts.joined(separator: ", ")
    }
}

private struct Badge: View {
    let text: String
    let symbol: String
    let color: Color

    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: symbol).font(.system(size: 8))
            Text(text).font(.caption2.weight(.semibold)).monospacedDigit()
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 1)
        .foregroundStyle(color)
        .background(Capsule().fill(color.opacity(0.15)))
    }
}

enum RepoTint {
    private static let palette: [Color] = [.purple, .teal, .blue, .pink, .orange, .indigo, .mint, .green]

    /// Stable across launches, unlike `hashValue`, so a repo keeps its colour.
    static func color(for ref: RepoRef) -> Color {
        let sum = ref.key.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }
        return palette[sum % palette.count]
    }
}

private struct RepoDetailView: View {
    let state: RepoState
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let release = state.release { releaseLine(release) }
            ForEach(state.localWork, id: \.path) { tree in
                LocalWorkView(tree: tree)
            }
            if state.hasDetails || !state.items.isEmpty {
                PipelineView(items: state.items, stages: state.stages, tint: tint)
                if state.items.isEmpty {
                    Text("Yolda iş yok").font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                }
            }
            if !state.hasDetails {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Ayrıntılar yükleniyor…").font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
            }
            stalledList
            if !state.feed.isEmpty {
                Divider()
                feedList
            }
            HStack(spacing: 12) {
                Link(destination: state.summary.url) { Label(state.summary.url.host?.contains("bitbucket") == true ? "Bitbucket'ta aç" : "GitHub'da aç", systemImage: "arrow.up.right.square") }
                if let path = state.localPath {
                    Button { NSWorkspace.shared.activateFileViewerSelecting([path]) } label: {
                        Label("Finder'da göster", systemImage: "folder")
                    }
                    .buttonStyle(.link)
                }
            }
            .font(.caption)
        }
    }

    private func releaseLine(_ release: ReleaseStatus) -> some View {
        let current = release.isCurrent
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Label(release.title, systemImage: current ? "checkmark" : "exclamationmark.triangle")
                .font(.caption.weight(.medium))
                .padding(.horizontal, 7).padding(.vertical, 1)
                .foregroundStyle(current ? .green : .orange)
                .background(Capsule().fill((current ? Color.green : .orange).opacity(0.15)))
            Text(releaseText(release)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }
    }

    private func releaseText(_ release: ReleaseStatus) -> String {
        guard let builtAt = release.builtAt else { return "\(release.targetName): kurulu paket bulunamadı" }
        let match = release.delivery == .matches && release.pendingDate != nil ? " · Son teslimle aynı" : ""
        let installed = "\(release.targetName) \(release.version) · \(RelativeTime.text(builtAt))\(match)"
        guard let pending = release.pendingDate, let repo = release.pendingRepo else { return installed }
        return "\(installed) · \(repo.name) reposuna \(RelativeTime.text(pending)) kod girdi: \(release.pendingHeadline ?? "")"
    }

    @ViewBuilder private var stalledList: some View {
        let stalled = state.items.filter { $0.stalledReason != nil }
        if !stalled.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(stalled) { item in
                    OpenableRow(url: item.url) {
                        Image(systemName: "pause.circle.fill").foregroundStyle(.red).accessibilityHidden(true)
                        Text(item.name).fontWeight(.medium)
                        Text(item.stalledReason ?? "").foregroundStyle(.secondary)
                        Spacer()
                    }
                }
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.red.opacity(0.08)))
        }
    }

    private var feedList: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(state.feed.prefix(6)) { event in
                OpenableRow(url: event.url) {
                    Image(systemName: event.symbol).frame(width: 16).foregroundStyle(.secondary).accessibilityHidden(true)
                    Text(event.text).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 4)
                    Text(RelativeTime.text(event.date)).foregroundStyle(.tertiary)
                }
                .padding(.vertical, 3)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.4), value: state.feed.map(\.id))
    }
}

private struct LocalWorkView: View {
    let tree: LocalWorktree

    private var recentSessions: [EditorSession] {
        let grouped = Dictionary(grouping: tree.sessions, by: \.tool)
        return grouped.values.flatMap { $0.prefix(3) }.sorted { $0.date > $1.date }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(tree.branch ?? tree.name).fontWeight(.semibold)
            ForEach(recentSessions, id: \.log) { session in
                HStack {
                    Text(session.label)
                    Spacer()
                    Text(RelativeTime.text(session.date))
                }
                .foregroundStyle(.secondary)
            }
            if !tree.changes.isEmpty {
                DisclosureGroup("\(tree.changes.count) dosya · son düzenleme kayıtları") {
                    ForEach(tree.changes, id: \.file) { change in
                        VStack(alignment: .leading) {
                            Text(verbatim: change.file).lineLimit(2).truncationMode(.middle)
                            Text(change.attribution).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 2)
                    }
                }
            }
        }
        .font(.caption)
    }
}

private struct OpenableRow<Content: View>: View {
    let url: URL?
    @ViewBuilder let content: Content

    var body: some View {
        Button { if let url { NSWorkspace.shared.open(url) } } label: {
            HStack(spacing: 6) { content }
                .font(.caption)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
