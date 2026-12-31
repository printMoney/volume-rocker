import SwiftUI

/// One app in the mixer: icon, name, volume slider, mute button, EQ popover, native output routing menu,
/// and subtle studio hairline level meter.
struct AppRowView: View {
    let item: AppAudioItem
    let model: MixerModel
    let layoutState: PanelLayoutState

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var percentText: String {
        item.isMuted ? String(localized: "Muted") : item.volume.formatted(.percent.precision(.fractionLength(0)))
    }

    private var showsEqualizer: Binding<Bool> {
        Binding(
            get: { layoutState.activePopover == .equalizer(item.id) },
            set: { isPresented in
                if isPresented {
                    layoutState.activePopover = .equalizer(item.id)
                } else if layoutState.activePopover == .equalizer(item.id) {
                    layoutState.activePopover = nil
                }
            }
        )
    }

    var body: some View {
        HStack(alignment: .center, spacing: 9) {
            Image(nsImage: item.icon)
                .resizable()
                .interpolation(.high)
                .frame(width: 26, height: 26)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                header

                HStack(spacing: 8) {
                    MuteButton(
                        isMuted: item.isMuted,
                        symbol: VolumeSymbol.name(volume: min(item.volume, 1), isMuted: item.isMuted),
                        label: Text(item.name),
                        fontSize: 12,
                        action: { model.toggleMute(item) }
                    )

                    Slider(
                        value: Binding(get: { Double(item.volume) }, set: { model.setVolume(Float($0), for: item) }),
                        in: 0 ... Double(model.maxAppVolume)
                    ) {
                        Text("\(item.name) Volume")
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .opacity(item.isMuted ? 0.45 : 1)
                    .accessibilityValue(Text(percentText))
                }

                if item.isPlaying {
                    LevelMeterView(meter: item.meter)
                        .padding(.leading, 26)
                        .padding(.top, 1)
                        .opacity(item.isMuted ? 0.35 : 1)
                        .transition(.opacity)
                }
            }
        }
        .opacity(item.isPlaying ? 1 : 0.6)
        .animation(reduceMotion ? nil : MixerPanelView.panelAnimation, value: item.isPlaying)
        .contextMenu { contextMenu }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(item.name))
        .accessibilityValue(item.isPlaying ? Text("Playing") : Text("Quiet"))
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 2) {
            VStack(alignment: .leading, spacing: 0) {
                Text(item.name)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                if let device = model.routedDevice(of: item) {
                    Label(device.name, systemImage: "arrow.turn.down.right")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .accessibilityLabel(Text("Plays on \(device.name)"))
                }
            }
            Spacer(minLength: 4)

            Button {
                showsEqualizer.wrappedValue.toggle()
            } label: {
                PanelIconLabel(systemName: "slider.vertical.3", isActive: item.hasEqualizer)
            }
            .buttonStyle(.plain)
            .help(Text("Equalizer"))
            .accessibilityLabel(Text("Equalizer for \(item.name)"))
            .accessibilityValue(item.hasEqualizer ? Text("On") : Text("Off"))
            .popover(isPresented: showsEqualizer, arrowEdge: .trailing) {
                EqualizerView(item: item, model: model)
            }

            Menu {
                routingPicker
            } label: {
                PanelIconLabel(systemName: "hifispeaker", isActive: item.routedDeviceUID != nil)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(Text("Output Device"))
            .accessibilityLabel(Text("Output device for \(item.name)"))

            Text(percentText)
                .font(.caption.monospacedDigit())
                .foregroundStyle(item.volume > 1 && !item.isMuted ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                .frame(minWidth: 36, alignment: .trailing)
                .accessibilityHidden(true)
        }
    }

    private var routingPicker: some View {
        Picker(selection: Binding(
            get: { item.routedDeviceUID },
            set: { model.route(item, to: $0) }
        )) {
            Label("Same as App", systemImage: "arrow.uturn.backward").tag(String?.none)
            Divider()
            ForEach(model.devices.outputs) { device in
                Label(device.name, systemImage: device.symbolName(for: .output)).tag(Optional(device.uid))
            }
        } label: {
            Text("Play \(item.name) On")
        }
        .pickerStyle(.inline)
    }

    @ViewBuilder
    private var contextMenu: some View {
        Button(item.isMuted ? "Unmute" : "Mute") { model.toggleMute(item) }
        Button("Equalizer…") { layoutState.activePopover = .equalizer(item.id) }
        Menu("Output Device") { routingPicker }
        Divider()
        Button("Reset to 100%, No EQ") { model.reset(item) }
    }
}
