import SwiftUI
import AVFoundation

struct ContentView: View {
    @ObservedObject var viewModel: SessionViewModel
    /// Colors are read statically, so the visual content is rebuilt (`.id`) when the theme changes
    @ObservedObject private var theme = ThemeStore.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var showSettings = false
    @State private var textInput = ""
    @State private var hasRequestedPermissions = false
    @State private var showQuickActions = false

    var body: some View {
        // .id only on the content: the sheets and alert below stay put, so switching the theme
        // in Settings does not dismiss the open Settings sheet
        layeredContent
            .id(theme.id)
            .sheet(item: messageDraftBinding) { draft in
                MessageComposeView(draft: draft) { viewModel.phoneActions.messageDraft = nil }
                    .ignoresSafeArea()
            }
            .sheet(isPresented: $showSettings) {
                SettingsView(viewModel: viewModel, rayBanManager: viewModel.rayBanManager, modeManager: viewModel.modeManager)
            }
            .alert("Pair with PC?", isPresented: pairingBinding) {
                Button("Pair") { viewModel.confirmPairing() }
                Button("Cancel", role: .cancel) { viewModel.pendingPairing = nil }
            } message: {
                Text(pairingMessage)
            }
            .onChange(of: viewModel.modeManager.activeMode.id) { _, _ in showQuickActionsTemporarily() }
            .onChange(of: viewModel.notice) { _, notice in hideNoticeLater(notice) }
            .onAppear {
                // Default: the iPhone may lock – the app keeps listening through the glasses (pocket mode)
                UIApplication.shared.isIdleTimerDisabled = viewModel.config.keepScreenOn
                if DemoMode.showSettings { showSettings = true }
            }
            .onChange(of: viewModel.config.keepScreenOn) { _, on in UIApplication.shared.isIdleTimerDisabled = on }
            .onChange(of: scenePhase) { _, phase in viewModel.scenePhaseChanged(phase) }
            .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
            .task { await requestPermissionsAndConnect() }
    }

    // MARK: - Layout

    private var layeredContent: some View {
        ZStack {
            cameraLayer.ignoresSafeArea()
            gradients
            mainColumn
        }
        .animation(HUDMotion.enter, value: viewModel.transcript.count)
        .animation(HUDMotion.ease(), value: viewModel.state)
        .animation(HUDMotion.enter, value: viewModel.errorMessage)
        .animation(HUDMotion.enter, value: viewModel.pendingPermission)
    }

