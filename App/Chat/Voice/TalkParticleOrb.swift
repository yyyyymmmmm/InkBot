// Adapted from https://stringers.io/motion/code/swiftui/voice-particle-ring-orb.swift
import SwiftUI
import MetalKit
import simd

struct TalkParticleOrb: View {
    let level: (() -> Double)?
    var thinking = false
    var connecting = false
    var muted = false
    private var quiet: Bool { connecting || muted }
    var interrupt: (() -> Void)?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var stage = Stage()
    @State private var failed = false
    @State private var lastDrag: CGSize = .zero
    @GestureState private var touching = false

    var body: some View {
        GeometryReader { geo in
            if reduced || failed {
                Circle()
                    .stroke(Color.inkBotTint, style: StrokeStyle(lineWidth: 5, lineCap: .round, dash: [1, 8]))
                    .grayscale(connecting ? 1 : 0)
                    .animation(reduced || connecting ? nil : .linear(duration: 0.3), value: connecting)
                    .padding(geo.size.width * 0.23)
                    .contentShape(Circle())
                    .onTapGesture { interrupt?() }
            } else {
                SphereSurface(stage: stage, failed: $failed, level: level, light: scheme == .light,
                              thinking: thinking, connecting: connecting, muted: muted)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .contentShape(Circle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .updating($touching) { _, active, _ in active = true }
                            .onChanged { g in
                                guard !quiet else { return }
                                let st = stage
                                st.viewSize = geo.size
                                if !st.pressing {
                                    st.beganAt = g.time
                                    st.armed = interrupt != nil
                                    st.moved = false
                                }
                                st.moved = st.moved || abs(g.translation.width) + abs(g.translation.height) >= 12
                                st.pressing = true
                                let dx = Float(g.translation.width - lastDrag.width)
                                let dy = Float(g.translation.height - lastDrag.height)
                                lastDrag = g.translation
                                st.yaw = max(-0.9, min(0.9, st.yaw + dx * 0.006))
                                st.pitch = max(-0.9, min(0.9, st.pitch + dy * 0.006))
                                st.yawVel = st.yawVel * 0.6 + dx * 0.009 * 60 * 0.4
                                st.pitchVel = st.pitchVel * 0.6 + dy * 0.006 * 60 * 0.4
                            }
                            .onEnded { g in
                                let st = stage
                                st.pressing = false
                                lastDrag = .zero
                                if !quiet, !st.moved, abs(g.translation.width) + abs(g.translation.height) < 12 {
                                    st.viewSize = geo.size
                                    st.addTap(at: g.location)
                                    st.yawVel = 0; st.pitchVel = 0
                                    if st.armed && g.time.timeIntervalSince(st.beganAt) < 0.35 { interrupt?() }
                                }
                            }
                    )
            }
        }
        .allowsHitTesting(!quiet)
        .onChange(of: touching) {
            if !touching { stage.pressing = false; lastDrag = .zero }
        }
        .onChange(of: quiet) {
            if quiet { stage.pressing = false; stage.armed = false; lastDrag = .zero }
        }
        .accessibilityRepresentation {
            if let interrupt {
                Button(action: interrupt) {
                    Text(thinking ? String(localized: "Stop") : String(localized: "Interrupt"))
                }
                .accessibilityIdentifier("talk.orb.interrupt")
            }
        }
    }

    // MARK: - Shared clock / voice model

    static let loopPeriod: Double = 16.0 / 3.0


    @inline(__always) static func sstep(_ a: Double, _ b: Double, _ x: Double) -> Double {
        let t = min(max((x - a) / (b - a), 0), 1)
        return t * t * (3 - 2 * t)
    }

    struct Voice { var low = 0.0, mid = 0.0, high = 0.0, energy = 0.0 }

