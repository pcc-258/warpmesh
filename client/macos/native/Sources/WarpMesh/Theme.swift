import AppKit

enum WMTheme {
    static let background = NSColor(red: 0.055, green: 0.07, blue: 0.095, alpha: 1)
    static let panel = NSColor(red: 0.085, green: 0.105, blue: 0.135, alpha: 1)
    static let panelAlt = NSColor(red: 0.11, green: 0.135, blue: 0.17, alpha: 1)
    static let text = NSColor(red: 0.9, green: 0.93, blue: 0.96, alpha: 1)
    static let muted = NSColor(red: 0.58, green: 0.64, blue: 0.72, alpha: 1)
    static let cyan = NSColor(red: 0.2, green: 0.82, blue: 0.82, alpha: 1)
    static let green = NSColor(red: 0.25, green: 0.82, blue: 0.48, alpha: 1)
    static let red = NSColor(red: 0.95, green: 0.4, blue: 0.4, alpha: 1)
    static let yellow = NSColor(red: 0.96, green: 0.68, blue: 0.3, alpha: 1)
}

func label(_ text: String, size: CGFloat = 13, weight: NSFont.Weight = .regular, color: NSColor = WMTheme.text, mono: Bool = false) -> NSTextField {
    let field = NSTextField(labelWithString: text)
    field.font = mono ? NSFont.monospacedSystemFont(ofSize: size, weight: weight) : NSFont.systemFont(ofSize: size, weight: weight)
    field.textColor = color
    field.isSelectable = false
    field.lineBreakMode = .byWordWrapping
    field.maximumNumberOfLines = 0
    return field
}

func selectableLabel(_ text: String, size: CGFloat = 12, color: NSColor = WMTheme.text, mono: Bool = false) -> NSTextField {
    let field = label(text, size: size, color: color, mono: mono)
    field.isSelectable = true
    return field
}

func button(_ title: String, target: AnyObject?, action: Selector, primary: Bool = false) -> NSButton {
    let b = NSButton(title: title, target: target, action: action)
    b.bezelStyle = .rounded
    if #available(macOS 14.0, *) {
        b.controlSize = .large
    }
    if primary {
        b.bezelColor = WMTheme.cyan
        b.contentTintColor = NSColor.black.withAlphaComponent(0.85)
    }
    return b
}

func iconButton(_ symbol: String, target: AnyObject?, action: Selector) -> NSButton {
    let b = NSButton(title: "", target: target, action: action)
    b.bezelStyle = .texturedRounded
    if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) {
        b.image = img
        b.imagePosition = .imageOnly
    }
    return b
}

func pill(_ text: String, color: NSColor) -> NSView {
    let container = NSView()
    container.wantsLayer = true
    container.layer?.backgroundColor = color.withAlphaComponent(0.15).cgColor
    container.layer?.cornerRadius = 10
    let l = label(text, size: 11, weight: .semibold, color: color)
    l.translatesAutoresizingMaskIntoConstraints = false
    container.addSubview(l)
    NSLayoutConstraint.activate([
        l.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 8),
        l.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -8),
        l.topAnchor.constraint(equalTo: container.topAnchor, constant: 3),
        l.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -3),
    ])
    container.setContentHuggingPriority(.required, for: .horizontal)
    return container
}

class CardView: NSView {
    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = WMTheme.panel.cgColor
        layer?.cornerRadius = 15
        layer?.borderColor = NSColor.white.withAlphaComponent(0.07).cgColor
        layer?.borderWidth = 1
        translatesAutoresizingMaskIntoConstraints = false
    }
    required init?(coder: NSCoder) { fatalError() }
}

func vstack(_ views: [NSView], spacing: CGFloat = 10, alignment: NSLayoutConstraint.Attribute = .leading) -> NSStackView {
    let stack = NSStackView(views: views)
    stack.orientation = .vertical
    stack.alignment = alignment
    stack.spacing = spacing
    stack.translatesAutoresizingMaskIntoConstraints = false
    return stack
}

func hstack(_ views: [NSView], spacing: CGFloat = 10) -> NSStackView {
    let stack = NSStackView(views: views)
    stack.orientation = .horizontal
    stack.alignment = .centerY
    stack.spacing = spacing
    stack.translatesAutoresizingMaskIntoConstraints = false
    return stack
}

func spacer() -> NSView {
    let v = NSView()
    v.translatesAutoresizingMaskIntoConstraints = false
    v.setContentHuggingPriority(.defaultLow, for: .horizontal)
    v.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return v
}

final class SubmitField: NSTextField {
    var onSubmit: (() -> Void)?
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 { onSubmit?(); return }
        super.keyDown(with: event)
    }
}

func field(placeholder: String, secure: Bool = false) -> NSTextField {
    let f = secure ? NSSecureTextField() : NSTextField()
    f.placeholderString = placeholder
    f.font = NSFont.systemFont(ofSize: 13)
    f.translatesAutoresizingMaskIntoConstraints = false
    f.heightAnchor.constraint(equalToConstant: 30).isActive = true
    return f
}