    /// Neutral legibility scrims over the camera image
    private var gradients: some View {
        ZStack {
            VStack {
                Spacer()
                LinearGradient(colors: [.clear, Color.hudBackground.opacity(0.65), Color.hudBackground.opacity(0.9)],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: 360)
            }
            VStack {
                LinearGradient(colors: [Color.hudBackground.opacity(0.6), .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: 128)
                Spacer()
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private var mainColumn: some View {
        VStack(spacing: 0) {
            headerSection
            if DemoMode.isActive {
                // Demo: the "camera image" (rating plate) sits in the free space, never under chips or cards.
                // Lowest priority so the header and the cards are sized first.
                DemoPlateArea().layoutPriority(-1)
            } else {
                Spacer()
            }
            cardsSection
            textInputBar.padding(.horizontal, 16).padding(.top, 8)
            bottomControls.padding(.vertical, 8)
        }
    }

    private var headerSection: some View {
        VStack(spacing: 0) {
            topBar.padding(.horizontal, 16).padding(.top, 4)
            modeSelector.padding(.top, 8)
            if !viewModel.phoneActions.timers.isEmpty {
                TimersBar(timers: viewModel.phoneActions.timers) { viewModel.phoneActions.cancel($0) }
                    .padding(.top, 8)
            }
            if showQuickActions {
                quickActionBar.padding(.top, 8).transition(.opacity)
            }
            if !viewModel.canTalk && !viewModel.config.isConfigured && !viewModel.config.hasDirectKey {
                pairingHint.padding(.horizontal, 16).padding(.top, 12)
            }
        }
    }

    private var cardsSection: some View {
        VStack(spacing: 0) {
            if !viewModel.transcript.isEmpty {
                TranscriptView(messages: viewModel.transcript, fileRequest: viewModel.bridge.fileRequest)
                    .frame(maxHeight: transcriptMaxHeight)
                    .padding(.horizontal, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if !viewModel.currentTranscription.isEmpty {
                liveTranscriptionBanner.padding(.horizontal, 16).padding(.top, 8)
            }
            promptCards
            bannerStack
        }
    }

    /// The transcript gets shorter while a follow-up question is open, so the card and the camera image both fit
    private var transcriptMaxHeight: CGFloat {
        let hasPrompt = viewModel.phoneActions.confirmation != nil || viewModel.pendingPermission != nil
        if hasPrompt { return 208 }
        return DemoMode.isActive ? 260 : 300
    }

    /// Follow-up questions: call/message/navigation and tool approvals
    private var promptCards: some View {
        VStack(spacing: 0) {
            if let confirmation = viewModel.phoneActions.confirmation {
                ActionConfirmationCard(confirmation: confirmation,
                                       onSelect: { viewModel.confirmAction($0) },
                                       onCancel: { viewModel.dismissAction() })
                    .padding(.horizontal, 16).padding(.top, 8)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if let request = viewModel.pendingPermission {
                PermissionCard(request: request) { allow in
                    Task { await viewModel.answerPermission(request, allow: allow) }
                }
                .padding(.horizontal, 16).padding(.top, 8)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }

    private var bannerStack: some View {
        VStack(spacing: 0) {
            if let code = viewModel.codeToast {
                codeToastBanner(code).padding(.horizontal, 16).padding(.top, 8)
            }
            if let notice = viewModel.notice {
                noticeBanner(notice).padding(.horizontal, 16).padding(.top, 8)
            }
            if let error = viewModel.errorMessage {
                errorBanner(error).padding(.horizontal, 16).padding(.top, 8)
            }
        }
    }

    // MARK: - Bindings and flows

    private var messageDraftBinding: Binding<MessageDraft?> {
        Binding(get: { viewModel.phoneActions.messageDraft }, set: { viewModel.phoneActions.messageDraft = $0 })
    }

    private var pairingBinding: Binding<Bool> {
        Binding(get: { viewModel.pendingPairing != nil }, set: { if !$0 { viewModel.pendingPairing = nil } })
    }

    private var pairingMessage: String {
        let host = viewModel.pendingPairing?.host ?? ""
        let port = viewModel.pendingPairing.map { String($0.port) } ?? ""
        return "CLAUDIA will connect to \(host):\(port). Only confirm if you just scanned the QR code in your own dashboard."
    }

    private func hideNoticeLater(_ notice: String?) {
        guard notice != nil else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            if viewModel.notice == notice { viewModel.notice = nil }
        }
    }

    private func requestPermissionsAndConnect() async {
        guard !hasRequestedPermissions, !DemoMode.isActive else { return }
        hasRequestedPermissions = true
        if await viewModel.speechManager.requestAuthorization() {
            await viewModel.connect()
        } else {
            viewModel.errorMessage = "Microphone/speech recognition not allowed – enable it in iOS Settings"
        }
    }

    // MARK: - Camera

    @ViewBuilder
    private var cameraLayer: some View {
        if DemoMode.isActive {
            DemoSceneView()
        } else if viewModel.activeFrameSource == .iPhone {
            CameraPreviewView(session: viewModel.cameraManager.captureSession)
        } else {
            RayBanLayer(
                rayBanManager: viewModel.rayBanManager,
                status: viewModel.frameSourceStatus,
                isConnected: viewModel.canTalk
            )
        }
    }

    // MARK: - Modes

    private var modeSelector: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(viewModel.modeManager.visibleModes) { mode in
                        modePill(mode).id(mode.id)
                    }
                }
                .padding(.horizontal, 16)
            }
            .onChange(of: viewModel.modeManager.activeMode.id) { _, newId in
                withAnimation(HUDMotion.enter) { proxy.scrollTo(newId, anchor: .center) }
            }
            .onAppear { proxy.scrollTo(viewModel.modeManager.activeMode.id, anchor: .center) }
        }
    }

    private func modePill(_ mode: VisionMode) -> some View {
        let isActive = viewModel.modeManager.activeMode.id == mode.id
        return Button {
            haptic(.light)
            viewModel.modeManager.setActiveMode(mode)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: mode.icon)
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(isActive ? Color.hudCyan : Color.hudMuted)
                Text(mode.name)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                    .fixedSize()
            }
            .foregroundStyle(isActive ? Color.hudInk : Color.hudMuted)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(isActive ? Color.hudRaised : Color.hudPanel,
                        in: RoundedRectangle(cornerRadius: HUDMetrics.radiusControl, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: HUDMetrics.radiusControl, style: .continuous)
                .strokeBorder(isActive ? Color.hudLineStrong : Color.hudLine, lineWidth: HUDMetrics.hairline))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Mode \(mode.name)\(isActive ? ", active" : "")")
    }

    private var quickActionBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(viewModel.modeManager.activeMode.quickActions, id: \.self) { action in
                    Button {
                        haptic(.light)
                        Task { await viewModel.sendText(action) }
                    } label: {
                        Text(action)
                            .font(.system(size: 13, weight: .regular))
                            .foregroundStyle(Color.hudInk)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .hudPanel(radius: HUDMetrics.radiusControl)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func showQuickActionsTemporarily() {
        withAnimation(HUDMotion.enter) { showQuickActions = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            withAnimation(HUDMotion.enter) { showQuickActions = false }
        }
    }

    // MARK: - Status bar

    private var topBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Circle()
                    .fill(routeColor)
                    .frame(width: 6, height: 6)
                Image(systemName: routeIcon)
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(Color.hudMuted)
                Text(routeLabel)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                    .fixedSize()
                Image(systemName: viewModel.activeFrameSource.icon)
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(frameSourceColor)
                if viewModel.activeFrameSource == .rayBan {
                    BatteryBadge(rayBanManager: viewModel.rayBanManager)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .hudPanel(radius: HUDMetrics.radiusControl)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(routeAccessibility)

            HStack(spacing: 8) {
                if viewModel.state == .listening {
                    // Signature: the recording light, only while the mic is open
                    RecDot()
                }
                stateIcon
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(stateIconColor)
                Text(viewModel.state.rawValue)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                    .fixedSize()
            }
            .foregroundStyle(stateColor)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .hudPanel(radius: HUDMetrics.radiusControl)

            Spacer(minLength: 0)

            Button {
                haptic(.light)
                showSettings = true
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: HUDMetrics.icon, weight: .regular))
                    .foregroundStyle(Color.hudMuted)
                    .frame(width: 36, height: 36)
                    .hudPanel(radius: HUDMetrics.radiusControl)
            }
            .accessibilityLabel("Settings")
        }
        .foregroundStyle(Color.hudInk)
    }

    private var pairingHint: some View {
        HStack(spacing: 12) {
            Image(systemName: "qrcode.viewfinder")
                .font(.system(size: 24, weight: .regular))
                .foregroundStyle(Color.hudCyan)
            VStack(alignment: .leading, spacing: 4) {
                Text("Pair with your PC")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.hudInk)
                Text("Start Claude on the PC, open the dashboard (localhost:18790) and scan the QR code with the iPhone camera")
                    .font(.caption)
                    .foregroundStyle(Color.hudMuted)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .hudPanel(border: .hudLineStrong)
    }

    // MARK: - Banner

    private var liveTranscriptionBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "waveform")
                .font(.system(size: HUDMetrics.icon, weight: .regular))
                .foregroundStyle(Color.hudMuted)
                // Moves only while the mic is actually live
                .symbolEffect(.variableColor.iterative, isActive: viewModel.state == .listening)
            Text(viewModel.currentTranscription)
                .font(.subheadline)
                .foregroundStyle(Color.hudInk)
                .lineLimit(2)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .hudPanel()
    }

    private func codeToastBanner(_ code: DetectedCode) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "qrcode")
                .font(.system(size: HUDMetrics.icon, weight: .regular))
                .foregroundStyle(Color.hudMuted)
            VStack(alignment: .leading, spacing: 4) {
                Text(code.typeLabel)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(Color.hudMuted)
                Text(code.value).font(.system(size: 13, weight: .medium)).foregroundStyle(Color.hudInk).lineLimit(2)
            }
            Spacer()
            Button { viewModel.copyCodeToClipboard(code) } label: {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: HUDMetrics.icon, weight: .regular))
                    .foregroundStyle(Color.hudInk)
                    .frame(width: 32, height: 32)
                    .background(Color.hudRaised, in: RoundedRectangle(cornerRadius: HUDMetrics.radiusSmall, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: HUDMetrics.radiusSmall, style: .continuous)
                        .strokeBorder(Color.hudLineStrong, lineWidth: HUDMetrics.hairline))
            }
            .accessibilityLabel("Copy code")
            Button { viewModel.sendCodeToChat(code) } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.hudOnAccent)
                    .frame(width: 32, height: 32)
                    .background(Color.hudCyan, in: RoundedRectangle(cornerRadius: HUDMetrics.radiusSmall, style: .continuous))
            }
            .accessibilityLabel("Send code to Claude")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .hudPanel()
    }

    private func noticeBanner(_ text: String) -> some View {
        let line = StatusLineIcon.split(text)
        return HStack(spacing: 8) {
            if let symbol = line.symbol {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(Color.hudMuted)
                    .accessibilityHidden(true)
            }
            Text(line.text)
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(Color.hudInk)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .hudPanel(radius: HUDMetrics.radiusControl)
    }

    private func errorBanner(_ error: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: HUDMetrics.icon, weight: .regular))
                .foregroundStyle(Color.hudBad)
            Text(error).font(.caption).foregroundStyle(Color.hudInk).lineLimit(3)
            Spacer()
            Button { viewModel.errorMessage = nil } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.hudMuted)
                    .frame(width: 24, height: 24)
                    .background(Color.hudRaised, in: RoundedRectangle(cornerRadius: HUDMetrics.radiusSmall, style: .continuous))
            }
            .accessibilityLabel("Dismiss message")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .hudPanel(border: Color.hudBad.opacity(0.6))
    }

    // MARK: - Input

    private var textInputBar: some View {
        HStack(spacing: 8) {
            TextField("Message", text: $textInput,
                      prompt: Text("Message").foregroundStyle(Color.hudFaint), axis: .vertical)
                .lineLimit(1...4)
                .textFieldStyle(.plain)
                .foregroundStyle(Color.hudInk)
                .tint(.hudCyan)
                .onSubmit(sendTextInput)
            if !textInput.isEmpty {
                Button(action: sendTextInput) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Color.hudOnAccent)
                        .frame(width: 32, height: 32)
                        .background(Color.hudCyan, in: RoundedRectangle(cornerRadius: HUDMetrics.radiusSmall, style: .continuous))
                }
                .accessibilityLabel("Send")
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .frame(minHeight: 48)
        .hudPanel(border: .hudLineStrong)
    }

    private func sendTextInput() {
        let text = textInput
        textInput = ""
        haptic(.light)
        Task { await viewModel.sendText(text) }
    }

    private var bottomControls: some View {
        HStack(spacing: 0) {
            Button {
                haptic(.medium)
                viewModel.resetConversation()
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: "arrow.counterclockwise").font(.system(size: 20, weight: .regular))
                    Text("New").font(.system(size: 12, weight: .regular))
                }
                .foregroundStyle(Color.hudMuted)
                .frame(maxWidth: .infinity)
            }
            .accessibilityLabel("Reset conversation")

            micButton

            Button {
                haptic(.light)
                viewModel.activeFrameSource = viewModel.activeFrameSource == .iPhone ? .rayBan : .iPhone
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: viewModel.activeFrameSource.icon)
                        .font(.system(size: 20, weight: .regular))
                        .foregroundStyle(frameSourceColor)
                    Text(viewModel.activeFrameSource.shortLabel)
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(Color.hudMuted)
                }
                .frame(maxWidth: .infinity)
            }
            .accessibilityLabel("Switch camera, currently \(viewModel.activeFrameSource.rawValue)")
        }
        .padding(.horizontal, 24)
        // Room for the lens ring around the microphone button
        .padding(.vertical, 20)
        .hudPanel(border: .hudLineStrong)
        .padding(.horizontal, 16)
    }

    /// Microphone button inside the lens ring; the ring turns only while CLAUDIA listens or thinks
    private var micButton: some View {
        Button {
            haptic(viewModel.state == .speaking ? .rigid : .medium)
            if viewModel.state == .speaking {
                viewModel.interruptSpeaking()
            } else if viewModel.canTalk {
                viewModel.toggleListening()
            } else {
                Task { await viewModel.connect() }
            }
        } label: {
            ZStack {
                Circle()
                    .fill(micButtonColor)
                    .overlay(Circle().strokeBorder(micButtonIsAccent ? Color.clear : Color.hudLineStrong,
                                                   lineWidth: HUDMetrics.hairline))
                    .hudThemeGlow(micButtonIsAccent ? .hudCyan : .clear)
                if viewModel.isProcessing && viewModel.state == .thinking {
                    ProgressView().tint(micIconColor)
                } else {
                    Image(systemName: micButtonIcon)
                        .font(.system(size: 24, weight: .medium))
                        .foregroundStyle(micIconColor)
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .frame(width: 72, height: 72)
            .background { micHalo }
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .accessibilityLabel(micAccessibilityLabel)
    }

    /// Moment: the lens ring around the mic core, active while listening or thinking
    private var micHalo: some View {
        LensRing(diameter: 104, active: micRingIsActive)
    }

    private var micRingIsActive: Bool {
        viewModel.state == .listening || viewModel.state == .thinking || viewModel.isProcessing
    }

    // MARK: - Helpers

    @ViewBuilder
    private var stateIcon: some View {
        switch viewModel.state {
        case .disconnected: Image(systemName: "wifi.slash")
        case .idle: Image(systemName: "checkmark")
        case .standby: Image(systemName: "ear")
        case .listening: Image(systemName: "waveform")
        case .thinking: Image(systemName: "ellipsis")
        case .speaking: Image(systemName: "speaker.wave.2.fill")
        }
    }

    /// Status text stays neutral; only a real problem gets a color
    private var stateColor: Color {
        viewModel.state == .disconnected ? .hudBad : .hudInk
    }

    private var stateIconColor: Color {
        viewModel.state == .disconnected ? .hudBad : .hudMuted
    }

    /// Without a connection the button is dimmed (tapping reconnects)
    private var micIsDimmed: Bool {
        switch viewModel.state {
        case .listening, .thinking, .speaking: return false
        default: return !viewModel.canTalk
        }
    }

    /// The mic is the primary action: accent while it can be used, graphite while thinking or offline
    private var micButtonIsAccent: Bool {
        switch viewModel.state {
        case .thinking: return false
        case .listening, .speaking: return true
        default: return !micIsDimmed
        }
    }

    private var micButtonColor: Color {
        micButtonIsAccent ? .hudCyan : .hudRaised
    }

    /// Dark icon on the accent button, light one on graphite
    private var micIconColor: Color {
        micButtonIsAccent ? .hudOnAccent : .hudInk
    }

    private var micButtonIcon: String {
        switch viewModel.state {
        case .listening: return "mic.fill"
        case .thinking: return "ellipsis"
        case .speaking: return "stop.fill"
        case .disconnected: return "wifi.slash"
        case .idle, .standby: return "mic"
        }
    }

    private var micAccessibilityLabel: String {
        switch viewModel.state {
        case .listening: return "Stop listening"
        case .speaking: return "Interrupt speech"
        case .disconnected: return "Connect"
        case .standby: return "Speak – or just say \"Claudia\""
        default: return "Speak"
        }
    }

    private var routeColor: Color {
        switch viewModel.route {
        case .pc: return .hudOK
        case .direct: return .hudWarn
        case .none: return .hudBad
        }
    }

    private var routeIcon: String {
        switch viewModel.route {
        case .pc: return "desktopcomputer"
        case .direct: return "antenna.radiowaves.left.and.right"
        case .none: return "wifi.slash"
        }
    }

    private var routeLabel: String {
        switch viewModel.route {
        case .pc: return viewModel.viaTailscale ? "PC · away" : "PC"
        case .direct: return "Direct"
        case .none: return "Offline"
        }
    }

    private var routeAccessibility: String {
        switch viewModel.route {
        case .pc: return viewModel.viaTailscale ? "Connected to the PC via Tailscale while away" : "Connected to the PC"
        case .direct: return "No PC, connected directly to Claude"
        case .none: return "Not connected"
        }
    }

    /// Camera icon: neutral, red only on a real error
    private var frameSourceColor: Color {
        switch viewModel.frameSourceStatus {
        case .connected, .standby, .connecting: return .hudMuted
        case .error: return .hudBad
        case .disconnected: return .hudFaint
        }
    }

    private func haptic(_ style: UIImpactFeedbackGenerator.FeedbackStyle) {
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }
}

// MARK: - Approval card (permission relay)

struct PermissionCard: View {
    let request: PermissionRequest
    let answer: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label {
                Text("Claude wants to run \(request.toolName)").foregroundStyle(Color.hudInk)
            } icon: {
                Image(systemName: "lock.shield.fill").foregroundStyle(Color.hudWarn)
            }
            .font(.system(size: 15, weight: .medium))
            if !request.description.isEmpty {
                Text(request.description).font(.caption).foregroundStyle(Color.hudInk)
            }
            if !request.inputPreview.isEmpty {
                Text(request.inputPreview)
                    .font(.hudMono(12))
                    .foregroundStyle(Color.hudInk)
                    .lineLimit(4)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.hudBackground.opacity(0.7),
                                in: RoundedRectangle(cornerRadius: HUDMetrics.radiusSmall, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: HUDMetrics.radiusSmall, style: .continuous)
                        .strokeBorder(Color.hudLine, lineWidth: HUDMetrics.hairline))
            }
            HStack(spacing: 8) {
                Button(role: .destructive) { answer(false) } label: {
                    Label("Deny", systemImage: "xmark").frame(maxWidth: .infinity)
                }
                .buttonStyle(HUDButtonStyle(color: .hudBad))
                Button { answer(true) } label: {
                    Label("Allow", systemImage: "checkmark").frame(maxWidth: .infinity)
                }
                .buttonStyle(HUDButtonStyle(filled: true))
            }
            Text("Or just say \"Yes\" or \"No\"").font(.system(size: 12)).foregroundStyle(Color.hudMuted)
        }
        .padding(16)
        .hudPanel(border: .hudLineStrong)
    }
}

