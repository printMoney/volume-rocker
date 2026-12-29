import Observation
import SwiftUI

/// Live geometry shared between `MixerPanelController` and `MixerPanelView`,
/// so updating screen height limits never replaces the hosting view's `rootView`.
@MainActor
@Observable
final class PanelLayoutState {
    var maxHeight: CGFloat = 800
    var cardSize: CGSize = .zero
}

/// Constrains its child to `maxHeight` without inflating smaller content to fill `maxHeight`.
struct MaxHeightLayout: Layout {
    var maxHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let clampedProposal = ProposedViewSize(
            width: proposal.width,
            height: proposal.height.map { min($0, maxHeight) } ?? maxHeight
        )
        let size = child.sizeThatFits(clampedProposal)
        return CGSize(width: size.width, height: min(size.height, maxHeight))
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size))
    }
}

/// Sizes a `ScrollView` to its exact natural content height in a single layout pass, capped by
/// both `maxHeight` and whatever vertical room the parent offers — zero `@State` measurement loops
/// and zero view-identity swaps.
struct FittingScrollLayout: Layout {
    var maxHeight: CGFloat = .infinity

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let width = proposal.width ?? MixerPanelView.cardWidth
        let available = min(maxHeight, proposal.height ?? maxHeight)
        let ideal = child.sizeThatFits(ProposedViewSize(width: width, height: nil))
        return CGSize(width: width, height: min(ideal.height, max(0, available)))
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size))
    }
}

/// The panel that opens when you click the menu bar icon.
struct MixerPanelView: View {
    nonisolated static let cardWidth: CGFloat = 340
    /// Critically damped spring matching macOS Control Center — crisp, fast, zero overshoot bounce.
    static let panelAnimation: Animation = .spring(duration: 0.26, bounce: 0)

    let model: MixerModel
    /// Closes the panel (before opening Settings, for example).
    var onRequestClose: () -> Void = {}
    /// The tallest the whole panel may be on the current screen (updated live by the panel controller).
    var layoutState = PanelLayoutState()

    @Environment(\.openSettings) private var openSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isSavingProfile = false
    @State private var expandedSection: AudioDirection?

    private var motion: Animation? {
        reduceMotion ? nil : Self.panelAnimation
    }

    var body: some View {
        MaxHeightLayout(maxHeight: layoutState.maxHeight) {
            VStack(alignment: .leading, spacing: 12) {
                DeviceSectionView(
                    controller: model.output,
                    devices: model.devices.outputs,
                    isExpanded: expansionBinding(for: .output),
                    onSelect: { model.select($0, for: .output) }
                )

                if model.showInputControls, model.input.isAvailable {
                    DeviceSectionView(
                        controller: model.input,
                        devices: model.devices.inputs,
                        isExpanded: expansionBinding(for: .input),
                        onSelect: { model.select($0, for: .input) }
                    )
                }

                if !model.canControlApps {
                    PermissionBanner(model: model)
                        .layoutPriority(1)
                        .transition(.opacity)
                }

                Divider()

                appsSection

                Divider()

                if isSavingProfile {
                    SaveProfileView(model: model, isPresented: $isSavingProfile)
                        .layoutPriority(1)
                        .clipped()
                        .transition(.opacity)
                }

                footer
                    .layoutPriority(1)
            }
            .padding(14)
            .frame(width: Self.cardWidth)
        }
        .trackingWindowVisibility()
        .animation(motion, value: model.visibleApps.map(\.id))
        .animation(motion, value: model.canControlApps)
        .animation(motion, value: model.showInputControls)
        .animation(motion, value: isSavingProfile)
        .animation(motion, value: expandedSection)
    }

    private func expansionBinding(for direction: AudioDirection) -> Binding<Bool> {
        Binding(
            get: { expandedSection == direction },
            set: { expanded in
                withAnimation(motion) {
                    expandedSection = expanded ? direction : (expandedSection == direction ? nil : expandedSection)
                }
            }
        )
    }

    private var appsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Apps")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
                .layoutPriority(1)

