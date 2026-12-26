// Interactive motion from https://stringers.io/motion/code/swiftui/swipe-to-action-spring-row.swift.
// Keep positions and speeds on the same 346-point artboard, including for a one-action rail.
// The row never chooses or executes an action. That requires a separate tap.
import Observation
import UIKit

nonisolated enum SwipeMotion {
    static let open = 184.0
    static let limit = 30.0
    static let timeout = 4.5

    @MainActor static var enabled: Bool {
        UIDevice.current.userInterfaceIdiom == .phone && !InkBotMotion.reduced && !InkBotAccessibility.assistiveTouching
    }

    static func width(_ count: Int, in available: CGFloat) -> CGFloat {
        guard count > 0, available > 0 else { return 0 }
        let preferred: CGFloat = count == 1 ? 98 : count == 2 ? CGFloat(open) : 10 + CGFloat(count) * 82
        return min(available * 0.80, preferred)
    }

    static func unit(_ x: Double) -> Double { max(0, min(1, x)) }

    static func gate(_ x: Double, _ start: Double, _ end: Double) -> Double {
        let u = unit((x - start) / (end - start))
        return u * u * (3 - 2 * u)
    }

    static func rise(_ t: Double, _ period: Double = 0.33, _ damping: Double = 0.8) -> Double {
        Motion().spring(to: 1, at: t, period, damping).x
    }

    struct Motion: Equatable, Sendable {
        var x = 0.0
        var v = 0.0

        // Analytic spring. Sampling the same time gives the same position at 60 Hz and 120 Hz.
        func spring(to target: Double, at t: Double, _ period: Double, _ damping: Double) -> Motion {
            if t <= 0 { return self }
            let w = 2 * Double.pi / period
            let a = w * damping
            if a * t > 12 { return Motion(x: target) }
            let b = sqrt(w * w - a * a)
            let d = x - target
            let e = exp(-a * t)
            let c = cos(b * t), s = sin(b * t) / b
            return Motion(x: target + e * (d * c + (v + a * d) * s),
                          v: e * (v * c - (a * v + w * w * d) * s))
        }

        var resisted: Motion { resisted(below: 0, above: SwipeMotion.open) }

        private func resisted(below low: Double, above high: Double) -> Motion {
            if (low...high).contains(x) { return self }
            let anchor = x < low ? low : high
            let length = x < low ? 12 + low : SwipeMotion.open + limit - high
            let gain = length / (length + abs(x - anchor))
            // Scale velocity by the derivative of the rubber band too.
            return Motion(x: anchor + (x - anchor) * gain, v: v * gain * gain)
        }

        /// Inverting the rubber band keeps a spring under the finger when caught in mid-flight.
        var fingerPosition: Double {
            let anchor = x < 0 ? 0 : SwipeMotion.open
            if x >= 0 && x <= anchor { return x }
            let length = x < 0 ? 12.0 : limit
            return anchor + (x - anchor) / max(0.02, 1 - abs(x - anchor) / length)
        }

        var shouldOpen: Bool { x + 0.125 * v > SwipeMotion.open * 0.48 }

        func released(_ t: Double, open: Bool) -> Motion {
            let target = open ? SwipeMotion.open : 0
            let nearStop = abs(x - target) < 36
            let value = spring(to: target, at: t, nearStop ? 0.36 : 0.43, nearStop ? 0.54 : 0.78)
            // Apply resistance only to new overshoot.
            return value.resisted(below: min(0, x), above: max(SwipeMotion.open, x))
        }
    }

    struct Frame: Equatable, Sendable {
        var pull = Motion()
        var touch = 0.0
        var travel: Double { min(open + limit, max(-12, pull.x)) }
        var lift: Double {
            let exposed = gate(travel, 0, 99)
            return exposed + 0.32 * touch * (1 - exposed)
        }

        func distance(stop: CGFloat) -> CGFloat { CGFloat(travel / open) * stop }

        /// Public order matches trailing UIKit actions. The inner disk receives the first
        /// 30 points. The gap opens after both disks exist, then each grows into its label.
        func pills(count: Int, stop: CGFloat) -> [Pill] {
            guard count > 0 else { return [] }
            let span = max(0, Double(distance(stop: stop)) - 10)
            let gap = 6 * gate(span, 32, 64)
            var usable = max(0, span - gap * Double(count - 1))
            var edge = 12 + span
            var result: [Pill] = []
            result.reserveCapacity(count)
            for index in (0..<count).reversed() {
                let bias = min(15, usable / 2) * (1 - gate(usable, 30, 166))
                let share = index == 0 ? usable : min(usable, usable / Double(index + 1) + bias + 4 * gate(usable, 30, 155))
                edge -= share
                result.append(Pill(width: share, offset: edge, inner: index > 0, frame: self))
                usable -= share
                edge -= gap
            }
            result.reverse()
            return result
        }
    }

    struct Pill: Equatable, Sendable {
        let width: Double
        /// From the right edge of the whole row to the right edge of this pill.
        let offset: Double
        let inner: Bool
        let frame: Frame
        private var speed: Double { unit(abs(frame.pull.v) / 760) }
        private var stretch: Double { unit((frame.travel - open) / limit) }
        var alpha: Double { gate(width, 1, 12) }
        var reveal: Double { inner ? gate(width, 41, 79) : gate(width, 45, 76) }
        var icon: Double { gate(width, 13, 36) }
        var text: Double { gate(reveal, 0.58, 0.97) }
        var depth: Double { 1 + 0.36 * stretch + 0.24 * speed }
        var highlight: Double { unit(width / 90) * (0.38 + 0.62 * speed) }
        var sweep: Double { unit(frame.travel / 210) * 0.36 }

        func height(_ down: Double) -> Double {
            let tension = speed * (inner ? 4.5 : 3.2) + 5.5 * stretch
            return min(width, 46 - tension + 1.5 * down) * (1 - 0.175 * down)
        }
    }
}

