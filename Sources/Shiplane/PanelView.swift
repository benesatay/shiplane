import ServiceManagement
import SwiftUI

struct PanelView: View {
    @ObservedObject var monitor: Monitor
    /// ImageRenderer can't draw scroll view content, so snapshots lay the list out flat.
    var isSnapshot = false
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
    @State private var listHeight: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if monitor.repos.isEmpty {
                emptyState
            } else if isSnapshot {
                repoList
            } else {
                ScrollView {
                    repoList.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
                }
                .frame(height: min(max(listHeight, 40), 520))
            }
            Divider()
            footer
        }
        .padding(12)
        .frame(width: 420)
    }

    private var header: some View {
        HStack {
            Text("Shiplane").font(.headline).accessibilityAddTraits(.isHeader)
            Spacer()
            Text(summaryText).font(.caption).foregroundStyle(monitor.stalledCount > 0 ? .red : .secondary)
        }
    }

    private var summaryText: String {
        var parts: [String] = []
        if monitor.activeCount > 0 { parts.append("\(monitor.activeCount) iş yolda") }
        if monitor.stalledCount > 0 { parts.append("\(monitor.stalledCount) durdu") }
        if !monitor.staleReleases.isEmpty { parts.append("\(monitor.staleReleases.count) paket eski") }
        return parts.isEmpty ? "Yolda iş yok" : parts.joined(separator: " · ")
    }

    private var repoList: some View {
        VStack(spacing: 2) {
            ForEach(monitor.repos) { state in
                RepoRowView(state: state, isExpanded: monitor.expandedID == state.id) {
                    withAnimation(.snappy(duration: 0.3)) {
                        monitor.expandedID = monitor.expandedID == state.id ? nil : state.id
                    }
                }
            }
        }
    }

    @ViewBuilder private var emptyState: some View {
        VStack(spacing: 8) {
            if let error = monitor.remoteError {
                Text(error).font(.callout).foregroundStyle(.secondary)
                SettingsLink { Text("Hesap ekle") }
            } else {
                ProgressView().controlSize(.small)
                Text("Repolar yükleniyor…").font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 80)
    }

    private var footer: some View {
        HStack {
            Group {
                if let error = monitor.remoteError, !monitor.repos.isEmpty {
                    Text(error).foregroundStyle(.orange)
                } else if let date = monitor.lastRemoteRefresh {
                    Text("\(monitor.repos.count) repo · \(RelativeTime.text(date))")
                } else {
                    Text("Yükleniyor…")
                }
            }
            .font(.caption2).foregroundStyle(.secondary)
            Spacer()
            Toggle("Girişte aç", isOn: $opensAtLogin)
                .toggleStyle(.checkbox).font(.caption2)
                .onChange(of: opensAtLogin) { _, enabled in
                    try? enabled ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
                    opensAtLogin = SMAppService.mainApp.status == .enabled
                }
            SettingsLink { Label("Ayarlar", systemImage: "gearshape").labelStyle(.iconOnly) }
                .buttonStyle(.borderless).help("Ayarlar")
            Button { monitor.refreshNow() } label: { Label("Yenile", systemImage: "arrow.clockwise").labelStyle(.iconOnly) }
                .buttonStyle(.borderless).help("Yenile")
            Button { NSApp.terminate(nil) } label: { Label("Kapat", systemImage: "power").labelStyle(.iconOnly) }
                .buttonStyle(.borderless).help("Kapat")
        }
    }
}
