# Changelog

All notable changes to Volume Rocker are documented here.
The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project uses [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.1.4] - 2026-12-31

### Changed

- Replaced custom inline Output/Input device dropdowns and the per-app Routing popover with native macOS SwiftUI `Menu` pickers (with SF Symbols, checkmarks, automatic edge handling, and native Liquid Glass).
- Moved the Save Current Mix form from an inline expanding block into a native `.popover` and unified all interactive popovers (Equalizer and Save Profile) under a single presentation state that resets when the panel closes.
- Standardized all compact menu and action trigger buttons across the mixer panel (`PanelIconLabel`) and aligned all Output, Input, App, and Footer elements onto a single flush margin grid at a compact 320 pt Control Center width.
- Refined app rows with dimmed muted sliders, tactile mute button hover states, and delicate 2 pt studio hairline level meters; added a 0 dB center hairline to the 10-band equalizer and upgraded its preset picker to an inline checkmark `Picker`.
- Matched the mixer panel corner radius to 18 pt on macOS 26+ Liquid Glass and lowered `MixerPanel.level` strictly below `.popUpMenu` so native menus and popovers always float cleanly above the panel.
- Updated light and dark README screenshots to match the refined UI.

### Fixed

- Fixed clipped device rows that could occur when an expanded inline Output or Input device list competed with the app list for vertical space.
- Fixed multiple app popovers being able to stay open and overlap simultaneously.

## [0.1.3] - 2026-12-29

### Added

- Percentage readouts (and Muted indicator) on the Output and Input device headers, matching individual app rows.

### Changed

- Re-architected the mixer panel as a top-anchored Liquid Glass card inside a fixed transparent panel, eliminating window-frame jumps and animating smoothly at full refresh rate with a critically-damped Control Center spring.
- Replaced multi-pass `@State` height-measurement loops with single-pass custom SwiftUI layouts (`MaxHeightLayout` and `FittingScrollLayout`) so the panel sizes accurately on the first frame and never drops open EQ/Routing popovers.
- Output and Input device lists now scroll cleanly when long and expand one at a time (like Control Center); the Routing popover also scrolls for long device lists, and the Settings window keeps a consistent height across tabs.
- Locked the menu bar speaker icon to a fixed width with a left-aligned cone so neighboring menu bar icons never shift when volume crosses thresholds.
- Optimized the real-time audio path (`TapRenderState`) with a single-pass contiguous SIMD fast path (~20× faster per buffer in steady-state stereo), true bit-transparent passthrough at ≤ 100% with flat EQ (limiter bypassed), panel-aware metering, and automatic EQ bypass after returning to flat.
- Switched to 3-tier lazy tapping: untouched 100% apps use zero taps while the panel is closed, read-only `.unmuted` monitor taps while the panel is open (no audio blips or resampling), and full processing taps only when volume, mute, EQ, or routing is active.
- Made `AudioProcessMonitor` updates incremental so single-process audio changes only query that process instead of rescanning every Core Audio process.

### Fixed

- Fixed top-edge clipping where re-entrant `NSWindow.setFrame` calls during SwiftUI layout desynchronized the panel window from its content view, slicing off the Output header.
- Fixed the "up-and-down" jump when expanding or collapsing Output and Input device lists.
- Improved multi-display anchoring by resolving the status item's own screen first and preventing AppKit from constraining the panel against a stale display.

## [0.1.2] - 2026-11-23

### Fixed

- Clicking an equalizer band jumped it to the maximum, so the EQ couldn't be adjusted. The bands are now real vertical sliders that follow the mouse, the arrow keys and VoiceOver.
- The mixer could slide under the menu bar or get cut off when its content grew, for example after expanding the device list. It now always stays below the menu bar and fits on screen: the app list gives up space when needed, and the header is never cut off.

## [0.1.1] - 2026-11-18

### Fixed

