import SwiftUI

/// The About window. The standard one has fixed sizes and colors.
struct AboutView: View {
    private var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    }

    var body: some View {
        VStack(spacing: 0) {
            AppIcon().frame(width: 70, height: 70).padding(8.5)
            Text("Caps Pulse Limit")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Color(nsColor: .labelColor))
                .padding(.top, 5)
            Text("Version \(version)")
                .font(.system(size: 12))
                .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                .padding(.top, 5)
            description.padding(.top, 18)
            VStack(spacing: 2) {
                HStack(spacing: 0) {
                    Text("Based on Caps Pulse by ")
                    Link("@ilyamiskov", destination: URL(string: "https://x.com/ilyamiskov")!)
                        .foregroundStyle(Color(nsColor: .labelColor))     // white, or black in light mode
                        .pointerStyle(.link)
                    Text(". All rights reserved.")
                }
                HStack(spacing: 0) {
                    Text("Updates from ")
                    Link("sonnic93/caps-pulse", destination: URL(string: "https://github.com/sonnic93/caps-pulse")!)
                        .foregroundStyle(Color(nsColor: .labelColor))
                        .pointerStyle(.link)
                }
            }
            .font(.system(size: 12))
            .foregroundStyle(Color(nsColor: .tertiaryLabelColor))
            .padding(.top, 14)
        }
        .padding(.top, 26)
        .padding([.horizontal, .bottom], 16)
        .frame(width: 380)
        .fixedSize()
    }

    private var description: some View {
        VStack(alignment: .leading, spacing: 0) {
            paragraph("light.max", "Caps Pulse turns your Caps Lock indicator light "
                + "into a status light for the Codex five-hour limit. The light is off while "
                + "there is room, blinks when the limit is used up, and then stays on.")
            Divider().padding(.horizontal, 12)
            paragraph("lock.fill", "This app runs only on your Mac and does not collect any data. "
                + "It reads the limit from the local Codex app server and goes online only to "
                + "check for updates on GitHub.")
        }
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func paragraph(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Image(systemName: symbol)
                .frame(width: 16)
                .accessibilityHidden(true)
            Text(text)
                .lineSpacing(1.5)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: 12))
        .foregroundStyle(Color(nsColor: .secondaryLabelColor))
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

        static func makeWindow() -> NSWindow { .plain("About Caps Pulse", AboutView()) }
}

/// The app's icon. Follows light and dark mode. The one macOS hands to an app
/// follows the separate icon style setting instead, and doesn't change while it
/// is shown.
struct AppIcon: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let name = colorScheme == .dark ? "About Dark" : "About Default"
        let url = Bundle.main.url(forResource: name, withExtension: "png")
        let drawn = url.flatMap { NSImage(contentsOf: $0) }
        Image(nsImage: drawn ?? NSApp.applicationIconImage)
            .resizable()
            .interpolation(.high)
            .scaleEffect(drawn == nil ? 1.24 : 1)       // macOS adds clear space around its own
            .shadow(color: .black.opacity(drawn == nil ? 0 : 0.22), radius: 2, y: 1)
            .accessibilityHidden(true)
    }
}

extension NSWindow {
    /// A window around some content, with only the close button showing.
    static func plain<Content: View>(_ title: String, _ view: Content) -> NSWindow {
        let content = NSHostingView(rootView: view)
        content.safeAreaRegions = []      // don't add room for the hidden title bar
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: content.fittingSize),
                              styleMask: [.titled, .closable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.contentView = content
        window.title = title
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true
        window.isReleasedWhenClosed = false
        window.center()
        return window
    }
}