    /// Synthetic speech envelope, exactly periodic in p ∈ [0,1).
    static func voiceAt(_ pIn: Double) -> Voice {
        let p = pIn - floor(pIn)
        let tau = 2.0 * Double.pi
        // two phrases with a short breath in between
        let w1 = sstep(0.09, 0.15, p) * (1 - sstep(0.47, 0.56, p))
        let w2 = sstep(0.63, 0.68, p) * (1 - sstep(0.85, 0.94, p))
        let w = w1 + w2 * 0.9
        let e1 = sstep(0.07, 0.17, p) * (1 - sstep(0.47, 0.60, p))
        let e2 = sstep(0.61, 0.70, p) * (1 - sstep(0.85, 0.97, p))
        let energy = min(1, e1 + e2)
        let syl = 0.5 + 0.5 * sin(tau * 13 * p + 0.6)
        let slow = 0.5 + 0.5 * sin(tau * 4 * p + 2.1)
        let low = w * (0.42 + 0.58 * pow(syl, 1.4) * (0.55 + 0.45 * slow))
        let mid = w * pow(0.5 + 0.5 * sin(tau * 17 * p + 1.9), 2) * (0.6 + 0.4 * sin(tau * 3 * p) * sin(tau * 3 * p))
        let high = w * pow(0.5 + 0.5 * sin(tau * 29 * p + 0.3), 3) * (0.35 + 0.65 * (0.5 + 0.5 * sin(tau * 5 * p + 4.0)))
        return Voice(low: low, mid: mid, high: high, energy: energy)
    }

    struct Spring {
        var x = 0.0, velocity = 0.0
        let response: Double, zeta: Double
        mutating func step(_ dt: Double, target: Double) {
            let w = 2 * Double.pi / response
            velocity += (w * w * (target - x) - 2 * zeta * w * velocity) * dt
            x += velocity * dt
        }
    }

    /// Touch state shared between SwiftUI gestures and the renderer on the main thread.
    final class Stage {
        var light = false
        var connecting = false
        var readyAt: CFTimeInterval?
        var thinking = false
        var loudness = Spring(response: 0.16, zeta: 0.70)
        var morph = Spring(response: 0.92, zeta: 0.74)
        var touch = Spring(response: 0.30, zeta: 0.7)
        var level: (() -> Double)?
        var yaw: Float = 0, pitch: Float = 0
        var yawVel: Float = 0, pitchVel: Float = 0
        var pressing = false
        var beganAt = Date.distantPast
        var armed = false
        var moved = false
        var press: Float = 0
        var taps: [SIMD4<Float>] = Array(repeating: SIMD4<Float>(0, 0, 1, 99), count: 4)
        var tapIndex = 0
        var viewSize = CGSize(width: 390, height: 844)

        func addTap(at pt: CGPoint) {
            let w = Float(viewSize.width), h = Float(viewSize.height)
            let nx = Float(pt.x) / w * 2 - 1
            let ny = 1 - Float(pt.y) / h * 2
            taps[tapIndex] = SIMD4<Float>(nx, ny * h / w, 0, 0)
            tapIndex = (tapIndex + 1) % 4
        }
    }

    // MARK: - Shaders

    static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct U {
        float4 time;   // p, seconds, aspect(w/h), widthPx
        float4 voice;  // low, mid, high, energy
        float4 view;   // yaw, pitch, press, particleCount
        float4 appearance; // light, thinking, saturation, connection breath
        float4 taps[4];
    };

    struct VOut {
        float4 pos [[position]];
        float2 uv;
        float4 col;
    };

