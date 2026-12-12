import Foundation
import Combine
import SwiftUI
import UIKit
import MWDATCore

enum SessionState: String {
    case disconnected = "Disconnected"
    case idle = "Ready"
    case standby = "Say \"Claudia\""
    case listening = "Listening"
    case thinking = "Thinking"
    case speaking = "Speaking"
}

/// Which route a question is currently taking to Claude
enum Route: Equatable {
    /// PC: Claude Code (channel) or gateway
    case pc
    /// No PC: directly to the Claude API
    case direct
    /// Neither PC reachable nor API key available
    case none
}

@MainActor
final class SessionViewModel: ObservableObject {
    @Published private(set) var state: SessionState = .disconnected
    @Published private(set) var transcript: [TranscriptMessage] = []
    @Published private(set) var currentTranscription: String = ""
    @Published private(set) var isConnected: Bool = false
    @Published private(set) var isProcessing: Bool = false
    @Published var errorMessage: String?
    @Published var notice: String?

    @Published var config: ClaudeConfig {
        didSet {
            guard config != oldValue else { return }
            applyConfig()
            config.save()
            if config.wakeWordEnabled != oldValue.wakeWordEnabled, state == .idle || state == .standby { goIdle() }
            if config.memoryEnabled != oldValue.memoryEnabled { syncMemory() }
        }
    }

    /// Connected via Tailscale (away) instead of the home Wi-Fi
    @Published private(set) var viaTailscale = false
    /// Voice engine the PC reports for reply audio ("maya", "kokoro", "elevenlabs"; empty = none)
    @Published private(set) var pcVoiceEngine = ""
    /// Where the last spoken reply came from, e.g. "iPhone (iOS) – Ava – Premium (en-US)" or "PC – Kokoro"
    @Published private(set) var lastVoiceSource = ""
    /// A Settings voice test is playing – afterwards go back to idle instead of listening
    private var isVoiceTest = false

    @Published var activeFrameSource: FrameSourceType = .iPhone {
        didSet { if activeFrameSource != oldValue { switchFrameSource() } }
    }
    @Published private(set) var frameSourceStatus: FrameSourceStatus = .disconnected

    /// Pairing from QR code – waiting for confirmation
    @Published var pendingPairing: PairingRequest?
    /// Tool approval from Claude Code – waiting for Allow/Deny
    @Published private(set) var pendingPermission: PermissionRequest? {
        didSet {
            // Whenever the open request is answered, resolved elsewhere or replaced,
            // the auto-deny timer of the old request must not fire anymore.
            if pendingPermission?.id != oldValue?.id {
                permissionTimer?.cancel()
                permissionTimer = nil
                permissionAwaitingVoice = nil
                permissionDeadline = nil
            }
        }
    }
    /// Auto-deny timer for the open tool approval (see `permissionAnswerTimeout`)
    private var permissionTimer: Task<Void, Never>?
    /// Without a spoken/tapped answer, a tool approval is denied this long AFTER the prompt
    /// has been read out (20 s) – the read-back itself no longer eats into the answer time.
    private let permissionAnswerTimeout: TimeInterval = 20
    /// Safety cap if the read-back never reports "finished" (TTS error): deny after this long
    private let permissionSpeechCap: TimeInterval = 60
    /// Requests that need a phone tap (sending messages) wait this long for the tap
    private let permissionTapTimeout: TimeInterval = 60
    /// Further approvals that arrived while one was open – answered one after another
    private var permissionQueue: [PermissionRequest] = []
    /// More than this many waiting approvals → the extra ones are denied (no endless approval chains)
    private let maxQueuedPermissions = 3
    /// ID of the request whose read-back has finished – only then can a spoken answer count for it
    /// (an approval said while a newer prompt is still playing must not approve that newer one)
    private var permissionAwaitingVoice: String?
    /// When the answer window of the open request ends (set once – repeating does not extend it)
    private var permissionDeadline: Date?
    /// Speech recognition should expect the code word
    private static let approvalPhrases = ["Claudia, run it", "Claudia", "run it"]

    @Published var codeToast: DetectedCode?

    let modeManager = ModeManager()
    let bridge: ClaudeBridge
    let speechManager = SpeechManager()
    let cameraManager = CameraManager()
    let rayBanManager = RayBanManager()
    let phoneActions = PhoneActionHandler()
    let directClient = DirectClaudeClient()
    /// What Claude remembers about you – in demo mode only in memory
    let memory = MemoryStore(persistent: !DemoMode.isActive)

    private var cancellables = Set<AnyCancellable>()
    private var watchdog: Task<Void, Never>?
    private var lastGatewayMode: String?
    /// Gateway conversation already knows the memory
    private var gatewayMemorySent = false
    /// The photo Claude received last (for "Take a photo" → save to the photo library)
    private var lastPhoto: (data: Data, date: Date)?
    /// Diagnostics from the last photo attempt (path, brightness, retries) – goes along to Claude
    private var lastPhotoReport: String?
    /// For this long the last photo still counts as "the photo from just now"
    private let lastPhotoValidity: TimeInterval = 120
    /// Route of the question currently being processed
    private var processingRoute: Route = .none

    /// Without a delivery confirmation, a message counts as lost after this time
    private let ackTimeout: UInt64 = 10_000_000_000
    /// Without a reply from Claude, "Thinking" ends after this time
    private let replyTimeout: UInt64 = 180_000_000_000
    /// After a reply, wait this long for a follow-up, then go back to the wake word
    private let followUpTimeout: TimeInterval = 8
    /// After the double tap, wait this long for the question (as after "Claudia")
    private let gestureListenTimeout: TimeInterval = 7
    /// Question for the capture button – `VisionIntent` recognizes from it that a photo is needed
    static let gesturePhotoQuestion = "What do you see?"

    init(config: ClaudeConfig = ClaudeConfig.load()) {
        self.config = config
        self.bridge = ClaudeBridge(config: config)
        applyConfig()
        setupBindings()
        setupBridgeCallbacks()
        setupSpeechCallbacks()
        setupPhoneActions()
        memory.onChange = { [weak self] in self?.syncMemory() }
        if DemoMode.isActive {
            loadDemo()
        } else {
            rayBanManager.startMonitoringRegistration()
            // The glasses take priority: if paired, they are the camera (iPhone only as a fallback)
            if rayBanManager.isRegistered { activeFrameSource = .rayBan }
        }
    }

