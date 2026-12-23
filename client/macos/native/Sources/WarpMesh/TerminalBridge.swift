import AppKit
import SwiftTerm

@MainActor
final class TerminalBridge: NSObject, TerminalViewDelegate {
    let terminalView: SwiftTerm.TerminalView
    var onInput: ((Data) -> Void)?
    var onResize: ((Int, Int) -> Void)?
    var onTitle: ((String) -> Void)?

    override init() {
        let font = NSFont.monospacedSystemFont(ofSize: CGFloat(AppPreferences.terminalFontSize), weight: .regular)
        terminalView = SwiftTerm.TerminalView(frame: .zero, font: font)
        super.init()
        terminalView.terminalDelegate = self
        terminalView.nativeBackgroundColor = NSColor(red: 0.043, green: 0.067, blue: 0.09, alpha: 1)
        terminalView.nativeForegroundColor = NSColor(red: 0.84, green: 0.89, blue: 0.93, alpha: 1)
        terminalView.selectedTextBackgroundColor = NSColor.cyan.withAlphaComponent(0.35)
        terminalView.caretColor = NSColor(red: 0.2, green: 0.85, blue: 0.85, alpha: 1)
    }

    func feed(_ data: Data) {
        terminalView.feed(byteArray: Array(data)[...])
    }

    func feed(_ text: String) {
        terminalView.feed(text: text)
    }

    func reset() {
        terminalView.feed(text: "\u{001B}c")
    }

    func focus() {
        terminalView.window?.makeFirstResponder(terminalView)
    }

    func sendText(_ text: String) {
        onInput?(Data(text.utf8))
    }

    func sendCtrlC() {
        onInput?(Data([0x03]))
    }

    func sendKey(_ bytes: [UInt8]) {
        onInput?(Data(bytes))
    }

    func copySelection() {
        terminalView.copy(self)
    }

    func pasteClipboard() {
        terminalView.paste(self)
    }

    // MARK: TerminalViewDelegate

    nonisolated func sizeChanged(source: SwiftTerm.TerminalView, newCols: Int, newRows: Int) {
        Task { @MainActor in self.onResize?(newCols, newRows) }
    }

    nonisolated func setTerminalTitle(source: SwiftTerm.TerminalView, title: String) {
        Task { @MainActor in self.onTitle?(title) }
    }

    nonisolated func hostCurrentDirectoryUpdate(source: SwiftTerm.TerminalView, directory: String?) {}

    nonisolated func send(source: SwiftTerm.TerminalView, data: ArraySlice<UInt8>) {
        let payload = Data(data)
        Task { @MainActor in self.onInput?(payload) }
    }

    nonisolated func scrolled(source: SwiftTerm.TerminalView, position: Double) {}

    nonisolated func requestOpenLink(source: SwiftTerm.TerminalView, request: TerminalLinkRequest) {}

    nonisolated func requestOpenLink(source: SwiftTerm.TerminalView, link: String, params: [String: String]) {}

    nonisolated func bell(source: SwiftTerm.TerminalView) {}

    nonisolated func clipboardCopy(source: SwiftTerm.TerminalView, content: Data) {
        DispatchQueue.main.async {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setData(content, forType: .string)
        }
    }

    nonisolated func clipboardRead(source: SwiftTerm.TerminalView) -> Data? { nil }

    nonisolated func iTermContent(source: SwiftTerm.TerminalView, content: ArraySlice<UInt8>) {}

    nonisolated func rangeChanged(source: SwiftTerm.TerminalView, startY: Int, endY: Int) {}
}
