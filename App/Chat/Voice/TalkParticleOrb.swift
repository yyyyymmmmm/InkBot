// Adapted from https://stringers.io/motion/code/swiftui/voice-particle-ring-orb.swift
import SwiftUI
import MetalKit
import simd

struct TalkParticleOrb: View {
    let level: (() -> Double)?
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var stage = Stage()
    @State private var failed = false
    @State private var lastDrag: CGSize = .zero

    var body: some View {
        GeometryReader { geo in
            if reduced || failed {
                Image(systemName: "waveform.circle")
                    .resizable().scaledToFit().foregroundStyle(.indigo)
                    .frame(width: 96, height: 96)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                SphereSurface(stage: stage, failed: $failed)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .onAppear { stage.level = level }
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { g in
                                let st = stage
                                st.viewSize = geo.size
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
                                if abs(g.translation.width) + abs(g.translation.height) < 12 {
                                    st.viewSize = geo.size
                                    st.addTap(at: g.location)
                                    st.yawVel = 0; st.pitchVel = 0
                                }
                            }
                    )
            }
        }
        .accessibilityHidden(true)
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

    /// Touch state shared between SwiftUI gestures and the renderer (main thread only).
    final class Stage {
        var level: (() -> Double)?
        var yaw: Float = 0, pitch: Float = 0
        var yawVel: Float = 0, pitchVel: Float = 0
        var pressing = false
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
        float s = 0.40 * 3.6 / depth;
        float2 c = float2(pos.x * s, (pos.y * s + 0.10) * aspect);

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

        float3 idleCol = mix(float3(1.00, 0.95, 0.92), float3(0.86, 0.82, 1.00), a5);
        float3 sc = mix(float3(0.34, 0.74, 1.00), float3(0.38, 0.40, 1.00), smoothstep(0.15, 0.85, a5));
        sc = mix(sc, float3(0.80, 0.93, 1.00), step(0.88, a4));
        float3 col = mix(idleCol, sc, smoothstep(0.05, 0.85, energy));

        float tw = 0.62 + 0.38 * sin(TAU * (p * floor(2.0 + a0 * 4.0) + a1));
        float edge = 1.0 - 0.35 * abs(g);
        float b = tw * edge * (0.74 + 0.22 * low) / sqrt(stretch);
        o.col = float4(col * b, 1.0);
        return o;
    }

    fragment float4 particleF(VOut in [[stage_in]]) {
        float r2 = dot(in.uv, in.uv);
        float a = max(0.0, exp(-r2 * 3.4) - 0.0334);
        return float4(in.col.rgb * a, 1.0);
    }

    vertex VOut bgV(uint vid [[vertex_id]]) {
        VOut o;
        float2 q = float2((vid == 1u) ? 3.0 : -1.0, (vid == 2u) ? 3.0 : -1.0);
        o.pos = float4(q, 0.0, 1.0);
        o.uv = q;
        o.col = float4(0.0);
        return o;
    }