    /// Sample conversation for screenshots (`-demo`): nothing is started or sent
    private func loadDemo() {
        activeFrameSource = .rayBan
        isConnected = true
        frameSourceStatus = .connected
        modeManager.setActiveMode(VisionMode.hvac)
        transcript = [
            TranscriptMessage(role: .user, text: "How old is the boiler and what does F28 mean?"),
            TranscriptMessage(role: .assistant, text: "A Thermavia CondensPro 24 from 2014, so a good twelve years old. F28 means: ignition failed – first check whether the gas valve is open."),
            TranscriptMessage(role: .user, text: "Set a timer for ten minutes for the pasta."),
            TranscriptMessage(role: .system, text: "📱 Timer \"Pasta\" set for 10 min"),
            TranscriptMessage(role: .assistant, text: "On it – I'll let you know in ten minutes."),
        ]
        var confirmation: ActionConfirmation?
        if DemoMode.showConfirmation {
            transcript.append(TranscriptMessage(role: .user, text: "Call Mom."))
            transcript.append(TranscriptMessage(role: .system, text: "📱 Follow-up on the iPhone: call Mom (mobile)"))
            confirmation = ActionConfirmation(kind: .call, title: "Call Mom?",
                                              options: [.init(label: "Mom (mobile)", value: "+490000000000")])
        }
        phoneActions.showDemo(timerLabel: "Pasta", seconds: 9 * 60 + 41, confirmation: confirmation)
        memory.loadDemo(["Daughter is named Mia, birthday on May 3", "Drinks espresso without sugar", "Works as a heating engineer"])
        state = .standby
    }

    // MARK: - Setup

    private func applyConfig() {
        bridge.updateConfig(config)
        speechManager.setLanguage(config.speechLanguage)
        speechManager.setPauseThreshold(config.speechPauseThreshold)
        speechManager.configureElevenLabs(apiKey: config.elevenLabsAPIKey, voiceId: config.elevenLabsVoiceId)
        speechManager.setAppleVoice(config.appleVoiceId)
        speechManager.wakeWordEnabled = config.wakeWordEnabled
        phoneActions.memory = config.memoryEnabled ? memory : nil
        cameraManager.configure(frameInterval: config.videoFrameInterval, jpegQuality: config.videoJPEGQuality)
        rayBanManager.configure(frameInterval: config.videoFrameInterval, jpegQuality: config.videoJPEGQuality)
        rayBanManager.gesturesEnabled = config.glassesGestures
    }

    private func setupBindings() {
        // Pass mode and action changes on to the UI. The glasses are deliberately
        // NOT passed on – otherwise every video frame would recompute the whole UI.
        [modeManager.objectWillChange, phoneActions.objectWillChange, memory.objectWillChange].forEach { publisher in
            publisher.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)
        }

        bridge.$state
            .sink { [weak self] state in self?.bridgeStateChanged(state) }
            .store(in: &cancellables)

        bridge.$isRemote
            .sink { [weak self] remote in self?.viaTailscale = remote }
            .store(in: &cancellables)

        // Glasses paired later → use the glasses from now on
        rayBanManager.$isRegistered
            .removeDuplicates()
            .dropFirst()
            .filter { $0 }
            .sink { [weak self] _ in self?.activeFrameSource = .rayBan }
            .store(in: &cancellables)

        rayBanManager.$connectionStatus
            .sink { [weak self] status in
                guard let self, self.activeFrameSource == .rayBan else { return }
                self.frameSourceStatus = status
            }
            .store(in: &cancellables)

        // Touchpad and capture button of the glasses (like Meta AI)
        rayBanManager.onGesture = { [weak self] gesture in self?.handleGlassesGesture(gesture) }

        cameraManager.$connectionStatus
            .sink { [weak self] status in
                guard let self, self.activeFrameSource == .iPhone else { return }
                self.frameSourceStatus = status
            }
            .store(in: &cancellables)

        speechManager.$transcribedText
            .sink { [weak self] text in
                guard let self else { return }
                self.currentTranscription = text
                // Wake the camera while the question is still being spoken ("What does it say on the …") – saves waiting time
                if self.speechManager.listenMode == .command, VisionIntent.needsImage(text) {
                    self.activeSource.prepareCapture()
                }
            }
            .store(in: &cancellables)

