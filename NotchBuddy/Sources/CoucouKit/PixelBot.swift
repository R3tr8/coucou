import Foundation

// Pure model of the P1X3L pixel-art robot: pose + frame number -> pixels to draw.
// No UI, no app types: the renderer maps roles to colors and applies the bounce offset.
// Sprite, poses and timings follow specs/identite-visuelle.md of the p1x3l-brain vault.

enum PixelBotPose: String, CaseIterable {
    case idle, working, done, sleeping, approval, question, error
}

/// Color roles, not colors. The renderer maps each role to a color
/// (mini-bots replace `body` with their task color).
enum PixelRole: Equatable {
    case body
    case screen     // eye-zone background (#04070f), pixel switched off
    case gold       // antenna, "done" eye
    case goldOff    // antenna switched off
    case cyan
    case cyanDim
    case red
}

struct PixelBotPixel: Equatable {
    let x: Int
    let y: Int
    let role: PixelRole
    /// false for the fixed signs ("!", "?", "z"), which stay out of the bounce.
    let followsBounce: Bool
}

struct PixelBotFrame {
    let pixels: [PixelBotPixel]
    /// Body offset in sprite pixels, applied by the renderer to `followsBounce` pixels only.
    let dx: CGFloat
    let dy: CGFloat
}

enum PixelBot {
    static let gridSize = 16

    /// idle blink: closed for the last `idleBlinkLength` frames of every `idleBlinkPeriod` (60 fps).
    static let idleBlinkPeriod = 180
    static let idleBlinkLength = 4

    // MARK: Mapping from the app's mascot states

    static func pose(forBotStateRawValue raw: String) -> PixelBotPose {
        switch raw {
        case "idle": return .idle
        case "working", "searching", "thinking": return .working
        case "finished": return .done
        case "sleeping", "ratelimit": return .sleeping
        case "approval": return .approval
        case "question": return .question
        case "error": return .error
        default: return .idle   // includes "dizzy" (deferred) and unknown values
        }
    }

    // MARK: Sizing

    /// Size of one sprite pixel in points, rounded to a whole number of screen pixels.
    /// 11 = silhouette height (rows 2 to 12).
    static func pixelSize(diameter: CGFloat, displayScale: CGFloat) -> CGFloat {
        max(1, (diameter / 11 * displayScale).rounded(.down)) / displayScale
    }

    // MARK: Sprite

    // b body, g antenna, E eye zone, . empty
    private static let template: [String] = [
        "................",
        "................",
        "......gg........",
        ".......g........",
        "......bbbb......",
        ".....bbbbbb.....",
        ".....bEEEEb.....",
        ".....bEEEEb.....",
        ".....bbbbbb.....",
        "....bbbbbbbb....",
        "...bb.bbbb.bb...",
        "...bb.bbbb.bb...",
        "....bb....bb....",
        "................",
        "................",
        "................",
    ]

    private static let eyeColumns = 6...9
    private static let leftLowerArm = [(3, 10), (4, 10), (3, 11), (4, 11)]
    private static let rightLowerArm = [(11, 10), (12, 10), (11, 11), (12, 11)]
    private static let antenna = [(6, 2), (7, 2), (7, 3)]

    /// Pixels keyed by coordinate: a later write replaces an earlier one, so no duplicates.
    private struct Canvas {
        private var cells: [Int: PixelBotPixel] = [:]

        mutating func set(_ x: Int, _ y: Int, _ role: PixelRole, bounce: Bool = true) {
            cells[y * PixelBot.gridSize + x] = PixelBotPixel(x: x, y: y, role: role, followsBounce: bounce)
        }

        mutating func clear(_ x: Int, _ y: Int) {
            cells[y * PixelBot.gridSize + x] = nil
        }

        var pixels: [PixelBotPixel] {
            cells.keys.sorted().compactMap { cells[$0] }
        }
    }

    private static func baseCanvas() -> Canvas {
        var canvas = Canvas()
        for (y, row) in template.enumerated() {
            for (x, ch) in row.enumerated() {
                switch ch {
                case "b": canvas.set(x, y, .body)
                case "g": canvas.set(x, y, .gold)
                case "E": canvas.set(x, y, .screen)
                default: break
                }
            }
        }
        return canvas
    }

