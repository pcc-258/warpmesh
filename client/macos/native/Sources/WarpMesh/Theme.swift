import AppKit

enum WMTheme {
    static let background = NSColor(red: 0.043, green: 0.059, blue: 0.086, alpha: 1)
    static let sidebar = NSColor(red: 0.055, green: 0.075, blue: 0.11, alpha: 1)
    static let panel = NSColor(red: 0.075, green: 0.10, blue: 0.14, alpha: 1)
    static let panelAlt = NSColor(red: 0.10, green: 0.135, blue: 0.19, alpha: 1)
    static let border = NSColor.white.withAlphaComponent(0.075)
    static let text = NSColor(red: 0.91, green: 0.94, blue: 0.98, alpha: 1)
    static let muted = NSColor(red: 0.58, green: 0.65, blue: 0.74, alpha: 1)
    static let cyan = NSColor(red: 0.25, green: 0.84, blue: 0.80, alpha: 1)
    static let green = NSColor(red: 0.25, green: 0.82, blue: 0.48, alpha: 1)
    static let purple = NSColor(red: 0.68, green: 0.52, blue: 0.98, alpha: 1)
    static let blue = NSColor(red: 0.36, green: 0.60, blue: 0.98, alpha: 1)
    static let orange = NSColor(red: 0.98, green: 0.68, blue: 0.30, alpha: 1)
    static let red = NSColor(red: 0.95, green: 0.40, blue: 0.40, alpha: 1)
    static let yellow = NSColor(red: 0.96, green: 0.68, blue: 0.30, alpha: 1)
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
    init(radius: CGFloat = 16, shadow: Bool = false) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = WMTheme.panel.cgColor
        layer?.cornerRadius = radius
        layer?.borderColor = WMTheme.border.cgColor
        layer?.borderWidth = 1
        if shadow {
            layer?.shadowColor = NSColor.black.cgColor
            layer?.shadowOpacity = 0.22
            layer?.shadowRadius = 14
            layer?.shadowOffset = CGSize(width: 0, height: -4)
        }
        translatesAutoresizingMaskIntoConstraints = false
    }
    required init?(coder: NSCoder) { fatalError() }
}

final class IconTile: NSView {
    init(symbol: String, color: NSColor = WMTheme.cyan, size: CGFloat = 40) {
        super.init(frame: NSRect(x: 0, y: 0, width: size, height: size))
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: size).isActive = true
        heightAnchor.constraint(equalToConstant: size).isActive = true
        wantsLayer = true
        layer?.cornerRadius = size * 0.27
        layer?.backgroundColor = color.withAlphaComponent(0.14).cgColor
        layer?.borderColor = color.withAlphaComponent(0.20).cgColor
        layer?.borderWidth = 1
        let iv = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        iv.contentTintColor = color
        iv.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iv)
        NSLayoutConstraint.activate([
            iv.centerXAnchor.constraint(equalTo: centerXAnchor),
            iv.centerYAnchor.constraint(equalTo: centerYAnchor),
            iv.widthAnchor.constraint(equalToConstant: size * 0.48),
            iv.heightAnchor.constraint(equalToConstant: size * 0.48),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }
}

final class AvatarView: NSView {
    init(text: String, size: CGFloat = 34) {
        super.init(frame: NSRect(x: 0, y: 0, width: size, height: size))
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: size).isActive = true
        heightAnchor.constraint(equalToConstant: size).isActive = true
        wantsLayer = true
        layer?.cornerRadius = size / 2
        layer?.backgroundColor = WMTheme.cyan.withAlphaComponent(0.16).cgColor
        layer?.borderColor = WMTheme.cyan.withAlphaComponent(0.28).cgColor
        layer?.borderWidth = 1
        let l = label(String(text.prefix(1)).uppercased(), size: size * 0.36, weight: .bold, color: WMTheme.cyan)
        l.translatesAutoresizingMaskIntoConstraints = false
        addSubview(l)
        NSLayoutConstraint.activate([
            l.centerXAnchor.constraint(equalTo: centerXAnchor),
            l.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }
}

func primaryButton(_ title: String, target: AnyObject?, action: Selector) -> NSButton {
    let b = NSButton(title: title, target: target, action: action)
    b.isBordered = false
    b.wantsLayer = true
    b.layer?.backgroundColor = WMTheme.cyan.cgColor
    b.layer?.cornerRadius = 9
    b.attributedTitle = NSAttributedString(string: title, attributes: [
        .foregroundColor: NSColor(red: 0.02, green: 0.09, blue: 0.10, alpha: 1),
        .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
    ])
    b.translatesAutoresizingMaskIntoConstraints = false
    b.heightAnchor.constraint(equalToConstant: 34).isActive = true
    b.widthAnchor.constraint(greaterThanOrEqualToConstant: 112).isActive = true
    return b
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