    static inline uint pcg(uint v) {
        uint s = v * 747796405u + 2891336453u;
        uint w = ((s >> ((s >> 28u) + 4u)) ^ s) * 277803737u;
        return (w >> 22u) ^ w;
    }
    static inline float hf(uint b, uint k) {
        return float(pcg(pcg(b) + k * 7919u) & 0xFFFFFFu) / 16777216.0;
    }
    static inline float h3(float3 p) {
        p = fract(p * float3(0.1031, 0.1030, 0.0973));
        p += dot(p, p.yxz + 33.33);
        return fract((p.x + p.y) * p.z);
    }
    static float vnoise(float3 x) {
        float3 i = floor(x), f = fract(x);
        f = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
        float a = mix(mix(mix(h3(i), h3(i + float3(1,0,0)), f.x),
                          mix(h3(i + float3(0,1,0)), h3(i + float3(1,1,0)), f.x), f.y),
                      mix(mix(h3(i + float3(0,0,1)), h3(i + float3(1,0,1)), f.x),
                          mix(h3(i + float3(0,1,1)), h3(i + float3(1,1,1)), f.x), f.y), f.z);
        return a * 2.0 - 1.0;
    }

    constant float TAU = 6.28318530718;
    constant float KSYM = 5.0;

    vertex VOut particleV(uint vid [[vertex_id]], uint iid [[instance_id]], constant U &u [[buffer(0)]]) {
        VOut o;
        float p = u.time.x;
        float aspect = u.time.z;
        float widthPx = u.time.w;

        uint base = iid / 5u;
        float copy = float(iid % 5u);
        float a0 = hf(base, 0u), a1 = hf(base, 1u), a2 = hf(base, 2u), a3 = hf(base, 3u);
        float a4 = hf(base, 4u), a5 = hf(base, 5u), a6 = hf(base, 6u), a7 = hf(base, 7u);
        float a8 = hf(base, 8u), a9 = hf(base, 9u);

        float low = u.voice.x, mid = u.voice.y, high = u.voice.z, energy = u.voice.w;
        float press = u.view.z;
        float ts = u.time.y;
        low = max(low, press * (0.70 + 0.30 * sin(ts * 15.0) * sin(ts * 6.3)));
        mid = max(mid, press * 0.6 * (0.5 + 0.5 * sin(ts * 21.0)));
        high = max(high, press * 0.5 * (0.5 + 0.5 * sin(ts * 29.0 + 1.0)));
        energy = max(energy, press);

        // slow orbit: integer multiples of 1/5 turn per loop -> seamless with 5 copies
        float m = a0 < 0.6 ? 1.0 : 2.0;
        float k1 = floor(1.0 + a4 * 3.0);
        float ang = TAU * (a1 + (copy + p * m) / KSYM) + 0.05 * sin(TAU * (p * k1 + a5));

        // soft-edged band around the ring radius
        float g = (a2 + a3 - 1.0) * (0.80 + 0.20 * a9);            // ~[-1,1], bell shaped
        float width = 0.30 + 0.05 * energy;
        float kick = 0.0;
        for (int i = 0; i < 4; i++) { float age = u.taps[i].w; kick += exp(-age * 4.0) * min(age * 8.0, 1.0) * step(age, 5.0); }
        float R = 1.0 + 0.16 * energy + 0.11 * low + 0.14 * kick + 0.012 * sin(TAU * p);
        float pulse = sin(TAU * 2.0 * p);
        R = mix(R, 1.0 + 0.073 * pulse, u.appearance.w);
        float breathe = 0.022 * sin(TAU * (p * k1 + a6));
        float kj = floor(5.0 + a8 * 9.0);
        float jit = (0.035 * low + 0.07 * mid + 0.08 * high) * sin(TAU * (p * kj + a7)) * (0.4 + 0.6 * a6);
        float r = R * (1.0 + g * width) + breathe + jit;

        float3 pos = float3(cos(ang) * r, sin(ang) * r, (a8 - 0.5) * 0.10);
        float yaw = u.view.x, pitch = u.view.y;
        float cy = cos(yaw), sy = sin(yaw), cx = cos(pitch), sx = sin(pitch);
        pos = float3(pos.x * cy + pos.z * sy, pos.y, -pos.x * sy + pos.z * cy);
        pos = float3(pos.x, pos.y * cx - pos.z * sx, pos.y * sx + pos.z * cx);

        float depth = 3.6 - pos.z * 0.36;
        float s = 0.53 * (1.0 - 0.18 * u.appearance.y) * 3.6 / depth;
        float2 c = float2(pos.x * s, pos.y * s * aspect);

        float2 rd = float2(pos.x, pos.y);
        float rl = length(rd);
        rd = rl > 1e-4 ? rd / rl : float2(0.0, 1.0);
        float2 tg = float2(-rd.y, rd.x);

        float stretch = 1.0 + (1.9 * energy * (0.35 + 0.65 * low) + 2.0 * kick) * (0.3 + 0.7 * a6);

        float scale = widthPx / 390.0;
        float px = (0.95 + 1.05 * a7 * a7) * scale * (3.6 / depth);
        float2 q = float2((vid & 1u) ? 1.0 : -1.0, (vid & 2u) ? 1.0 : -1.0);
        float2 pxToNdc = float2(2.0 / widthPx, 2.0 / widthPx * aspect);
        float2 off = (tg * q.x + rd * q.y * stretch) * px;
        o.pos = float4(c + off * pxToNdc, 0.0, 1.0);
        o.uv = q;

        float3 idleCol = mix(float3(.35,.74,1.), float3(.51,.48,1.), a5);
        float3 sc = mix(float3(0.34, 0.74, 1.00), float3(0.38, 0.40, 1.00), smoothstep(0.15, 0.85, a5));
        sc = mix(sc, float3(0.80, 0.93, 1.00), step(0.88, a4));
        float3 col = mix(idleCol, sc, smoothstep(0.05, 0.85, energy));

        bool day = u.appearance.x > 0.5;
        if (day) {
            float3 cool = mix(float3(.16,.30,.83), float3(.21,.63,.99), smoothstep(.08,.98,a5));
            float3 live = mix(float3(.28,.22,.81), float3(.06,.62,.97), smoothstep(.18,.96,a5));
            col = mix(cool, live, energy);
        }
        col = mix(col, day ? float3(.32,.24,.76) : float3(.60,.57,1.), u.appearance.y * .7);
        float gray = dot(col, float3(.2126, .7152, .0722));
        col = mix(float3(gray), col, u.appearance.z);
        float tw = 0.62 + 0.38 * sin(TAU * (p * floor(2.0 + a0 * 4.0) + a1));
        float edge = 1.0 - 0.35 * abs(g);
        float b = tw * edge * (0.74 + 0.22 * low) / sqrt(stretch);
        b *= mix(1.0, 0.76 + 0.19 * pulse, u.appearance.w);
        o.col = float4(col, b * (day ? 1.78 : 1.35));
        return o;
    }

