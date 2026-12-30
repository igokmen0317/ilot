import AppKit
import Combine
import SwiftUI

final class IslandPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    // Sans ceci, macOS repousse la fenêtre sous la barre des menus.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

final class IslandHostingView: NSHostingView<IslandView> {
    // Les boutons réagissent au premier clic même si une autre app est active.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Prévenu par macOS quand le pointeur entre dans l'îlot.
final class Entrance: NSResponder {
    var onEnter: (() -> Void)?
    override func mouseEntered(with event: NSEvent) { onEnter?() }
}

/// Place la fenêtre en haut de l'écran et l'ajuste à la taille visible de l'îlot,
/// pour ne jamais intercepter les clics destinés à la barre des menus.
@MainActor
final class IslandController {
    private let state: IslandState
    let panel: IslandPanel
    private var bag = Set<AnyCancellable>()
    private var shrink: DispatchWorkItem?
    private let entrance = Entrance()
    /// Ne tourne que si l'îlot est ouvert ou sous le pointeur.
    private var mouseWatch: Timer?
    private var hoverStart: Date?
    private var ticksOutside = 0
    private var menuOpen = false

    init(state: IslandState) {
        self.state = state
        panel = IslandPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.allowsToolTipsWhenApplicationIsInactive = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false

        let host = IslandHostingView(rootView: IslandView(state: state))
        host.sizingOptions = []
        host.safeAreaRegions = []
        panel.contentView = host

        // objectWillChange arrive avant la modification : on lit la taille au tour suivant.
        state.objectWillChange
            .receive(on: DispatchQueue.main)
            .map { [weak state] _ in state?.size ?? .zero }
            .removeDuplicates()
            .sink { [weak self] _ in self?.layout() }
            .store(in: &bag)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.measureScreen() }
            .store(in: &bag)

        // Un menu contextuel déborde de l'îlot : on ne referme pas pendant qu'il est ouvert.
        for (name, open) in [(NSMenu.didBeginTrackingNotification, true), (NSMenu.didEndTrackingNotification, false)] {
            NotificationCenter.default.publisher(for: name)
                .sink { [weak self] _ in self?.menuOpen = open }
                .store(in: &bag)
        }

        measureScreen()
        panel.orderFrontRegardless()

        entrance.onEnter = { [weak self] in self?.watchMouse() }
        host.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect, .enabledDuringMouseDrag],
                                            owner: entrance))
        // Ouvert sans le pointeur, par une demande par exemple : il faudra le refermer.
        state.$expanded.filter { $0 }.sink { [weak self] _ in self?.watchMouse() }.store(in: &bag)
        // Le pointeur est peut-être déjà dessus.
        watchMouse()
    }

    private func watchMouse() {
        guard mouseWatch == nil else { return }
        let watch = Timer(timeInterval: 0.08, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.followMouse() }
        }
        RunLoop.main.add(watch, forMode: .common)
        mouseWatch = watch
    }

    /// L'écran à encoche s'il existe, sinon l'écran principal.
    private var screen: NSScreen? {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.screens.first
    }

    private func measureScreen() {
        guard let screen else { return }
        if CommandLine.arguments.contains("--demo-encoche") {
            state.notch = CGSize(width: 208, height: 38)
        } else if screen.safeAreaInsets.top > 0,
           let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            state.notch = CGSize(width: screen.frame.width - left.width - right.width + 4,
                                 height: screen.safeAreaInsets.top)
        } else {
            let menuBar = screen.frame.maxY - screen.visibleFrame.maxY
            state.notch = CGSize(width: 150, height: max(24, min(menuBar, 38)))
        }
        place(state.size)
    }

    private func frame(for size: CGSize) -> NSRect {
        guard let screen else { return .zero }
        return NSRect(x: (screen.frame.midX - size.width / 2).rounded(),
                      y: screen.frame.maxY - size.height, width: size.width, height: size.height)
    }

    /// Image de la fenêtre d'Îlot seule, sans autorisation d'enregistrer l'écran. Pour relire l'affichage avec --demo.
    func photo(to path: String) {
        guard let view = panel.contentView, let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: image)
        try? image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    private func place(_ size: CGSize) {
        panel.setFrame(frame(for: size), display: true)
        // L'îlot a pu s'élargir sous un pointeur immobile : macOS ne signale alors aucune entrée.
        watchMouse()
    }

    /// Agrandit tout de suite, ne rétrécit qu'une fois l'animation terminée.
    private func layout() {
        shrink?.cancel()
        let target = state.size
        let current = panel.frame.size
        place(CGSize(width: max(target.width, current.width), height: max(target.height, current.height)))
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.place(self.state.size)
        }
        shrink = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    /// Ouvre après un court survol, referme quand le pointeur s'éloigne.
    private func followMouse() {
        guard !menuOpen else { return }
        guard !state.pinnedOpen else { return stopWatching() }
        // Marge en haut : au bord de l'écran, le pointeur est sur la limite du cadre.
        let margin: CGFloat = state.expanded ? 12 : 1
        let inside = frame(for: state.size).insetBy(dx: -margin, dy: -margin).contains(NSEvent.mouseLocation)
        let dragging = NSEvent.pressedMouseButtons != 0

        if state.expanded {
            ticksOutside = inside || dragging || Date() < state.holdUntil ? 0 : ticksOutside + 1
            if ticksOutside > 3 {
                ticksOutside = 0
                state.expanded = false
            }
        } else if inside, !dragging {
            let start = hoverStart ?? Date()
            hoverStart = start
            if Date().timeIntervalSince(start) > 0.2 {
                hoverStart = nil
                state.open()
            }
        } else {
            hoverStart = nil
            if !inside { stopWatching() }
        }
    }

    private func stopWatching() {
        mouseWatch?.invalidate()
        mouseWatch = nil
    }
}
