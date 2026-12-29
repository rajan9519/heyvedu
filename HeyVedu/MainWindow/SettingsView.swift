import SwiftUI

enum SettingsTab: String, CaseIterable, Identifiable {
    case general, shortcut, models, privacy, about

    var id: Self { self }

    var title: String {
        switch self {
        case .general: return "General"
        case .shortcut: return "Shortcut"
        case .models: return "Models"
        case .privacy: return "Privacy"
        case .about: return "About"
        }
    }

    var icon: String {
        switch self {
        case .general: return "slider.horizontal.3"
        case .shortcut: return "keyboard"
        case .models: return "cpu"
        case .privacy: return "hand.raised"
        case .about: return "info.circle"
        }
    }
}

/// The main window's Settings page: a row of tabs across the top, like a Mac app's
/// Settings window, with every customization below.
struct SettingsView: View {
    let controller: DictationController
    let navigation: MainNavigation
    let showWelcomeGuide: () -> Void

    var body: some View {
        @Bindable var navigation = navigation

        VStack(spacing: 0) {
            SettingsTabBar(selection: $navigation.settingsTab)
            Divider()
            Group {
                switch navigation.settingsTab {
                case .general:
                    GeneralSettings(controller: controller)
                case .shortcut:
                    ShortcutSettings(controller: controller)
                case .models:
                    ModelSettings(speechModel: controller.speechModel, cleaner: controller.cleaner)
                case .privacy:
                    PrivacySettings(controller: controller)
                case .about:
                    AboutSettings(showWelcomeGuide: showWelcomeGuide)
                }
            }
            .frame(maxWidth: 640, maxHeight: .infinity, alignment: .top)
            .frame(maxWidth: .infinity)
        }
    }
}

private struct SettingsTabBar: View {
    @Binding var selection: SettingsTab

    var body: some View {
        HStack(spacing: 4) {
            ForEach(SettingsTab.allCases) { tab in
                SettingsTabButton(tab: tab, selected: tab == selection) { selection = tab }
            }
        }
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
    }
}

private struct SettingsTabButton: View {
    let tab: SettingsTab
    let selected: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: tab.icon)
                    .font(.system(size: 17))
                    .frame(height: 20)
                Text(tab.title)
                    .font(.callout)
            }
            .frame(minWidth: 64)
            .padding(.horizontal, 6)
            .padding(.vertical, 6)
            .foregroundStyle(selected ? Color.brandText : .secondary)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(.primary.opacity(selected ? 0.08 : hovering ? 0.04 : 0))
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - General

private struct GeneralSettings: View {
    let controller: DictationController