/// Only moving rows own a display link. The open detent sleeps until the user
/// touches it or the reference's inactivity timer requests a close.
@MainActor @Observable final class SwipePlayer {
    private(set) var frame = SwipeMotion.Frame()
    private(set) var isOpen = false
    @ObservationIgnored var draw: ((SwipeMotion.Frame) -> Void)?
    @ObservationIgnored var didClose: (() -> Void)?
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var timeout: Task<Void, Never>?
    @ObservationIgnored private var initial = SwipeMotion.Motion()
    @ObservationIgnored private var scale = 1.0
    @ObservationIgnored private var origin = 0.0
    @ObservationIgnored private var started = 0.0
    @ObservationIgnored private var lastMovement = 0.0
    @ObservationIgnored private var target: Bool?

    func begin(stop: CGFloat) {
        timeout?.cancel()
        pause()
        target = nil
        scale = SwipeMotion.open / max(1, Double(stop))
        origin = frame.pull.fingerPosition
        started = CACurrentMediaTime()
        isOpen = true
    }

    /// Positive translation and speed mean a drag to the left. Release decides
    /// between the two detents, even for a flick that crosses the entire row.
    func drag(_ delta: CGFloat, velocity: CGFloat, ended: Bool) {
        guard isOpen, target == nil else { return }
        let x = origin + Double(delta) * scale
        let v = Double(velocity) * scale
        initial = SwipeMotion.Motion(x: x, v: ended ? max(-1450, min(1450, v)) : v).resisted
        lastMovement = CACurrentMediaTime()
        if ended {
            publish(.init(pull: initial, touch: 1))
            settle(x > 0 && initial.shouldOpen)
        } else {
            play()
            step()
        }
    }

    func settle(_ open: Bool) {
        timeout?.cancel()
        initial = frame.pull
        target = open
        started = CACurrentMediaTime()
        if open {
            isOpen = true
            timeout = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(SwipeMotion.timeout)) } catch { return }
                guard !Task.isCancelled else { return }
                self?.settle(false)
            }
        }
        if InkBotMotion.reduced { finish(open) } else { play() }
    }

    /// Synchronous teardown for reuse, dismissal and commits. Only a completed
    /// animated close should call back into the row's owner.
    func reset() {
        timeout?.cancel()
        timeout = nil
        pause()
        target = nil
        isOpen = false
        publish(.init())
    }

    private func publish(_ next: SwipeMotion.Frame) {
        guard next != frame else { return }
        frame = next
        draw?(next)
    }

    private func finish(_ open: Bool) {
        pause()
        if open {
            publish(.init(pull: .init(x: SwipeMotion.open)))
        } else {
            reset()
            didClose?()
        }
    }

    private func play() {
        guard link == nil, !InkBotMotion.reduced else { return }
        let proxy = InkBotDisplayLinkProxy(owner: self) { player, _ in player.step() }
        let ticker = CADisplayLink(target: proxy, selector: #selector(InkBotDisplayLinkProxy.tick(_:)))
        ticker.preferredFrameRateRange = InkBotMotion.smoothFrameRate
        link = ticker
        ticker.add(to: .main, forMode: .common)
    }

    private func pause() {
        link?.invalidate()
        link = nil
    }

    private func step() {
        let now = CACurrentMediaTime()
        let age = now - started
        if let target {
            let pull = initial.released(age, open: target)
            let touch = 1 - SwipeMotion.rise(age, 0.27)
            let atRest = touch == 0 && pull.v == 0 && pull.x == (target ? SwipeMotion.open : 0)
            if InkBotMotion.reduced || age >= 1.25 || atRest {
                finish(target)
                return
            }
            publish(.init(pull: pull, touch: touch))
        } else {
            let idle = now - lastMovement
            var pull = initial
            pull.v *= exp(-max(0, idle - 0.016) * 28)
            if InkBotMotion.reduced || (age > 0.55 && idle > 0.55) {
                pause()
                pull.v = 0
            }
            publish(.init(pull: pull, touch: SwipeMotion.rise(age, 0.21, 0.78)))
        }
    }
}
