# mac-touch

mac-touch is a menu-bar touchscreen input app for Apple Silicon Macs running macOS 26. It starts with the Laser PM1561P monitor's SiS HID controller (USB 0457:0819). Its descriptor-based input, device profiles, deterministic gesture engine and event output are separate layers.

## Build and use

Run `swift test`, then `Scripts/build-app.sh` and open `.build/MacTouch.app`. The build uses an ad-hoc signature by default; set `MAC_TOUCH_SIGN_IDENTITY` to a local signing identity to retain a stable macOS permissions identity across builds. In the Touch menu select the touch display, choose Turn On / Off, and allow **Input Monitoring** and **Accessibility** when prompted. Turn it on again after granting access. The app automatically selects PM1561P, or the sole external display, when no display has been selected. Use Calibrate and tap the four targets to save a mapping for that device and display. Touch Test displays active contacts and the last recognised gesture. Quit or turn off to return the device to macOS.

Supported gestures are tap and double-tap, drag, long-press or two-finger tap for right-click, two-finger scroll with momentum, pinch zoom, and three-finger swipes using the macOS Control-arrow shortcuts. More than five contacts cancel the current gesture until all fingers lift. The SiS descriptor does not expose contact size, so a palm with fewer contacts cannot reliably be distinguished from fingers. Rotation is not implemented. Three-finger shortcuts depend on the user's macOS keyboard shortcut settings.

The app opens the device exclusively and restores its original operating mode on shutdown. A separate watchdog attempts restoration if the app crashes. The SiS profile also enables a narrow event filter for native mouse events on the touch display while contacts are active; other pointing devices used on that display at the same time may be affected. The actual suppression and gestures still require hands-on validation with the monitor. Pinch uses undocumented Quartz event fields because macOS has no public synthetic pinch API; compatibility and application support can change between OS releases.

## Add a device

Add a JSON file to `Profiles/`, using `sis-0457-0819.json` as a template, and rebuild the app. `vendorID` and `productID` are decimal USB IDs; `maximumContacts` limits accepted contacts. The decoder reads Digitizer/Touch Screen finger collections and X/Y logical ranges from the device's HID report descriptor. Optional `xAxis` and `yAxis` objects with `minimum` and `maximum` override incorrect descriptor ranges. Optional `gestures` values override the defaults in `GestureSettings`; distances are millimetres, durations seconds, and momentum speeds display points per second. The display's reported physical size and pixel bounds override profile dimensions when available. `nativeMouseFilter` enables the SiS mouse-event workaround. `deviceModeReportID` enables the HID device-mode feature report used by SiS; omit it for devices already emitting digitizer reports. Controllers with different report layouts or mode-switch protocols may need additional decoder support, not just a profile.

## Recording and replay

With the app turned off and Input Monitoring allowed for the terminal, run `Scripts/record-session.sh /path/to/session.jsonl --multitouch` and follow its two-minute prompts. The script refuses to overwrite an existing file. It records the descriptor and timestamped raw HID reports, which can reveal touch positions. The recorder's mode switch is specific to the SiS controller. Replay without posting input using `swift run touch-replay /path/to/session.jsonl`. The tests include synthetic gesture sequences and a short tap captured from the SiS device; the longer hardware recording stays outside the repository.

For event diagnostics, `open -W -n .build/MacTouch.app --args --record-trackpad /path/to/new-events.jsonl` records scroll and gesture event fields for 20 seconds with a listen-only event tap. Input Monitoring is required; the file may contain pointer positions and should be shared deliberately.