    var body: some View {
        @Bindable var controller = controller
        @Bindable var cleaner = controller.cleaner
        @Bindable var devices = controller.devices
        @Bindable var sounds = controller.sounds

        Form {
            Section {
                LaunchAtLoginToggle(launchAtLogin: controller.launchAtLogin)
            }

            Section {
                Toggle(isOn: $cleaner.isEnabled) {
                    Text("Clean up transcripts")
                    Text("Removes filler words, applies your self-corrections and fixes punctuation.").formNote()
                }
                Picker("Cleanup engine", selection: $cleaner.engine) {
                    ForEach(TextCleaner.Engine.supported) { engine in
                        Text(engine.title).tag(engine)
                    }
                }
                .disabled(!cleaner.isEnabled)
                if cleaner.isEnabled {
                    Text(cleaner.engine.summary).formNote()
                }
                if cleaner.isEnabled, case .unavailable(let reason) = cleaner.availability {
                    Label("\(reason). Pasting raw transcripts until it's ready.", systemImage: "info.circle")
                        .foregroundStyle(.secondary)
                }
            }

            ToneSettings(style: controller.style, cleaner: cleaner)

            Section {
                Picker("Microphone", selection: $devices.selectedDeviceUID) {
                    Text(systemDefaultLabel).tag(String?.none)
                    ForEach(devices.inputDevices) { device in
                        Text(device.name).tag(Optional(device.uid))
                    }
                }
            }

            Section {
                Picker("Appearance", selection: $controller.theme) {
                    ForEach(AppTheme.allCases) { theme in
                        Text(theme.title).tag(theme)
                    }
                }
                .pickerStyle(.segmented)
                Picker(selection: $controller.hudPosition) {
                    ForEach(HUDPosition.allCases) { position in
                        Text(position.title).tag(position)
                    }
                } label: {
                    Text("Recording indicator")
                    Text("Notch uses the top of the screen on displays without one.").formNote()
                }
                Toggle(isOn: $sounds.isEnabled) {
                    Text("Play sounds")
                    Text("A short sound when recording starts, finishes or is cancelled.").formNote()
                }
                Picker(selection: $sounds.theme) {
                    ForEach(SoundCues.Theme.allCases) { theme in
                        Text(theme.title).tag(theme)
                    }
                } label: {
                    HStack {
                        Text("Sound")
                        Button {
                            sounds.previewAll()
                        } label: {
                            Image(systemName: "play.circle")
                        }
                        .buttonStyle(.borderless)
                        .help("Play the start, finish and cancel sounds")
                    }
                }
                .onChange(of: sounds.theme) { sounds.preview(.start) }
                .disabled(!sounds.isEnabled)
            }
        }
        .formStyle(.grouped)
    }

    private var systemDefaultLabel: String {
        if let name = controller.devices.defaultInputDevice?.name {
            return "System Default (\(name))"
        }
        return "System Default"
    }
}

/// The tone per destination; formal for email and work chat until changed. Only Vedu
/// Scribe (Swift and Pro) was trained for it.
private struct ToneSettings: View {
    let style: WritingStyle
    let cleaner: TextCleaner

    var body: some View {
        let applies = cleaner.isEnabled && cleaner.engine.isVeduScribe
        Section {
            ForEach(Destination.allCases, id: \.self) { destination in
                Picker(selection: Binding(get: { style.tone(for: destination) }, set: { style.setTone($0, for: destination) })) {
                    ForEach(CleanupContext.Tone.allCases, id: \.self) { tone in
                        Text(tone.title).tag(tone)
                    }
                } label: {
                    Text(destination.title)
                    Text(destination.examples).formNote()
                }
                .pickerStyle(.segmented)
                .fixedSize()
            }
            .disabled(!applies)
        } header: {
            Text("Tone")
        } footer: {
            if applies {
                Text("Formal fixes grammar and spelling and writes out words like “gonna”, keeping your wording. Casual keeps the way you talk. Email is also laid out with its greeting and sign-off on their own lines.").formNote()
            } else if cleaner.isEnabled {
                Text("Tone works with Vedu Scribe only.").formNote()
            } else {
                Text("Turn on cleanup to set a tone.").formNote()
            }
        }
    }
}

private struct LaunchAtLoginToggle: View {
    let launchAtLogin: LaunchAtLogin

    var body: some View {
        Toggle(isOn: Binding(get: { launchAtLogin.isEnabled }, set: { launchAtLogin.setEnabled($0) })) {
            Text("Open at login")
            Text("Start HeyVedu when you log in, so the shortcut is always ready.").formNote()
        }
        // The user can change login items in System Settings while HeyVedu runs.
        .onAppear { launchAtLogin.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            launchAtLogin.refresh()
        }
        .alert(
            "Couldn't change Open at login",
            isPresented: Binding(get: { launchAtLogin.error != nil }, set: { if !$0 { launchAtLogin.error = nil } })
        ) {
            Button("OK", role: .cancel) {}
            Button("Open Login Items…") { launchAtLogin.openLoginItemsSettings() }
        } message: {
            Text(launchAtLogin.error ?? "")
        }
        if launchAtLogin.needsApproval {
            HStack {
                Label("Turned off in System Settings. Allow HeyVedu in Login Items.", systemImage: "info.circle")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Open Login Items…") { launchAtLogin.openLoginItemsSettings() }
            }
        }
    }
}

