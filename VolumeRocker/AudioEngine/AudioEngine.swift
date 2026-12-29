import CoreAudio
import Foundation
import OSLog

/// Whether a tap intercepts and re-plays an app's audio, or only reads levels without touching playback.
enum TapMode: Sendable, Equatable {
    /// Mutes the app's direct playback and renders processed audio (volume, mute, EQ, routing) to the output device.
    case process
    /// Captures audio with `.unmuted` (zero audio interruption, zero resampling) purely for live level meters.
    case monitorOnly
}

/// What the engine should be doing for one app: tap these processes and play them on this device.
struct TapRequest: Sendable, Equatable {
    let key: String
    let processObjectIDs: [AudioObjectID]
    let outputDeviceID: AudioDeviceID
    let outputDeviceUID: String
    let renderState: TapRenderState
    var mode: TapMode = .process
    /// Bumped to force a rebuild with otherwise identical settings, e.g. after wake or a sample-rate change.
    var generation = 0

    static func == (lhs: TapRequest, rhs: TapRequest) -> Bool {
        lhs.key == rhs.key
            && lhs.processObjectIDs == rhs.processObjectIDs
            && lhs.outputDeviceID == rhs.outputDeviceID
            && lhs.outputDeviceUID == rhs.outputDeviceUID
            && lhs.renderState === rhs.renderState
            && lhs.mode == rhs.mode
            && lhs.generation == rhs.generation
    }
}

/// Owns every process tap and private aggregate device.
///
/// The engine is declarative: `apply(_:)` receives the complete list of taps that should exist, then starts,
/// restarts or stops sessions to match. Being an actor, the slow Core Audio setup calls never block the UI.
actor AudioEngine {
    static let aggregateUIDPrefix = "io.github.printmoney.VolumeRocker.aggregate."

    private var sessions: [String: TapSession] = [:]
    /// Requests that failed to start, so we don't retry them on every update.
    private var failed: [String: TapRequest] = [:]

    func apply(_ requests: [TapRequest]) {
        let desired = Dictionary(requests.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })

        for (key, session) in sessions where desired[key] != session.request {
            session.stop()
            sessions[key] = nil
            Log.engine.info("Stopped tap for \(key, privacy: .public)")
        }

        failed = failed.filter { desired[$0.key] == $0.value }

        for request in requests where sessions[request.key] == nil && failed[request.key] == nil {
            do {
                sessions[request.key] = try TapSession.start(request)
                Log.engine.info("Started \(request.mode == .monitorOnly ? "monitor" : "process") tap for \(request.key, privacy: .public)")
            } catch {
                failed[request.key] = request
                Log.engine.error("Could not tap \(request.key, privacy: .public): \(String(describing: error), privacy: .public)")
            }
        }
    }

    func stopAll() {
        apply([])
        failed.removeAll()
    }
}

/// One app's tap, its private aggregate device and the running IOProc.
final class TapSession {
    let request: TapRequest
    private var tapID = AudioObjectID.unknown
    private var aggregateID = AudioObjectID.unknown
    private var ioProcID: AudioDeviceIOProcID?

    private init(request: TapRequest) {
        self.request = request
    }

    static func start(_ request: TapRequest) throws -> TapSession {
        let session = TapSession(request: request)
        do {
            try session.setUp()
        } catch {
            session.stop()
            throw error
        }
        return session
    }

    private func setUp() throws {
        // 1. A private tap covering all of the app's audio processes.
        let description = CATapDescription(stereoMixdownOfProcesses: request.processObjectIDs)
        description.name = "Volume Rocker: \(request.key)"
        description.isPrivate = true
        description.muteBehavior = request.mode == .monitorOnly ? .unmuted : .mutedWhenTapped
        try check(AudioHardwareCreateProcessTap(description, &tapID), "Create process tap")

        // 2. A private aggregate device: tap-only for monitor mode (no output subdevice, no resampling),
        //    or real output device + tap for active audio processing.
        let aggregate: [String: Any] = switch request.mode {
        case .monitorOnly:
            Self.monitorAggregateDescription(
                name: "Volume Rocker Monitor \(request.key)",
                tapUUID: description.uuid
            )
        case .process:
            Self.aggregateDescription(
                name: "Volume Rocker \(request.key)",
                outputDeviceUID: request.outputDeviceUID,
                tapUUID: description.uuid
            )
        }
        try check(AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &aggregateID), "Create aggregate device")

        // 3. The real-time callback. It captures only an unretained pointer, so calling it causes no
        //    reference counting; `request` keeps the render state alive until the IOProc is destroyed.
        let state = Unmanaged.passUnretained(request.renderState)
        if request.mode == .monitorOnly {
            try check(
                AudioDeviceCreateIOProcIDWithBlock(&ioProcID, aggregateID, nil) { _, input, _, _, _ in
                    state._withUnsafeGuaranteedRef { $0.renderMonitorOnly(input: input) }
                },
                "Create monitor IOProc"
            )
        } else {
            try check(
                AudioDeviceCreateIOProcIDWithBlock(&ioProcID, aggregateID, nil) { _, input, _, output, _ in
                    state._withUnsafeGuaranteedRef { $0.render(input: input, output: output) }
                },
                "Create IOProc"
            )
            disableOutputDeviceInputs()
            request.renderState.setSampleRate(aggregateID.nominalSampleRate())
        }