// MARK: - iPhone camera preview

struct CameraPreviewView: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewContainerView {
        let view = PreviewContainerView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: PreviewContainerView, context: Context) {}

    final class PreviewContainerView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer {
            // layerClass is set to AVCaptureVideoPreviewLayer above
            layer as! AVCaptureVideoPreviewLayer // swiftlint:disable:this force_cast
        }
    }
}

// MARK: - Glasses preview

/// Separate subview so that only it is redrawn on every video frame.
struct RayBanLayer: View {
    @ObservedObject var rayBanManager: RayBanManager
    let status: FrameSourceStatus
    let isConnected: Bool

    var body: some View {
        ZStack {
            RayBanVideoView(rayBanManager: rayBanManager)
            if rayBanManager.latestImage == nil {
                HUDBackdrop()
                VStack(spacing: 16) {
                    lens
                    if status == .standby && isConnected {
                        HUDLabel("Camera off")
                        Text("The glasses only take a photo on demand – when you show or ask something (\"What is that?\")")
                            .font(.subheadline)
                            .foregroundStyle(Color.hudMuted)
                            .multilineTextAlignment(.center)
                    } else if status.isConnected {
                        ProgressView().tint(.hudMuted)
                        HStack(spacing: 8) {
                            // Signature: the recording light while the camera is capturing
                            RecDot()
                            HUDLabel("Receiving image from the glasses")
                        }
                    } else {
                        Text(isConnected ? status.label : "Connect to the PC first")
                            .font(.system(size: 15, weight: .regular))
                            .foregroundStyle(Color.hudMuted)
                            .multilineTextAlignment(.center)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 32)
                .overlay(HUDCorners(length: 16).stroke(Color.hudMuted, lineWidth: 1.5))
                .padding(.horizontal, 32)
                .accessibilityElement(children: .combine)
            }
        }
    }

    /// Glasses icon inside a stationary lens made of hairlines
    private var lens: some View {
        ZStack {
            Circle()
                .strokeBorder(Color.hudLineStrong, lineWidth: HUDMetrics.hairline)
            Circle()
                .stroke(Color.hudLine, style: StrokeStyle(lineWidth: HUDMetrics.hairline, dash: [3, 4]))
                .padding(12)
            Image(systemName: "eyeglasses")
                .font(.system(size: 44, weight: .thin))
                .foregroundStyle(Color.hudMuted)
        }
        .frame(width: 128, height: 128)
        .accessibilityHidden(true)
    }
}

struct BatteryBadge: View {
    @ObservedObject var rayBanManager: RayBanManager

