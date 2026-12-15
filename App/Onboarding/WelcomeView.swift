import SwiftUI

/// A brand mark, independent of both the chosen Home Screen icon and the connected agent's avatar.
struct InkBotConnectionMark: View {
    let side: CGFloat

    var body: some View {
        Image("AppIcon-Preview")
            .renderingMode(.original)
            .resizable()
            .scaledToFit()
            .frame(width: side, height: side)
            .clipShape(RoundedRectangle(cornerRadius: side * 0.2237, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// One welcome for the signed-out stack on all three platforms, with both existing setup paths.
struct WelcomeView: View {
    let go: (OnboardingStep) -> Void
    @State private var preview = false
    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { bounds in
            ScrollView {
                VStack(spacing: 16) {
                    HStack {
                        InkBotConnectionMark(side: 34)
                        Text(verbatim: "InkBot").font(Font.hq(.title3, weight: .hqBold)).accessibilityIdentifier("onboarding.welcome")
                        Spacer()
                        Button { go(.start) } label: {
                            Label(String(localized: "Help"), systemImage: "questionmark.circle").frame(minHeight: 44)
                        }.accessibilityIdentifier("onboarding.welcome.help")
                    }
                    Spacer(minLength: 0)
                    Button { preview = true } label: {
                        VStack(spacing: dp(InkBotSpacing.sectionGap)) {
                            Text(DemoTask.request)
                                .padding(14).background(Color.hqTint, in: RoundedRectangle(cornerRadius: dp(HQRadius.bubble)))
                                .foregroundStyle(Color.hqOnTintFill)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                            HStack(spacing: 12) {
                                Image(systemName: "doc.text.fill").font(Font.hq(.title)).foregroundStyle(Color.hqTintText)
                                VStack(alignment: .leading, spacing: dp(InkBotSpacing.titleGap)) {
                                    Text(DemoTask.title).font(Font.hq(.headline))
                                    Text(String(localized: "3 action items · Ready")).font(Font.hq(.subheadline)).foregroundStyle(Color.hqLabel2)
                                }
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.hqGreen)
                            }
                            .padding(dp(InkBotSpacing.cardInset)).background(Color(uiColor: HQPalette.card), in: RoundedRectangle(cornerRadius: 22))
                            .shadow(color: .blue.opacity(0.10), radius: 18, y: 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .offset(y: appeared || reduceMotion ? 0 : 12)
                            Label(String(localized: "Try the example"), systemImage: "play.circle")
                                .font(Font.hq(.subheadline)).foregroundStyle(Color.hqTintText).frame(minHeight: 44)
                        }
                        .padding(.top, 16)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("onboarding.welcome.demo")
                    .background {
                        ZStack {
                            ForEach(0..<3) { i in
                                Circle().stroke(Color.hqTint.opacity(0.1)).scaleEffect(1.1 + CGFloat(i) * 0.33)
                            }
                        }.accessibilityHidden(true).allowsHitTesting(false)
                    }
                    Spacer(minLength: 0)
                    Text(String(localized: "Keep work moving away from your desk"))
                        .font(Font.hq(.title, weight: .hqBold)).multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
                    Text(DeviceWord.isMac
                         ? String(localized: "Connect Hermes or OpenClaw to assign tasks, track progress and review results.")
                         : String(localized: "Connect Hermes or OpenClaw to assign tasks, track progress and review results on the go."))
                        .foregroundStyle(Color.hqLabel2).lineSpacing(4).multilineTextAlignment(.center)
                    Spacer(minLength: 8)
                    GuideActionButton(title: String(localized: "Connect my assistant"), id: "onboarding.welcome.start") { go(.connect) }
                    Button(String(localized: "No assistant yet? See the setup guide")) { go(.start) }
                        .frame(minHeight: 44).accessibilityIdentifier("onboarding.welcome.guide")
                }
                .padding(.vertical, 12).frame(maxWidth: 410).padding(.horizontal, 24)
                .frame(maxWidth: .infinity, minHeight: bounds.size.height)
            }.scrollBounceBehavior(.basedOnSize)
        }
        .background(LinearGradient(colors: [Color.hqTint.opacity(0.08), .clear], startPoint: .top, endPoint: .center)
            .background(Color.hqPage).ignoresSafeArea())
        .tint(Color.hqTintText)
        .onAppear { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.65)) { appeared = true } }
        .sheet(isPresented: $preview) { DemoTask() }
    }
}

struct DemoTask: View {
    static let request = String(localized: "Turn my meeting notes into tasks")
    static let title = String(localized: "Meeting checklist")
    @Environment(\.dismiss) private var dismiss
    @State private var done: Set<Int> = []
    @State private var started = false
    @State private var ready = false
    private let items = [
        String(localized: "Today · Share the new design"),
        String(localized: "Wednesday · Schedule usability tests"),
        String(localized: "Friday · Review feedback")
    ]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(String(localized: "Today we’ll share the new design. Let’s schedule tests on Wednesday and review feedback on Friday."))
                } header: { Text(String(localized: "Sample meeting notes")) }
                if started {
                    Text(Self.request).foregroundStyle(Color.hqTintText)
                    if ready {
                        Section(Self.title) {
                            ForEach(items.indices, id: \.self) { index in
                                Button {
                                    if !done.insert(index).inserted { done.remove(index) }
                                } label: {
                                    Label(items[index], systemImage: done.contains(index) ? "checkmark.circle.fill" : "circle")
                                        .strikethrough(done.contains(index))
                                }.accessibilityAddTraits(done.contains(index) ? .isSelected : [])
                            }
                        }
                    } else { ProgressView(String(localized: "Organizing notes…")) }
                }
                Section {
                    Button(started ? String(localized: "Reset example") : Self.request) {
                        done.removeAll()
                        ready = false
                        started.toggle()
                    }.accessibilityIdentifier("demo.run")
                } footer: { Text(String(localized: "This offline example uses sample data. Closing it clears your changes.")) }
            }
            .hqGroupedPage()
            .task(id: started) {
                guard started else { return }
                do { try await Task.sleep(for: .milliseconds(550)); ready = true } catch {}
            }
            .navigationTitle(String(localized: "Offline example"))
            .toolbar { Button(String(localized: "Done")) { dismiss() }.accessibilityIdentifier("demo.done") }
        }
    }
}
