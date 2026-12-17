import SwiftUI
import AppKit
import ServiceManagement

/// One page, no tabs. Permissions come first only while something is missing.
struct SettingsView: View {
    @ObservedObject private var permissions = PermissionsCenter.shared
    @ObservedObject private var devices = AudioDeviceManager.shared
    @ObservedObject private var sounds = CustomSoundManager.shared
    @ObservedObject private var playback = PlaybackController.shared
    @AppStorage(DictationController.doubleTapKey) private var handsFree = false
    @AppStorage(MouseTriggerMonitor.defaultsKey) private var mouseButton = 0
    @AppStorage(DictationHistory.saveKey) private var saveHistory = true
    @AppStorage(IndicatorStyle.key) private var indicator = IndicatorStyle.pill
    @AppStorage(IndicatorPosition.key) private var indicatorPosition = IndicatorPosition.bottom
    @AppStorage(AppPresence.key) private var presence = AppPresence.menuBar
    @State private var loginEnabled = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }
    private var missingPermission: Bool { !permissions.microphoneGranted || !permissions.accessibilityTrusted }

    var body: some View {
        PageScroll {
            PageHeader(title: "Settings", summary: "Speek \(version) · everything stays on this Mac").padding(.bottom, 28)
            VStack(alignment: .leading, spacing: 26) {
                if missingPermission { permissionsSection }
                shortcut
                recording
                general
                if !missingPermission { permissionsSection }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            permissions.refresh()
        }
        .task {
            devices.loadAvailableDevices()
            while !Task.isCancelled {
                permissions.refresh()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private var shortcut: some View {
        SettingsSection(title: "Shortcut") {
            SettingsRow(title: "Dictate", detail: "Hold to speak, release to type. Esc cancels.") {
                ShortcutRecorder(action: .primaryRecording)
            }
            SettingsRowDivider()
            SettingsRow(title: "Double-tap for hands-free", detail: "Keeps listening until you press the shortcut again.") {
                Toggle("Double-tap for hands-free", isOn: $handsFree).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            SettingsRowDivider()
            SettingsRow(title: "Mouse button", detail: "Hold it like the shortcut. It stops its usual action.") {
                Picker("Mouse button", selection: Binding(get: { MouseTriggerMonitor.selected }, set: { button in
                    mouseButton = button.rawValue
                    DictationController.shared.reloadMouseTrigger()
                })) {
                    ForEach(MouseTriggerMonitor.Button.allCases) { Text($0.title).tag($0) }
                }.labelsHidden().id(mouseButton).frame(maxWidth: 170)
            }
        }
    }

    private var microphone: Binding<String> {
        Binding(get: {
            if devices.inputMode == .systemDefault { return "system" }
            if devices.inputMode == .prioritized { return "prioritized" }
            return devices.availableDevices.first(where: { $0.id == devices.selectedDeviceID })?.uid ?? "unavailable"
        }, set: { value in
            guard !devices.isRecordingActive else { return }
            if value == "system" { devices.selectInputMode(.systemDefault) }
            else if value == "prioritized" { devices.selectInputMode(.prioritized) }
            else if let device = devices.availableDevices.first(where: { $0.uid == value }) { devices.selectDeviceAndSwitchToCustomMode(id: device.id) }
        })
    }

    private var recording: some View {
        SettingsSection(title: "While you speak") {
            SettingsRow(title: "Indicator", detail: indicator == .full
                        ? "A panel with a live waveform, Stop and Cancel while you speak; then the pill."
                        : "A small bubble with live level bars.") {
                Picker("Indicator", selection: $indicator) {
                    ForEach(IndicatorStyle.allCases) { Text($0.title).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
            }
            SettingsRowDivider()
            SettingsRow(title: "Position", detail: "Centered on this edge of the screen you are working on.") {
                Picker("Position", selection: $indicatorPosition) {
                    ForEach(IndicatorPosition.allCases) { Text($0.title).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
            }
            SettingsRowDivider()
            SettingsRow(title: "Microphone") {
                Picker("Microphone", selection: microphone) {
                    Text("System Default").tag("system")
                    if devices.inputMode == .prioritized { Text("Saved Device Priorities").tag("prioritized") }
                    if microphone.wrappedValue == "unavailable" { Text("Unavailable Device").tag("unavailable") }
                    ForEach(devices.availableDevices, id: \.uid) { device in Text(device.name).tag(device.uid) }
                }.labelsHidden().frame(maxWidth: 220).disabled(devices.isRecordingActive)
            }
            SettingsRowDivider()
            SettingsRow(title: "Sounds", detail: "When recording starts and stops.") {
                Picker("Sounds", selection: $sounds.collection) {
                    ForEach(CustomSoundManager.Collection.allCases.filter { $0 != .custom || sounds.collection == .custom }) { Text($0.displayName).tag($0) }
                }.labelsHidden().frame(maxWidth: 170)
                    .onChange(of: sounds.collection) { _, value in if value != .off { SoundManager.shared.playStartSound() } }
            }
            SettingsRowDivider()
            SettingsRow(title: "Pause media", detail: "Music and videos pause while you speak.") {
                Toggle("Pause media", isOn: $playback.isPauseMediaEnabled).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
        }
    }

    private var general: some View {
        SettingsSection(title: "General") {
            SettingsRow(title: "Show Speek in", detail: presence.detail) {
                Picker("Show Speek in", selection: $presence) {
                    ForEach(AppPresence.allCases) { Text($0.title).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
                    .onChange(of: presence) { _, _ in AppPresence.apply() }
            }
            SettingsRowDivider()
            SettingsRow(title: "Save history", detail: "Your last 500 dictations, on this Mac only.") {
                Toggle("Save history", isOn: $saveHistory).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            SettingsRowDivider()
            SettingsRow(title: "Open at login", detail: loginError, warning: loginError != nil) {
                Toggle("Open at login", isOn: $loginEnabled).labelsHidden().toggleStyle(.switch).controlSize(.small)
                    .onChange(of: loginEnabled) { _, enabled in
                        do {
                            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                            loginError = nil
                        } catch { loginError = error.localizedDescription }
                    }
            }
            SettingsRowDivider()
            UpdateRow()
        }
    }

    private var permissionsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingsSection(title: "Permissions") {
                permission("Microphone", detail: "To hear you while you hold the shortcut.",
                           granted: permissions.microphoneGranted, action: permissions.allowMicrophone)
                SettingsRowDivider()
                permission("Accessibility", detail: "To use the shortcut anywhere and type for you.",
                           granted: permissions.accessibilityTrusted, action: permissions.allowAccessibility)
                SettingsRowDivider()
                permission("Screen Recording", detail: permissions.screenCaptureError ?? "Optional. Reads apps that hide their text.",
                           granted: permissions.screenCaptureGranted, action: permissions.allowScreenCapture)
            }
            if !permissions.accessibilityTrusted {
                AccessibilitySetupHelp().padding(16).settingsSurface()
            }
        }
    }

    private func permission(_ title: String, detail: String, granted: Bool, action: @escaping () -> Void) -> some View {
        SettingsRow(title: title, detail: detail) {
            if granted {
                Label("Allowed", systemImage: "checkmark").font(.system(size: 12)).foregroundStyle(.secondary)
                    .accessibilityLabel(title + " allowed")
            } else {
                Button("Allow", action: action).buttonStyle(SpeekActionButtonStyle()).accessibilityLabel("Allow " + title)
            }
        }
    }
}
