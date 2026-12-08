import SwiftUI
import KeyboardShortcuts

struct SettingsView: View {
    @Environment(AppState.self) private var app
    var onOpenHistory: (() -> Void)?
    var onOpenDictionary: (() -> Void)?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.s5) {
                historySection
                dictionarySection
                shortcutSection
                languageSection
                generalSection
                inputSection
                if !app.permissions.allGranted {
                    permissionsBanner
                }
                aboutSection
            }
            .padding(Theme.s5)
        }
        .onAppear { app.permissions.refresh(); app.launchAtLogin.refresh() }
    }

    private var historySection: some View {
        Button {
            onOpenHistory?()
        } label: {
            HStack(spacing: Theme.s3) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("View history").font(.system(size: 13, weight: .medium))
                    Text("Browse and copy past transcripts.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(Theme.s4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                    .strokeBorder(Theme.hairline, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var dictionarySection: some View {
        Button {
            onOpenDictionary?()
        } label: {
            HStack(spacing: Theme.s3) {
                Image(systemName: "character.book.closed")
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Dictionary").font(.system(size: 13, weight: .medium))
                    Text("Teach Yap names and words it often gets wrong.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(Theme.s4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                    .strokeBorder(Theme.hairline, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var shortcutSection: some View {
        @Bindable var app = app
        return VStack(alignment: .leading, spacing: Theme.s3) {
            SectionLabel("Shortcut")
            Card(padding: Theme.s2) {
                VStack(spacing: 0) {
                    HStack(spacing: Theme.s3) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Toggle dictation").font(.system(size: 13, weight: .medium))
                            Text("Press once to start, again to stop.")
                                .font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: Theme.s3)
                        KeyboardShortcuts.Recorder(for: .toggleRecording)
                    }
                    .padding(.horizontal, Theme.s3)
                    .padding(.vertical, Theme.s2 + 2)

                    Divider().overlay(Theme.hairline).padding(.horizontal, Theme.s3)

                    HStack(spacing: Theme.s3) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Single modifier key").font(.system(size: 13, weight: .medium))
                            Text("Tap a modifier on its own, like Right Shift.")
                                .font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: Theme.s3)
                        Picker("", selection: $app.modifierTrigger) {
                            ForEach(ModifierTrigger.allCases) { trigger in
                                Text(trigger.title).tag(trigger)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 168)
                    }
                    .padding(.horizontal, Theme.s3)
                    .padding(.vertical, Theme.s2 + 2)

                    Divider().overlay(Theme.hairline).padding(.horizontal, Theme.s3)

                    HStack(spacing: Theme.s3) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Function-row key").font(.system(size: 13, weight: .medium))
                            Text("Press an F-key, or the mic key, on its own.")
                                .font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: Theme.s3)
                        Picker("", selection: $app.functionKeyTrigger) {
                            ForEach(FunctionKeyTrigger.allCases) { trigger in
                                Text(trigger.title).tag(trigger)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 168)
                    }
                    .padding(.horizontal, Theme.s3)
                    .padding(.vertical, Theme.s2 + 2)
                }
            }
        }
    }

    private var languageSection: some View {
        @Bindable var app = app
        return VStack(alignment: .leading, spacing: Theme.s3) {
            SectionLabel("Language")
            Card(padding: Theme.s2) {
                HStack(spacing: Theme.s3) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Dictation language").font(.system(size: 13, weight: .medium))
                        Text("Dictate in a language other than your system's.")
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: Theme.s3)
                    Picker("", selection: $app.dictationLanguage) {
                        Text("System default").tag(AppState.systemLanguage)
                        if !app.availableLocales.isEmpty {
                            Divider()
                            ForEach(app.availableLocales, id: \.identifier) { locale in
                                Text(AppState.languageName(for: locale))
                                    .tag(locale.identifier(.bcp47))
                            }
                        }
                    }
                    .labelsHidden()
                    .frame(width: 168)
                }
                .padding(.horizontal, Theme.s3)
                .padding(.vertical, Theme.s2 + 2)
            }
        }
    }

    private var generalSection: some View {
        @Bindable var app = app
        return VStack(alignment: .leading, spacing: Theme.s3) {
            SectionLabel("General")
            Card(padding: Theme.s2) {
                VStack(spacing: 0) {
                    SettingsToggleRow(
                        title: "Launch at login",
                        subtitle: "Start Yap automatically when you log in.",
                        isOn: Binding(
                            get: { app.launchAtLogin.isEnabled },
                            set: { app.launchAtLogin.set($0) }
                        )
                    )
                    Divider().overlay(Theme.hairline).padding(.horizontal, Theme.s3)
                    SettingsToggleRow(
                        title: "Show in Dock",
                        subtitle: app.showInMenuBar
                            ? "Turn off to run from the menu bar only."
                            : "The menu bar icon is off too, so open Yap from Spotlight to get back here.",
                        isOn: $app.showInDock
                    )
                    Divider().overlay(Theme.hairline).padding(.horizontal, Theme.s3)
                    SettingsToggleRow(
                        title: "Show in menu bar",
                        subtitle: app.showInDock
                            ? "Turn off to run from the Dock only."
                            : "The Dock icon is off too, so open Yap from Spotlight to get back here.",
                        isOn: $app.showInMenuBar
                    )
                    Divider().overlay(Theme.hairline).padding(.horizontal, Theme.s3)
                    SettingsToggleRow(
                        title: "Sound feedback",
                        subtitle: "Play a cue when recording starts and stops.",
                        isOn: $app.soundsEnabled
                    )
                    Divider().overlay(Theme.hairline).padding(.horizontal, Theme.s3)
                    SettingsToggleRow(
                        title: "Clean up transcripts",
                        subtitle: app.cleanup.isAvailable
                            ? "Fix punctuation, format lists, and apply spoken corrections with Apple Intelligence, on-device."
                            : "Requires Apple Intelligence, enabled in System Settings.",
                        isOn: $app.cleanupEnabled
                    )
                    .disabled(!app.cleanup.isAvailable)
                }
            }
        }
    }

    private var inputSection: some View {
        let microphones = app.microphones
        return VStack(alignment: .leading, spacing: Theme.s3) {
            SectionLabel("Microphone")
            Card(padding: Theme.s2) {
                VStack(alignment: .leading, spacing: Theme.s2) {
                    List {
                        ForEach(microphones.all) { microphone in
                            MicrophoneRow(
                                name: microphone.name,
                                isConnected: microphones.connectedIDs.contains(microphone.id),
                                isInUse: microphone == microphones.current,
                                onRemove: { microphones.remove(microphone.id) }
                            )
                            .frame(height: Self.microphoneRowHeight)
                            .listRowInsets(EdgeInsets(top: 0, leading: Theme.s3, bottom: 0, trailing: Theme.s3))
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                        }
                        .onMove { microphones.move(fromOffsets: $0, toOffset: $1) }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .scrollDisabled(true)
                    .frame(height: CGFloat(microphones.all.count) * Self.microphoneRowHeight)

                    Text(microphones.current == nil
                        ? "Yap uses your system default input, \(app.currentInputName ?? "none connected")."
                        : "Yap records from the topmost connected microphone. Drag to reorder.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                        .padding(.horizontal, Theme.s3)
                        .padding(.bottom, Theme.s1)
                }
            }
        }
    }

    private static let microphoneRowHeight: CGFloat = 30

    // Shown only when something is missing. Tapping it reopens onboarding, which
    // is where permissions are actually granted, so Settings stays uncluttered
    // once everything is in place.
    private var permissionsBanner: some View {
        Button {
            app.openOnboarding()
        } label: {
            HStack(spacing: Theme.s3) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(Self.warning)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Some permissions are missing")
                        .font(.system(size: 13, weight: .medium))
                    Text("Yap needs them to hear you and paste into other apps. Review permissions.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(Theme.s4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Self.warning.opacity(0.08), in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                    .strokeBorder(Self.warning.opacity(0.35), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private static let warning = Color(red: 0.95, green: 0.64, blue: 0.16)

    private var aboutSection: some View {
        HStack {
            Text("Yap · on-device dictation")
                .font(.system(size: 11)).foregroundStyle(.tertiary)
            Spacer()
            Text("MIT licensed")
                .font(.system(size: 11)).foregroundStyle(.tertiary)
        }
    }
}

private struct MicrophoneRow: View {
    let name: String
    let isConnected: Bool
    let isInUse: Bool
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: Theme.s3) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
            Text(name)
                .font(.system(size: 13, weight: isInUse ? .medium : .regular))
                .foregroundStyle(isConnected ? .primary : .tertiary)
                .lineLimit(1)
            Spacer(minLength: Theme.s3)
            if isInUse {
                Text("In use")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.success)
            } else if !isConnected {
                Button(action: onRemove) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help("Forget this microphone")
            }
        }
    }
}

/// Label on the left, switch hard-right. Using `Toggle`'s own label would let
/// each row's text width push its switch to a different x, leaving the column ragged.
private struct SettingsToggleRow: View {
    let title: String
    let subtitle: String
    @Binding var isOn: Bool

    var body: some View {
        HStack(alignment: .center, spacing: Theme.s3) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium))
                Text(subtitle).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer(minLength: Theme.s3)
            Toggle("", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
        }
        .padding(.horizontal, Theme.s3)
        .padding(.vertical, Theme.s2 + 2)
    }
}
