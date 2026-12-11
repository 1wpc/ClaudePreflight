import SwiftUI

struct ContentView: View {
    let launchAnimation: LaunchAnimation

    @AppStorage("frostedWindow") private var frostedWindow = true
    @AppStorage(LaunchAnimation.preferenceKey) private var showLaunchAnimation = true
    @AppStorage(LaunchAnimation.transparencyKey) private var launchTransparency = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var online = true
    @State private var running = false
    @State private var report: CheckReport?

    var body: some View {
        ZStack {
            if let report {
                CheckResultsView(report: report, selectedOnline: online, running: running, start: start)
                    .transition(
                        reduceMotion ? .identity : .offset(y: 14).combined(with: .opacity)
                            .animation(.easeOut(duration: 0.28).delay(0.13))
                    )
            } else {
                GeometryReader { viewport in
                    ScrollView {
                        CheckLandingView(online: $online, running: running) {
                            start(withNetwork: online)
                        }
                            .frame(minHeight: viewport.size.height)
                            .frame(maxWidth: .infinity)
                    }
                }
                .transition(reduceMotion ? .identity : .opacity.animation(.easeIn(duration: 0.16)))
            }
        }
        .frame(minWidth: 560, minHeight: 430)
        .tint(PreflightTheme.action)
        .background {
            ZStack {
                PreflightTheme.canvas.opacity(frostedWindow && !reduceTransparency ? 0.89 : 1)
                if !reduceTransparency {
                    RadialGradient(
                        colors: [PreflightTheme.highlight.opacity(0.32), PreflightTheme.highlight.opacity(0.08), .clear],
                        center: report == nil ? UnitPoint(x: 0.5, y: 0.32) : .topLeading,
                        startRadius: 22,
                        endRadius: 460
                    )
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .background {
            WindowBackdrop(enabled: frostedWindow && !reduceTransparency)
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .background {
            MainWindowObserver { window in
                launchAnimation.presentOnce(
                    from: window, enabled: showLaunchAnimation && !reduceMotion, transparency: launchTransparency
                )
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Toggle("运行外部网络探测", isOn: $online)
                    Text("外部服务可看到探测请求的出口")
                    Divider()
                    Toggle("磨砂窗口背景", isOn: $frostedWindow)
                        .disabled(reduceTransparency)
                    Divider()
                    SettingsLink { Text("设置…") }
                } label: {
                    Label("选项", systemImage: "slider.horizontal.3")
                }
                .help("窗口与探测选项")
                .disabled(running)
            }
        }
        .onChange(of: reduceMotion) {
            if reduceMotion { launchAnimation.dismiss() }
        }
    }

    private func start(withNetwork useNetwork: Bool) {
        guard !running else { return }
        online = useNetwork
        let transition: Animation? = reduceMotion ? nil : .easeInOut(duration: 0.36)
        withAnimation(transition) { running = true }

        Task {
            let result = await NetworkCheck.run(online: useNetwork)
            withAnimation(reduceMotion ? nil : transition) {
                report = result
                running = false
            }
        }
    }
}