// MARK: - Shortcut

private struct ShortcutSettings: View {
    let controller: DictationController
    @State private var recording = false

    var body: some View {
        @Bindable var controller = controller

        Form {
            Section {
                if recording {
                    HotkeyRecorderView(current: controller.hotkey) { hotkey in
                        if let hotkey { controller.hotkey = hotkey }
                        setRecording(false)
                    }
                } else {
                    LabeledContent("Dictation shortcut") {
                        HStack(spacing: 12) {
                            Text(controller.hotkey.symbols)
                                .font(.title3.weight(.medium))
                            Button("Change…") { setRecording(true) }
                        }
                    }
                    if controller.hotkey.modifiers == .function {
                        GlobeKeyWarning()
                    }
                }
            } footer: {
                Text(controller.handsFreeEnabled
                     ? "Hold the shortcut to talk and let go to paste, or tap it once to dictate hands-free. Esc cancels."
                     : "Hold the shortcut to dictate, and let go to paste. Esc cancels.").formNote()
            }

            Section {
                Toggle(isOn: $controller.handsFreeEnabled) {
                    Text("Tap for hands-free")
                    Text("Tap the shortcut once to keep recording without holding it, and press it again to finish. Holding it still works as push-to-talk.").formNote()
                }
                Picker(selection: $controller.handsFreeSilenceStop) {
                    ForEach(DictationController.handsFreeSilenceStopChoices, id: \.self) { seconds in
                        Text(seconds == 0 ? "Never" : "After \(seconds) seconds").tag(seconds)
                    }
                } label: {
                    Text("Stop when you go quiet")
                    Text("Finish a hands-free dictation by itself once you've stopped talking.").formNote()
                }
                .disabled(!controller.handsFreeEnabled)
            }
        }
        .formStyle(.grouped)
        // Leaving the tab or closing the window mid-recording must not leave the hotkey off.
        .onDisappear { setRecording(false) }
    }

    /// Pressing the current hotkey while recording must not start a dictation.
    private func setRecording(_ on: Bool) {
        recording = on
        controller.hotkeySuspended = on
    }
}

/// Shown while fn/🌐 is the shortcut and macOS still acts on a 🌐 press. Checks again
/// whenever HeyVedu comes back to the front, so it goes away once the user fixes it.
struct GlobeKeyWarning: View {
    /// Draws its own tinted card, for use outside a Form row.
    var boxed = false
    @State private var systemActs = Hotkey.systemUsesFunctionKey

    var body: some View {
        Group {
            if systemActs {
                HStack(spacing: 10) {
                    Image(systemName: "globe")
                        .foregroundStyle(Color.brandText)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("fn also opens the emoji picker")
                        Text("Keyboard › Press 🌐 key to › Do Nothing")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 12)
                    Button {
                        Hotkey.openKeyboardSettings()
                    } label: {
                        Label("Open Keyboard Settings", systemImage: "arrow.up.forward.app")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.brand)
                }
                .padding(.vertical, boxed ? 8 : 0)
                .padding(.horizontal, boxed ? 12 : 0)
                .background {
                    if boxed { RoundedRectangle(cornerRadius: 8).fill(Color.brand.opacity(0.12)) }
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            systemActs = Hotkey.systemUsesFunctionKey
        }
    }
}

/// Descriptions under a setting and section footers: a step larger than macOS's own
/// 10–11 pt so they're easy to read.
extension Text {
    func formNote() -> some View {
        font(.callout).foregroundStyle(.secondary)
    }
}

// MARK: - Models

private struct ModelSettings: View {
    let speechModel: SpeechModel
    let cleaner: TextCleaner

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("HeyVedu runs these models on your Mac. Each downloads once and works offline after that.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Speech").font(.headline)
                Text("Turns your voice into text. You can keep dictating while another model downloads.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(SpeechModel.Choice.allCases) { choice in
                    ModelRow(
                        icon: "waveform",
                        title: choice == .defaultChoice ? "\(choice.name) (default)" : choice.name,
                        detail: choice.summary,
                        status: .speech(speechModel, choice: choice),
                        download: { choice == speechModel.choice ? speechModel.prepare() : speechModel.choose(choice) }
                    )
                }
                Text("Cleanup").font(.headline).padding(.top, 8)
                ModelRow(
                    icon: "text.badge.checkmark",
                    title: "Cleanup model",
                    detail: "\(cleaner.engine.name) removes filler words, applies your corrections and fixes punctuation. Choose the engine in General.",
                    status: .cleanup(cleaner),
                    download: cleaner.download
                )
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Privacy

private struct PrivacySettings: View {
    let controller: DictationController

