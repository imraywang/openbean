// SPDX-License-Identifier: Apache-2.0

import AppKit
import Observation
import SwiftUI

/// 菜单栏图标：左键弹出快捷控制面板（Popover），右键（或按住 Control 点）出简洁菜单。
@MainActor
final class StatusItemController: NSObject {
    static let shared = StatusItemController()

    private var item: NSStatusItem?
    private var model: AppModel?
    private var popover: NSPopover?
    private var actions: [() -> Void] = []

    func install(model: AppModel) {
        guard item == nil else { return }
        self.model = model
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.item = item
        if let b = item.button {
            b.target = self
            b.action = #selector(clicked)
            b.sendAction(on: [.leftMouseUp, .rightMouseUp])
            b.imagePosition = .imageLeading
            if let badge = Flavor.badge {
                b.attributedTitle = NSAttributedString(string: badge, attributes: [.font: NSFont.systemFont(ofSize: 9, weight: .bold)])
            }
            let binder = NSHostingView(rootView: OpenWindowBinder(model: model))
            binder.frame = NSRect(x: 0, y: 0, width: 1, height: 1)
            binder.alphaValue = 0
            b.addSubview(binder)
        }
        let pop = NSPopover()
        pop.behavior = .transient
        pop.animates = true
        pop.contentViewController = NSHostingController(
            rootView: MenuBarPopoverView(model: model) { [weak self] in
                self?.closePopover()
            }
        )
        popover = pop
        refresh()
    }

    private func refresh() {
        guard let model, let b = item?.button else { return }
        let (state, isRecording) = withObservationTracking {
            (MenuIcon.state(device: model.device, dictation: model.dictation),
             model.device.isReady && (model.device.isRecording || model.device.info?.recording == true) && model.dictation.phase == .idle)
        } onChange: { [weak self] in
            Task { @MainActor in self?.refresh() }
        }
        b.image = BeanArt.menuIcons[state]
        if isRecording {
            let title = NSMutableAttributedString()
            if let badge = Flavor.badge {
                title.append(NSAttributedString(string: badge, attributes: [.font: NSFont.systemFont(ofSize: 9, weight: .bold)]))
            }
            title.append(NSAttributedString(
                string: " ●",
                attributes: [
                    .foregroundColor: NSColor.systemRed,
                    .font: NSFont.systemFont(ofSize: 9, weight: .bold),
                ]
            ))
            b.attributedTitle = title
            b.toolTip = "OpenBean · \(String(localized: "Recording in progress"))"
        } else if let badge = Flavor.badge {
            b.attributedTitle = NSAttributedString(
                string: badge,
                attributes: [.font: NSFont.systemFont(ofSize: 9, weight: .bold)]
            )
            b.toolTip = "OpenBean"
        } else {
            b.attributedTitle = NSAttributedString(string: "")
            b.toolTip = "OpenBean"
        }
    }

    @objc private func clicked() {
        let e = NSApp.currentEvent
        let wantsMenu = e?.type == .rightMouseUp || e?.modifierFlags.contains(.control) == true
        if wantsMenu {
            closePopover()
            showMenu()
        } else {
            togglePopover()
        }
    }

    func togglePopover() {
        guard let popover, let button = item?.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            showPopover(relativeTo: button)
        }
    }

    func showPopoverForDemo() {
        guard let button = item?.button else { return }
        showPopover(relativeTo: button)
    }

    private func showPopover(relativeTo button: NSStatusBarButton) {
        guard let popover else { return }
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    func closePopover() {
        popover?.performClose(nil)
    }

    private func showMenu() {
        guard let model, let item, let statusButton = item.button else { return }
        let d = model.device, dict = model.dictation, s = model.settings
        actions = []
        let menu = NSMenu()
        menu.autoenablesItems = false
        func text(_ t: String) { let i = NSMenuItem(title: t, action: nil, keyEquivalent: ""); i.isEnabled = false; menu.addItem(i) }
        func button(_ t: String, key: String = "", enabled: Bool = true, _ run: @escaping () -> Void) {
            let i = NSMenuItem(title: t, action: #selector(run(_:)), keyEquivalent: key)
            i.target = self
            i.tag = actions.count
            i.isEnabled = enabled
            actions.append(run)
            menu.addItem(i)
        }
        text(Self.deviceLine(model))
        if let e = dict.lastError { text("⚠︎ \(e)") }
        if model.models.state != .ready { text(String(localized: "Speech models not downloaded")) }
        menu.addItem(.separator())
        button(dict.phase == .idle ? String(localized: "Start voice typing") : String(localized: "Stop voice typing"), enabled: d.isReady) {
            Task { await dict.toggle() }
        }
        button(String(localized: "Sync recordings"), enabled: d.isReady && d.activity == .idle) { Task { await model.library.syncAll() } }
        menu.addItem(.separator())
        button(String(localized: "Open OpenBean"), key: "o") { model.nav.goHome(s.mode); model.openMain?() }
        button(String(localized: "Settings…"), key: ",") { model.nav.open(.general(.top)); model.openMain?() }
        if !s.onboardingDone { button(String(localized: "Set up…")) { model.openOnboarding?() } }
        menu.addItem(.separator())
        button(String(localized: "Quit OpenBean"), key: "q") { NSApp.terminate(nil) }
        item.menu = menu
        statusButton.performClick(nil)
        item.menu = nil
    }

    @objc private func run(_ sender: NSMenuItem) {
        guard actions.indices.contains(sender.tag) else { return }
        actions[sender.tag]()
    }

    static func deviceLine(_ model: AppModel) -> String {
        let d = model.device, heart = model.settings.mode.callsDeviceHeartBean
        switch d.state {
        case .idle, .searching:
            return heart ? String(localized: "Looking for your Heart bean…") : String(localized: "Looking for your recorder…")
        case .connecting: return String(localized: "Connecting…")
        case .ready:
            let b = d.battery.map { String(localized: " · battery \($0)%") } ?? ""
            return (heart ? String(localized: "Heart bean connected") : String(localized: "Recorder connected")) + b
        case let .failed(m): return String(localized: "Not connected: \(d.problem?.title ?? m)")
        }
    }
}
