import CoreAudio
import Foundation

/// One process that Core Audio knows about.
struct AudioProcess: Equatable, Sendable {
    let objectID: AudioObjectID
    let pid: pid_t
    let bundleID: String?
    let isRunningOutput: Bool
    /// Devices this process is currently playing to.
    let outputDeviceIDs: [AudioDeviceID]
}

/// Watches Core Audio's process list and each process's "is running output" state, live.
///
/// Updates are incremental: when a single process starts or stops audio, only that process's Core Audio
/// properties are queried instead of scanning every audio process on the system.
@MainActor
final class AudioProcessMonitor {
    var onChange: (([AudioProcess]) -> Void)?
    private(set) var processes: [AudioProcess] = []

    private var listListener: PropertyListener?
    private var processListeners: [AudioObjectID: [PropertyListener]] = [:]
    private var orderedIDs: [AudioObjectID] = []
    private var processByID: [AudioObjectID: AudioProcess] = [:]
    private var dirtyProcessIDs: Set<AudioObjectID> = []
    private var listDirty = true
    private var reloadScheduled = false

    func start() {
        listListener = PropertyListener(
            objectID: .system,
            address: AudioObjectPropertyAddress(kAudioHardwarePropertyProcessObjectList)
        ) { [weak self] in self?.scheduleListReload() }
        listDirty = true
        reload()
    }

    /// Re-reads all processes and reports them, even if nothing changed.
    func refresh() {
        processes = []
        processByID.removeAll()
        orderedIDs.removeAll()
        dirtyProcessIDs.removeAll()
        listDirty = true
        reload()
    }

    func stop() {
        listListener = nil
        processListeners.removeAll()
        orderedIDs.removeAll()
        processByID.removeAll()
        dirtyProcessIDs.removeAll()
    }

    private func scheduleListReload() {
        listDirty = true
        scheduleReload()
    }

    private func scheduleProcessReload(_ objectID: AudioObjectID) {
        dirtyProcessIDs.insert(objectID)
        scheduleReload()
    }

    /// Coalesces bursts of notifications (e.g. a browser starting several helpers) into one reload.
    private func scheduleReload() {
        guard !reloadScheduled else { return }
        reloadScheduled = true
        Task { @MainActor [weak self] in
            self?.reloadScheduled = false
            self?.reload()
        }
    }

    private func reload() {
        let shouldReloadList = listDirty
        let dirty = dirtyProcessIDs
        listDirty = false
        dirtyProcessIDs.removeAll()

        if shouldReloadList {
            let address = AudioObjectPropertyAddress(kAudioHardwarePropertyProcessObjectList)
            let objectIDs = (try? AudioObjectID.system.readArray(address, of: AudioObjectID.self)) ?? []
            let current = Set(objectIDs)
            orderedIDs = objectIDs

            for objectID in processListeners.keys where !current.contains(objectID) {
                processListeners[objectID] = nil
                processByID[objectID] = nil
            }
            for objectID in objectIDs {
                if processListeners[objectID] == nil {
                    // macOS doesn't reliably notify about IsRunningOutput changes (tested on macOS 26/27), but it does
                    // notify about IsRunning, and by then IsRunningOutput is already up to date. So watch both.
                    processListeners[objectID] = [
                        kAudioProcessPropertyIsRunning,
                        kAudioProcessPropertyIsRunningOutput,
                        kAudioProcessPropertyDevices,
                    ].compactMap { selector in
                        PropertyListener(objectID: objectID, address: AudioObjectPropertyAddress(selector)) { [weak self] in
                            self?.scheduleProcessReload(objectID)
                        }
                    }
                }
                if processByID[objectID] == nil || dirty.contains(objectID) {
                    processByID[objectID] = Self.readProcess(objectID)
                }
            }
        } else {
            for objectID in dirty where processListeners[objectID] != nil {
                processByID[objectID] = Self.readProcess(objectID)
            }
        }

        let updated = orderedIDs.compactMap { processByID[$0] }
        guard updated != processes else { return }
        processes = updated
        onChange?(updated)
    }

    private static func readProcess(_ objectID: AudioObjectID) -> AudioProcess? {
        guard let pid = try? objectID.read(AudioObjectPropertyAddress(kAudioProcessPropertyPID), default: pid_t(-1)),
              pid > 0
        else { return nil }
        let bundleID = try? objectID.readString(AudioObjectPropertyAddress(kAudioProcessPropertyBundleID))
        let running = (try? objectID.read(AudioObjectPropertyAddress(kAudioProcessPropertyIsRunningOutput), default: UInt32(0))) ?? 0
        let devicesAddress = AudioObjectPropertyAddress(kAudioProcessPropertyDevices, scope: kAudioObjectPropertyScopeOutput)
        let devices = (try? objectID.readArray(devicesAddress, of: AudioDeviceID.self)) ?? []
        return AudioProcess(
            objectID: objectID,
            pid: pid,
            bundleID: bundleID?.isEmpty == false ? bundleID : nil,
            isRunningOutput: running != 0,
            outputDeviceIDs: devices
        )
    }
}