        cameraManager.$lastDetectedCode
            .compactMap { $0 }
            .sink { [weak self] code in self?.handleDetectedCode(code) }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: .audioInterruptionBegan)
            .sink { [weak self] _ in
                self?.isVoiceTest = false
                self?.speechManager.stopListening()
                self?.speechManager.stopSpeaking()
                if self?.isConnected == true { self?.state = .idle }
            }
            .store(in: &cancellables)

        // After a call or similar, listen for the wake word again
        NotificationCenter.default.publisher(for: .audioInterruptionEnded)
            .sink { [weak self] _ in self?.goIdle() }
            .store(in: &cancellables)
    }

    private func bridgeStateChanged(_ bridgeState: ClaudeBridge.ConnectionState) {
        isConnected = bridgeState == .connected
        switch bridgeState {
        case .connected:
            errorMessage = nil
        case .failed(let message):
            if route == .direct {
                notice = "PC unreachable – asking directly"
            } else {
                errorMessage = message
            }
            fallthrough
        case .disconnected, .connecting:
            if processingRoute == .pc { finishProcessing() }
            // Can't answer without the PC; Claude Code keeps the prompt in its terminal.
            pendingPermission = nil
            permissionQueue.removeAll()
            if route == .direct {
                activateDirect()
            } else if state != .disconnected {
                speechManager.releaseMicrophone()
                state = .disconnected
            }
        }
    }

    private func setupBridgeCallbacks() {
        bridge.onConnected = { [weak self] in
            guard let self else { return }
            try? AudioSessionManager.shared.configureForVoiceChat()
            self.syncMemory() // Claude on the PC gets the memory list with the first message
            self.pcVoiceEngine = self.bridge.pcVoiceEngine
            if !self.activeSource.isRunning { self.startActiveFrameSource() }
            self.goIdle()
        }
        bridge.onMemory = { [weak self] op, items in self?.applyMemoryFromPC(op: op, items: items) }
        bridge.onReply = { [weak self] reply in self?.handleReply(reply) }
        bridge.onEdit = { [weak self] id, text in
            guard let self, let index = self.transcript.firstIndex(where: { $0.id == id }) else { return }
            self.transcript[index].text = text
        }
        bridge.onAck = { [weak self] id in
            guard let self, let index = self.transcript.firstIndex(where: { $0.id == id }) else { return }
            self.transcript[index].delivered = true
            self.armWatchdog(replyTimeout: true)
        }
        bridge.onCaptureRequest = { [weak self] id, reason in
            Task { await self?.handleCaptureRequest(id: id, reason: reason) }
        }
        bridge.onPermissionRequest = { [weak self] request in self?.handlePermissionRequest(request) }
        bridge.onPermissionResolved = { [weak self] id in
            guard let self else { return }
            self.permissionQueue.removeAll { $0.id == id }
            if self.pendingPermission?.id == id {
                self.pendingPermission = nil
                self.presentNextPermission()
            }
        }
        bridge.onPhoneAction = { [weak self] action in
            Task { await self?.handlePhoneAction(action) }
        }
        bridge.onServerError = { [weak self] message in
            self?.errorMessage = message
            self?.finishProcessing()
        }
    }

    private func setupSpeechCallbacks() {
        speechManager.onSpeechPause = { [weak self] text in
            Task { await self?.handleUserSpeech(text, fromVoice: true) }
        }
        speechManager.onVoiceNote = { [weak self] note in
            guard let self else { return }
            self.transcript.append(TranscriptMessage(role: .system, text: "🔈 [build \(Self.buildNumber)] \(note)"))
            // A voice note means the PC/ElevenLabs audio failed and the iPhone voice took over
            self.lastVoiceSource = self.phoneVoiceLabel
        }
        speechManager.onWakeWord = { [weak self] in
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            self?.state = .listening
        }
        speechManager.onSpeechFinished = { [weak self] in
            guard let self, self.state == .speaking else { return }
            // Approval read out → listen for "Claudia, run it" right away (no wake word, no phone),
            // regardless of the follow-up setting. The answer window starts only now.
            if let request = self.pendingPermission {
                self.isVoiceTest = false
                self.openAnswerWindow(for: request)
                return
            }
            if self.isVoiceTest {
                self.isVoiceTest = false
                self.goIdle()
                return
            }
            // canTalk instead of isConnected – otherwise there was never a follow-up without a PC (direct)
            if self.config.autoListen && self.canTalk {
                // Wait briefly for a follow-up – with the wake word, return to standby afterwards
                self.startListening(noSpeechTimeout: self.config.wakeWordEnabled ? self.followUpTimeout : nil)
            } else {
                self.goIdle()
            }
        }
        // Listening ended without a command (silence, error) → back to standby
        speechManager.onListeningStopped = { [weak self] _ in
            guard let self, self.state == .listening else { return }
            self.goIdle()
        }
    }

    private func setupPhoneActions() {
        phoneActions.latestPhoto = { [weak self] in
            guard let self else { return nil }
            if let recent = self.lastPhoto, Date().timeIntervalSince(recent.date) < self.lastPhotoValidity {
                return recent.data
            }
            return await self.takePhoto()
        }
        phoneActions.onTimerFired = { [weak self] timer in
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            let text = timer.isAlarm ? "Alarm: \(timer.label)." : "Your timer \(timer.label) has finished."
            self?.transcript.append(TranscriptMessage(role: .system, text: "⏱ \(text)"))
            self?.speak(text, audioPath: nil)
        }
    }

    /// PC connected → PC; otherwise (if allowed and API key present) direct; otherwise nothing
    var route: Route {
        if config.connectionMode == .direct { return config.hasDirectKey ? .direct : .none }
        if isConnected { return .pc }
        return config.directFallback && config.hasDirectKey ? .direct : .none
    }

    /// Can a question be asked right now (PC or direct)?
    var canTalk: Bool { route != .none }

    /// Resting state without active recording: with wake word "Say Claudia", otherwise "Ready"
    private var restingState: SessionState {
        guard canTalk else { return .disconnected }
        return config.wakeWordEnabled ? .standby : .idle
    }

    /// Back to the resting state – with the wake word, the app listens for "Claudia" again.
    func goIdle() {
        guard !speechManager.isSpeaking else { return }
        if canTalk && config.wakeWordEnabled {
            speechManager.enterStandby()
        } else {
            speechManager.releaseMicrophone() // without the wake word nobody needs the microphone
        }
        state = isProcessing ? .thinking : restingState
    }

    // MARK: - Foreground / Background

    /// Locked or in your pocket: with pocket mode the app keeps listening through the glasses
    /// (background audio), otherwise it releases the microphone. Back in the foreground it resumes.
    func scenePhaseChanged(_ phase: ScenePhase) {
        switch phase {
        case .background:
            if !config.listenWhenLocked {
                speechManager.releaseMicrophone()
                // End the glasses session cleanly before the app is suspended – otherwise the glasses can get stuck
                rayBanManager.releaseCamera()
                if state == .standby || state == .listening { state = .idle }
            }
        case .active:
            Task { await phoneActions.refreshTimers() }
            // If the glasses were released before suspending, the gestures come back now
            if activeFrameSource == .rayBan, canTalk { rayBanManager.restoreGestureSession() }
            if !speechManager.isSpeaking, !speechManager.isListening, state != .disconnected { goIdle() }
        default:
            break
        }
    }

    // MARK: - Connection

    func connect() async {
        errorMessage = nil
        if config.connectionMode.usesPC {
            if config.baseURL != nil, !config.channelToken.isEmpty {
                await bridge.connect()
            } else if !config.hasDirectKey {
                errorMessage = "Not paired yet – scan the QR code in the PC dashboard or set up \"No PC\" in Settings"
            }
        }
        if route == .direct { activateDirect() }
        if route == .none && config.connectionMode == .direct {
            errorMessage = DirectError.missingKey.localizedDescription
        }
    }

    /// Get going without a PC: start the camera and listen for the wake word
    private func activateDirect() {
        if !activeSource.isRunning { startActiveFrameSource() }
        if state == .disconnected || state == .idle || state == .standby { goIdle() }
    }

    func disconnect() {
        speechManager.releaseMicrophone()
        speechManager.stopSpeaking()
        cameraManager.stop()
        rayBanManager.stop()
        bridge.disconnect()
        frameSourceStatus = .disconnected
        state = .disconnected
    }

    /// Links into the app: pairing (`raybanclaude://pair?…`) or callback from the Meta AI app.
    func handleIncomingURL(_ url: URL) {
        if let pairing = PairingRequest(url: url) {
            pendingPairing = pairing
            return
        }
        guard URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .contains(where: { $0.name == "metaWearablesAction" }) == true else {
            if url.host == PairingRequest.urlHost {
                errorMessage = "Invalid pairing code – generate a new one in the dashboard"
            }
            return
        }
        Task {
            do {
                _ = try await Wearables.shared.handleUrl(url)
            } catch {
                errorMessage = "Meta AI callback failed: \(error.localizedDescription)"
            }
        }
    }

    func confirmPairing() {
        guard let pairing = pendingPairing else { return }
        pendingPairing = nil
        var updated = config
        updated.gatewayHost = pairing.host
        updated.remoteHost = pairing.remote ?? ""
        updated.gatewayPort = pairing.port
        updated.channelToken = pairing.token
        updated.connectionMode = .channel
        config = updated
        notice = pairing.remote == nil
            ? "Paired with \(pairing.host)"
            : "Paired – via Wi-Fi at home, via Tailscale when away"
        Task { await connect() }
    }

    func connectGlasses() async {
        await rayBanManager.register()
    }

    // MARK: - Frame source

    private func switchFrameSource() {
        cameraManager.stop()
        rayBanManager.stop()
        frameSourceStatus = .disconnected
        if canTalk { startActiveFrameSource() }
    }

    private func startActiveFrameSource() {
        do {
            switch activeFrameSource {
            case .iPhone: try cameraManager.start()
            case .rayBan: try rayBanManager.start()
            }
        } catch {
            frameSourceStatus = .error(error.localizedDescription)
            errorMessage = error.localizedDescription
        }
    }

    private var activeSource: any FrameSource {
        switch activeFrameSource {
        case .iPhone: return cameraManager
        case .rayBan: return rayBanManager
        }
    }

    // MARK: - QR codes / barcodes

    private func handleDetectedCode(_ code: DetectedCode) {
        if modeManager.activeMode.id == VisionMode.qrScanner.id {
            Task { await sendText("I scanned a \(code.typeLabel) code: \(code.value). What is this?") }
            return
        }
        codeToast = code
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            if self?.codeToast?.timestamp == code.timestamp { self?.codeToast = nil }
        }
    }

    func sendCodeToChat(_ code: DetectedCode) {
        codeToast = nil
        Task { await sendText("I scanned a \(code.typeLabel) code: \(code.value). What is this?") }
    }

    func copyCodeToClipboard(_ code: DetectedCode) {
        UIPasteboard.general.string = code.value
        codeToast = nil
        notice = "Copied"
    }

    // MARK: - Speech

    /// Microphone button: listen immediately in standby or idle, cancel while listening
    func toggleListening() {
        if speechManager.listenMode == .command {
            speechManager.stopListening()
            goIdle()
        } else {
            startListening()
        }
    }

    func startListening(noSpeechTimeout: TimeInterval? = nil, extraPhrases: [String] = []) {
        do {
            try speechManager.startListening(mode: .command, noSpeechTimeout: noSpeechTimeout, extraPhrases: extraPhrases)
            state = .listening
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
            goIdle()
        }
    }

    func interruptSpeaking() {
        isVoiceTest = false
        speechManager.stopSpeaking()
        state = restingState
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.startListening()
        }
    }

    // MARK: - Glasses gestures

    /// Like Meta AI: double tap → listen immediately (no wake word, even in the middle of an answer),
    /// capture button → photo and "What do you see?", back → cancel.
    private func handleGlassesGesture(_ gesture: GlassesGesture) {
        guard activeFrameSource == .rayBan else { return }
        guard canTalk else {
            notice = "Not connected – pair with the PC or set up \"No PC\""
            return
        }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        switch gesture {
        case .listen:
            startListening(noSpeechTimeout: gestureListenTimeout)
        case .photo:
            speechManager.stopSpeaking()
            rayBanManager.prepareCapture() // Wake the camera before the question goes out
            Task { await sendText(Self.gesturePhotoQuestion) }
        case .cancel:
            speechManager.stopSpeaking()
            speechManager.stopListening()
            goIdle()
        }
    }

    // MARK: - Sending

    func sendText(_ text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        await handleUserSpeech(trimmed, fromVoice: false)
    }

    /// - Parameter fromVoice: true only for speech from the microphone. Typed text, QR scans and
    ///   gestures never answer a tool approval.
    private func handleUserSpeech(_ text: String, fromVoice: Bool) async {
        // Open tool approval? Then EVERY utterance is the answer to it: only the code word
        // "Claudia, run it" approves, anything else denies (the microphone also hears the world).
        if fromVoice, let request = pendingPermission {
            // Heard before the read-back finished → not an answer to THIS request; ignore it
            guard permissionAwaitingVoice == request.id else { return }
            if Self.requiresTap(request) && Self.isApproval(text) {
                // Sending messages: voice may deny, but approving needs a tap on the phone
                speak("That one needs a tap on your phone.", audioPath: nil)
                return
            }
            await answerPermission(request, allow: Self.isApproval(text))
            if pendingPermission == nil { goIdle() }
            return
        }
        if let confirmation = phoneActions.confirmation, confirmation.options.count == 1, let yes = Self.interpretYesNo(text) {
            if yes { confirmAction(confirmation.options[0]) } else { dismissAction() }
            goIdle()
            return
        }
        guard !isProcessing else {
            notice = "Claude is still answering – wait a moment"
            goIdle()
            return
        }
        // This used to be "guard isConnected" – that completely blocked the no-PC (direct) route
        let currentRoute = route
        guard currentRoute != .none else {
            errorMessage = "Not connected – pair with the PC or set up \"No PC\""
            return
        }

        let id = "ios-\(UUID().uuidString.prefix(8))"
        let viaChannel = currentRoute == .pc && config.connectionMode == .channel
        transcript.append(TranscriptMessage(id: id, role: .user, text: text, delivered: !viaChannel))
        currentTranscription = ""
        isProcessing = true
        processingRoute = currentRoute
        errorMessage = nil
        goIdle() // while Claude is thinking, the app keeps responding to "Claudia"
        // Like Meta AI: photo only if the question needs one – otherwise the camera stays off
        let image = VisionIntent.needsImage(text) ? await photoForQuestion() : nil

        if currentRoute == .direct {
            await sendDirect(text: text, image: image)
        } else if viaChannel {
            do {
                armWatchdog(replyTimeout: false)
                // Temporary diagnostics while the black glasses photos are being tracked down
                let sent = image != nil ? text + (lastPhotoReport.map { "\n\($0)" } ?? "") : text
                try await bridge.send(.init(id: id, text: sent, source: activeFrameSource, mode: modeManager.activeMode, image: image))
            } catch {
                errorMessage = error.localizedDescription
                finishProcessing()
            }
        } else {
            await sendViaGateway(text: text, image: image)
        }
    }

    /// Photo for a question: iPhone viewfinder → current frame; glasses → briefly turn the camera on, take a photo, turn it off again
    private func photoForQuestion() async -> Data? {
        lastPhotoReport = nil
        if activeFrameSource == .iPhone, let frame = activeSource.consumeFrame() {
            lastPhoto = (frame, Date())
            return frame
        }
        let photo = await takePhoto()
        if photo == nil {
            notice = activeFrameSource == .rayBan
                ? "Glasses could not take a photo – asking without an image"
                : "No camera image – asking without an image"
        }
        return photo
    }

    /// Take a fresh photo and remember it as "the photo from just now". Glasses first – if they can't right now,
    /// the iPhone camera steps in (if the app is open).
    private func takePhoto() async -> Data? {
        var captured = await activeSource.capturePhoto()
        lastPhotoReport = activeSource.photoReport
        if captured == nil, activeFrameSource == .rayBan, let fallback = await iPhoneFallbackPhoto() {
            notice = "Glasses not ready – photo with the iPhone camera"
            captured = fallback
            lastPhotoReport = (lastPhotoReport ?? "") + " [used iPhone camera instead]"
        }
        guard let photo = captured else { return nil }
        lastPhoto = (photo, Date())
        transcript.append(TranscriptMessage(role: .system, text: "📸 Photo sent to Claude"))
        return photo
    }

    /// Fallback photo with the iPhone camera (only when the app is in the foreground – otherwise iOS blocks the camera)
    private func iPhoneFallbackPhoto() async -> Data? {
        guard UIApplication.shared.applicationState == .active else { return nil }
        let wasRunning = cameraManager.isRunning
        if !wasRunning {
            guard (try? cameraManager.start()) != nil else { return nil }
            // Let the camera start up and expose briefly (max. 2 s)
            for _ in 0..<20 where !cameraManager.isRunning {
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        let photo = await cameraManager.capturePhoto()
        if !wasRunning { cameraManager.stop() }
        return photo
    }

    /// No PC: directly to the Claude API; phone actions and photos run locally
    private func sendDirect(text: String, image: Data?) async {
        do {
            let answer = try await directClient.ask(text, image: image, mode: modeManager.activeMode, config: config,
                                                    memory: config.memoryEnabled ? memory.texts : nil) { [weak self] name, input in
                await self?.executeDirectTool(name: name, input: input)
                    ?? DirectClaudeClient.ToolOutput(text: "App not available", isError: true)
            }
            transcript.append(TranscriptMessage(role: .assistant, text: answer.text, toolCalls: answer.toolsUsed))
            finishProcessing()
            speak(answer.text, audioPath: nil)
        } catch {
            errorMessage = error.localizedDescription
            finishProcessing()
        }
    }

    private func executeDirectTool(name: String, input: [String: Any]) async -> DirectClaudeClient.ToolOutput {
        switch name {
        case "take_photo":
            guard let photo = await takePhoto() else {
                return DirectClaudeClient.ToolOutput(text: "No camera image available (glasses not ready or iPhone camera off)", isError: true)
            }
            return DirectClaudeClient.ToolOutput(text: "Current photo", imageJPEG: photo)
        case "phone_action":
            guard let kind = (input["action"] as? String).flatMap(PhoneAction.Kind.init(rawValue:)) else {
                return DirectClaudeClient.ToolOutput(text: "Unknown action", isError: true)
            }
            let action = PhoneAction(
                id: UUID().uuidString, kind: kind,
                durationSeconds: input["duration_seconds"] as? Int,
                time: input["time"] as? String,
                date: input["date"] as? String,
                label: input["label"] as? String,
                contact: input["contact"] as? String,
                number: input["number"] as? String,
                text: input["text"] as? String,
                destination: input["destination"] as? String
            )
            let result = await phoneActions.handle(action)
            transcript.append(TranscriptMessage(role: .system, text: (result.ok ? "📱 " : "⚠️ ") + result.message))
            return DirectClaudeClient.ToolOutput(text: result.message, isError: !result.ok)
        case "remember":
            guard config.memoryEnabled, let saved = memory.add(input["fact"] as? String ?? "") else {
                return DirectClaudeClient.ToolOutput(text: "Nothing saved (empty or memory off)", isError: true)
            }
            directClient.acknowledgeMemory(memory.texts)
            transcript.append(TranscriptMessage(role: .system, text: "🧠 Remembered: \(saved)"))
            return DirectClaudeClient.ToolOutput(text: "Remembered – \(memory.items.count) entries in memory.")
        case "forget":
            let removed = memory.forget(matching: input["fact"] as? String ?? "")
            guard !removed.isEmpty else { return DirectClaudeClient.ToolOutput(text: "Nothing is saved about that.") }
            directClient.acknowledgeMemory(memory.texts)
            transcript.append(TranscriptMessage(role: .system, text: "🧠 Forgotten: \(removed.joined(separator: ", "))"))
            return DirectClaudeClient.ToolOutput(text: "Deleted: \(removed.joined(separator: " | "))")
        default:
            return DirectClaudeClient.ToolOutput(text: "Unknown tool \(name)", isError: true)
        }
    }

    private func sendViaGateway(text: String, image: Data?) async {
        let mode = modeManager.activeMode
        // Only send the mode context when it changes (the conversation remembers it)
        var prefix = lastGatewayMode == mode.id ? "" : "[Mode \"\(mode.name)\": \(mode.systemPrompt)]\n\n"
        lastGatewayMode = mode.id
        // Memory once per conversation (the gateway remembers the history); remembering only works in the app there
        if config.memoryEnabled, !gatewayMemorySent, !memory.items.isEmpty {
            prefix = MemoryStore.promptBlock(memory.texts) + "\n" + prefix
        }
        gatewayMemorySent = true
        do {
            let response = try await bridge.chatREST(text: prefix + text, images: image.map { [$0] } ?? [])
            transcript.append(TranscriptMessage(role: .assistant, text: response.text, toolCalls: response.tool_calls.map(\.name)))
            finishProcessing()
            speak(response.text, audioPath: nil)
        } catch {
            errorMessage = error.localizedDescription
            finishProcessing()
        }
    }

    private func handleReply(_ reply: ClaudeBridge.Reply) {
        transcript.append(TranscriptMessage(id: reply.id, role: .assistant, text: reply.text, attachments: reply.attachments))
        finishProcessing()
        if reply.audioPath == nil && reply.audioData == nil && !pcVoiceEngine.isEmpty && !config.preferPhoneVoice {
            transcript.append(TranscriptMessage(role: .system, text: "🔈 [build \(Self.buildNumber)] The PC sent no voice audio – using the iPhone voice"))
        }
        speak(reply.text, audioPath: reply.audioPath, audioData: reply.audioData)
    }

    private static var buildNumber: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
    }

    private func speak(_ text: String, audioPath: String?, audioData: Data? = nil) {
        isVoiceTest = false // any real speech replaces a running voice test
        speechManager.stopListening()
        state = .speaking
        // "Always use the iPhone voice" → ignore the PC's audio and speak on the phone
        let usePCAudio = !config.preferPhoneVoice
        if usePCAudio, let audioData {
            speechManager.playAudioData(audioData)
            lastVoiceSource = pcVoiceLabel
        } else if usePCAudio, let audioPath, let request = bridge.fileRequest(audioPath) {
            speechManager.playRemoteAudio(request: request, fallbackText: text)
            lastVoiceSource = pcVoiceLabel
        } else {
            if usePCAudio, let audioPath {
                transcript.append(TranscriptMessage(role: .system, text: "🔈 Could not build the voice audio address (\(audioPath)) – using the iPhone voice"))
            }
            speechManager.speak(text)
            lastVoiceSource = phoneVoiceLabel
        }
    }

    // MARK: - Voice source

    /// "iPhone (iOS) – Ava – Premium (en-US)"
    var phoneVoiceLabel: String {
        if speechManager.usesElevenLabs { return "iPhone app – ElevenLabs" }
        return "iPhone (iOS) – " + (speechManager.currentAppleVoice.map { SpeechManager.label(for: $0) } ?? "system voice")
    }

    /// "PC – Kokoro"
    var pcVoiceLabel: String {
        let names = ["maya": "Maya1", "kokoro": "Kokoro", "elevenlabs": "ElevenLabs"]
        return "PC – " + (names[pcVoiceEngine] ?? "PC voice")
    }

    /// Which voice replies will use right now
    var activeVoiceSourceLabel: String {
        (isConnected && !pcVoiceEngine.isEmpty && !config.preferPhoneVoice) ? pcVoiceLabel : phoneVoiceLabel
    }

    /// Settings → "Test voice": the chosen iPhone voice says its name and where it comes from
    func testVoice() {
        guard state != .speaking, state != .listening, pendingPermission == nil else { return }
        let name = speechManager.currentAppleVoice?.name ?? "the iPhone voice"
        var sample = "Hi, I'm \(name). This voice comes from iOS on your iPhone."
        if isConnected && !pcVoiceEngine.isEmpty && !config.preferPhoneVoice {
            sample += " Your replies currently use \(pcVoiceLabel.replacingOccurrences(of: "PC – ", with: "")) on your PC."
        }
        isVoiceTest = true
        speechManager.stopListening()
        state = .speaking
        speechManager.speakWithPhoneVoice(sample)
        lastVoiceSource = "iPhone (iOS) – " + (speechManager.currentAppleVoice.map { SpeechManager.label(for: $0) } ?? "system voice")
    }

    private func finishProcessing() {
        watchdog?.cancel()
        watchdog = nil
        isProcessing = false
        if state == .thinking { state = restingState }
    }

    /// The app used to get stuck on "Thinking" forever without a reply.
    private func armWatchdog(replyTimeout: Bool) {
        watchdog?.cancel()
        let delay = replyTimeout ? self.replyTimeout : ackTimeout
        watchdog = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delay)
            guard !Task.isCancelled, let self, self.isProcessing else { return }
            self.errorMessage = replyTimeout
                ? "No reply from Claude – is Claude Code still running? Check the terminal for approvals."
                : "Message did not arrive – is Claude Code running with the channel?"
            self.finishProcessing()
        }
    }

    // MARK: - Photo on request (tool request_photo)

    private func handleCaptureRequest(id: String, reason: String?) async {
        notice = "📸 Claude is taking a photo" + (reason.map { ": \($0)" } ?? "")
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        let photo = await takePhoto()
        if photo == nil { notice = "Photo not possible – glasses ready?" }
        do {
            // Reply even without a photo – otherwise Claude waits in vain
            try await bridge.send(.init(id: "photo-\(UUID().uuidString.prefix(8))",
                                        text: (photo == nil ? "(Photo not possible – camera not ready) " : "") + (lastPhotoReport ?? ""),
                                        source: activeFrameSource, mode: modeManager.activeMode, image: photo, inReplyTo: id))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Phone actions (tool phone_action)

    private func handlePhoneAction(_ action: PhoneAction) async {
        let result = await phoneActions.handle(action)
        transcript.append(TranscriptMessage(role: .system, text: (result.ok ? "📱 " : "⚠️ ") + result.message))
        if phoneActions.confirmation != nil {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
        }
        do {
            try await bridge.sendActionResult(id: action.id, result: result)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func confirmAction(_ option: ActionConfirmation.Option) {
        transcript.append(TranscriptMessage(role: .system, text: "✅ \(option.label)"))
        phoneActions.confirm(option)
    }

    func dismissAction() {
        phoneActions.dismissConfirmation()
        transcript.append(TranscriptMessage(role: .system, text: "⛔ Cancelled"))
    }

    // MARK: - Memory

    /// Send the memory list to Claude on the PC (channel only; direct and gateway get it with the question)
    private func syncMemory() {
        gatewayMemorySent = false
        Task {
            do {
                try await bridge.sendMemory(memory.texts, enabled: config.memoryEnabled)
            } catch {
                print("[Memory] Sync with the PC failed: \(error.localizedDescription)")
            }
        }
    }

    /// Claude on the PC remembered or forgot something
    private func applyMemoryFromPC(op: String, items: [String]) {
        guard config.memoryEnabled else { return }
        switch op {
        case "add":
            items.forEach { memory.add($0, notify: false) }
            transcript.append(TranscriptMessage(role: .system, text: "🧠 Remembered: \(items.joined(separator: ", "))"))
        case "remove":
            memory.remove(texts: items, notify: false)
            transcript.append(TranscriptMessage(role: .system, text: "🧠 Forgotten: \(items.joined(separator: ", "))"))
        default:
            break
        }
    }

    // MARK: - Approvals (permission relay)

    private func handlePermissionRequest(_ request: PermissionRequest) {
        // Same request re-sent → ignore; another one still open → queue it (it used to silently
        // replace the open one, which then never got an answer and Claude Code waited forever)
        if pendingPermission?.id == request.id || permissionQueue.contains(where: { $0.id == request.id }) { return }
        if pendingPermission != nil {
            guard permissionQueue.count < maxQueuedPermissions else {
                // Flood protection: deny the extra request instead of queueing it
                Self.logPermissionDecision(request, decision: "queue full (deny)")
                Task { await sendPermissionDecision(request, allow: false) }
                return
            }
            permissionQueue.append(request)
            return
        }
        present(request)
    }

    /// Read the request out on the glasses. The answer window starts when the read-back ends
    /// (see `onSpeechFinished`); until then only the safety cap runs.
    private func present(_ request: PermissionRequest, after lead: String? = nil) {
        // Setting a new request cancels the timer of a previous one (didSet), so arm the new timer afterwards
        pendingPermission = request
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        armPermissionTimer(for: request, after: permissionSpeechCap)
        // One utterance only (no separate "Approved." first): two back-to-back utterances could
        // make the "finished" of the first one open the microphone while the prompt still plays.
        let prompt = Self.permissionPrompt(for: request)
        speak(lead.map { "\($0) Next: \(prompt)" } ?? prompt, audioPath: nil)
    }

    /// Read-back finished: listen for the answer right away (no wake word). The deadline is set
    /// once per request, so repeating the approval on a tap-only request does not extend it. The
    /// timer adds the speech-pause time, so an approval begun just before the end still counts.
    private func openAnswerWindow(for request: PermissionRequest) {
        let window = Self.requiresTap(request) ? permissionTapTimeout : permissionAnswerTimeout
        let deadline = permissionDeadline ?? Date().addingTimeInterval(window)
        if permissionDeadline == nil {
            permissionDeadline = deadline
            armPermissionTimer(for: request, after: window + config.speechPauseThreshold + 1)
        }
        permissionAwaitingVoice = request.id
        let remaining = max(1, deadline.timeIntervalSinceNow)
        startListening(noSpeechTimeout: remaining, extraPhrases: Self.approvalPhrases)
    }

    /// Say the result of the last request – combined with the next queued request, if any
    private func announceAndPresentNext(_ result: String) {
        guard pendingPermission == nil else { return }
        if permissionQueue.isEmpty {
            speak(result, audioPath: nil)
        } else {
            present(permissionQueue.removeFirst(), after: result)
        }
    }

    /// Next queued request after one was resolved by another connected app, without a spoken result
    private func presentNextPermission() {
        guard pendingPermission == nil, !permissionQueue.isEmpty else { return }
        present(permissionQueue.removeFirst())
    }

    /// (Re)arm the auto-deny timer – exactly one timer per open request
    private func armPermissionTimer(for request: PermissionRequest, after seconds: TimeInterval) {
        permissionTimer?.cancel()
        let nanoseconds = UInt64(seconds * 1_000_000_000)
        permissionTimer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: nanoseconds)
            guard !Task.isCancelled, let self else { return }
            await self.timeOutPermission(request)
        }
    }

    /// Answer from voice or from the card in the UI. Only the request that is still open is
    /// answered – a late or duplicate answer (or one after the timeout) is ignored.
    func answerPermission(_ request: PermissionRequest, allow: Bool) async {
        guard pendingPermission?.id == request.id else { return }
        pendingPermission = nil // also cancels the auto-deny timer (didSet)
        Self.logPermissionDecision(request, decision: allow ? "approve" : "deny")
        let delivered = await sendPermissionDecision(request, allow: allow)
        announceAndPresentNext(delivered ? (allow ? "Approved." : "Denied.") : "Couldn't reach the PC. Nothing was sent.")
    }

    /// Auto-deny after the answer window without an answer
    private func timeOutPermission(_ request: PermissionRequest) async {
        guard pendingPermission?.id == request.id else { return }
        // Drop the reference first so the didSet below does not cancel this very task
        // (a cancelled task could make the network send of the denial fail)
        permissionTimer = nil
        pendingPermission = nil
        speechManager.stopListening()
        Self.logPermissionDecision(request, decision: "timeout (deny)")
        let delivered = await sendPermissionDecision(request, allow: false)
        announceAndPresentNext(delivered ? "No answer. Denied." : "No answer, and the PC is unreachable.")
    }

    /// - Returns: false if the decision could not be sent (the user is told, not "Approved.")
    @discardableResult
    private func sendPermissionDecision(_ request: PermissionRequest, allow: Bool) async -> Bool {
        do {
            try await bridge.sendPermission(requestId: request.id, allow: allow)
            transcript.append(TranscriptMessage(role: .system, text: allow ? "✅ \(request.toolName) allowed" : "⛔ \(request.toolName) denied"))
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    /// Spoken approval prompt: tool name + the details the request already carries, then the code word
    static func permissionPrompt(for request: PermissionRequest) -> String {
        let trimSet = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "."))
        var prompt = "Claude wants to \(spokenAction(for: request.toolName))"
        // Your choice: say WHAT it does (Claude's short description), not the raw command.
        // The full command is still shown on the phone screen (ContentView approval card).
        let description = request.description.trimmingCharacters(in: trimSet)
        let preview = request.inputPreview.trimmingCharacters(in: .whitespacesAndNewlines)
        let spokenPreviewLimit = 120
        if isMemoryTool(request.toolName), !preview.isEmpty {
            // For memory, what gets saved IS the point – read it (shortened)
            prompt += ": \(preview.prefix(spokenPreviewLimit))"
        } else if !description.isEmpty {
            prompt += ": \(description)"
        } else if !preview.isEmpty {
            // No description given → fall back to a short look at the command
            prompt += ". Command: \(preview.prefix(spokenPreviewLimit))"
        }
        if requiresTap(request) { return prompt + ". This one needs a tap on your phone." }
        return prompt + ". To approve, say: Claudia, run it."
    }

    /// remember / forget – their input is the memory text itself
    static func isMemoryTool(_ toolName: String) -> Bool {
        toolName.hasSuffix("__remember") || toolName.hasSuffix("__forget")
    }

    /// Tool name as something you can listen to ("Bash" → "run a shell command")
    static func spokenAction(for toolName: String) -> String {
        let known: [String: String] = [
            "Bash": "run a shell command",
            "PowerShell": "run a PowerShell command",
            "WebFetch": "open a web page",
            "Write": "write a file",
            "Edit": "edit a file",
            "mcp__raybanclaude__remember": "save something to its memory",
            "mcp__raybanclaude__forget": "remove something from its memory",
        ]
        if let action = known[toolName] { return action }
        // mcp__claude_ai_Google_Calendar__create_event → "use Google Calendar: create event"
        let parts = toolName.components(separatedBy: "__")
        if parts.count == 3, parts[0] == "mcp" {
            let server = parts[1].replacingOccurrences(of: "claude_ai_", with: "").replacingOccurrences(of: "_", with: " ")
            let tool = parts[2].replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
            return "use \(server): \(tool)"
        }
        return "use \(toolName)"
    }

    /// Your rule: sending messages still needs a tap on the iPhone, never voice alone.
    /// Calendar events count too (attendees get invitation emails), as do public links and uploads.
    /// (Deleting, payments, passwords and system changes are denied outright on the PC.)
    static func requiresTap(_ request: PermissionRequest) -> Bool {
        let name = request.toolName.lowercased()
        // Words in tool names that send something to other people or publish it
        let sendingWords = ["send", "reply", "forward", "share", "publish", "post", "call", "message",
                            "event", "invite", "download_link", "file_request", "upload", "import", "export", "go-to-page"]
        guard name.hasPrefix("mcp__") else { return false }
        let toolPart = name.components(separatedBy: "__").last ?? name
        return sendingWords.contains { toolPart.contains($0) }
    }

    /// How speech recognition may spell "Claudia" (it sometimes hears "Claude", "Cloudia" or "Claudi")
    private static let approvalNames: Set<String> = ["claudia", "cloudia", "clodia", "klaudia", "claudya", "claudi", "claude"]
    /// What must follow the name
    private static let approvalAction = ["run", "it"]

    /// Approves ONLY if the whole utterance is "Claudia, run it".
    /// Case and punctuation are ignored. Without the name, or with anything extra
    /// ("Claudia, don't run it", "run it" alone), it counts as deny – the microphone also hears
    /// other people, and "run it" on its own is far too common to approve anything.
    static func isApproval(_ text: String) -> Bool {
        let words = text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        guard let name = words.first, approvalNames.contains(name) else { return false }
        return Array(words.dropFirst()) == approvalAction
    }

    /// Simple decision log with an ISO timestamp (a fuller audit log comes later)
    private static func logPermissionDecision(_ request: PermissionRequest, decision: String) {
        let timestamp = ISO8601DateFormatter().string(from: Date())
        print("[Approval] \(timestamp) \(decision): \(request.toolName) (request \(request.id))")
    }

    // The yes/no word lists below are NOT used for tool approvals anymore (those need "Claudia, run it").
    // They are still used for the single-option phone action confirmation (call/message/navigation).
    private static let yesWords = ["ja", "jawohl", "jo", "erlauben", "erlaube", "okay", "ok", "klar", "mach", "yes", "gerne", "anrufen", "senden", "los", "yeah", "yep", "sure", "allow", "approve", "go", "call", "send", "please", "sí", "si", "dale", "claro", "listo", "permitir", "permito", "aprobar", "llamar", "enviar", "manda", "mandá", "vale", "adelante", "bueno"]
    private static let noWords = ["nein", "nö", "ne", "nicht", "ablehnen", "lehne", "stopp", "stop", "no", "abbrechen", "nope", "deny", "reject", "cancel", "never", "nop", "nunca", "cancelar", "cancela", "cancelá", "rechazar", "rechaza", "detente", "basta"]

    /// Read "yes"/"no" from a spoken answer (nil = unclear)
    static func interpretYesNo(_ text: String) -> Bool? {
        let words = text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        let saysNo = words.contains { noWords.contains($0) }
        let saysYes = words.contains { yesWords.contains($0) }
        if saysNo { return false } // when in doubt, deny
        return saysYes ? true : nil
    }

    // MARK: - History

    func resetConversation() {
        transcript.removeAll()
        bridge.resetConversation()
        directClient.reset()
        lastGatewayMode = nil
        gatewayMemorySent = false
        errorMessage = nil
    }
}
