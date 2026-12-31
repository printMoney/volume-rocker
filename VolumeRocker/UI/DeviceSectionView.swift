import SwiftUI

/// Output or input section of the panel: current device picked via a native macOS `Menu`, volume slider,
/// mute button, and percentage readout — aligned on a single vertical margin grid.
struct DeviceSectionView: View {
    let controller: DefaultDeviceController
    let devices: [AudioDevice]
    let onSelect: (AudioDevice) -> Void

    @State private var isHeaderHovered = false

    private var isOutput: Bool {
        controller.direction == .output
    }

    private var title: Text {
        isOutput ? Text("Output") : Text("Input")
    }

    private var muteSymbol: String {
        if isOutput {
            return VolumeSymbol.name(volume: controller.volume, isMuted: controller.isMuted)
        }
        return controller.isMuted || controller.volume <= 0.001 ? "mic.slash.fill" : "mic.fill"
    }

    private var percentText: String {
        controller.isMuted ? String(localized: "Muted") : controller.volume.formatted(.percent.precision(.fractionLength(0)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            deviceMenu

            HStack(spacing: 8) {
                MuteButton(
                    isMuted: controller.isMuted,
                    symbol: muteSymbol,
                    label: title,
                    fontSize: 13,
                    action: { controller.setMuted(!controller.isMuted) }
                )
                .disabled(!controller.hasMuteControl)

                Slider(
                    value: Binding(get: { Double(controller.volume) }, set: { controller.setVolume(Float($0)) }),
                    in: 0 ... 1
                ) {
                    isOutput ? Text("Output Volume") : Text("Input Volume")
                }
                .labelsHidden()
                .opacity(controller.isMuted ? 0.45 : 1)
                .accessibilityValue(Text(controller.volume, format: .percent.precision(.fractionLength(0))))
                .disabled(!controller.hasVolumeControl)
            }

            if !controller.hasVolumeControl, controller.isAvailable {
                Text("This device’s volume can’t be changed from the Mac.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// Native macOS pop-up `Menu` listing all available devices with standard SF Symbols and checkmark.
    /// Text sits flush with the panel's margin grid; only the hover pill extends outward.
    private var deviceMenu: some View {
        Menu {
            if devices.isEmpty {
                Text("No Devices Available")
            } else {
                Picker(selection: Binding(
                    get: { controller.deviceID },
                    set: { id in
                        if let device = devices.first(where: { $0.id == id }) {
                            onSelect(device)
                        }
                    }
                )) {
                    ForEach(devices) { device in
                        Label(device.name, systemImage: device.symbolName(for: controller.direction))
                            .tag(device.id)
                    }
                } label: {
                    title
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
        } label: {
            HStack(alignment: .center, spacing: 5) {
                VStack(alignment: .leading, spacing: 1) {
                    title
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(controller.deviceName.isEmpty ? String(localized: "No Device") : controller.deviceName)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                if controller.hasVolumeControl {
                    Text(percentText)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(isHeaderHovered ? .primary : .secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isHeaderHovered ? AnyShapeStyle(.quaternary.opacity(0.65)) : AnyShapeStyle(.clear))
                    .padding(.horizontal, -6)
                    .padding(.vertical, -3)
            )
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .onHover { isHeaderHovered = $0 }
        .accessibilityLabel(isOutput ? Text("Output device") : Text("Input device"))
        .accessibilityValue(Text(controller.deviceName))
        .help(isOutput ? Text("Choose output device") : Text("Choose input device"))
    }
}
