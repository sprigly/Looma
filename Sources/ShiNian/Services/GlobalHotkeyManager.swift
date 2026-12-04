import Foundation
import Carbon
import AppKit

/// Real macOS system-wide global hotkey manager powered by Carbon RegisterEventHotKey.
/// Supports dynamic runtime re-binding for core overlays and built-in capture extensions.
@MainActor
final class GlobalHotkeyManager {
    static let shared = GlobalHotkeyManager()

    private static let signature: OSType = 0x4C4F4F4D // 'LOOM'
    private static let aiHotKeyId: UInt32 = 1
    private static let quickCaptureHotKeyId: UInt32 = 2
    private static let screenshotHotKeyId: UInt32 = 3
    private static let screenRecordHotKeyId: UInt32 = 4
    private static let clipboardHotKeyId: UInt32 = 5
    private static let selectionAIHotKeyId: UInt32 = 6
    private static let backupNowHotKeyId: UInt32 = 7

    private var eventHandlerRef: EventHandlerRef?
    private var hotKeyRefs: [UInt32: EventHotKeyRef] = [:]
    private var dynamicHandlers: [UInt32: () -> Void] = [:]

    var onToggleAI: (() -> Void)?
    var onToggleQuickCapture: (() -> Void)?
    var onTriggerScreenshot: (() -> Void)?
    var onTriggerScreenRecord: (() -> Void)?
    var onTriggerClipboard: (() -> Void)?
    var onTriggerSelectionAI: (() -> Void)?
    var onTriggerBackupNow: (() -> Void)?

    private init() {
        installHandlerIfNeeded()
    }