    @State private var confirmingHistoryOff = false
    @State private var confirmingStatsReset = false

    var body: some View {
        let permissions = controller.permissions
        let history = controller.history

        Form {
            Section {
                PermissionStatus(title: "Microphone", granted: permissions.microphoneGranted, grant: permissions.requestMicrophone)
                PermissionStatus(title: "Accessibility", granted: permissions.accessibilityGranted, grant: permissions.requestAccessibility)
            } header: {
                Text("Permissions")
            } footer: {
                Text("The microphone hears you only while you dictate. Accessibility lets HeyVedu notice \(controller.hotkey.symbols) in any app and paste where your cursor is.").formNote()
            }

            Section {
                Toggle(isOn: historyBinding) {
                    Text("Keep dictation history")
                    Text("Earlier dictations and your fixes to them, kept on this Mac only and never sent. Turning this off deletes them.").formNote()
                }
                LabeledContent {
                    Button("Reset…") { confirmingStatsReset = true }
                        .disabled(controller.stats.totalDictations == 0)
                } label: {
                    Text("Activity stats")
                    Text("Daily word and time counts behind Home. Never the text itself.").formNote()
                }
            } header: {
                Text("Your data")
            } footer: {
                Text("Your voice is transcribed on this Mac, and nothing leaves it.").formNote()
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Turn off history?", isPresented: $confirmingHistoryOff) {
            Button("Turn Off and Delete", role: .destructive) { history.isEnabled = false }
        } message: {
            Text("All \(history.entries.count) saved dictations will be deleted.")
        }
        .confirmationDialog("Reset activity stats?", isPresented: $confirmingStatsReset) {
            Button("Reset", role: .destructive) { controller.stats.reset() }
        } message: {
            Text("Your word counts, streaks and activity calendar start over.")
        }
    }

    /// Asks before turning off, since that deletes what's saved.
    private var historyBinding: Binding<Bool> {
        let history = controller.history
        return Binding {
            history.isEnabled
        } set: { on in
            if on || history.entries.isEmpty {
                history.isEnabled = on
            } else {
                confirmingHistoryOff = true
            }
        }
    }
}

private struct PermissionStatus: View {
    let title: String
    let granted: Bool
    let grant: () -> Void

    var body: some View {
        LabeledContent(title) {
            if granted {
                Label("Allowed", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else {
                Button("Allow…", action: grant)
            }
        }
    }
}

// MARK: - About

private struct AboutSettings: View {
    let showWelcomeGuide: () -> Void

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image("BrandMark")
                        .resizable()
                        .frame(width: 48, height: 48)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("HeyVedu").font(.title3.weight(.semibold))
                        Text("Version \(UpdateController.currentVersion)")
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }

            Section {
                LabeledContent("Welcome guide") {
                    Button("Show…", action: showWelcomeGuide)
                }
                LabeledContent("Support") {
                    Link("rajan@heyvedu.com", destination: URL(string: "mailto:rajan@heyvedu.com")!)
                }
            }
        }
        .formStyle(.grouped)
    }
}