- The mixer window didn't grow with its content, so the top and bottom were cut off (including the Settings and Quit buttons). It now always fits its content and resizes live.
- Clicking the menu bar icon while the mixer was open reopened it instead of closing it.
- With many apps, the app list ran off the screen. It now scrolls, and the device controls and buttons stay visible.

## [0.1.0] - 2026-11-18

The first public release.

### Added

**Mixer**
- Per-app volume and mute, using Core Audio process taps. No audio driver or system extension needed.
- Live detection of apps playing sound, with helper processes grouped under their app (for example Chrome's and Safari's).
- Live level meters for each app.
- Volume boost up to 200% per app (Settings → General), with a built-in limiter so boosted audio never clips.
- 10-band equalizer per app with presets: Bass Boost, Bass Reducer, Treble Boost, Vocal, Spoken Word, Loudness, Rock, Electronic, Classical and Late Night.
- Per-app output routing: play any app on a specific device, for example calls on the headset and music on the speakers.
- Profiles: save the current mix as "Work", "Gaming", "Movie" and so on, and switch with one click or a keyboard shortcut.
- Every app's volume, mute, EQ and routing are remembered across restarts, optionally per output device.
- "Show Recent Apps" to also list apps that are quiet right now; right-click an app for more options.

**Devices**
- One-click switching of the output device (built-in, Bluetooth and AirPods, HDMI, DisplayPort, USB, AirPlay) and the input device, with input volume.
- Output volume and mute in sync with the keyboard volume keys; the menu bar icon shows the current level.
- Handles devices connecting and disconnecting, sleep and wake, sample-rate changes and Core Audio restarts without leaving audio silent.
- High-quality sample-rate conversion for devices that don't run at 48 kHz, such as many Bluetooth headphones.

**Integration**
- Scroll on the menu bar icon to change the volume; Option-click or right-click it for devices and profiles.
- Global keyboard shortcuts: open the mixer, mute, volume up and down, next profile, and one per profile.
- Shortcuts and Siri actions: Set App Volume, Mute App, Switch Output Device, Set Output Volume, Apply Profile.
- Control Center controls on macOS 26: Mute Sound, Next Volume Profile, Open Volume Rocker.
- Open at login, a first-launch welcome that explains the permission, and a native Settings window (General, Apps, Devices, Shortcuts, Profiles, Updates, About).
- Excluded apps that Volume Rocker never touches, and a default volume for new apps.
- Automatic updates with Sparkle, EdDSA-signed (switched on once the update key is configured).

**Quality**
- About 0.3% CPU at idle, 1.4% while processing audio and 32 MB of memory, measured with Instruments ([details](https://github.com/printMoney/volume-rocker/blob/main/docs/PERFORMANCE.md)).
- Real-time-safe audio path: no allocations, locks or logging on the audio thread; smooth, click-free volume changes.
- VoiceOver and keyboard support; respects Reduce Motion and Reduce Transparency; Liquid Glass on macOS 26.
- All user-facing text in String Catalogs, ready for translation.

### Known limitations

- This build is not signed with an Apple Developer ID. See the README for how to open it the first time.
- Automatic updates are not active in this version yet.
- When an app resumes after being paused for more than 30 seconds, its first few milliseconds may play at its original volume.
- To choose a specific AirPlay speaker, use Control Center.

[Unreleased]: https://github.com/printMoney/volume-rocker/compare/v0.1.4...HEAD
[0.1.4]: https://github.com/printMoney/volume-rocker/compare/v0.1.3...v0.1.4
[0.1.3]: https://github.com/printMoney/volume-rocker/compare/v0.1.2...v0.1.3
[0.1.2]: https://github.com/printMoney/volume-rocker/compare/v0.1.1...v0.1.2
[0.1.1]: https://github.com/printMoney/volume-rocker/compare/v0.1.0...v0.1.1
[0.1.0]: https://github.com/printMoney/volume-rocker/releases/tag/v0.1.0