        try check(AudioDeviceStart(aggregateID, ioProcID), "Start audio device")
        logFormat()
    }

    private func logFormat() {
        let tapFormat = (try? tapID.read(
            AudioObjectPropertyAddress(kAudioTapPropertyFormat), default: AudioStreamBasicDescription()
        )) ?? AudioStreamBasicDescription()
        if request.mode == .monitorOnly {
            Log.engine.info("Monitor tap \(self.request.key, privacy: .public): \(Int(tapFormat.mSampleRate)) Hz")
        } else {
            let message = "Tap \(request.key): \(Int(tapFormat.mSampleRate)) Hz → device \(Int(aggregateID.nominalSampleRate())) Hz"
            Log.engine.info("\(message, privacy: .public)")
        }
    }

    /// Tap-only aggregate device for `.monitorOnly`: reads peak levels directly without attaching an output device
    /// or performing drift-compensation resampling.
    static func monitorAggregateDescription(name: String, tapUUID: UUID) -> [String: Any] {
        [
            kAudioAggregateDeviceNameKey: name,
            kAudioAggregateDeviceUIDKey: AudioEngine.aggregateUIDPrefix + UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: tapUUID.uuidString]],
        ]
    }

    /// The aggregate device: the real output device plus the tap.
    ///
    /// Taps always deliver 48 kHz audio. On devices running at another rate (e.g. 44.1 kHz Bluetooth headphones)
    /// the aggregate's drift compensation converts the rate. Without an explicit quality it uses a low-quality
    /// converter, which is audible as distortion, so the best quality is requested.
    static func aggregateDescription(name: String, outputDeviceUID: String, tapUUID: UUID) -> [String: Any] {
        let tapEntry: [String: Any] = [
            kAudioSubTapDriftCompensationKey: true,
            kAudioSubTapDriftCompensationQualityKey: kAudioAggregateDriftCompensationMaxQuality,
            kAudioSubTapUIDKey: tapUUID.uuidString,
        ]
        return [
            kAudioAggregateDeviceNameKey: name,
            kAudioAggregateDeviceUIDKey: AudioEngine.aggregateUIDPrefix + UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputDeviceUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputDeviceUID]],
            kAudioAggregateDeviceTapListKey: [tapEntry],
        ]
    }

    /// If the output device also has inputs (e.g. AirPods' microphone), tell Core Audio our IOProc doesn't
    /// use them. Otherwise Bluetooth headsets would drop into low-quality "call" mode.
    private func disableOutputDeviceInputs() {
        let deviceInputs = request.outputDeviceID.streamCount(scope: kAudioObjectPropertyScopeInput)
        let totalInputs = aggregateID.streamCount(scope: kAudioObjectPropertyScopeInput)
        guard deviceInputs > 0, totalInputs > deviceInputs, let ioProcID else { return }

        let headerSize = MemoryLayout<AudioHardwareIOProcStreamUsage>.offset(of: \.mStreamIsOn) ?? 16
        let countOffset = MemoryLayout<AudioHardwareIOProcStreamUsage>.offset(of: \.mNumberStreams) ?? 8
        let size = headerSize + totalInputs * MemoryLayout<UInt32>.stride
        let raw = UnsafeMutableRawPointer.allocate(
            byteCount: size, alignment: MemoryLayout<AudioHardwareIOProcStreamUsage>.alignment
        )
        defer { raw.deallocate() }
        raw.storeBytes(of: unsafeBitCast(ioProcID, to: UnsafeMutableRawPointer.self), as: UnsafeMutableRawPointer.self)
        raw.storeBytes(of: UInt32(totalInputs), toByteOffset: countOffset, as: UInt32.self)
        for index in 0 ..< totalInputs {
            let isOn: UInt32 = index >= deviceInputs ? 1 : 0
            raw.storeBytes(of: isOn, toByteOffset: headerSize + index * MemoryLayout<UInt32>.stride, as: UInt32.self)
        }
        var address = AudioObjectPropertyAddress(kAudioDevicePropertyIOProcStreamUsage, scope: kAudioObjectPropertyScopeInput)
        let status = AudioObjectSetPropertyData(aggregateID, &address, 0, nil, UInt32(size), raw)
        if status != noErr {
            Log.engine.notice("Could not disable device inputs (\(status.fourCharCode, privacy: .public))")
        }
    }

    /// Tears everything down in reverse order. `AudioDeviceStop` waits for a running IOProc to return.
    func stop() {
        if let ioProcID {
            AudioDeviceStop(aggregateID, ioProcID)
            AudioDeviceDestroyIOProcID(aggregateID, ioProcID)
            self.ioProcID = nil
        }
        if aggregateID.isValid {
            AudioHardwareDestroyAggregateDevice(aggregateID)
            aggregateID = .unknown
        }
        if tapID.isValid {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = .unknown
        }
    }
}
