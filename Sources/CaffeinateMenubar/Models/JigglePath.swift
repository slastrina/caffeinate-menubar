import CoreGraphics
import Foundation

/// Generates a human-looking cursor path for one "keep active" burst.
///
/// The path wanders through 2–4 random waypoints 60–260 pt apart, following
/// curved (cubic Bézier) segments with ease-in/ease-out timing and a little
/// per-point jitter, then returns exactly to where it started so the cursor is
/// where the user left it when they come back.
enum JigglePath {
    static let waypointCountRange: ClosedRange<Int> = 2...4
    static let waypointDistanceRange: ClosedRange<Double> = 60...260

    static func make<R: RandomNumberGenerator>(
        from origin: CGPoint,
        within bounds: CGRect,
        using rng: inout R
    ) -> [CGPoint] {
        let area = bounds.insetBy(dx: 2, dy: 2)
        let home = clamp(origin, to: area)

        var anchors = [home]
        var current = home
        for _ in 0..<Int.random(in: waypointCountRange, using: &rng) {
            let angle = Double.random(in: 0..<(2 * .pi), using: &rng)
            let distance = Double.random(in: waypointDistanceRange, using: &rng)
            let target = clamp(
                CGPoint(x: current.x + cos(angle) * distance, y: current.y + sin(angle) * distance),
                to: area
            )
            anchors.append(target)
            current = target
        }
        anchors.append(home)

        var points: [CGPoint] = []
        for (start, end) in zip(anchors, anchors.dropFirst()) {
            points.append(contentsOf: segment(from: start, to: end, within: area, using: &rng))
        }
        if points.last != home {
            points.append(home)
        }
        return points
    }

    private static func segment<R: RandomNumberGenerator>(
        from a: CGPoint,
        to b: CGPoint,
        within area: CGRect,
        using rng: inout R
    ) -> [CGPoint] {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let length = hypot(dx, dy)
        guard length >= 1 else { return [] }

        // Unit normal to the straight line — control points are pushed along
        // it so each segment bows to one side (or S-curves) like a real hand.
        let nx = -dy / length
        let ny = dx / length
        let bend1 = Double.random(in: -0.45...0.45, using: &rng) * length
        let bend2 = Double.random(in: -0.45...0.45, using: &rng) * length
        let c1 = CGPoint(x: a.x + dx * 0.33 + nx * bend1, y: a.y + dy * 0.33 + ny * bend1)
        let c2 = CGPoint(x: a.x + dx * 0.66 + nx * bend2, y: a.y + dy * 0.66 + ny * bend2)

        let steps = max(6, min(45, Int(length / 7) + Int.random(in: -2...2, using: &rng)))
        var result: [CGPoint] = []
        result.reserveCapacity(steps)
        for i in 1...steps {
            let t = Double(i) / Double(steps)
            let eased = t * t * (3 - 2 * t)
            var p = cubic(a, c1, c2, b, eased)
            if i < steps {
                p.x += Double.random(in: -1.5...1.5, using: &rng)
                p.y += Double.random(in: -1.5...1.5, using: &rng)
            }
            result.append(clamp(p, to: area))
        }
        return result
    }

    private static func cubic(_ p0: CGPoint, _ p1: CGPoint, _ p2: CGPoint, _ p3: CGPoint, _ t: Double) -> CGPoint {
        let u = 1 - t
        let a = u * u * u
        let b = 3 * u * u * t
        let c = 3 * u * t * t
        let d = t * t * t
        return CGPoint(
            x: a * p0.x + b * p1.x + c * p2.x + d * p3.x,
            y: a * p0.y + b * p1.y + c * p2.y + d * p3.y
        )
    }

    static func clamp(_ p: CGPoint, to rect: CGRect) -> CGPoint {
        CGPoint(
            x: min(max(p.x, rect.minX), rect.maxX),
            y: min(max(p.y, rect.minY), rect.maxY)
        )
    }
}