    fragment float4 particleF(VOut in [[stage_in]]) {
        float r2 = dot(in.uv, in.uv);
        float a = max(0.0, exp(-r2 * 3.4) - 0.0334);
        return float4(in.col.rgb, saturate(in.col.a * a));
    }
    """

    // MARK: - Renderer

    struct Uniforms {
        var time = SIMD4<Float>(repeating: 0)
        var voice = SIMD4<Float>(repeating: 0)
        var view = SIMD4<Float>(repeating: 0)
        var appearance = SIMD4<Float>(repeating: 0)
        var taps: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>) =
            (SIMD4<Float>(0, 0, 1, 99), SIMD4<Float>(0, 0, 1, 99), SIMD4<Float>(0, 0, 1, 99), SIMD4<Float>(0, 0, 1, 99))
    }

    @MainActor final class Renderer: NSObject, MTKViewDelegate {
        let stage: Stage
        let appStart = CACurrentMediaTime()
        let device: MTLDevice
        let queue: MTLCommandQueue
        var particlePSO: MTLRenderPipelineState!
        var last = CACurrentMediaTime()
        let particleCount = 9000

        init?(view: MTKView, stage: Stage) {
            self.stage = stage
            guard let dev = view.device, let q = dev.makeCommandQueue() else { return nil }
            device = dev
            queue = q
            super.init()
            view.device = dev
            view.colorPixelFormat = .bgra8Unorm
            view.preferredFramesPerSecond = 60
            view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            view.isPaused = false
            view.enableSetNeedsDisplay = false
            do {
                let lib = try dev.makeLibrary(source: TalkParticleOrb.shaderSource, options: nil)
                let pd = MTLRenderPipelineDescriptor()
                pd.vertexFunction = lib.makeFunction(name: "particleV")
                pd.fragmentFunction = lib.makeFunction(name: "particleF")
                let ca = pd.colorAttachments[0]!
                ca.pixelFormat = view.colorPixelFormat
                ca.isBlendingEnabled = true
                ca.sourceRGBBlendFactor = .sourceAlpha
                ca.destinationRGBBlendFactor = .oneMinusSourceAlpha
                ca.sourceAlphaBlendFactor = .one
                ca.destinationAlphaBlendFactor = .oneMinusSourceAlpha
                particlePSO = try dev.makeRenderPipelineState(descriptor: pd)
            } catch {
                // The enclosing view falls back to a static symbol.
                return nil
            }
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        func draw(in view: MTKView) {
            guard let rpd = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
                  let cmd = queue.makeCommandBuffer() else { return }
            let now = CACurrentMediaTime()
            let frameInterval = now - last
            let dt = Float(min(0.05, frameInterval))
            last = now
            let t = now - appStart
            let p = (t / TalkParticleOrb.loopPeriod).truncatingRemainder(dividingBy: 1)
            // The original loop is preview-only. Use the shader's native press envelope for live audio.
            let v = stage.level == nil ? TalkParticleOrb.voiceAt(p) : Voice()
            let sample = stage.connecting ? 0 : (stage.level?() ?? 0)
            let level = sample.isFinite ? min(1, max(0, sample)) : 0
            // Integrate Stringers' springs at 240 Hz. The actual call replaces the scripted syllables.
            var remaining = min(0.25, max(0, frameInterval))
            while remaining > 0 {
                let h = min(remaining, 1.0 / 240.0)
                stage.loudness.step(h, target: level)
                stage.morph.step(h, target: stage.thinking ? 1 : 0)
                stage.touch.step(h, target: stage.pressing ? 1 : 0)
                remaining -= h
            }

            let st = stage
            st.press += ((st.pressing ? 1 : 0) - st.press) * (1 - exp(-dt * (st.pressing ? 5 : 3)))
            if !st.pressing {
                st.yaw += st.yawVel * dt
                st.pitch += st.pitchVel * dt
                let damp = exp(-dt * 2.2)
                st.yawVel *= damp; st.pitchVel *= damp
                let back = 1 - exp(-dt * 1.4)
                st.yaw -= st.yaw * back
                st.pitch -= st.pitch * back
            }
            for i in 0..<4 { st.taps[i].w += dt }

            let size = view.drawableSize
            var u = Uniforms()
            u.time = SIMD4<Float>(Float(p), Float(t.truncatingRemainder(dividingBy: 600)), Float(size.width / max(1, size.height)), Float(size.width))
            u.voice = SIMD4<Float>(Float(v.low), Float(v.mid), Float(v.high), Float(v.energy))
            // Only an actual phase change starts the fade, never an elapsed-time or caption refresh.
            let fade = st.readyAt.map { Float(min(1, max(0, (now - $0) / 0.3))) } ?? 1
            let color: Float = st.connecting ? 0 : fade
            u.appearance = SIMD4<Float>(st.light ? 1 : 0, Float(st.morph.x), color, 1 - color)
            let input = max(Float(st.loudness.x), st.press, Float(st.touch.x) * 0.35)
            u.view = SIMD4<Float>(st.yaw, st.pitch, input, Float(particleCount))
            u.taps = (st.taps[0], st.taps[1], st.taps[2], st.taps[3])

            guard let enc = cmd.makeRenderCommandEncoder(descriptor: rpd) else { return }
            enc.setVertexBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 0)
            enc.setRenderPipelineState(particlePSO)
            enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: particleCount)
            enc.endEncoding()
            cmd.present(drawable)
            cmd.commit()
        }
    }

    struct SphereSurface: UIViewRepresentable {
        let stage: Stage
        @Binding var failed: Bool
        let level: (() -> Double)?
        let light: Bool
        let thinking: Bool
        let connecting: Bool
        let muted: Bool
        final class Surface: MTKView {
            var muted = false
            override func didMoveToWindow() {
                super.didMoveToWindow()
                let center = NotificationCenter.default
                center.removeObserver(self, name: UIScene.didActivateNotification, object: nil)
                center.removeObserver(self, name: UIScene.willDeactivateNotification, object: nil)
                guard let scene = window?.windowScene else { isPaused = true; return }
                center.addObserver(self, selector: #selector(resumeDrawing), name: UIScene.didActivateNotification, object: scene)
                center.addObserver(self, selector: #selector(pauseDrawing), name: UIScene.willDeactivateNotification, object: scene)
                isPaused = muted || scene.activationState != .foregroundActive
                if muted { setNeedsDisplay() }
            }
            @objc private func resumeDrawing() { isPaused = muted }
            @objc private func pauseDrawing() { isPaused = true }
        }
        final class Coordinator { var renderer: Renderer? }
        func makeCoordinator() -> Coordinator { Coordinator() }
        func makeUIView(context: Context) -> MTKView {
            let view = Surface(frame: .zero, device: MTLCreateSystemDefaultDevice())
            view.isOpaque = false
            view.layer.isOpaque = false
            view.backgroundColor = .clear
            context.coordinator.renderer = Renderer(view: view, stage: stage)
            if context.coordinator.renderer == nil {
                Task { @MainActor in failed = true }
            }
            view.delegate = context.coordinator.renderer
            return view
        }
        func updateUIView(_ uiView: MTKView, context: Context) {
            stage.level = level
            stage.light = light
            stage.thinking = thinking
            if stage.connecting != connecting {
                stage.connecting = connecting
                stage.readyAt = connecting || muted ? nil : CACurrentMediaTime()
            }
            if let surface = uiView as? Surface, surface.muted != muted {
                surface.muted = muted
                surface.isPaused = muted || surface.window?.windowScene?.activationState != .foregroundActive
                surface.enableSetNeedsDisplay = muted
                if muted { stage.readyAt = nil; surface.setNeedsDisplay() }
            }
        }
        static func dismantleUIView(_ view: MTKView, coordinator: Coordinator) {
            view.isPaused = true
            view.delegate = nil
            coordinator.renderer = nil
        }
    }

}

/// The toggle lasts for this call, including minimize/restore. It never changes recording or ASR.
@Observable @MainActor final class TalkOrbCaptions {
    var enabled = true
    var heard = ""
    var reply = ""

    func receive(_ fragment: LiveTranscriptFragment) {
        if fragment.speaker == .user {
            reply = ""
        } else {
            reply = String((reply + fragment.text).suffix(640))
        }
    }

    static func canInterrupt(_ phase: TalkDockView.Phase) -> Bool {
        phase == .speaking || phase == .thinking
    }

    func line(for phase: TalkDockView.Phase) -> String? {
        guard enabled else { return nil }
        let text: String
        switch phase {
        case .listening, .stillListening, .transcribing: text = heard
        case .speaking: text = reply
        default: return nil
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : String(trimmed.suffix(640))
    }

    static func status(_ phase: TalkDockView.Phase) -> String {
        switch phase {
        case .starting: String(localized: "Connecting voice")
        case .listening, .stillListening: String(localized: "I’m listening")
        case .lostSpeech: String(localized: "Please say that again")
        case .transcribing: String(localized: "Processing speech")
        case .thinking: String(localized: "Thinking it over")
        case .speaking: String(localized: "Voice reply")
        case .muted: String(localized: "Muted")
        case .reconnecting: String(localized: "Reconnecting…")
        }
    }
}

/// A presentation of the current conversation. Audio stays with TalkController when minimized.
struct TalkOrbScreen: View {
    let name: String
    let avatar: HeadImage
    let phase: TalkDockView.Phase
    let captions: TalkOrbCaptions
    let muted: Bool
    let problem: String?
    let level: () -> Double
    let elapsed: TimeInterval
    let minimize: () -> Void
    let mute: () -> Void
    let interrupt: () -> Void
    let end: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @ScaledMetric(relativeTo: .title3) private var captionHeight: CGFloat = 76
    @State private var clippedAbove = false

    var body: some View {
        GeometryReader { geo in
            let landscape = geo.size.height < 425 && geo.size.width > geo.size.height
            VStack(spacing: 0) {
                header
                if landscape {
                    HStack(spacing: 0) {
                        orb
                        VStack(spacing: 8) {
                            subtitle
                            controls
                        }
                        .frame(width: geo.size.width * 0.53)
                    }
                } else {
                    orb
                    subtitle.frame(height: min(geo.size.height * 0.25, captionHeight))
                    controls.padding(.top, min(24, geo.size.height * 0.025))
                }
            }
            .padding(.top, 6)
            .padding(.bottom, landscape ? 6 : min(42, geo.size.height * 0.052))
        }
        .foregroundStyle(Color.inkBotLabel)
        .background(Color.inkBotPage.ignoresSafeArea())
        .accessibilityAction(.escape, minimize)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            Button(action: minimize) {
                Image(systemName: "chevron.down")
                    .font(Font.inkBot(.body, weight: .medium))
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .background(Color.inkBotGroupedCard, in: Circle())
            .overlay(Circle().strokeBorder(Color.inkBotStroke, lineWidth: 0.5))
            .accessibilityLabel(String(localized: "Minimize"))
            .accessibilityIdentifier("talk.orb.minimize")
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    avatar.accessibilityHidden(true)
                    Text(verbatim: name)
                        .font(Font.inkBot(.callout, weight: .semibold))
                        .lineLimit(1).truncationMode(.middle)
                        .accessibilityAddTraits(.isHeader)
                }
                .padding(.leading, InkBotSpace.s6).padding(.trailing, InkBotSpace.s12)
                .frame(minHeight: 36)
                .background(Color.inkBotGroupedCard, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.inkBotStroke, lineWidth: 0.5))
                .frame(maxWidth: 190)
                Text(verbatim: (elapsed < 600 ? "0" : "") + TalkDockState.formatElapsed(elapsed))
                    .font(Font.inkBot(.footnote)).monospacedDigit()
                    .foregroundStyle(Color.inkBotLabel2)
            }
            .padding(.top, 4)
            .frame(maxWidth: .infinity)
            TalkOrbRoute()
                .frame(width: 44, height: 44)
                .background(Color.inkBotGroupedCard, in: Circle())
                .overlay(Circle().strokeBorder(Color.inkBotStroke, lineWidth: 0.5).allowsHitTesting(false))
        }
        .padding(.horizontal, 20)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private var orb: some View {
        let silent = phase == .muted
        return GeometryReader { area in
            let side = min(480, area.size.width, area.size.height)
            TalkParticleOrb(level: level, thinking: phase == .thinking, connecting: phase.awaitingVoiceConnection, muted: silent,
                            interrupt: TalkOrbCaptions.canInterrupt(phase) ? interrupt : nil)
                .frame(width: side, height: side)
                .opacity(silent ? 0.55 : 1)
                .animation(reduced ? nil : .linear(duration: 0.3), value: silent)
                .position(x: area.size.width / 2, y: area.size.height / 2)
        }
    }

    private var subtitle: some View {
        let line = captions.line(for: phase)
        let text = problem ?? line ?? TalkOrbCaptions.status(phase)
        let isCaption = problem == nil && line != nil
        return VStack(spacing: InkBotSpacing.titleGap) {
            ScrollView(.vertical) {
                VStack(spacing: InkBotSpacing.titleGap) {
                    Text(verbatim: text)
                        .font(Font.inkBot(isCaption ? .title3 : .body, weight: .medium))
                        .accessibilityIdentifier("talk.orb.status")
                    if phase.awaitingVoiceConnection && problem == nil {
                        Text(phase.connectionHint)
                            .font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                    }
                }
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
            }
            .defaultScrollAnchor(phase.awaitingVoiceConnection ? .top : .bottom)
            .defaultScrollAnchor(.center, for: .alignment)
            .scrollBounceBehavior(.basedOnSize)
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top > 1
            } action: { _, above in
                clippedAbove = above
            }
            .mask {
                // Keep a partially scrolled previous line from leaving a row of dots above the subtitle.
                LinearGradient(stops: [
                    .init(color: clippedAbove ? .clear : .inkBotLabel, location: 0),
                    .init(color: .inkBotLabel, location: 0.13)
                ], startPoint: .top, endPoint: .bottom)
            }
            .id(phase)
            .transition(.opacity)
            if muted && phase != .muted && !phase.awaitingVoiceConnection {
                Label(String(localized: "Muted"), systemImage: "mic.slash")
                    .font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
            }
        }
        .padding(.horizontal, InkBotSpacing.sectionGap)
        .animation(reduced ? nil : .spring(response: 0.45, dampingFraction: 0.9), value: phase)
    }

    private var controls: some View {
        HStack(alignment: .top, spacing: 0) {
            key(muted ? "mic.slash.fill" : "mic", muted ? String(localized: "Unmute") : String(localized: "Mute"),
                "mute", selected: muted, action: mute)
                .disabled(phase.awaitingVoiceConnection)
                .opacity(phase.awaitingVoiceConnection ? 0.45 : 1)
            key("phone.down.fill", String(localized: "Hang Up"), "end", action: end)
            key(captions.enabled ? "captions.bubble.fill" : "captions.bubble",
                String(localized: "Captions"), "captions", selected: captions.enabled) {
                captions.enabled.toggle()
            }
            .accessibilityValue(captions.enabled ? String(localized: "On") : String(localized: "Off"))
        }
        .frame(maxWidth: 306)
        .padding(.horizontal, 8)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func key(_ symbol: String, _ title: String, _ id: String, selected: Bool = false,
                     action: @escaping () -> Void) -> some View {
        let hang = id == "end"
        let fill: Color = hang ? .inkBotRed : selected ? .inkBotLabel : .inkBotControl
        return Button(action: action) {
            VStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(Font.inkBot(.title2, weight: .medium))
                    .foregroundStyle(hang || selected ? Color.inkBotPage : Color.inkBotLabel)
                    .frame(width: 60, height: 60)
                    .background(fill, in: Circle())
                    .contentTransition(reduced ? .identity : .symbolEffect(.replace))
                Text(verbatim: title)
                    .font(Font.inkBot(.subheadline, weight: .medium))
                    .foregroundStyle(hang ? Color.inkBotRed : Color.inkBotLabel2)
                    .lineLimit(1).minimumScaleFactor(0.76)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(OrbPressStyle())
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("talk.orb." + id)
    }
}

private struct OrbPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduced
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduced ? 0.93 : 1)
            .opacity(configuration.isPressed ? 0.76 : 1)
            .animation(reduced ? nil : .spring(response: 0.34, dampingFraction: 0.45), value: configuration.isPressed)
    }
}

private struct TalkOrbRoute: UIViewRepresentable {
    func makeUIView(context: Context) -> TalkRouteButton {
        let button = TalkRouteButton(compact: true)
        button.tintColor = ChatPalette.label
        button.accessibilityIdentifier = "talk.orb.route"
        return button
    }
    func updateUIView(_ uiView: TalkRouteButton, context: Context) {}
}

#if DEBUG
#Preview("Voice particle orb") {
    TalkParticleOrb(level: nil).background(Color.inkBotPage)
}
#endif