    private func installHandlerIfNeeded() {
        guard eventHandlerRef == nil else { return }
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let callback: EventHandlerUPP = { _, eventRef, _ -> OSStatus in
            guard let eventRef else { return noErr }
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                eventRef,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            guard status == noErr, hotKeyID.signature == GlobalHotkeyManager.signature else {
                return noErr
            }

            let triggeredId = hotKeyID.id
            DispatchQueue.main.async {
                let mgr = GlobalHotkeyManager.shared
                switch triggeredId {
                case GlobalHotkeyManager.aiHotKeyId:
                    mgr.onToggleAI?()
                case GlobalHotkeyManager.quickCaptureHotKeyId:
                    mgr.onToggleQuickCapture?()
                case GlobalHotkeyManager.screenshotHotKeyId:
                    mgr.onTriggerScreenshot?()
                case GlobalHotkeyManager.screenRecordHotKeyId:
                    mgr.onTriggerScreenRecord?()
                case GlobalHotkeyManager.clipboardHotKeyId:
                    mgr.onTriggerClipboard?()
                case GlobalHotkeyManager.selectionAIHotKeyId:
                    mgr.onTriggerSelectionAI?()
                case GlobalHotkeyManager.backupNowHotKeyId:
                    mgr.onTriggerBackupNow?()
                default:
                    mgr.dynamicHandlers[triggeredId]?()
                }
            }
            return noErr
        }

        InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventSpec,
            nil,
            &eventHandlerRef
        )
    }

    @discardableResult
    func register(ai: ShortcutBinding, quickCapture: ShortcutBinding) -> (aiOK: Bool, captureOK: Bool) {
        unregisterAll()
        installHandlerIfNeeded()
        let aiOK = registerOne(id: Self.aiHotKeyId, binding: ai)
        let capOK = registerOne(id: Self.quickCaptureHotKeyId, binding: quickCapture)
        return (aiOK, capOK)
    }

    @discardableResult
    func registerAll(
        from settings: AppSettings,
        externalCommands: [(key: String, label: String, handler: () -> Void)] = []
    ) -> (aiOK: Bool, captureOK: Bool, failedLabels: [String]) {
        unregisterAll()
        installHandlerIfNeeded()

        var failed: [String] = []
        let aiOK = registerOne(id: Self.aiHotKeyId, binding: settings.aiGlobalShortcut)
        if !aiOK { failed.append("AI 副驾 (\(settings.aiGlobalShortcut.displayString))") }

        let capOK = registerOne(id: Self.quickCaptureHotKeyId, binding: settings.quickCaptureGlobalShortcut)
        if !capOK { failed.append("快速记录 (\(settings.quickCaptureGlobalShortcut.displayString))") }

        let disabled = Set(settings.disabledExtensionIds)

        if !disabled.contains(ExtensionManager.builtInScreenshotId), let s = settings.screenshotGlobalShortcut {
            if !registerOne(id: Self.screenshotHotKeyId, binding: s) {
                failed.append("屏幕截图 (\(s.displayString))")
            }
        }
        if !disabled.contains(ExtensionManager.builtInScreenRecordId), let r = settings.screenRecordGlobalShortcut {
            if !registerOne(id: Self.screenRecordHotKeyId, binding: r) {
                failed.append("屏幕录制 (\(r.displayString))")
            }
        }
        if !disabled.contains(ExtensionManager.builtInClipboardId), let c = settings.clipboardGlobalShortcut {
            if !registerOne(id: Self.clipboardHotKeyId, binding: c) {
                failed.append("剪贴板快收 (\(c.displayString))")
            }
        }
        if let sel = settings.selectionAIGlobalShortcut {
            if !registerOne(id: Self.selectionAIHotKeyId, binding: sel) {
                failed.append("划词呼出 AI (\(sel.displayString))")
            }
        }
        if let bak = settings.backupGlobalShortcut {
            if !registerOne(id: Self.backupNowHotKeyId, binding: bak) {
                failed.append("快捷云备份 (\(bak.displayString))")
            }
        }

        // Dynamic global hotkeys for third-party / external extensions (opt-in only; default unset)
        var nextDynamicId: UInt32 = 100
        for item in externalCommands {
            guard let binding = settings.externalExtensionShortcuts[item.key] else { continue }
            let assignedId = nextDynamicId
            nextDynamicId += 1
            if registerOne(id: assignedId, binding: binding) {
                dynamicHandlers[assignedId] = item.handler
            } else {
                failed.append("\(item.label) (\(binding.displayString))")
            }
        }

        return (aiOK, capOK, failed)
    }

    private func registerOne(id: UInt32, binding: ShortcutBinding) -> Bool {
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            binding.keyCode,
            binding.carbonModifiers,
            EventHotKeyID(signature: Self.signature, id: id),
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if status == noErr, let ref {
            hotKeyRefs[id] = ref
            return true
        }
        return false
    }

    func unregisterAll() {
        for (_, ref) in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
        dynamicHandlers.removeAll()
    }

    // MARK: - Key Formatting Helpers (NSEvent -> Carbon ShortcutBinding)

    /// macOS Carbon virtual key codes for function keys F1–F19 (can be registered standalone, e.g. F2 / Fn+F2).
    static let functionKeyCodes: Set<UInt32> = [
        122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, // F1..F12
        105, 107, 113, 106, 64, 79, 80                          // F13..F19
    ]

    static func isFunctionKey(_ keyCode: UInt32) -> Bool {
        functionKeyCodes.contains(keyCode)
    }

    /// Valid global shortcuts require at least one modifier key (⌘/⌥/⌃/⇧), OR a standalone function key (F1–F19).
    static func isValidGlobalShortcut(keyCode: UInt32, carbonModifiers: UInt32) -> Bool {
        carbonModifiers != 0 || isFunctionKey(keyCode)
    }

    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var result: UInt32 = 0
        if flags.contains(.command) { result |= UInt32(cmdKey) }
        if flags.contains(.option) { result |= UInt32(optionKey) }
        if flags.contains(.shift) { result |= UInt32(shiftKey) }
        if flags.contains(.control) { result |= UInt32(controlKey) }
        return result
    }

    static func formatShortcut(keyCode: UInt32, carbonModifiers: UInt32) -> String {
        var parts: [String] = []
        if (carbonModifiers & UInt32(controlKey)) != 0 { parts.append("⌃") }
        if (carbonModifiers & UInt32(optionKey)) != 0 { parts.append("⌥") }
        if (carbonModifiers & UInt32(shiftKey)) != 0 { parts.append("⇧") }
        if (carbonModifiers & UInt32(cmdKey)) != 0 { parts.append("⌘") }
        parts.append(keyName(for: keyCode))
        return parts.joined(separator: " ")
    }

    static func keyName(for keyCode: UInt32) -> String {
        let map: [UInt32: String] = [
            0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
            11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T", 18: "1", 19: "2",
            20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8",
            29: "0", 30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P", 37: "L", 38: "J",
            39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/", 45: "N", 46: "M", 47: ".",
            49: "Space", 50: "`", 36: "Return", 48: "Tab", 51: "Delete",
            122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
            98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
            105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17", 79: "F18", 80: "F19"
        ]
        return map[keyCode] ?? "Key\(keyCode)"
    }
}