    var body: some View {
        if let battery = rayBanManager.batteryLevel {
            Text("\(battery)%")
                .font(.hudMono(12))
                .monospacedDigit()
                .foregroundStyle(battery < 15 ? Color.hudBad : Color.hudMuted)
                .accessibilityLabel("Glasses battery \(battery) percent")
        }
    }
}

struct RayBanVideoView: UIViewRepresentable {
    @ObservedObject var rayBanManager: RayBanManager

    func makeUIView(context: Context) -> UIImageView {
        let view = UIImageView()
        view.backgroundColor = UIColor(Color.hudBackground)
        view.contentMode = .scaleAspectFill
        view.clipsToBounds = true
        return view
    }

    /// Called on every new frame (this used to run on a display link,
    /// which created a task per screen frame).
    func updateUIView(_ uiView: UIImageView, context: Context) {
        uiView.image = rayBanManager.latestImage
    }
}


// MARK: - Running timers

struct TimersBar: View {
    let timers: [RunningTimer]
    let onCancel: (RunningTimer) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(timers) { timer in
                    Button { onCancel(timer) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: timer.isAlarm ? "alarm" : "timer")
                                .font(.system(size: 14, weight: .regular))
                                .foregroundStyle(Color.hudMuted)
                            Text(timer.label)
                                .font(.system(size: 13, weight: .regular))
                                .lineLimit(1)
                            TimelineView(.periodic(from: .now, by: 1)) { context in
                                Text(Self.remaining(until: timer.fireDate, now: context.date, isAlarm: timer.isAlarm))
                                    .font(.hudMono(13, weight: .medium))
                                    .monospacedDigit()
                            }
                            Image(systemName: "xmark")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Color.hudFaint)
                        }
                        .foregroundStyle(Color.hudInk)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .hudPanel(radius: HUDMetrics.radiusControl)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(timer.isAlarm ? "Alarm" : "Timer") \(timer.label), tap to delete")
                }
            }
            .padding(.horizontal, 16)
        }
    }

    static func remaining(until date: Date, now: Date, isAlarm: Bool) -> String {
        if isAlarm {
            return date.formatted(date: .omitted, time: .shortened)
        }
        let seconds = max(0, Int(date.timeIntervalSince(now)))
        return seconds >= 3600
            ? String(format: "%d:%02d:%02d", seconds / 3600, (seconds % 3600) / 60, seconds % 60)
            : String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

// MARK: - Confirmation before call, message, navigation

struct ActionConfirmationCard: View {
    let confirmation: ActionConfirmation
    let onSelect: (ActionConfirmation.Option) -> Void
    let onCancel: () -> Void

    private var icon: String {
        switch confirmation.kind {
        case .call: return "phone.fill"
        case .message: return "message.fill"
        case .navigate: return "map.fill"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label {
                Text(confirmation.title).foregroundStyle(Color.hudInk)
            } icon: {
                Image(systemName: icon).foregroundStyle(Color.hudMuted)
            }
            .font(.system(size: 15, weight: .medium))
            if case .message(let text) = confirmation.kind {
                Text("“\(text)”").font(.caption).foregroundStyle(Color.hudInk).lineLimit(3)
            }
            ForEach(confirmation.options) { option in
                Button { onSelect(option) } label: {
                    Label(option.label, systemImage: icon).frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(HUDButtonStyle(filled: true))
            }
            Button(role: .cancel, action: onCancel) {
                Text("Cancel").frame(maxWidth: .infinity)
            }
            .buttonStyle(HUDButtonStyle(color: .hudMuted))
            if confirmation.options.count == 1 {
                Text("Or just say \"Yes\" or \"No\"").font(.system(size: 12)).foregroundStyle(Color.hudMuted)
            }
        }
        .padding(16)
        .hudPanel(border: .hudLineStrong)
    }
}
