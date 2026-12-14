import Foundation

@main
enum PixelBotTests {
    static func main() {
        var count = 0
        func check(_ condition: Bool, _ message: String) {
            precondition(condition, message)
            count += 1
        }
        func role(_ f: PixelBotFrame, _ x: Int, _ y: Int) -> PixelRole? {
            f.pixels.first { $0.x == x && $0.y == y }?.role
        }
        func pixel(_ f: PixelBotFrame, _ x: Int, _ y: Int) -> PixelBotPixel? {
            f.pixels.first { $0.x == x && $0.y == y }
        }
        func eye(_ f: PixelBotFrame, row: Int) -> [PixelRole?] {
            (6...9).map { role(f, $0, row) }
        }

        // State mapping: the 11 BotState raw values + unknown
        let mapping: [(String, PixelBotPose)] = [
            ("idle", .idle), ("working", .working), ("thinking", .working), ("searching", .working),
            ("approval", .approval), ("question", .question), ("error", .error), ("finished", .done),
            ("ratelimit", .sleeping), ("sleeping", .sleeping), ("dizzy", .idle),
        ]
        for (raw, expected) in mapping {
            check(PixelBot.pose(forBotStateRawValue: raw) == expected, "mapping \(raw)")
        }
        check(PixelBot.pose(forBotStateRawValue: "nope") == .idle, "unknown -> idle")
        check(PixelBot.pose(forBotStateRawValue: "") == .idle, "empty -> idle")

        // Bounds and duplicates, every pose, many ticks
        for pose in PixelBotPose.allCases {
            for tick in [0, 1, 7, 8, 9, 10, 29, 30, 44, 49, 50, 57, 59, 60, 79, 80, 86, 89, 90, 119, 120, 359, 1000, 123_456] {
                let f = PixelBot.frame(pose, tick: tick)
                var seen = Set<Int>()
                for p in f.pixels {
                    check((0...15).contains(p.x) && (0...15).contains(p.y), "\(pose)@\(tick) out of grid")
                    check(seen.insert(p.y * 16 + p.x).inserted, "\(pose)@\(tick) duplicate (\(p.x),\(p.y))")
                }
            }
        }

        // Base sprite: every b and g pixel of the spec present in idle, tick 0
        let idle0 = PixelBot.frame(.idle, tick: 0)
        let body: [(Int, Int)] =
            (6...9).map { ($0, 4) } + (5...10).map { ($0, 5) } + [(5, 6), (10, 6), (5, 7), (10, 7)]
            + (5...10).map { ($0, 8) } + (4...11).map { ($0, 9) }
            + [(3, 10), (4, 10), (6, 10), (7, 10), (8, 10), (9, 10), (11, 10), (12, 10)]
            + [(3, 11), (4, 11), (6, 11), (7, 11), (8, 11), (9, 11), (11, 11), (12, 11)]
            + [(4, 12), (5, 12), (10, 12), (11, 12)]
        for (x, y) in body { check(role(idle0, x, y) == .body, "body (\(x),\(y))") }
        for (x, y) in [(6, 2), (7, 2), (7, 3)] { check(role(idle0, x, y) == .gold, "antenna (\(x),\(y))") }
        check(idle0.pixels.count == body.count + 3 + 8, "idle pixel count (body + antenna + 8 eye pixels)")
        check(PixelBot.gridSize == 16, "grid size")

        // idle: full cyan eye, blink on the last 4 frames of every 180, bounce
        check(eye(idle0, row: 6) == Array(repeating: .cyan, count: 4), "idle eye row 6")
        check(eye(idle0, row: 7) == Array(repeating: .cyan, count: 4), "idle eye row 7")
        for t in [0, 57, 175, 180, 355] {
            let f = PixelBot.frame(.idle, tick: t)
            check(eye(f, row: 6) == Array(repeating: .cyan, count: 4) && eye(f, row: 7) == Array(repeating: .cyan, count: 4), "idle eye open @\(t)")
        }
        for t in [176, 177, 178, 179, 356, 359] {
            let f = PixelBot.frame(.idle, tick: t)
            check(eye(f, row: 6) == Array(repeating: .screen, count: 4), "blink row 6 @\(t)")
            check(eye(f, row: 7) == Array(repeating: .cyanDim, count: 4), "blink row 7 @\(t)")
        }
                check(idle0.dx == 0 && idle0.dy == 0, "idle rest position")
        check(abs(PixelBot.frame(.idle, tick: 30).dy - 0.6) < 0.0001, "idle bounce peak")
        check(abs(PixelBot.frame(.idle, tick: 90).dy + 0.6) < 0.0001, "idle bounce trough")

        // working: dim bottom row, sweeping cyan pixel, alternating antenna
        for (t, col) in [(0, 6), (7, 6), (8, 7), (16, 8), (24, 9), (32, 6)] {
            let f = PixelBot.frame(.working, tick: t)
            check(eye(f, row: 6) == Array(repeating: .screen, count: 4), "working row 6 @\(t)")
            for x in 6...9 { check(role(f, x, 7) == (x == col ? .cyan : .cyanDim), "working sweep @\(t) col \(x)") }
        }
        for (t, expected) in [(0, PixelRole.gold), (8, .cyan), (16, .gold), (24, .cyan)] {
            let f = PixelBot.frame(.working, tick: t)
            for (x, y) in [(6, 2), (7, 2), (7, 3)] { check(role(f, x, y) == expected, "working antenna @\(t)") }
        }
        check(abs(PixelBot.frame(.working, tick: 30).dy - 0.6) < 0.0001, "working bounce")

        // done: gold arc, stronger bounce
        let done0 = PixelBot.frame(.done, tick: 0)
        for (x, y) in [(7, 6), (8, 6), (6, 7), (9, 7)] { check(role(done0, x, y) == .gold, "done arc (\(x),\(y))") }
        for (x, y) in [(6, 6), (9, 6), (7, 7), (8, 7)] { check(role(done0, x, y) == .screen, "done eye off (\(x),\(y))") }
        check(abs(PixelBot.frame(.done, tick: 15).dy - 1.5) < 0.0001, "done bounce")
        check(abs(PixelBot.frame(.done, tick: 45).dy + 1.5) < 0.0001, "done bounce low")

        // sleeping: dim bottom eye row, antenna off, blinking fixed z, still
        let zPixels = [(12, 1), (13, 1), (14, 1), (13, 2), (12, 3), (13, 3), (14, 3)]
        for t in [0, 29, 60, 89] {
            let f = PixelBot.frame(.sleeping, tick: t)
            check(eye(f, row: 6) == Array(repeating: .screen, count: 4), "sleeping row 6")
            check(eye(f, row: 7) == Array(repeating: .cyanDim, count: 4), "sleeping row 7")
            for (x, y) in [(6, 2), (7, 2), (7, 3)] { check(role(f, x, y) == .goldOff, "sleeping antenna") }
            for (x, y) in zPixels {
                check(role(f, x, y) == .cyanDim && pixel(f, x, y)?.followsBounce == false, "z on @\(t)")
            }
            check(f.dx == 0 && f.dy == 0, "sleeping still")
        }
        for t in [30, 59, 90, 119] {
            let f = PixelBot.frame(.sleeping, tick: t)
            for (x, y) in zPixels { check(role(f, x, y) == nil, "z off @\(t)") }
        }

        // approval
        let ap = PixelBot.frame(.approval, tick: 0)
        for (x, y) in [(3, 10), (4, 10), (3, 11), (4, 11), (11, 10), (12, 10), (11, 11), (12, 11)] {
            check(role(ap, x, y) == nil, "approval lower arm removed (\(x),\(y))")
        }
        for (x, y) in [(3, 6), (3, 7), (4, 8), (12, 6), (12, 7), (11, 8)] {
            check(role(ap, x, y) == .body && pixel(ap, x, y)?.followsBounce == true, "approval raised arm (\(x),\(y))")
        }
        check(eye(ap, row: 6) == Array(repeating: .cyan, count: 4) && eye(ap, row: 7) == Array(repeating: .cyan, count: 4), "approval eye")
        for (x, y) in [(13, 1), (13, 2), (13, 3), (13, 5)] {
            check(role(ap, x, y) == .red && pixel(ap, x, y)?.followsBounce == false, "approval ! on (\(x),\(y))")
            check(role(PixelBot.frame(.approval, tick: 29), x, y) == .red, "approval ! still on @29")
            check(role(PixelBot.frame(.approval, tick: 30), x, y) == nil, "approval ! off @30")
            check(role(PixelBot.frame(.approval, tick: 60), x, y) == .red, "approval ! on again @60")
        }
        for (t, dy) in [(0, -1), (9, -1), (10, 0), (19, 0), (20, -1)] {
            check(PixelBot.frame(.approval, tick: t).dy == CGFloat(dy), "approval hop @\(t)")
        }

        // question
        let q0 = PixelBot.frame(.question, tick: 0)
        for (x, y) in [(11, 0), (12, 0), (13, 0), (13, 1), (12, 2), (13, 2), (12, 4)] {
            check(role(q0, x, y) == .cyan && pixel(q0, x, y)?.followsBounce == false, "question ? (\(x),\(y))")
        }
        for (x, y) in [(12, 6), (12, 7), (11, 8)] {
            check(role(q0, x, y) == .body, "question raised hand (\(x),\(y))")
        }
        for (x, y) in [(11, 10), (12, 10), (11, 11), (12, 11)] { check(role(q0, x, y) == nil, "question right arm removed") }
        for (x, y) in [(3, 10), (4, 10), (3, 11), (4, 11)] { check(role(q0, x, y) == .body, "question left arm kept") }
        check(role(q0, 3, 6) == nil && role(q0, 4, 8) == nil, "question left arm not raised")
        check(eye(q0, row: 6) == Array(repeating: .cyan, count: 4), "question top row")
        check(eye(q0, row: 7) == [.cyan, .cyan, .screen, .screen], "question looks left")
        check(eye(PixelBot.frame(.question, tick: 39), row: 7) == [.cyan, .cyan, .screen, .screen], "question left @39")
        check(eye(PixelBot.frame(.question, tick: 40), row: 7) == [.screen, .screen, .cyan, .cyan], "question looks right @40")
        check(eye(PixelBot.frame(.question, tick: 79), row: 7) == [.screen, .screen, .cyan, .cyan], "question right @79")
        check(eye(PixelBot.frame(.question, tick: 80), row: 7) == [.cyan, .cyan, .screen, .screen], "question left again @80")
        check(q0.dx == 0 && q0.dy == 0, "question rest")
        check(abs(PixelBot.frame(.question, tick: 45).dx - 0.5) < 0.0001, "question sway")

        // error
        let xMark = [(6, 6), (9, 6), (7, 7), (8, 7), (6, 8), (9, 8)]
        let er0 = PixelBot.frame(.error, tick: 0)
        for (x, y) in xMark { check(role(er0, x, y) == .red, "error x (\(x),\(y))") }
        for t in [86, 87, 88, 89, 176] {
            let f = PixelBot.frame(.error, tick: t)
            for (x, y) in xMark {
                check(role(f, x, y) == (y == 8 ? .body : .screen), "error crackle @\(t) (\(x),\(y))")
            }
            check(f.pixels.allSatisfy { $0.role != .red }, "error crackle: no red @\(t)")
        }
        check(role(PixelBot.frame(.error, tick: 86), 6, 8) == .body && role(PixelBot.frame(.error, tick: 86), 9, 8) == .body, "error head kept @86")
        check(role(er0, 6, 8) == .red && role(er0, 9, 8) == .red, "error x row 8 red @0")
        for t in [85, 90, 175] {
            check(role(PixelBot.frame(.error, tick: t), 6, 6) == .red, "error x lit @\(t)")
        }
        for (x, y) in [(7, 3), (8, 2), (9, 2), (9, 3)] { check(role(er0, x, y) == .gold, "error antenna (\(x),\(y))") }
        check(role(er0, 6, 2) == nil, "error: normal antenna removed")
        check(role(er0, 10, 2) == nil, "error spark off @0")
        for t in [44, 49, 94] { check(role(PixelBot.frame(.error, tick: t), 10, 2) == .red, "error spark @\(t)") }
        for t in [43, 50, 93] { check(role(PixelBot.frame(.error, tick: t), 10, 2) == nil, "error spark off @\(t)") }
        for (t, dx) in [(0, 1), (1, 1), (2, -1), (3, -1), (4, 1), (8, 1), (10, -1), (11, -1), (12, 0), (60, 0), (120, 1), (122, -1), (132, 0)] {
            check(PixelBot.frame(.error, tick: t).dx == CGFloat(dx), "error shake @\(t)")
        }
        check(PixelBot.frame(.error, tick: 5).dy == 0, "error no bounce")

        // pixelSize
        for (d, s, expected) in [(6.0, 2.0, 0.5), (12, 2, 1), (20, 2, 1.5), (58, 2, 5), (6, 1, 1), (1, 1, 1), (1, 2, 0.5)] {
            check(PixelBot.pixelSize(diameter: CGFloat(d), displayScale: CGFloat(s)) == CGFloat(expected), "pixelSize \(d)@\(s)")
        }

        print("PixelBotTests: \(count) checks passed")
    }
}
