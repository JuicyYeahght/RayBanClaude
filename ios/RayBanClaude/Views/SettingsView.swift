import SwiftUI

struct SettingsView: View {
    @ObservedObject var viewModel: SessionViewModel
    @ObservedObject var rayBanManager: RayBanManager
    @ObservedObject var modeManager: ModeManager
    @Environment(\.dismiss) private var dismiss

    @State private var portText = ""
    @State private var testResult: (ok: Bool, text: String)?
    @State private var isTesting = false
    @State private var showRayBanInstructions = false
    @State private var showAddCustomMode = false
    /// Set when a theme is picked: the rebuilt list scrolls back to the theme rows
    @State private var scrollToTheme = false

    /// Theme changes rebuild the NavigationStack below (`.id`), not this view,
    /// so the sheet stays open and all @State above survives.
    @ObservedObject private var theme = ThemeStore.shared

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                settingsList
                    .onAppear {
                        guard scrollToTheme else { return }
                        scrollToTheme = false
                        DispatchQueue.main.async {
                            proxy.scrollTo(theme.id.rawValue, anchor: .center)
                        }
                    }
            }
        }
        .id(theme.id)
        .tint(Color.hudCyan)
    }

    private var settingsList: some View {
        List {
            Group {
                connectionSection
                appearanceSection
                directSection
                memorySection
                modesSection
                cameraSection
                rayBanSection
                voiceSection
                aboutSection
            }
            .hudSection()
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Settings")
        .hudList()
        .sheet(isPresented: $showRayBanInstructions) { RayBanInstructionsView() }
        .sheet(isPresented: $showAddCustomMode) { AddCustomModeView(modeManager: modeManager) }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Done") { dismiss() }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button(viewModel.isConnected ? "Reconnect" : "Connect") {
                    Task { await viewModel.connect() }
                    dismiss()
                }
                .fontWeight(.medium)
            }
        }
        .onAppear { portText = String(viewModel.config.gatewayPort) }
    }

    // MARK: - Appearance

    private var appearanceSection: some View {
        Section {
            ForEach(HUDThemeID.allCases) { option in
                themeRow(option)
            }
            Toggle("Animate background", isOn: $theme.animateBackground)
                .disabled(!theme.id.palette.isAnimated)
                .accessibilityIdentifier("settings-animate-background")
        } header: {
            HUDLabel("Appearance")
        } footer: {
            Text("Animated themes pause in Low Power Mode and with Reduce Motion")
        }
    }

    private func themeRow(_ option: HUDThemeID) -> some View {
        let palette = option.palette
        let isSelected = theme.id == option
        let third = palette.accent2 != palette.accent ? palette.accent2 : palette.ok
        return Button {
            guard !isSelected else { return }
            scrollToTheme = true
            theme.id = option
        } label: {
            HStack(spacing: 12) {
                HStack(spacing: 4) {
                    swatchDot(palette.surface)
                    swatchDot(palette.accent)
                    swatchDot(third)
                }
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(option.name)
                            .foregroundStyle(Color.hudInk)
                        if palette.isAnimated {
                            Text("Animated")
                                .font(.hudMono(11))
                                .foregroundStyle(Color.hudFaint)
                        }
                    }
                    Text(option.summary)
                        .font(.caption)
                        .foregroundStyle(Color.hudMuted)
                }
                Spacer(minLength: 8)
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.hudCyan)
                }
            }
            .contentShape(Rectangle())
        }
        .id(option.rawValue)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("settings-theme-\(option.rawValue)")
    }

    private func swatchDot(_ rgb: UInt32) -> some View {
        Circle()
            .fill(Color(rgb: rgb))
            .frame(width: 12, height: 12)
            .overlay(Circle().strokeBorder(Color.hudLineStrong, lineWidth: HUDMetrics.hairline))
    }

    // MARK: - Connection

    private var connectionSection: some View {
        Section {
            HStack(spacing: 12) {
                let statusColor = viewModel.isConnected ? Color.hudOK : Color.hudBad
                Image(systemName: viewModel.isConnected ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .font(.system(size: HUDMetrics.icon))
                    .foregroundStyle(statusColor)
                VStack(alignment: .leading, spacing: 4) {
                    Text(viewModel.isConnected ? "Connected" : "Not connected")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Color.hudInk)
                    Text(connectionDetail)
                        .font(.caption).foregroundStyle(Color.hudMuted)
                }
            }
            .padding(.vertical, 4)

            Picker("Connection type", selection: $viewModel.config.connectionMode) {
                ForEach(ConnectionMode.allCases) { Text($0.label).tag($0) }
            }

            if viewModel.config.connectionMode.usesPC {
                LabeledContent("PC address") {
                    TextField("192.168.178.20", text: $viewModel.config.gatewayHost)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                }
                LabeledContent("Away (Tailscale)") {
                    TextField("100.x.y.z (optional)", text: $viewModel.config.remoteHost)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                }
                LabeledContent("Port") {
                    // Separate text state: the field used to jump straight back to 18790 when deleting
                    TextField("18790", text: $portText)
                        .multilineTextAlignment(.trailing)
                        .keyboardType(.numberPad)
                        .onChange(of: portText) { _, text in
                            if let port = Int(text), (1024...65535).contains(port) { viewModel.config.gatewayPort = port }
                        }
                }
                LabeledContent("Token") {
                    SecureField("From the dashboard", text: $viewModel.config.channelToken)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                Button {
                    testConnection()
                } label: {
                    HStack {
                        SettingsActionLabel(title: "Test connection", systemImage: "bolt.horizontal.circle")
                        Spacer()
                        if isTesting {
                            ProgressView()
                        } else if let testResult {
                            Text(testResult.text).font(.caption).foregroundStyle(testResult.ok ? Color.hudOK : Color.hudBad)
                        }
                    }
                }
            }
        } header: {
            HUDLabel("Connection")
        } footer: {
            Text(connectionFooter)
        }
    }

    private var connectionDetail: String {
        guard viewModel.isConnected else { return "Scan the QR code or enter the details" }
        return viewModel.viaTailscale ? "Away via Tailscale" : "PC reachable, token valid"
    }

    private var connectionFooter: String {
        switch viewModel.config.connectionMode {
        case .channel:
            return "Run start.cmd on the PC and scan its QR code. Uses your Claude subscription and all PC tools. Away from home, install Tailscale on both devices and pair again"
        case .gateway:
            return "Standalone PC server with an Anthropic API key, paid per request. The token appears in the server window at startup"
        case .direct:
            return "The iPhone asks Claude directly over the internet. Needs an API key (below)"
        }
    }

    // MARK: - No PC

    private var directSection: some View {
        Section {
            LabeledContent("API key") {
                SecureField("sk-ant-", text: $viewModel.config.anthropicAPIKey)
                    .multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            if !viewModel.config.anthropicAPIKey.isEmpty && !viewModel.config.hasDirectKey {
                Label("This does not look like an Anthropic API key (starts with sk-ant-)", systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(Color.hudWarn)
            }
            Picker("Model", selection: $viewModel.config.directModel) {
                ForEach(DirectClaudeClient.models) { model in
                    VStack(alignment: .leading) {
                        Text(model.name)
                        Text(model.hint).font(.caption).foregroundStyle(Color.hudMuted)
                    }
                    .tag(model.id)
                }
            }
            if viewModel.config.connectionMode.usesPC {
                Toggle("Automatic when the PC is unreachable", isOn: $viewModel.config.directFallback)
            }
            Toggle("Web search", isOn: $viewModel.config.webSearchEnabled)
            if let url = URL(string: "https://console.anthropic.com/settings/keys") {
                Link(destination: url) { SettingsActionLabel(title: "Create an API key at Anthropic", systemImage: "key") }
            }
        } header: {
            HUDLabel("No PC (on the go)")
        } footer: {
            Text("Paid per question, not by your subscription: usually 1–3 cents with Opus 5.5, less with Sonnet or Haiku, about 1 cent per web search. No PC tools (email, files); timers, calls, navigation and photos still work. The key stays in this iPhone's Keychain")
        }
    }

    // MARK: - Memory

    private var memorySection: some View {
        Section {
            NavigationLink {
                MemoryView(memory: viewModel.memory, enabled: $viewModel.config.memoryEnabled)
            } label: {
                LabeledContent {
                    Text(viewModel.config.memoryEnabled ? "\(viewModel.memory.items.count) entries" : "Off")
                        .monospacedDigit()
                } label: {
                    Label {
                        Text("What Claude knows about you").foregroundStyle(Color.hudInk)
                    } icon: {
                        Image(systemName: "bookmark").foregroundStyle(Color.hudMuted)
                    }
                }
            }
        } header: {
            HUDLabel("Memory")
        } footer: {
            Text("Say \"Claudia, remember …\" to save something, with or without the PC. To bring in what Claude knows from your chats, paste it or use the Claude desktop app on the PC")
        }
    }

    // MARK: - Modes

    private var modesSection: some View {
        Section {
            ForEach(VisionMode.builtInModes) { mode in
                Toggle(isOn: Binding(
                    get: { modeManager.isBuiltInModeVisible(mode.id) },
                    set: { _ in modeManager.toggleBuiltInModeVisibility(id: mode.id) }
                )) {
                    modeLabel(name: mode.name, icon: mode.icon, color: mode.swiftColor)
                }
                .disabled(mode.id == VisionMode.general.id)
            }
            ForEach(modeManager.customModes) { mode in
                modeLabel(name: mode.name, icon: mode.icon, color: mode.swiftColor)
            }
            .onDelete { indexSet in
                let modes = modeManager.customModes
                indexSet.map { modes[$0].id }.forEach { modeManager.deleteCustomMode(id: $0) }
            }
            Button {
                showAddCustomMode = true
            } label: {
                SettingsActionLabel(title: "Create custom mode", systemImage: "plus.circle")
            }
        } header: {
            HUDLabel("Modes")
        } footer: {
            Text("Active: \(modeManager.activeMode.name). Modes set Claude's expertise and answer style. Swipe left to delete a custom mode")
        }
    }

    /// Mode row: icon in the text role, the mode's own color only as a small dot
    private func modeLabel(name: String, icon: String, color: Color) -> some View {
        Label {
            HStack(spacing: 8) {
                Text(name)
                Circle().fill(color).frame(width: 6, height: 6).accessibilityHidden(true)
            }
        } icon: {
            Image(systemName: icon).foregroundStyle(Color.hudMuted)
        }
    }

    // MARK: - Camera

    private var cameraSection: some View {
        Section {
            Picker("Camera", selection: $viewModel.activeFrameSource) {
                ForEach(FrameSourceType.allCases) { Label($0.rawValue, systemImage: $0.icon).tag($0) }
            }
            .pickerStyle(.segmented)

            LabeledContent("Status", value: viewModel.frameSourceStatus.label)

            VStack(alignment: .leading) {
                LabeledContent("Send image to Claude every") {
                    Text(String(format: "%.1f s", viewModel.config.videoFrameInterval)).monospacedDigit()
                }
                Slider(value: $viewModel.config.videoFrameInterval, in: 0.5...5.0, step: 0.5)
            }
            VStack(alignment: .leading) {
                LabeledContent("JPEG quality") {
                    Text("\(Int(viewModel.config.videoJPEGQuality * 100))%").monospacedDigit()
                }
                Slider(value: $viewModel.config.videoJPEGQuality, in: 0.3...1.0, step: 0.05)
            }
        } header: {
            HUDLabel("Camera")
        } footer: {
            Text("The current image goes with every question. Higher quality reads text better but uses more data")
        }
    }

    // MARK: - Glasses

    private var rayBanSection: some View {
        Section {
            HStack(spacing: 12) {
                Image(systemName: "eyeglasses").font(.system(size: HUDMetrics.icon)).foregroundStyle(Color.hudMuted)
                VStack(alignment: .leading, spacing: 4) {
                    Text(rayBanManager.deviceModel ?? rayBanManager.glassesName).font(.body)
                    if rayBanManager.deviceModel != nil {
                        Text(rayBanManager.glassesName).font(.caption).foregroundStyle(Color.hudMuted)
                    }
                }
                Spacer()
                if let battery = rayBanManager.batteryLevel {
                    Label("\(battery)%", systemImage: batteryIcon(battery))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Color.hudMuted)
                }
            }
            LabeledContent("Registration", value: rayBanManager.registrationLabel)
            LabeledContent("Microphone & voice", value: AudioSessionManager.shared.currentRouteLabel)
            if let open = rayBanManager.hingesOpen {
                LabeledContent("Temples", value: open ? "Open" : "Closed")
            }
            if let hint = rayBanManager.updateHint {
                Label(hint, systemImage: "arrow.down.circle").font(.caption).foregroundStyle(Color.hudWarn)
            }
            Toggle("Gestures (experimental)", isOn: $viewModel.config.glassesGestures)
            if viewModel.config.glassesGestures, rayBanManager.isRegistered {
                LabeledContent("Gestures", value: rayBanManager.gesturesActive ? "Active" : "Not active")
                if let hint = rayBanManager.gestureHint {
                    Label(hint, systemImage: "hand.tap").font(.caption).foregroundStyle(Color.hudWarn)
                }
            }
            if rayBanManager.isRegistered {
                Button("Unregister glasses", role: .destructive) {
                    Task { await rayBanManager.unregister() }
                }
            } else {
                Button {
                    Task { await viewModel.connectGlasses() }
                } label: {
                    SettingsActionLabel(title: "Connect glasses via Meta AI", systemImage: "link.circle")
                }
            }
            Button {
                showRayBanInstructions = true
            } label: {
                SettingsActionLabel(title: "Ray-Ban Meta Gen 2 guide", systemImage: "book.closed")
            }
        } header: {
            HUDLabel("Ray-Ban Meta")
        } footer: {
            Text("Register once in the Meta AI app; then the glasses come first for camera, mic and speakers, the iPhone is the fallback. The camera turns on only when a question needs a photo. Gestures (off by default): double-tap the touchpad to talk, short-press the capture button and Claude describes what you see. With gestures on, the glasses stay connected")
        }
    }

    private func batteryIcon(_ level: Int) -> String {
        switch level {
        case ..<15: return "battery.0percent"
        case ..<40: return "battery.25percent"
        case ..<65: return "battery.50percent"
        case ..<90: return "battery.75percent"
        default: return "battery.100percent"
        }
    }

    // MARK: - Language

    private var voiceSection: some View {
        Section {
            Picker("Language", selection: $viewModel.config.speechLanguage) {
                ForEach(ClaudeConfig.supportedLanguages, id: \.code) { Text($0.name).tag($0.code) }
            }
            VStack(alignment: .leading) {
                LabeledContent("Send after speech pause") {
                    Text(String(format: "%.1f s", viewModel.config.speechPauseThreshold)).monospacedDigit()
                }
                Slider(value: $viewModel.config.speechPauseThreshold, in: 0.5...3.0, step: 0.25)
            }
            Picker("iPhone voice", selection: $viewModel.config.appleVoiceId) {
                Text("Automatic (best installed)").tag("")
                ForEach(SpeechManager.installedVoices(for: viewModel.config.speechLanguage), id: \.identifier) { voice in
                    Text(SpeechManager.label(for: voice)).tag(voice.identifier)
                }
            }
            Toggle("Always use the iPhone voice", isOn: $viewModel.config.preferPhoneVoice)
            LabeledContent("Replies use", value: viewModel.activeVoiceSourceLabel)
            if !viewModel.lastVoiceSource.isEmpty {
                LabeledContent("Last reply came from", value: viewModel.lastVoiceSource)
            }
            Button { viewModel.testVoice() } label: { Text("Test voice").foregroundStyle(Color.hudCyan) }
            Toggle("Wake word \"Claudia\"", isOn: $viewModel.config.wakeWordEnabled)
            Toggle("Keep listening briefly after the answer", isOn: $viewModel.config.autoListen)
            Toggle("Keep listening when the iPhone is locked", isOn: $viewModel.config.listenWhenLocked)
            Toggle("Keep display on while the app is open", isOn: $viewModel.config.keepScreenOn)

            if viewModel.config.connectionMode != .channel {
                LabeledContent("ElevenLabs key") {
                    SecureField("optional", text: $viewModel.config.elevenLabsAPIKey)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                if !viewModel.config.elevenLabsAPIKey.isEmpty {
                    Picker("Voice", selection: $viewModel.config.elevenLabsVoiceId) {
                        ForEach(ElevenLabsVoice.allVoices) { Text("\($0.name) – \($0.description)").tag($0.id) }
                    }
                }
            }
        } header: {
            HUDLabel("Language and voice")
        } footer: {
            Text((viewModel.config.wakeWordEnabled
                  ? "With the wake word the app listens hands-free, even when locked (orange mic dot at the top right). Say \"Claudia\", then your question. Recognition stays on the iPhone. "
                  : "")
                 + (viewModel.config.connectionMode == .channel
                 ? "The iPhone voice is free and on-device. If the PC has a voice (Kokoro), replies use it unless \"Always use the iPhone voice\" is on. More voices: iOS Settings → Accessibility → Read & Speak (older iOS: Spoken Content) → Voices"
                 : "Without an ElevenLabs key the free iPhone voice is used"))
        }
    }

    // MARK: - About

    private var aboutSection: some View {
        Section {
            LabeledContent("Version", value: "\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–") (build \(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "–"))")
            if let url = URL(string: "https://github.com/MoinMornhart/RayBanClaude") {
                Link(destination: url) { SettingsActionLabel(title: "Project on GitHub", systemImage: "chevron.left.forwardslash.chevron.right") }
            }
        } header: {
            HUDLabel("About CLAUDIA")
        } footer: {
            Text("Open source (MIT), fork of visionclaude. Unofficial, not affiliated with Meta, Ray-Ban/EssilorLuxottica or Anthropic")
        }
    }

    private func testConnection() {
        isTesting = true
        testResult = nil
        Task {
            do {
                try await viewModel.bridge.checkAuthorized()
                testResult = (true, "OK – token valid")
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } catch {
                testResult = (false, error.localizedDescription)
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            }
            isTesting = false
        }
    }
}

// MARK: - Action rows

/// Tappable row label with the icon in the theme accent too (List otherwise draws the icon in system blue)
fileprivate struct SettingsActionLabel: View {
    let title: String
    let systemImage: String

    var body: some View {
        Label {
            Text(title).foregroundStyle(Color.hudCyan)
        } icon: {
            Image(systemName: systemImage).foregroundStyle(Color.hudCyan)
        }
    }
}

// MARK: - Custom mode

struct AddCustomModeView: View {
    @ObservedObject var modeManager: ModeManager
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var selectedIcon = "star.fill"
    @State private var selectedColor = "#E87B35"
    @State private var systemPrompt = ""
    @State private var quickActionsText = ""

    private let iconOptions = [
        "star.fill", "heart.fill", "flame.fill", "leaf.fill", "hammer.fill", "paintbrush.fill", "wrench.fill", "scissors",
        "cart.fill", "bag.fill", "house.fill", "car.fill", "cross.case.fill", "stethoscope", "pill.fill", "book.fill",
        "graduationcap.fill", "music.note", "camera.fill", "fork.knife", "cup.and.saucer.fill", "pawprint.fill",
        "map.fill", "lightbulb.fill",
    ]
    private let colorOptions = [
        "#E87B35", "#E5484D", "#D9A441", "#C9B458", "#4CC38A", "#56D4EA",
        "#5B8DEF", "#8E8CD8", "#B07CC6", "#D27A9A", "#7FB069", "#A1A1A6",
    ]

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section(hud: "Name") {
                        TextField("e.g. Chef, Gardener, Tutor", text: $name)
                    }
                    Section(hud: "Icon") {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 8), spacing: 8) {
                            ForEach(iconOptions, id: \.self) { icon in
                                let isSelected = selectedIcon == icon
                                Button { selectedIcon = icon } label: {
                                    Image(systemName: icon)
                                        .font(.system(size: HUDMetrics.icon))
                                        .frame(width: 36, height: 36)
                                        .foregroundStyle(isSelected ? Color.hudCyan : Color.hudMuted)
                                        .background(RoundedRectangle(cornerRadius: HUDMetrics.radiusControl, style: .continuous)
                                            .fill(isSelected ? Color.hudRaised : Color.hudSurface))
                                        .overlay(RoundedRectangle(cornerRadius: HUDMetrics.radiusControl, style: .continuous)
                                            .strokeBorder(isSelected ? Color.hudLineStrong : Color.hudLine, lineWidth: HUDMetrics.hairline))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    Section(hud: "Color") {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 8) {
                            ForEach(colorOptions, id: \.self) { hex in
                                Button { selectedColor = hex } label: {
                                    Circle()
                                        .fill(Color(hex: hex) ?? Color.hudMuted)
                                        .frame(width: 32, height: 32)
                                        .overlay(Circle().strokeBorder(selectedColor == hex ? Color.hudInk : Color.clear, lineWidth: 2))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    Section {
                        TextEditor(text: $systemPrompt)
                            .frame(minHeight: 112)
                            .scrollContentBackground(.hidden)
                    } header: {
                        HUDLabel("Instructions for Claude")
                    } footer: {
                        Text("Describe the field of expertise and answer style, e.g. \"You are a chef. Identify ingredients and suggest quick dishes.\"")
                    }
                    Section {
                        TextField("What is this?, How do I cook this?", text: $quickActionsText)
                    } header: {
                        HUDLabel("Quick commands, comma-separated")
                    }
                }
                .hudSection()
            }
            .hudList()
            .navigationTitle("New mode")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") { save() }
                        .fontWeight(.medium)
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty
                                  || systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func save() {
        let actions = quickActionsText.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        modeManager.addCustomMode(
            name: name.trimmingCharacters(in: .whitespaces),
            icon: selectedIcon,
            color: selectedColor,
            prompt: systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines),
            quickActions: actions
        )
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        dismiss()
    }
}

// MARK: - Glasses guide

struct RayBanInstructionsView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Group {
                    Section(hud: "Requirements") {
                        Text("Ray-Ban Meta (Gen 2 or Gen 1), Oakley Meta or Meta Ray-Ban Display")
                        Text("Meta AI app (version 290 or later) – glasses paired there")
                        Text("Current glasses firmware (V128 or later) – the Meta AI app prompts for updates")
                        linkRow("Get the Meta AI app", "https://apps.apple.com/app/meta-ai/id1662457680")
                    }
                    Section(hud: "Turn on developer mode") {
                        step(1, "Meta AI app → Settings → your glasses → Developer mode → on")
                        step(2, "Restart the glasses: hold the button for 15 seconds, then press briefly")
                        Text("Developer mode can switch itself off after firmware updates – if so, turn it on again.")
                            .font(.caption).foregroundStyle(Color.hudMuted)
                    }
                    Section(hud: "Connect in CLAUDIA") {
                        step(3, "Settings → \"Connect glasses via Meta AI\"")
                        step(4, "In the Meta AI app tap \"Allow\" – you will land back here")
                        step(5, "Switch to \"Glasses\" at the bottom right and confirm the camera permission")
                    }
                    Section(hud: "Tips for Gen 2") {
                        Text("Unfold the temples – the stream stops when they are closed (it restarts automatically when you open them).")
                        Text("One tap on the touchpad pauses the connection, another resumes it.")
                        Text("With gestures turned on (Settings → Ray-Ban Meta): double-tap the touchpad – Claude listens immediately, no \"Claudia\" needed. Short press of the capture button – photo, and Claude tells you what you see.")
                        Text("While gestures are on, tap-and-hold ends the connection (the app reconnects after a few seconds), and swiping on the temple may not change the volume – adjust it on the iPhone or turn the gestures off.")
                        Text("Claude can take a sharp photo with the glasses on its own, e.g. to read text.")
                        Text("Below 10% battery the glasses refuse the camera stream.")
                    }
                    Section(hud: "Troubleshooting") {
                        Text("No glasses found: switched on, temples open, connected in the Meta AI app?")
                        Text("\"Device not available\": switch the glasses off and on, then connect again.")
                        linkRow("Meta Wearables docs", "https://wearables.developer.meta.com/docs/develop/")
                    }
                }
                .hudSection()
            }
            .hudList()
            .navigationTitle("Set up Ray-Ban Meta")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
            }
        }
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            HUDStepBadge(number: number)
            Text(text)
        }
    }

    @ViewBuilder
    private func linkRow(_ title: String, _ urlString: String) -> some View {
        if let url = URL(string: urlString) {
            Link(destination: url) { SettingsActionLabel(title: title, systemImage: "arrow.up.right.square") }
        }
    }
}
