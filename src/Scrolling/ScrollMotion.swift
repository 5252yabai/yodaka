import AppKit
import Carbon

struct ScrollMotion {
    // Round cumulative travel, so a tap covers the same distance at 60 and 120 Hz.
    private struct Step {
        let distance: Int32
        enum Curve { case line, page, instant }
        let curve: Curve
        var elapsed: TimeInterval = 0
        var sent: Int32 = 0
        var brake: TimeInterval?

        mutating func advance(_ dt: TimeInterval, holding: Bool) -> Int32 {
            // Reach 600 points/s in 40 ms. A tap eases to the same endpoint
            // as the initial 120 ms of a hold, without jumping on key-up.
            if !holding && brake == nil { brake = max(0.06,elapsed) }
            elapsed += dt
            let progress: Double
            switch curve {
            case .instant:
                progress = 1
            case .page:
                let x = min(1,elapsed/0.22)
                progress = x*x*(3-2*x)
            case .line:
                if elapsed < 0.04 {
                    progress = 0.2 * pow(elapsed/0.04,2)
                } else if let brake, elapsed > brake, brake < ScrollMotion.rampDuration {
                    let remaining = ScrollMotion.rampDuration-brake
                    let x = min(1,(elapsed-brake)/(2*remaining))
                    progress = 1 - 10*remaining*(1-x)*(1-x)
                } else {
                    progress = min(1,10*(elapsed-0.02))
                }
            }
            let next = Int32((Double(distance)*progress).rounded())
            defer { sent = next }
            return next - sent
        }
    }

    static func jumpProgress(_ fraction: Double, web: Bool) -> Double {
        // Web panes rarely expose the distance. Start slowly even for a long document.
        web ? pow(fraction,5) : fraction*fraction*(3-2*fraction)
    }

    private static let rampDuration = 0.12
    private var steps = [Step]()
    private var remainder = 0.0
    private(set) var held: UInt16?
    private(set) var direction: Int32 = 0
    var cruising: Bool { steps.isEmpty && held != nil }
    var moving: Bool { !steps.isEmpty || held != nil }

    mutating func release(_ code: UInt16) {
        if code == held { held = nil }
    }

    static func direction(for code: UInt16) -> Int32? {
        switch Int(code) {
        case kVK_ANSI_J,kVK_DownArrow,kVK_ANSI_D: -1
        case kVK_ANSI_K,kVK_UpArrow,kVK_ANSI_U: 1
        default: nil
        }
    }

    mutating func press(_ code: UInt16, height: CGFloat?, animated: Bool, continuous: Bool) {
        guard let sign = Self.direction(for:code) else { return }
        let page = code == kVK_ANSI_D || code == kVK_ANSI_U
        let distance: Int32
        if page {
            guard let height else { return }
            distance = Int32((height/2).rounded())
        } else {
            distance = 60
        }
        if direction != sign { self = ScrollMotion() }
        direction = sign
        held = !page && continuous ? code : nil
        let curve: Step.Curve = animated ? (page ? .page : .line) : .instant
        steps.append(Step(distance:sign*distance,curve:curve))
    }

    mutating func tick(elapsed: TimeInterval) -> Int32 {
        let dt = min(0.032,max(0,elapsed))
        var delta: Int32 = 0
        var cruiseTime = dt
        if let latest = steps.last {
            // The last frame of the ramp can also contain part of the cruise.
            // Carry that fraction through instead of leaving a short step.
            cruiseTime = min(dt,max(0,latest.elapsed + dt - Self.rampDuration))
            for i in steps.indices {
                delta += steps[i].advance(dt,holding:held != nil && i == steps.count-1)
            }
            let holding = held != nil
            steps.removeAll { $0.sent == $0.distance && (!holding || $0.elapsed >= Self.rampDuration) }
        }
        if held != nil && cruiseTime > 0 {
            let travel = cruiseTime * 600 + remainder
            remainder = travel - travel.rounded()
            delta += direction * Int32(travel.rounded())
        }
        return delta
    }
}
