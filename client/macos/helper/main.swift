import Foundation
import CoreGraphics

func main() {
    let args = Array(CommandLine.arguments.dropFirst())
    guard let command = args.first else {
        fputs("usage: warpmesh-input <pointer|scroll|text|key> ...\n", stderr)
        exit(2)
    }
    let bounds = CGDisplayBounds(CGMainDisplayID())

    func point(_ nx: Double, _ ny: Double) -> CGPoint {
        return CGPoint(x: bounds.origin.x + CGFloat(nx) * bounds.width,
                       y: bounds.origin.y + CGFloat(ny) * bounds.height)
    }

    switch command {
    case "pointer":
        guard args.count >= 5,
              let nx = Double(args[2]),
              let ny = Double(args[3]) else { exit(2) }
        let mode = args[1]
        let button = Int(args[4]) ?? 1
        let p = point(nx, ny)
        let source = CGEventSource(stateID: .hidSystemState)

        func post(_ type: CGEventType, _ button: CGMouseButton) {
            if let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: p, mouseButton: button) {
                event.post(tap: .cghidEventTap)
            }
        }
        let isRight = button == 2
        let cgButton: CGMouseButton = isRight ? .right : .left
        let downType: CGEventType = isRight ? .rightMouseDown : .leftMouseDown
        let upType: CGEventType = isRight ? .rightMouseUp : .leftMouseUp

        switch mode {
        case "click":
            post(.mouseMoved, .left)
            usleep(15000)
            post(downType, cgButton)
            usleep(20000)
            post(upType, cgButton)
        case "down":
            post(downType, cgButton)
        case "up":
            post(upType, cgButton)
        case "right":
            post(.mouseMoved, .left)
            usleep(15000)
            post(.rightMouseDown, .right)
            usleep(20000)
            post(.rightMouseUp, .right)
        default:
            post(.mouseMoved, .left)
        }
    case "scroll":
        guard args.count >= 3, let dx = Double(args[1]), let dy = Double(args[2]) else { exit(2) }
        if let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(dy), wheel2: Int32(dx), wheel3: 0) {
            event.post(tap: .cghidEventTap)
        }
    case "text":
        guard args.count >= 2, let data = Data(base64Encoded: args[1]), let text = String(data: data, encoding: .utf8) else { exit(2) }
        let source = CGEventSource(stateID: .hidSystemState)
        var buffer = Array(text.utf16)
        if buffer.isEmpty { exit(0) }
        let maxChunk = 16
        var index = 0
        while index < buffer.count {
            let chunk = Array(buffer[index..<min(index + maxChunk, buffer.count)])
            if let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true) {
                down.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
                down.post(tap: .cghidEventTap)
            }
            if let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) {
                up.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
                up.post(tap: .cghidEventTap)
            }
            index += maxChunk
            usleep(5000)
        }
    case "key":
        let name = args.count > 1 ? args[1].lowercased() : "return"
        let keyCodes: [String: CGKeyCode] = [
            "return": 36, "enter": 36, "tab": 48, "space": 49,
            "backspace": 51, "escape": 53, "esc": 53, "delete": 117,
            "left": 123, "right": 124, "down": 125, "up": 126,
        ]
        guard let code = keyCodes[name] else { exit(2) }
        let source = CGEventSource(stateID: .hidSystemState)
        CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true)?.post(tap: .cghidEventTap)
        usleep(10000)
        CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false)?.post(tap: .cghidEventTap)
    default:
        exit(2)
    }
}

main()
