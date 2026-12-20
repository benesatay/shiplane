import SwiftUI

@main
struct ShiplaneApp: App {
    @StateObject private var monitor = Monitor()

    init() {
        let arguments = CommandLine.arguments
        if arguments.contains("--dump") {
            MainActor.assumeIsolated { Monitor().dump() }
            exit(0)
        }
        if let index = arguments.firstIndex(of: "--snapshot"), index + 1 < arguments.count {
            let expand = arguments.firstIndex(of: "--expand").flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
            MainActor.assumeIsolated { Self.snapshot(to: URL(fileURLWithPath: arguments[index + 1]), expand: expand) }
            exit(0)
        }
    }

    @MainActor private static func snapshot(to url: URL, expand: String?) {
        let monitor = Monitor()
        monitor.loadOnce()
        monitor.expandedID = expand.flatMap { name in monitor.repos.first { $0.summary.ref.name == name }?.id } ?? monitor.repos.first?.id
        let renderer = ImageRenderer(content: PanelView(monitor: monitor, isSnapshot: true).background(Color(nsColor: .windowBackgroundColor)))
        renderer.scale = 2
        if let image = renderer.nsImage, let tiff = image.tiffRepresentation,
           let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            try? png.write(to: url)
        }
    }

    var body: some Scene {
        MenuBarExtra {
            PanelView(monitor: monitor)
        } label: {
            MenuBarLabel(monitor: monitor)
                .task { monitor.start() }
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(monitor: monitor)
        }
    }
}

/// A warning triangle when work stalled or an installed app is behind, otherwise a box; the number counts work on the road.
private struct MenuBarLabel: View {
    @ObservedObject var monitor: Monitor

    var body: some View {
        let needsAttention = monitor.stalledCount > 0 || !monitor.staleReleases.isEmpty
        let count = monitor.stalledCount > 0 ? monitor.stalledCount : monitor.activeCount
        HStack(spacing: 3) {
            Image(systemName: needsAttention ? "exclamationmark.triangle.fill" : "shippingbox")
            if count > 0 { Text("\(count)") }
        }
        .accessibilityLabel(needsAttention ? "Shiplane: dikkat gerekiyor" : "Shiplane")
    }
}
