#if DEBUG
    import AppKit
    import FlowstayCore
    import FlowstayUI
    import SwiftUI

    /// Debug-only tool that shows every UI surface in every state with sample data and screenshots each one.
    ///
    /// Run the built binary directly (not via `open`) so `screencapture` inherits the shell's screen
    /// recording permission:
    ///
    ///     .build/debug/Flowstay --design-gallery /tmp/gallery [--appearance dark] [--only overlay]
    ///
    /// Windows go on a secondary display when one exists, without activating the app, and nothing reads
    /// or writes the user's settings, history or keychain.
    struct GalleryEntry {
        enum Placement {
            /// Centered on the gallery screen.
            case center
            /// Pinned to the top center of the gallery screen, like the recording overlay on a notched display.
            case topCenter
            /// Top center, directly below the menu bar.
            case belowMenuBar
        }

        enum Kind {
            case window
            /// Shown in a real NSPopover anchored below the menu bar, as the status item does.
            case popover
        }

        let id: String
        let size: CGSize
        var kind: Kind = .window
        var placement: Placement = .center
        /// Extra points captured around the window, for shadows and surrounding context.
        var captureMargin: CGFloat = 40
        var titled = false
        let makeView: @MainActor () -> AnyView
    }

    @MainActor
    enum DesignGalleryRunner {
        static func shouldRun(arguments: [String]) -> Bool {
            arguments.contains("--design-gallery")
        }

        static func run(arguments: [String]) {
            let app = NSApplication.shared
            app.setActivationPolicy(.accessory)
            // The gallery runs unbundled, so give it the real app icon from the source tree.
            if let icon = NSImage(contentsOfFile: "Sources/Flowstay/AppIcon.icns") {
                app.applicationIconImage = icon
            }

            let outputDirectory = URL(fileURLWithPath: value(after: "--design-gallery", in: arguments) ?? "/tmp/flowstay-gallery")
            try? FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

            let appearanceName = value(after: "--appearance", in: arguments) ?? "light"
            app.appearance = NSAppearance(named: appearanceName == "dark" ? .darkAqua : .aqua)

            let filter = value(after: "--only", in: arguments)
            let entries = GalleryCatalog.entries().filter { filter == nil || $0.id.hasPrefix(filter!) }

            Task { @MainActor in
                for entry in entries {
                    await capture(entry, appearance: appearanceName, into: outputDirectory)
                }
                print("gallery: captured \(entries.count) entries into \(outputDirectory.path)")
                exit(0)
            }
            app.run()
        }

        private static func capture(_ entry: GalleryEntry, appearance: String, into directory: URL) async {
            if entry.kind == .popover {
                await capturePopover(entry, appearance: appearance, into: directory)
                return
            }
            let screen = galleryScreen()
            let frame = frame(for: entry, on: screen)

            let panel = NSPanel(
                contentRect: frame,
                styleMask: entry.titled
                    ? [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView, .nonactivatingPanel]
                    : [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.isReleasedWhenClosed = false
            panel.level = entry.placement == .center ? .floating : .statusBar
            panel.backgroundColor = entry.titled ? .windowBackgroundColor : .clear
            panel.isOpaque = false
            panel.hasShadow = entry.titled
            if entry.titled {
                panel.toolbarStyle = .unified
            } else {
                panel.titlebarAppearsTransparent = true
                panel.titleVisibility = .hidden
            }
            if entry.titled {
                panel.contentViewController = NSHostingController(rootView: activeLooking(entry.makeView()))
            } else {
                panel.contentView = NSHostingView(rootView: activeLooking(entry.makeView()).frame(width: entry.size.width, height: entry.size.height))
            }
            panel.setFrame(frame, display: true)
            panel.orderFrontRegardless()

            // Let SwiftUI lay out, load images and settle entry animations.
            try? await Task.sleep(for: .milliseconds(900))

            let captureRect = frame.insetBy(dx: -entry.captureMargin, dy: -entry.captureMargin).intersection(screen.frame)
            let output = directory.appendingPathComponent("\(entry.id)-\(appearance).png")
            screencapture(captureRect, to: output)

            panel.orderOut(nil)
            panel.close()
        }

        private static func capturePopover(_ entry: GalleryEntry, appearance: String, into directory: URL) async {
            let screen = galleryScreen()
            let anchorFrame = NSRect(x: screen.frame.midX - 10, y: screen.visibleFrame.maxY - 2, width: 20, height: 2)
            let anchor = NSPanel(contentRect: anchorFrame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            anchor.isReleasedWhenClosed = false
            anchor.backgroundColor = .clear
            anchor.isOpaque = false
            anchor.level = .statusBar
            anchor.orderFrontRegardless()

            let hosting = NSHostingController(rootView: activeLooking(entry.makeView()))
            hosting.sizingOptions = [.preferredContentSize]
            let popover = NSPopover()
            popover.behavior = .applicationDefined
            popover.animates = false
            popover.contentViewController = hosting
            popover.show(relativeTo: anchor.contentView!.bounds, of: anchor.contentView!, preferredEdge: .minY)

            try? await Task.sleep(for: .milliseconds(900))

            if let popoverFrame = hosting.view.window?.frame {
                let captureRect = popoverFrame.insetBy(dx: -entry.captureMargin, dy: -entry.captureMargin).intersection(screen.frame)
                screencapture(captureRect, to: directory.appendingPathComponent("\(entry.id)-\(appearance).png"))
            }

            popover.close()
            anchor.orderOut(nil)
            anchor.close()
        }

        /// The gallery can't become the active app without taking focus from whoever is using the Mac,
        /// so draw controls as they look in an active window.
        private static func activeLooking(_ view: AnyView) -> AnyView {
            AnyView(view.environment(\.controlActiveState, .key))
        }

        private static func galleryScreen() -> NSScreen {
            let primary = NSScreen.screens.first
            return NSScreen.screens.first { $0 != primary } ?? primary ?? NSScreen.main!
        }

        private static func frame(for entry: GalleryEntry, on screen: NSScreen) -> NSRect {
            let size = entry.size
            switch entry.placement {
            case .center:
                return NSRect(
                    x: (screen.frame.midX - size.width / 2).rounded(),
                    y: (screen.frame.midY - size.height / 2).rounded(),
                    width: size.width,
                    height: size.height
                )
            case .topCenter:
                return NSRect(
                    x: (screen.frame.midX - size.width / 2).rounded(),
                    y: screen.frame.maxY - size.height,
                    width: size.width,
                    height: size.height
                )
            case .belowMenuBar:
                return NSRect(
                    x: (screen.frame.midX - size.width / 2).rounded(),
                    y: screen.visibleFrame.maxY - size.height,
                    width: size.width,
                    height: size.height
                )
            }
        }

        /// `screencapture -R` takes global coordinates with the origin at the top left of the primary display.
        private static func screencapture(_ rect: NSRect, to url: URL) {
            let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
            let topLeftY = primaryHeight - rect.maxY
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            process.arguments = [
                "-x",
                "-R\(Int(rect.minX)),\(Int(topLeftY)),\(Int(rect.width)),\(Int(rect.height))",
                url.path,
            ]
            try? process.run()
            process.waitUntilExit()
        }

        private static func value(after flag: String, in arguments: [String]) -> String? {
            guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else { return nil }
            let value = arguments[index + 1]
            return value.hasPrefix("--") ? nil : value
        }
    }
#endif
