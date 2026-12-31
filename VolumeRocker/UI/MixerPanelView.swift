import Observation
import SwiftUI

/// Single source of truth for interactive popovers presented from the mixer panel,
/// guaranteeing at most one popover can ever be open at a time.
enum PanelPopover: Equatable {
    case equalizer(String)
    case saveProfile
}

/// Live geometry and presentation state shared between `MixerPanelController` and `MixerPanelView`,
/// so updates never replace the hosting view's `rootView`.
@MainActor
@Observable
final class PanelLayoutState {
    var maxHeight: CGFloat = 800
    var cardSize: CGSize = .zero
    var activePopover: PanelPopover?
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

/// Consistent icon-only trigger label used by every compact menu and action button across the mixer panel
/// (equalizer, output routing, profiles, settings, quit).
struct PanelIconLabel: View {
    let systemName: String
    var isActive = false
    @State private var isHovered = false

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(isActive ? AnyShapeStyle(.tint) : (isHovered ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary)))
            .frame(width: 22, height: 22)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isHovered ? AnyShapeStyle(.quaternary.opacity(0.75)) : AnyShapeStyle(.clear))
            )
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .onHover { isHovered = $0 }
    }
}

/// The panel that opens when you click the menu bar icon.
struct MixerPanelView: View {
    /// Matches Apple Control Center module proportions — compact, balanced, zero dead space.
    nonisolated static let cardWidth: CGFloat = 320
    /// Critically damped spring matching macOS Control Center — crisp, fast, zero overshoot bounce.
    static let panelAnimation: Animation = .spring(duration: 0.26, bounce: 0)

    let model: MixerModel
    /// Closes the panel (before opening Settings, for example).
    var onRequestClose: () -> Void = {}
    /// The tallest the whole panel may be on the current screen and active popover state.
    var layoutState = PanelLayoutState()

    @Environment(\.openSettings) private var openSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var motion: Animation? {
        reduceMotion ? nil : Self.panelAnimation
    }

    private var isSavingProfile: Binding<Bool> {
        Binding(
            get: { layoutState.activePopover == .saveProfile },
            set: {
                layoutState
                    .activePopover = $0 ? .saveProfile : (layoutState.activePopover == .saveProfile ? nil : layoutState.activePopover)
            }
        )
    }

    var body: some View {
        MaxHeightLayout(maxHeight: layoutState.maxHeight) {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 10) {
                    DeviceSectionView(
                        controller: model.output,
                        devices: model.devices.outputs,
                        onSelect: { model.select($0, for: .output) }
                    )

                    if model.showInputControls, model.input.isAvailable {
                        DeviceSectionView(
                            controller: model.input,
                            devices: model.devices.inputs,
                            onSelect: { model.select($0, for: .input) }
                        )
                    }
                }
                .layoutPriority(1)

                if !model.canControlApps {
                    PermissionBanner(model: model)
                        .layoutPriority(1)
                        .transition(.opacity)
                }

                Divider()
                    .opacity(0.6)
                    .layoutPriority(1)

                appsSection

                Divider()
                    .opacity(0.6)
                    .layoutPriority(1)

                footer
                    .layoutPriority(1)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(width: Self.cardWidth)
        }
        .trackingWindowVisibility()
        .animation(motion, value: model.visibleApps.map(\.id))
        .animation(motion, value: model.canControlApps)
        .animation(motion, value: model.showInputControls)
    }

    private var appsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Apps")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
                .layoutPriority(1)

            let apps = model.visibleApps
            if apps.isEmpty {
                Text("Apps appear here as soon as they play sound.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 10)
                    .layoutPriority(1)
            } else {
                FittingScrollLayout(maxHeight: 440) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 9) {
                            ForEach(apps) { item in
                                AppRowView(item: item, model: model, layoutState: layoutState)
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
            } else {
                Picker("Profiles", selection: Binding(
                    get: { model.activeProfileID },
                    set: { id in
                        if let id, let profile = model.profiles.first(where: { $0.id == id }) {
                            model.applyProfile(profile)
                        }
                    }
                )) {
                    ForEach(model.profiles) { profile in
                        Text(profile.name).tag(Optional(profile.id))
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            Divider()
            Button {
                layoutState.activePopover = .saveProfile
            } label: {
                Label("Save Current Mix…", systemImage: "plus")
            }
            if !model.profiles.isEmpty {
                Button {
                    onRequestClose()
                    NSApp.activate()
                    openSettings()
                } label: {
                    Label("Manage Profiles…", systemImage: "slider.horizontal.3")
                }
            }
        } label: {
            PanelIconLabel(systemName: "square.stack.3d.up", isActive: model.activeProfileID != nil)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .popover(isPresented: isSavingProfile, arrowEdge: .top) {
            SaveProfileView(model: model, isPresented: isSavingProfile)
        }
        .help(model.activeProfile.map { Text("Profile: \($0.name)") } ?? Text("Profiles"))
        .accessibilityLabel(Text("Profiles"))
        .accessibilityValue(model.activeProfile.map { Text($0.name) } ?? Text("None"))
    }

    private var footer: some View {
        HStack(spacing: 4) {
            Toggle("Show Recent Apps", isOn: Binding(
                get: { model.showRecentApps },
                set: { model.showRecentApps = $0 }
            ))
            .toggleStyle(.checkbox)
            .controlSize(.small)

            Spacer()

            HStack(spacing: 2) {
                profilesMenu

                Button {
                    onRequestClose()
                    NSApp.activate()
                    openSettings()
                } label: {
                    PanelIconLabel(systemName: "gearshape")
                }
                .buttonStyle(.plain)
                .keyboardShortcut(",")
                .help(Text("Settings…"))
                .accessibilityLabel(Text("Settings"))

                Button {
                    NSApp.terminate(nil)
                } label: {
                    PanelIconLabel(systemName: "power")
                }
                .buttonStyle(.plain)
                .keyboardShortcut("q")
                .help(Text("Quit Volume Rocker"))
                .accessibilityLabel(Text("Quit Volume Rocker"))
            }
            .padding(.trailing, -3)
        }
    }
}

/// Button that toggles mute. Its icon follows the volume level.
struct MuteButton: View {
    let isMuted: Bool
    let symbol: String
    let label: Text
    var fontSize: CGFloat = 13
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: fontSize, weight: .medium))
                .frame(width: 18, height: 18, alignment: .leading)
                .contentTransition(.symbolEffect(.replace))
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(isHovered ? AnyShapeStyle(.quaternary.opacity(0.65)) : AnyShapeStyle(.clear))
                        .padding(.horizontal, -3)
                        .padding(.vertical, -2)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(isMuted ? Color.secondary : Color.primary)
        .onHover { isHovered = $0 }
        .accessibilityLabel(isMuted ? Text("Unmute \(label)") : Text("Mute \(label)"))
        .help(isMuted ? Text("Unmute") : Text("Mute"))
    }
}

/// Shown when Volume Rocker doesn't have the System Audio Recording permission yet.
struct PermissionBanner: View {
    let model: MixerModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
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

/// Native popover form for saving the current mix as a profile.
struct SaveProfileView: View {
    let model: MixerModel
    @Binding var isPresented: Bool

    @State private var name = ""
    @State private var includeOutputDevice = false
    @FocusState private var isNameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Save Current Mix")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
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
        .padding(14)
        .frame(width: 252)
        .onAppear { isNameFocused = true }
    }

    private func save() {
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        model.saveProfile(named: name, includeOutputDevice: includeOutputDevice)
        isPresented = false
    }
}
