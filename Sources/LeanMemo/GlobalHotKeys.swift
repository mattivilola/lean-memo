// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Carbon.HIToolbox
import LeanMemoCore

private let hotKeySignature = OSType(0x4C4D_484B) // 'LMHK'

/// Global shortcuts through Carbon's `RegisterEventHotKey`, which needs no Accessibility permission.
/// One event handler serves the process; the hot key id carries the action. Carbon calls the handler on the
/// main thread through a C function that cannot capture state, so it hops to the main actor and calls `onAction`.
@MainActor
final class GlobalHotKeys {
    private static weak var instance: GlobalHotKeys?

    var onAction: (HotkeyAction) -> Void = { _ in }
    private var eventHandler: EventHandlerRef?
    private var registered: [HotkeyAction: (hotkey: Hotkey, reference: EventHotKeyRef)] = [:]
    private var desired: [HotkeyAction: Hotkey] = [:]
    private var isSuspended = false

    init() {
        Self.instance = self
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), hotKeyCallback, 1, &spec, nil, &eventHandler)
        if status != noErr { AppLog.app.error("could not install the hot key handler: \(status, privacy: .public)") }
    }

    isolated deinit {
        unregisterAll()
        if let eventHandler { RemoveEventHandler(eventHandler) }
    }

    /// Makes `bindings` the registered set and returns the actions the system refused, with the status.
    @discardableResult
    func apply(_ bindings: [HotkeyAction: Hotkey]) -> [HotkeyAction: OSStatus] {
        desired = bindings
        return reconcile()
    }

    /// While a shortcut is being recorded, no shortcut may fire.
    func setSuspended(_ suspended: Bool) {
        isSuspended = suspended
        reconcile()
    }

    fileprivate static func fire(_ identifier: UInt32) {
        guard let action = HotkeyAction.allCases.first(where: { Self.identifier(of: $0) == identifier }) else { return }
        instance?.onAction(action)
    }

    private static func identifier(of action: HotkeyAction) -> UInt32 {
        UInt32((HotkeyAction.allCases.firstIndex(of: action) ?? 0) + 1)
    }

    @discardableResult
    private func reconcile() -> [HotkeyAction: OSStatus] {
        let wanted = isSuspended ? [:] : desired
        for (action, entry) in registered where wanted[action] != entry.hotkey {
            UnregisterEventHotKey(entry.reference)
            registered[action] = nil
        }
        var failures: [HotkeyAction: OSStatus] = [:]
        for (action, hotkey) in wanted where registered[action] == nil {
            var reference: EventHotKeyRef?
            let status = RegisterEventHotKey(
                UInt32(hotkey.keyCode), Self.carbonModifiers(hotkey.modifiers),
                EventHotKeyID(signature: hotKeySignature, id: Self.identifier(of: action)), GetApplicationEventTarget(), 0, &reference)
            if status == noErr, let reference {
                registered[action] = (hotkey, reference)
            } else {
                failures[action] = status
            }
        }
        return failures
    }

    private func unregisterAll() {
        for entry in registered.values { UnregisterEventHotKey(entry.reference) }
        registered = [:]
    }

    private static func carbonModifiers(_ modifiers: Hotkey.Modifiers) -> UInt32 {
        var value = 0
        if modifiers.contains(.command) { value |= cmdKey }
        if modifiers.contains(.shift) { value |= shiftKey }
        if modifiers.contains(.option) { value |= optionKey }
        if modifiers.contains(.control) { value |= controlKey }
        return UInt32(value)
    }
}

private func hotKeyCallback(_ call: EventHandlerCallRef?, _ event: EventRef?, _ userData: UnsafeMutableRawPointer?) -> OSStatus {
    var identifier = EventHotKeyID()
    let status = GetEventParameter(
        event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil,
        &identifier)
    guard status == noErr, identifier.signature == hotKeySignature else { return OSStatus(eventNotHandledErr) }
    let id = identifier.id
    Task { @MainActor in GlobalHotKeys.fire(id) }
    return noErr
}
