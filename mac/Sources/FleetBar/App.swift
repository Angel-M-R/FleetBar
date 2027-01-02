import AppKit
import FleetCore
import ServiceManagement
import SwiftUI

@main
@MainActor
enum FleetBar {
    static func main() {
        let app = NSApplication.shared
        let controller = MenuController()
        app.setActivationPolicy(.accessory)
        app.delegate = controller
        withExtendedLifetime(controller) { app.run() }
    }
}

@MainActor
private final class MenuController: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let model = FleetModel()
    private let popover = NSPopover()
    private var item: NSStatusItem!
    private var panelSize = NSSize.zero
    private var host: NSHostingController<Panel>?
    private var readingExpiry: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = "FleetBar"
        if let button = item.button {
            button.image = NSImage(
                systemSymbolName: "waveform.path.ecg.rectangle",
                accessibilityDescription: "FleetBar")
            button.imagePosition = .imageLeading
            button.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            button.target = self
            button.action = #selector(toggle)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.setAccessibilityLabel("FleetBar")
        }
        popover.behavior = .transient
        popover.delegate = self
        popover.animates = false
        model.didChange = { [weak self] in self?.update() }
        let notifications = NSWorkspace.shared.notificationCenter
        notifications.addObserver(
            self, selector: #selector(sleep), name: NSWorkspace.willSleepNotification, object: nil)
        notifications.addObserver(self, selector: #selector(wake), name: NSWorkspace.didWakeNotification, object: nil)
        #if DEBUG
            model.keepOpen = CommandLine.arguments.contains("--keep-open")
        #endif
        update()
        if CommandLine.arguments.contains("--show") {
            show()
        } else if model.favoriteID != nil {
            model.refresh()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !popover.isShown { show() }
        return true
    }

    @objc private func sleep() { model.sleep(true) }
    @objc private func wake() {
        update()
        model.sleep(false)
    }

    @objc private func toggle() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            popover.performClose(nil)
            guard let button = item.button else { return }
            let menu = NSMenu()
            menu.addItem(withTitle: "Mostrar FleetBar", action: #selector(show), keyEquivalent: "").target = self
            menu.addItem(.separator())
            menu.addItem(withTitle: "Salir de FleetBar", action: #selector(NSApp.terminate(_:)), keyEquivalent: "q")
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.maxY), in: button)
        } else if popover.isShown {
            popover.performClose(nil)
        } else {
            show()
        }
    }

    @objc private func show() {
        guard let button = item.button else { return }
        resize()
        model.show(true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    func popoverDidClose(_ notification: Notification) { model.show(false) }

    private func resize() {
        let available = item.button?.window?.screen?.visibleFrame.height ?? NSScreen.main?.visibleFrame.height ?? 800
        let machines = model.machines
        let size = PanelLayout.size(
            count: machines.count, availableHeight: available,
            networkCount: machines.prefix(8).filter { $0.network != nil }.count,
            fields: model.fields, fullPage: model.showingSettings || model.showingHosts || model.selectedID != nil)
        guard size != panelSize else { return }
        panelSize = size
        let panel = Panel(model: model, size: size, setLogin: { [weak self] in self?.toggleLogin() })
        if let host {
            host.rootView = panel
        } else {
            let controller = NSHostingController(rootView: panel)
            controller.sizingOptions = []
            popover.contentViewController = controller
            host = controller
        }
        popover.contentSize = size
    }

    private func update() {
        guard let button = item.button else { return }
        let behavior: NSPopover.Behavior = model.keepOpen || model.pairing.active ? .applicationDefined : .transient
        if popover.behavior != behavior { popover.behavior = behavior }
        readingExpiry?.cancel()
        readingExpiry = nil
        if let machine = model.favorite {
            let reading = model.fleet.sample(for: machine, at: .now)
            let percent = ReadingText.percent(reading?.cpu)
            let level = ReadingLevel.utilization(reading?.cpu)
            button.attributedTitle = NSAttributedString(
                string: " \(percent)",
                attributes: [
                    .foregroundColor: Palette.foreground(level),
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: level.needsAttention ? .bold : .medium),
                ])
            button.toolTip = "\(model.name(for: machine)) · CPU \(percent) · RAM \(ReadingText.percent(reading?.ram))"
            if reading != nil, let date = model.fleet.receivedAt, let age = machine.ageSeconds {
                let remaining = 15.1 - Double(age) + date.timeIntervalSinceNow
                readingExpiry = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(max(0.1, remaining))) } catch { return }
                    self?.update()
                }
            }
        } else {
            button.title = ""
            button.toolTip = "FleetBar · Ver equipos"
        }
        if popover.isShown { resize() }
    }

    private func toggleLogin() {
        do {
            switch SMAppService.mainApp.status {
            case .enabled: try SMAppService.mainApp.unregister()
            case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
            default: try SMAppService.mainApp.register()
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "No se pudo cambiar el inicio de FleetBar"
            alert.informativeText = "Comprueba los ítems de inicio en Ajustes del Sistema."
            alert.runModal()
        }
    }
}