    fragment float4 bgF(VOut in [[stage_in]], constant U &u [[buffer(0)]]) {
        float aspect = u.time.z;
        float energy = max(u.voice.w, u.view.z);
        float2 q = float2(in.uv.x, in.uv.y / aspect - 0.10);
        float d = length(q);
        float3 tint = mix(float3(0.45, 0.42, 0.50), float3(0.20, 0.30, 0.95), energy);
        float3 c = float3(0.004, 0.004, 0.007) + tint * exp(-d * d * 3.0) * (0.018 + 0.030 * energy);
        float n = fract(sin(dot(in.pos.xy, float2(12.9898, 78.233))) * 43758.5453);
        c += (n - 0.5) / 255.0;
        return float4(c, 1.0);
    }
    """

    // MARK: - Renderer

    struct Uniforms {
        var time = SIMD4<Float>(repeating: 0)
        var voice = SIMD4<Float>(repeating: 0)
        var view = SIMD4<Float>(repeating: 0)
        var taps: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>) =
            (SIMD4<Float>(0, 0, 1, 99), SIMD4<Float>(0, 0, 1, 99), SIMD4<Float>(0, 0, 1, 99), SIMD4<Float>(0, 0, 1, 99))
    }

    @MainActor final class Renderer: NSObject, MTKViewDelegate {
        let stage: Stage
        let appStart = CACurrentMediaTime()
        let device: MTLDevice
        let queue: MTLCommandQueue
        var particlePSO: MTLRenderPipelineState!
        var bgPSO: MTLRenderPipelineState!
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
            view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
            view.isPaused = false
            view.enableSetNeedsDisplay = false
            do {
                let lib = try dev.makeLibrary(source: TalkParticleOrb.shaderSource, options: nil)
                let bg = MTLRenderPipelineDescriptor()
                bg.vertexFunction = lib.makeFunction(name: "bgV")
                bg.fragmentFunction = lib.makeFunction(name: "bgF")
                bg.colorAttachments[0].pixelFormat = view.colorPixelFormat
                bgPSO = try dev.makeRenderPipelineState(descriptor: bg)

                let pd = MTLRenderPipelineDescriptor()
                pd.vertexFunction = lib.makeFunction(name: "particleV")
                pd.fragmentFunction = lib.makeFunction(name: "particleF")
                let ca = pd.colorAttachments[0]!
                ca.pixelFormat = view.colorPixelFormat
                ca.isBlendingEnabled = true
                ca.sourceRGBBlendFactor = .one
                ca.destinationRGBBlendFactor = .one
                ca.sourceAlphaBlendFactor = .one
                ca.destinationAlphaBlendFactor = .one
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
            let dt = Float(min(0.05, now - last))
            last = now
            let t = now - appStart
            let p = (t / TalkParticleOrb.loopPeriod).truncatingRemainder(dividingBy: 1)
            // The original loop is preview-only. Use the shader's native press envelope for live audio.
            let v = stage.level == nil ? TalkParticleOrb.voiceAt(p) : Voice()
            let level = Float(min(1, max(0, stage.level?() ?? 0)))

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
            u.view = SIMD4<Float>(st.yaw, st.pitch, max(st.press, level), Float(particleCount))
            u.taps = (st.taps[0], st.taps[1], st.taps[2], st.taps[3])

            guard let enc = cmd.makeRenderCommandEncoder(descriptor: rpd) else { return }
            enc.setVertexBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 0)
            enc.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 0)
            enc.setRenderPipelineState(bgPSO)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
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
        final class Surface: MTKView {
            override func didMoveToWindow() {
                super.didMoveToWindow()
                let center = NotificationCenter.default
                center.removeObserver(self, name: UIScene.didActivateNotification, object: nil)
                center.removeObserver(self, name: UIScene.willDeactivateNotification, object: nil)
                guard let scene = window?.windowScene else { isPaused = true; return }
                center.addObserver(self, selector: #selector(resumeDrawing), name: UIScene.didActivateNotification, object: scene)
                center.addObserver(self, selector: #selector(pauseDrawing), name: UIScene.willDeactivateNotification, object: scene)
                isPaused = scene.activationState != .foregroundActive
            }
            @objc private func resumeDrawing() { isPaused = false }
            @objc private func pauseDrawing() { isPaused = true }
        }
        final class Coordinator { var renderer: Renderer? }
        func makeCoordinator() -> Coordinator { Coordinator() }
        func makeUIView(context: Context) -> MTKView {
            let view = Surface(frame: .zero, device: MTLCreateSystemDefaultDevice())
            view.isOpaque = true
            view.backgroundColor = .black
            context.coordinator.renderer = Renderer(view: view, stage: stage)
            if context.coordinator.renderer == nil {
                Task { @MainActor in failed = true }
            }
            view.delegate = context.coordinator.renderer
            return view
        }
        func updateUIView(_ uiView: MTKView, context: Context) {}
        static func dismantleUIView(_ view: MTKView, coordinator: Coordinator) {
            view.isPaused = true
            view.delegate = nil
            coordinator.renderer = nil
        }
    }

}

/// A presentation of the current conversation. Audio stays with TalkController when minimized.
struct TalkOrbScreen: View {
    let name: String
    let state: TalkDockView
    let muted: Bool
    let problem: String?
    let level: () -> Double
    let elapsed: TimeInterval
    let minimize: () -> Void
    let mute: () -> Void
    let center: () -> Void
    let end: () -> Void
    @Environment(\.verticalSizeClass) private var verticalSize

    var body: some View {
        let controls = TalkDockState.bar(state, muted: muted)
        ZStack {
            Color.black.ignoresSafeArea()
            TalkParticleOrb(level: level)
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: 640, maxHeight: 640)
                .offset(y: verticalSize == .compact ? 0 : -20)
            VStack(spacing: 8) {
                HStack {
                    button("chevron.down", String(localized: "Minimize"), "minimize", minimize, size: 44)
                    Spacer()
                    Text(TalkDockState.formatElapsed(elapsed)).font(Font.inkBot(.subheadline)).monospacedDigit()
                    Spacer()
                    TalkOrbRoute().frame(width: 28, height: 44).frame(width: 44, height: 44)
                }
                Text(name).font(Font.inkBot(.title2).weight(.semibold)).lineLimit(1)
                Spacer(minLength: 8)
                Text(problem ?? TalkDockState.shortTitle(state))
                    .font(Font.inkBot(.headline)).multilineTextAlignment(.center)
                    .lineLimit(3).accessibilityIdentifier("talk.orb.status")
                HStack(spacing: 24) {
                    button(controls.muteSymbol, controls.muteLabel, "mute", mute, selected: muted)
                    if controls.showsCenter {
                        button(controls.centerSymbol, controls.centerLabel, "center", center)
                    }
                    button("phone.down.fill", String(localized: "End Voice Conversation"), "end", end)
                }
                .padding(.top, 12)
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
            .foregroundStyle(Color.white)
        }
        .environment(\.colorScheme, .dark)
        .accessibilityAction(.escape, minimize)
    }

    private func button(_ symbol: String, _ label: String, _ id: String, _ action: @escaping () -> Void,
                        size: CGFloat = 60, selected: Bool = false) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(Font.inkBot(.title3).weight(.medium))
                .foregroundStyle(selected ? Color.black : Color.white)
                .frame(width: size, height: size)
                .background(id == "end" ? Color.red : (selected ? Color.white : Color.white.opacity(0.18)), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label).accessibilityIdentifier("talk.orb." + id)
    }
}

private struct TalkOrbRoute: UIViewRepresentable {
    func makeUIView(context: Context) -> TalkRouteButton {
        let button = TalkRouteButton(compact: true)
        button.tintColor = .white
        return button
    }
    func updateUIView(_ uiView: TalkRouteButton, context: Context) {}
}

#if DEBUG
#Preview("Voice particle orb") {
    TalkParticleOrb(level: nil).background(Color.black)
}
#endif