            let apps = model.visibleApps
            if apps.isEmpty {
                Text("Apps appear here as soon as they play sound.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 12)
                    .layoutPriority(1)
            } else {
                FittingScrollLayout(maxHeight: 460) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(apps) { item in
                                AppRowView(item: item, model: model)
                                    .transition(.opacity)
                            }
                        }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .scrollIndicators(.automatic)
                }
            }
        }
    }

    private var profilesMenu: some View {
        Menu {
            if model.profiles.isEmpty {
                Text("No Profiles Yet")
            }
            ForEach(model.profiles) { profile in
                Button {
                    model.applyProfile(profile)
                } label: {
                    if profile.id == model.activeProfileID {
                        Label(profile.name, systemImage: "checkmark")
                    } else {
                        Text(profile.name)
                    }
                }
            }
            Divider()
            Button("Save Current Mix…") { isSavingProfile = true }
            if !model.profiles.isEmpty {
                Button("Manage Profiles…") {
                    NSApp.activate()
                    openSettings()
                }
            }
        } label: {
            Image(systemName: "square.stack.3d.up")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(model.activeProfile.map { Text("Profile: \($0.name)") } ?? Text("Profiles"))
        .accessibilityLabel(Text("Profiles"))
        .accessibilityValue(model.activeProfile.map { Text($0.name) } ?? Text("None"))
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Toggle("Show Recent Apps", isOn: Binding(
                get: { model.showRecentApps },
                set: { model.showRecentApps = $0 }
            ))
            .toggleStyle(.checkbox)
            .controlSize(.small)

            Spacer()

            profilesMenu

            Button {
                onRequestClose()
                NSApp.activate()
                openSettings()
            } label: {
                Image(systemName: "gearshape")
            }
            .keyboardShortcut(",")
            .help(Text("Settings…"))
            .accessibilityLabel(Text("Settings"))

            Button {
                NSApp.terminate(nil)
            } label: {
                Image(systemName: "power")
            }
            .keyboardShortcut("q")
            .help(Text("Quit Volume Rocker"))
            .accessibilityLabel(Text("Quit Volume Rocker"))
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
    }
}

/// Button that toggles mute. Its icon follows the volume level.
struct MuteButton: View {
    let isMuted: Bool
    let symbol: String
    let label: Text
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .frame(width: 18, alignment: .leading)
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.borderless)
        .foregroundStyle(isMuted ? Color.secondary : Color.primary)
        .accessibilityLabel(isMuted ? Text("Unmute \(label)") : Text("Mute \(label)"))
        .help(isMuted ? Text("Unmute") : Text("Mute"))
    }
}

/// Shown when Volume Rocker doesn't have the System Audio Recording permission yet.
struct PermissionBanner: View {
    let model: MixerModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Permission Needed", systemImage: "lock.shield")
                .font(.callout.weight(.semibold))
            Text("To change the volume of individual apps, allow Volume Rocker to access system audio.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                if model.permission == .denied {
                    Button("Open System Settings") {
                        if let url = AudioCapturePermission.settingsURL {
                            NSWorkspace.shared.open(url)
                        }
                    }
                } else {
                    Button("Allow Access…") {
                        Task {
                            await model.requestPermission()
                            model.completeOnboarding()
                        }
                    }
                }
            }
            .controlSize(.small)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// Inline form for saving the current mix as a profile.
struct SaveProfileView: View {
    let model: MixerModel
    @Binding var isPresented: Bool

    @State private var name = ""
    @State private var includeOutputDevice = false
    @FocusState private var isNameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Save Current Mix")
                .font(.subheadline.weight(.semibold))
            TextField("Profile Name, e.g. Work", text: $name)
                .textFieldStyle(.roundedBorder)
                .focused($isNameFocused)
                .onSubmit(save)
            Toggle("Also switch to \(model.output.deviceName)", isOn: $includeOutputDevice)
                .toggleStyle(.checkbox)
                .controlSize(.small)
            if model.profiles
                .contains(where: { $0.name.localizedCaseInsensitiveCompare(name.trimmingCharacters(in: .whitespaces)) == .orderedSame }) {
                Text("This replaces the existing profile with the same name.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Cancel") { isPresented = false }
                    .keyboardShortcut(.cancelAction)
                Button("Save", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .controlSize(.small)
        }
        .onAppear { isNameFocused = true }
    }

    private func save() {
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        model.saveProfile(named: name, includeOutputDevice: includeOutputDevice)
        isPresented = false
    }
}