    private static func sine(_ tick: Int, period: Double) -> CGFloat {
        CGFloat(sin(2 * Double.pi * Double(tick) / period))
    }

    // MARK: Frames

    static func frame(_ pose: PixelBotPose, tick rawTick: Int) -> PixelBotFrame {
        let tick = max(0, rawTick)
        var c = baseCanvas()
        var dx: CGFloat = 0
        var dy: CGFloat = 0

        switch pose {
        case .idle:
            let blink = tick % idleBlinkPeriod >= idleBlinkPeriod - idleBlinkLength
            for x in eyeColumns {
                if !blink { c.set(x, 6, .cyan) }
                c.set(x, 7, blink ? .cyanDim : .cyan)
            }
            dy = 0.6 * sine(tick, period: 120)

        case .working:
            let sweep = 6 + (tick / 8) % 4
            for x in eyeColumns { c.set(x, 7, x == sweep ? .cyan : .cyanDim) }
            let antennaRole: PixelRole = (tick / 8) % 2 == 0 ? .gold : .cyan
            for (x, y) in antenna { c.set(x, y, antennaRole) }
            dy = 0.6 * sine(tick, period: 120)

        case .done:
            for (x, y) in [(7, 6), (8, 6), (6, 7), (9, 7)] { c.set(x, y, .gold) }
            dy = 1.5 * sine(tick, period: 60)

        case .sleeping:
            for x in eyeColumns { c.set(x, 7, .cyanDim) }
            for (x, y) in antenna { c.set(x, y, .goldOff) }
            if tick % 60 < 30 {
                for (x, y) in [(12, 1), (13, 1), (14, 1), (13, 2), (12, 3), (13, 3), (14, 3)] {
                    c.set(x, y, .cyanDim, bounce: false)
                }
            }

        case .approval:
            for x in eyeColumns { for y in 6...7 { c.set(x, y, .cyan) } }
            for (x, y) in leftLowerArm + rightLowerArm { c.clear(x, y) }
            for (x, y) in [(3, 6), (3, 7), (4, 8), (12, 6), (12, 7), (11, 8)] { c.set(x, y, .body) }
            if tick % 60 < 30 {
                for (x, y) in [(13, 1), (13, 2), (13, 3), (13, 5)] { c.set(x, y, .red, bounce: false) }
            }
            dy = tick % 20 < 10 ? -1 : 0

        case .question:
            for x in eyeColumns { c.set(x, 6, .cyan) }
            let lookLeft = tick % 80 < 40
            for x in (lookLeft ? [6, 7] : [8, 9]) { c.set(x, 7, .cyan) }
            for (x, y) in rightLowerArm { c.clear(x, y) }
            for (x, y) in [(12, 6), (12, 7), (11, 8)] { c.set(x, y, .body) }
            for (x, y) in [(11, 0), (12, 0), (13, 0), (13, 1), (12, 2), (13, 2), (12, 4)] {
                c.set(x, y, .cyan, bounce: false)
            }
            dx = 0.5 * sine(tick, period: 180)

        case .error:
            let xMark = [(6, 6), (9, 6), (7, 7), (8, 7), (6, 8), (9, 8)]
            let crackle = (86...89).contains(tick % 90)
            for (x, y) in xMark {
                // Row 8 is the bottom of the head, not the eye zone: it keeps the body color when off.
                c.set(x, y, crackle ? (y == 8 ? .body : .screen) : .red)
            }
            for (x, y) in antenna { c.clear(x, y) }
            for (x, y) in [(7, 3), (8, 2), (9, 2), (9, 3)] { c.set(x, y, .gold) }
            if (44...49).contains(tick % 50) { c.set(10, 2, .red) }
            let shake = tick % 120
            if shake < 12 { dx = (shake / 2) % 2 == 0 ? 1 : -1 }
        }

        return PixelBotFrame(pixels: c.pixels, dx: dx, dy: dy)
    }
}
