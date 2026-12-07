# mac-touch UX research

How Touch-Base UPDD (shipped by ViewSonic as vTouch 5.5) handles fingers on macOS, how touch software can deliver input on macOS 26, and what mac-touch v1 should do.

Scout task `mac-touch-ux-research`, written 2026-11-30. Research only; no app code was written.

## 0. Summary

**Recommendation: build mac-touch as our own small user-space driver.** No kernel or DriverKit work is needed. The design is: read the panel's HID reports with IOHIDManager, take the device away from macOS's own single-touch handling with an exclusive (seize) open, recognise gestures in a pure state machine, and post ordinary CGEvent mouse, scroll and gesture events. Every piece of that has working prior art that was updated for macOS 26 in the last two months.

**One decision is open for the captain** (section 14): eight free, MIT-licensed macOS touchscreen drivers already exist, and one of them names this exact controller (SiS 0457:0819). The captain's stated alternative was paying for a driver, so he has not yet weighed "build our own" against "fork one" or "just install one". I recommend still building our own, and using those projects as reference.

Main findings:

1. **The screen is ignored by vTouch for licensing reasons, not technical ones.** The vTouch build is licensed by display EDID (`license.authentication_data = VSC`) and ships 29 ViewSonic-family controller definitions. Touch-Base's own device list in the same install has 13 entries for 0457:0819 (section 8).
2. **UPDD's default gesture set is "a Mac trackpad, on the glass", made usable by context rules.** One finger drags by default, but in scroll areas and web content one finger scrolls and a long press starts a drag. Right click is a 600 ms long press with a filling circle (section 4).
3. **Touch-Base's published defaults:** long press 600 ms, double-tap window 400 ms, drag threshold 10 px (vTouch sets 2), click-nearest snap 15 px, edge-swipe zone 10 mm, palm rejection off (15 mm contact width when on), lift-off timeout 500 ms, edge-adjust margin 2%, calibration 4 points at a 10% margin (section 5).
4. **This panel reports no contact size, pressure or confidence**, so size-based palm rejection is impossible on it. Its descriptor is a standard Windows multi-touch layout: report ID 16, ten 6-byte contacts, 12-bit X and Y (section 2).
5. **The panel probably needs to be told to enter multi-touch mode.** Windows and Linux write the HID "Device Mode" feature automatically; macOS does not. An open-source Touch-Up fork documents exactly this for 0457:0819. This is the largest hardware unknown, and it needs one short real-finger test to settle (section 13).
6. **macOS cannot receive real touch events from third parties.** Since macOS 10.10.2, positional touch events are ignored unless they come from an Apple trackpad (Touch-Base's own documentation). Everything is therefore delivered as mouse, scroll and gesture events (section 9).
7. **Pinch and smooth Space swipes need private event fields.** Scroll with phases and momentum is fully public API. Pinch-to-zoom needs three undocumented CGEvent fields that several projects use. The trackpad-style Space swipe is fragile across macOS versions; keyboard shortcuts are the robust route (section 9).
8. **The ViewSonic driver is not currently in the way.** Apple's HID driver owns the device today. The UPDD system extension does carry a wildcard match for vendor 0457, so it could interfere later (section 13).

## 1. What I did

All local reading was read-only. I did not run any Touch-Base binary against the screen, did not change or uninstall the driver, and did not decompile or disassemble anything.

| Step | Command or source |
|---|---|
| Listed the install | `/usr/bin/find '/Library/Application Support/UPDD' -maxdepth 2` |
| Read the settings bootstrap (plain SQL text, 35,385 lines) | `/bin/cat '/Library/Application Support/UPDD/bootstrap/dbms/updd/020_settings.sqlite'`, split on `/*sep*/` into 1,776 statements and parsed the INSERT tuples |
| Read the schema | `.../bootstrap/dbms/updd/010_always_ddl.sqlite` |
| Read the gesture presets (16 INI-style files) | `.../commander presets/touch/**/*.ucapp` |
| Read the public API headers | `.../api/upddapi.h`, `TBTouchGestureConstants.h`, `gestures_event.inl` |
| Read the user guide | `pdftotext` on `vTouch_UG_ENG.pdf` (rev 1c, 2023-06-19) |
| Read launchd jobs and bundle metadata | `/Library/LaunchDaemons/com.touch-base.updd.plist`, `/Library/LaunchAgents/com.touch-base.*.plist`, Info.plist and entitlements of the Commander app and the system extension (`plutil`, `codesign -d --entitlements`) |
| Inspected the live device | `ioreg -r -c IOUSBHostDevice -n 'SiS HID Touch Controller' -l -w0`, `ioreg -r -c IOHIDInterface -l -w0`, `hidutil list`, `systemextensionsctl list`, `system_profiler SPDisplaysDataType`, `sw_vers` (macOS 26.4, build 25E246, arm64) |
| Decoded the HID report descriptor | 923 bytes from the `ReportDescriptor` property in ioreg, decoded with a small throwaway parser |
| Read Apple's headers in the macOS 26.4 SDK on this Mac | `CGEventTypes.h`, `CGEvent.h`, `IOKit/hid/IOHIDKeys.h`, `IOKit/hidsystem/IOHIDLib.h`, `AppKit/NSEvent.h` under `/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk` |
| Read Touch-Base's public documentation | `support.touch-base.com/Documentation/...` and the newer `docs.touch-base.com` (Markdown pages listed in its `llms.txt`), fetched with `curl` |
| Read eight open-source macOS touchscreen drivers | shallow `git clone` into the session scratch directory, then `rg` and `sed` (section 10) |

Things I could not check, because they need code to run against the screen or a finger on it, are listed in section 13.

## 2. The hardware as it sits today

**USB and driver stack** (from `ioreg`):

- "SiS HID Touch Controller", VID 0x0457, PID 0x0819, bcdDevice 0x0300, full speed (12 Mb/s), no serial number, one HID interface (interface 0, two endpoints).
- `UsbExclusiveOwner = AppleUserUSBHostHIDDevice`. The stack is IOUSBHostInterface → AppleUserUSBHostHIDDevice (Apple's DriverKit HID driver) → IOHIDInterface → AppleUserHIDEventDriver.
- `RequiresTCCAuthorization = Yes` and `DeviceOpenedByEventSystem = Yes` on the HID device. `DisplayIntegrated = Yes` on the event driver. `MaxInputReportSize 64`, `MaxFeatureReportSize 832`.

So Apple's own HID stack owns the device and is what produces today's tap-to-click behaviour. The app will need Input Monitoring permission to read it.

**Display:** "PM1561P", 1920 x 1080 at 60 Hz, "UI looks like 1920 x 1080", currently the main display. A 15.6 inch 16:9 panel is about 345 x 194 mm, so 1 mm is about 5.6 points on this screen. I use that conversion below.

**Report descriptor (923 bytes), decoded:**

| Report | Type | Size | Content |
|---|---|---|---|
| ID 16 (0x10) | Input | 63 bytes | Touch Screen collection (usage page 0x0D, usage 0x04). Ten finger collections (0x0D/0x22), each 6 bytes: Tip Switch (0x42) 1 bit + 7 padding bits, Contact ID (0x51) 8 bits, X (0x01/0x30) 16 bits logical 0..4095, Y (0x01/0x31) 16 bits logical 0..4095. Then Contact Count (0x54) 8 bits, 0..10, and Scan Time (0x56) 16 bits. |
| ID 8 | Feature | 1 byte | Contact Count Maximum (0x55), value up to 10. |
| ID 7 | Feature | 2 bytes | Device Configuration collection (0x0D/0x0E): Device Mode (0x52) and Device Identifier (0x53). |
| ID 3 | Input | 5 bytes | Mouse collection (0x01/0x02): 2 buttons, absolute X and Y, 16 bits each, 0..4095. |
| IDs 9, 10, 208, 11, 33, 37, 41, 45 | Output, Input, Feature | 63 to 831 bytes | Vendor page 0xFF00 (firmware tools). Ignore. |

What this means for the build:

- **No width, height, pressure, in-range or confidence fields.** Palm rejection by contact size cannot work on this panel.
- **The declared physical size is wrong for this panel**: physical maximum 5300 x 3000 with unit centimetres and exponent -2, which is 53 x 30 cm (a 24 inch panel). The firmware is generic. Take the physical size from the display (`CGDisplayScreenSize`), never from the touch descriptor.
- **Coordinate resolution** is 4096 steps over 1920 pixels: about 0.47 px, or 0.08 mm, per step.
- **Two personalities in one device.** Report 3 is a single-touch absolute mouse; report 16 is real multi-touch. Which one the panel sends on macOS before it is told otherwise is not yet known (section 13).
- A Touch-Up fork describes another firmware with the same VID/PID that reports five contacts on report ID 0x91. **Same VID/PID does not mean same report layout**, so parsing must come from each device's own descriptor.

## 3. How UPDD is built on macOS

| Piece | What it is | Evidence |
|---|---|---|
| `updd -e` | The driver core, a root launchd daemon (KeepAlive, ProcessType Interactive, Nice -18). Reads the hardware and serves an API to the other parts on TCP port 4146. | `/Library/LaunchDaemons/com.touch-base.updd.plist`; support.touch-base.com/Documentation/50355 |
| UPDD Daemon | Per-user agent: tells the driver about display layout and rotation, runs identify and calibrate, draws visual feedback. | `/Library/LaunchAgents/com.touch-base.updddaemon.plist`; docs "Desktop Rotation" |
| UPDD Commander (`--daemon`) | Per-user agent: the gesture engine. Receives every touch from the driver through the API, recognises gestures, posts input. Uses Accessibility, and AppleEvents automation to read browser URLs. | `com.touch-base.upddcommander.plist`; Commander Info.plist (`NSAppleEventsUsageDescription`) |
| UPDD System Extension | A codeless DriverKit extension, version 1.6. 109 matching personalities, all the same shape: `IOClass IOService`, `IOProviderClass IOUSBHostInterface`, an `idVendor`, an `idProduct` (a number or "*"), an interface number. It contains no driver logic; it exists so Apple's HID driver does not bind and the root daemon can talk to the USB interface itself. | The dext Info.plist; Touch-Base: "Its purpose [is] to register the driver for the supported USB device(s) so that UPDD can take control. This also prevents HID taking control" (Documentation/50355) |
| `libupddapi` | Client API: register a callback for raw, calibrated, gesture or configuration events; get and set settings; inject touches. | `upddapi.h` |
| Settings database | SQLite, three levels: controller type → connection (a specific plugged-in unit) → setting. Every setting row carries a default, valid values, a control type and help text. | `010_always_ddl.sqlite` |

Two behaviours worth copying:

- **One owner of the pointer at a time.** When Commander is running, the driver's own single-touch mouse posting is switched off and Commander gets all touches through the API. If Commander quits, the driver falls back to single-touch mouse posting (Documentation/50592). The API shows the switch: `TBApiMousePortInterfaceEnable` and a `touchDelegated` flag on every event.
- **Synthetic touches are a first-class API.** `TBApiInjectTouch(device, x, y, stylus, touching)` feeds a fake touch through the whole pipeline. That is the model for testing without a finger (section 11.5).

## 4. Gesture set and default mappings (brief item 1)

Source: `/Library/Application Support/UPDD/commander presets/touch/Standard_default/Default Gestures.ucapp`, whose own description says it "emulates the functions of an Apple trackpad, allows scrolling using drag gestures, and allows right clicking using two finger taps". The vTouch user guide says the same: "touch function options are based on the Mac trackpad".

**Global defaults (apply everywhere unless a context overrides them):**

| Gesture | Default action |
|---|---|
| One-finger tap | Click, snapped to the nearest clickable element |
| One-finger press (long press) | Right click (button 2), snapped to nearest |
| One-finger drag | Click and drag |
| One-finger swipe up from the bottom edge | Show or hide the Dock |
| Two-finger tap | Show or hide the Smart Magnifier |
| Press and tap (one finger held, second finger taps) | Click at the second finger |
| Two-finger drag | Scroll |
| Two-finger pinch or expand | Adjust the Smart Magnifier's zoom (in Maps and similar apps: zoom) |
| Two-finger rotate | Rotate |
| Two-finger swipe left from the right edge | Notification Centre |
| Three-finger swipe left or right | Switch Space |
| Three-finger swipe up | Mission Control |
| Three-finger swipe down | App windows (App Exposé) |
| Three-finger tap | Look up in dictionary |
| Five-finger pinch | Launchpad; five-finger expand: show desktop |

There is no default for four fingers. The gesture vocabulary allows drags and presses with two to five fingers, so they can be assigned.

**Context overrides in the same file.** A context is an Accessibility role found under the finger, or a named special area:

| Context (how it is matched) | Override |
|---|---|
| Scrollable areas (`AXScrollArea`) | One-finger drag → scroll. One-finger press → click and drag. |
| Web content (`AXWebArea`) | Tap → click with a 30 px snap radius. One-finger drag → scroll. Press → click and drag. |
| Menus (`AXMenuBar`) | Tap → click. Drag and press → click and drag. |
| Menu items with submenus (`AXMenuItem` with children) | Tap → move the cursor only, so the submenu opens |
| Window title bars (special `titlebar`) | Tap → click. Drag → click and drag, so windows move. |
| File dialogs (special) | Tap click, press right click, drag click-and-drag |
| Window bottom-right corner (special) | One-finger drag → resize the window |
| Smart Magnifier (special) | Two-finger tap hides it, two-finger drag moves it, pinch zooms it |

This is the key UX idea in UPDD. Most content sits inside a scroll area, so in practice one finger scrolls content (as on an iPad), a long press picks something up to drag it, and title bars, menus and the desktop still behave like a mouse.

**Per-application presets** (`Standard_default`, `Optional`, `Custom` folders). Each file lists bundle identifiers, contexts and gesture → action rows. An application inherits everything from Default Gestures and overrides only what it lists.

| Preset | What it changes |
|---|---|
| Finder | The desktop is itself an `AXScrollArea`, so it gets its own context: drag → click and drag, press → right click |
| Dock | Tap → send the "press" command to the element. Two-finger tap or press → show its menu. Two-finger press → show its windows. |
| Maps | Two-finger drag scroll, pinch → zoom, rotate → rotate. In scroll areas, one-finger drag → scroll. |
| Notification Centre | One- or two-finger vertical swipe → scroll. Swipe right → dismiss. |
| Browsers (macOS) | Safari, Chrome, Firefox, Opera: tap → click nearest; drag and press → click and drag. Firefox's content area is described by window margins (0, 74, 0, 0) because it lacks the role. |
| Browsers (iOS), optional | Double tap → smart zoom. One-finger drag → scroll. Press → click and drag. |
| All Applications simple touch, optional | One-finger drag → click and drag with a 1 px drag distance; press time 40 ms with no visual feedback; every multi-finger gesture → no action. A kiosk mode. |
| Ableton Live and other audio apps | Click lasts 40 ms, click-nearest off, drag distance 5 px, relative positioning (the app warps the pointer during drags) |

**Gestures and actions UPDD knows.** Gestures: tap, double tap, press, drag, swipe (horizontal, vertical, diagonal), swipe from each edge, pinch/expand, rotate, press-and-tap, with 1 to 5 fingers; plus force press and force drag on panels with pressure (`TBTouchGestureConstants.h`). Actions: click, click and drag, scroll, zoom, smart zoom, rotate, move cursor, keystroke, send command to UI element, swipe between Spaces, Mission Control, app windows, look up, Launchpad, show desktop, show or hide Dock, Notification Centre, magnifier actions, resize window, open or close app, no action. Each gesture can also have keyboard-modifier variants (for example Control + press).

**Behaviour notes from Touch-Base's docs:**

- **Double click needs no double-tap gesture.** Two quick taps make a double click, like two mouse clicks. If a separate "double tap" gesture is defined, every single tap is delayed by the double-tap window while Commander waits to see whether a second tap follows. Leave it undefined (docs: Commander → Settings → Global; Features → Double Click Issues).
- **Scroll direction** follows the drag: content moves with the finger. Scrolling is smooth (pixel) by default; a per-app line-by-line mode exists for apps that scroll too fast. A gesture can be locked to one axis.
- **Two kinds of "swipe between pages".** Two-finger horizontal scrolling gives Safari's animated back/forward; the three- or four-finger version navigates without animation. UPDD names them "Scroll & Swipe between pages" and "Navigate between pages".
- **Holding Shift** during zoom or pan slows the movement for precision.
- **Force Touch is not supported**; macOS only honours it from Apple trackpads.

## 5. Thresholds and timing (brief item 2)

"Published" means Touch-Base's public settings page (support.touch-base.com/Documentation/50653, updated 2024-11-14). "Installed" means the bootstrap SQL in this install, with the line number in `020_settings.sqlite`.

**Gesture engine (Commander) settings:**

| Setting | Default | Notes |
|---|---|---|
| `press_time` | **600 ms** (published) | Hold time for the press gesture. Can be overridden per gesture. Very short values (under 30 ms) suppress other gestures. |
| `press_visual_feedback` | on | A circle is drawn at the finger during the hold; the action fires when the circle completes. |
| `double_tap_delay` | **400 ms** (published) | Only delays single taps when a double-tap gesture is defined. |
| `drag_distance` | **10 px** (published); this vTouch build sets **2** (installed, line 34735) | Movement before a touch counts as a drag instead of a tap or press. |
| `touch_click_nearest` / `_threshold` | on / **15 px** (published); 30 px in web content (preset) | Snap radius to the nearest clickable element, found through the Accessibility API. If an app does not answer within 250 ms, touch feels laggy (docs: Usage Considerations). |
| `edge_swipe_threshold` | **10 mm** (published; the page stresses millimetres) | How close to the screen edge an edge swipe must start. |
| `jitter_smoothing` | 0 to 24; installed help text gives 5 as the default (line 34932) | Applies to gestures with two or more fingers. |
| `gesture_detection_sensitivity` | 1 to 25 | Motion needed before a gesture is recognised. No default published. |
| `palm_rejection_enabled` / `_threshold` | **off** / **15 mm** contact width (published; installed lines 34830 to 34833) | Only works on panels that report contact width and height. |
| `swipe_allows_changing_direction` | on | |
| `hide_cursor_during_touches` | off | Overridden as soon as a mouse or trackpad moves. |
| `touches_wake_display` | available | |
| On-screen keyboard touch window | 3000 ms | The keyboard only pops up for a text field if a touch happened within this time. |
| Smart Magnifier | 500 x 500 px, elliptical, auto-hide after 8 s | Needs Screen Recording permission. |

**Driver-level settings (per controller, 254 of them):**

| Setting | Default | Meaning | Line |
|---|---|---|---|
| `click_mode` | 0 = click and drag | Others: 1 move then click, 2 point and click (click on touch-down only), 3 no click | 4527 |
| `interactive_touch` / `.time_ms` / `.visual` | Off / **550 ms** (range 0 to 2000) / on | The driver's own long-press → right click, used when Commander is not running | 4273, 4303 |
| `assisted_double_click.time_ms` / `.width_pixels` | 0 (off) / **75 px** | When on, a second touch landing within the time and distance of the first is moved to exactly the first position. Touch-Base's tests: 500 to 750 ms and 75 to 100 px "worked well". | 4702, 4713 |
| `liftoff_time_ms` | **500 ms** (0 to 5000) | If no packet arrives for this long while a contact is down, a lift is injected | 4497 |
| `stabilization` | 0 (off), 0 to 1024 raw units | Movements below the threshold are held back, then replayed once exceeded. If any contact exceeds it, all are replayed. | 5061 |
| `filter.low_pass.gain` | 0 (off) | "Typically values of around 5 will give good results. Values over about 20 will tend to give extreme lag." Filters each contact separately. | 4780 |
| `deglitch.packets` / `deglitch.cal_points` | off | Ignore a jump larger than N (on a 0..65535 scale) that lasts fewer than M packets. Touch-Base's example: 6000 and 2. | |
| `touchdown_filter` | 0 | Drop, or treat as not touching, the first N packets of a touch (some panels send a bad first position) | 4762 |
| `contact_timeout_secs` | 0 | Cancel any contact that lasts longer than this: a ghost-touch filter | 4551 |
| `edge_adjust_margin` | **2%** (0 to 10) | Section 7 | 4384 |
| `ignore_out_of_area` | 1 | Touches outside the calibrated area are dropped | 4917 |
| `sample_rate` | 100% | Can thin out packets | |
| `interlock` / `interlock_release_time` | none / 0 | With several touch screens: while one is touched, others are ignored. `admin` priority cancels touches on other devices. | |
| `anchor_mouse.enabled` / `sample_time_ms` / `return_time_ms` | **off** / 100 / 500 | Puts the pointer back where the mouse left it after a touch | 34358 |
| `minpressure` / `maxpressure` | 0 / 64 | Pressure range for panels that report it | |

**For comparison, what the open-source drivers chose** (section 10):

| | Tap movement limit | Long press | Double click | Momentum |
|---|---|---|---|---|
| kashmeister/mactouch | move confirmed by the next report; tap position = median of positions | 0.6 s, then a ring fills for 0.5 s | 0.75 s and 60 pt; beyond 15 pt only if it lands on the same UI element | speed kept per ms 0.998 |
| fpt-duongtx/touchrelay | 10 pt, 0.35 s | 0.55 s (drag-hold 0.3 s) | 0.4 s, 25 pt | 0.998 per ms, starts above 150 pt/s |
| frank890417/openMacTouch | 12 pt, 300 ms | none | 400 ms, 24 pt | none |
| lukasbaxter/mactouch | 12 pt, 0.25 s; drag after 8 pt | 0.6 s | 0.35 s | on |
| Touch-Up family | 0.2 mm counts as stationary | rest 0.1 s (upstream) or 0.4 s (touchMyMac) before a drag | 3 mm | 0.92 per frame (touchMyMac) |

The independent projects converge on the same region as Touch-Base: about 10 points of slop, a 0.55 to 0.6 s long press, a 0.4 s double-tap window.

## 6. Palm rejection, mouse mode, and not fighting the OS (brief item 3)

**Palm and accidental touches.** UPDD's only palm filter is contact size: reject a contact wider than 15 mm, off by default, and only on panels that report width and height. Everything else is generic filtering: the ghost-contact timeout, deglitch, touch-down filter, stabilisation, and `ignore_out_of_area`. One related published story: a panel reported fingernail touches as pen input, so Commander gained a switch to ignore pen data. Because this panel reports no size, mac-touch needs count- and time-based rules instead (section 11.3).

**Mouse mode.** Touch-Base's "Known Hardware Issues" page describes the problem this panel very likely has: "some touchscreen devices try to be clever and recognise when they are plugged into a non-Windows system and deliberately switch mode of operation to be that of a single touch 'mouse' like device". Their fixes, in order:

1. Ask the device for multi-touch. By default UPDD writes the Device Mode feature and queries Contact Count Maximum (settings `disable_set_device_mode` = 0 and `disable_get_max_contacts` = 0, lines 4641 and 4634; both can be turned off for devices that stall).
2. Use a report descriptor captured on Windows when the device presents a different one on macOS (setting `hid.report_descriptor.a` to `.d` with a selection rule; the install ships 12 such overrides).
3. Treat the mouse interface as a touch source (`treat_mouse_hid_instance_as_touch`).

They also list panels that never leave single-touch mode on macOS ("Pisichen, 16 inch: runs in single touch mode under macOS and ignores all USB requests to switch back"). That is the worst case for this project.

**Hover.** A touch screen has no hover. UPDD's answers: a "move cursor" action (used for menu items with submenus), click mode 1 "move then click", an option to hide the cursor during touches, and anchor mouse to put the pointer back afterwards.

**Not fighting macOS.** UPDD takes the device away below the HID layer: its codeless system extension matches the USB interface so Apple's HID driver never attaches, and the root daemon reads USB directly. macOS then has nothing to turn into mouse events. Above that, only one UPDD component posts pointer events at a time (section 3).

On this Mac that takeover has not happened: Apple's driver holds the device, even though the UPDD extension is active and has a personality for vendor 0457 with any product ID on interfaces 0 to 3. vTouch's daemon does not accept the controller, so nothing replaced Apple's driver.

mac-touch does not need to go that low. The options, cheapest first:

| Option | How | Cost |
|---|---|---|
| **A. Exclusive HID open (recommended)** | `IOHIDDeviceOpen(device, kIOHIDOptionsTypeSeizeDevice)`. Apple's header: "Used to open exclusive communication with the device. This will prevent the system and other clients from receiving events from the device" (`IOHIDKeys.h` lines 234 to 241). On this panel the touch and mouse collections share one HID interface, so one seize covers both. The device goes back to macOS when the process exits. | Input Monitoring permission. Used by touchrelay, Touch-Up (as an option), the Touch-Up SiS fork, and kashmeister/mactouch for mouse-mode screens. |
| B. Event tap filter (fallback) | An active CGEventTap at the HID tap drops mouse events that did not come from a process (`eventSourceUnixProcessID == 0`) while the screen is being touched. kashmeister/mactouch does this when a seize fails. | Accessibility permission. Timing-based, so it can drop real mouse events during a touch. |
| C. Claim the USB interface with a DriverKit extension | UPDD's way | Restricted Apple entitlements (section 9.6). Not for v1. |

## 7. Display mapping and calibration (brief item 4)

**Which display.** Each controller is bound to a monitor by:

1. `monitor_bind.display_name`: case-insensitive substrings of the display's name, separated by ";", with optional `WIDTHxHEIGHT` tokens and `disp=primary` or `disp=secondary`. Binding is re-evaluated whenever displays change. Example from this install: controller 1 has `monitor_bind.display_name = TD2455` (line 4657). This is how a ViewSonic screen is bound with no user action.
2. The **Identify** step in the Console: a cross is drawn on each screen in turn; the user presses and holds it until the circle turns blue; Enter skips a screen. The device that was touched is bound to that monitor (user guide, "Usage").
3. A manual `monitor_number` (default 1).

Touch-Base's multi-monitor page lists the layouts: extended (one device per monitor, the normal case); cloned or mirrored (all devices map to the same monitor; the user guide says not to mirror); segmented (one logical monitor made of several physical panels, described by `monitor_segment_map` such as `3x1` plus a `monitor_segment` number per device); custom (touch covers only part of a monitor); and span (one device across several monitors). Up to 32 monitors.

A macOS-specific trap from their troubleshooting pages: with "Displays have separate Spaces" on, a window cannot be dragged from one display to another by touch.

**Rotation.** The per-user daemon reads each display's rotation from the OS at start and on every display change, and tells the driver, which rotates coordinates (`private.screen_rotation.angle`). `override.screen_rotation.angle` forces a value.

**Calibration.**

- Before any calibration, a two-point mapping is implied from the HID descriptor's logical minimum and maximum. For a panel bonded to its display, that is already correct. Touch-Base: "Modern touch screens typically maintain accurate calibration immediately after installation."
- The calibration routine uses **4 points by default** (9, 11 or 25 are allowed) drawn **10% in from the edges** (0 to 20%), and gives up after **10 seconds** without a touch (`calibration_points.next` line 4763, `calibration_margin.next` line 4330, `calibration_timeout` line 4136). Four points also reveal swapped or mirrored axes. Results are stored per connection (`calx0..24`, `caly0..24`), along with the rotation at calibration time.
- A text-mode two-corner calibration exists in the command-line tool.
- **Edge adjust**, margin 2%: the driver remembers the outermost positions touched since calibration and stretches any touch that lands within the margin towards the real edge, so that edge targets (menu bar, Dock, scroll bars) can be reached even if the glass does not respond at the very edge. "Until an extreme edge has been touched there will be a degree of inaccuracy" (docs: Edge Acceleration).

## 8. Extensibility model (brief item 5)

**Why this screen is ignored.** The build's licence rows (lines 34195 and 35132, and neighbours): `license.authentication_method = EDID`, `license.authentication_data = VSC` (ViewSonic's EDID manufacturer code), `license.company = ViewSonic Corporation.`, 29 controllers, installable until 2027-09-30. Only those 29 definitions exist in the build. The device is supported by the UPDD engine in general.

**The device list.** `known_devices(controller_matching, device_name)` has 1,692 rows, 82 of them for vendor 0457. The 13 rows for this controller are at lines 2680, 2952, 3066, 3128, 3132, 3247, 3255, 3275, 3297, 3303, 3339, 3341 and 3361: Verbatim PMT-14, PMT-15, PMT-17 and PMT-17-4K; ZEUSLAP Z18T; WIMAXIT M1400CT; BOE Portable 2.5K; Goojodoq 15.6; EVICIV 15.6 inch (two entries); UPERFECT 15.6 inch; Anmite 15.6 inch Portable; AU Optronics T215HVN01.0. Example row:

```
insert into known_devices (controller_matching,device_name) VALUES ('596;500-5FF,700-750','3M Touch Systems, PCT, USB');
```

**Matching grammar.** `controller_matching` is `VID;PIDs[;EXTENDED]` in hex. The product part can be one ID, a range, a list, or a mix (`4f3-4ff,555,600-602`). `.mac` and `.notmac` variants override per OS. `bindmode` is a bit mask choosing what identifies one physical unit: VID/PID, USB serial number, USB location, or the order of discovery. `usb_interfaces` and `usb_endpoints` limit which interfaces are used. A global `match_any_hid_touch` accepts any HID touch device with no listing at all.

**Descriptor-driven parsing with escape hatches.**

1. Default: `hid.is_auto = 1`, "use the HID report descriptor from the device to determine the configuration" (line 4272). Almost every modern device needs nothing else.
2. Override descriptor: a table of 12 replacement descriptors for devices whose own descriptor is wrong or changes on macOS. Each row has the matching string, up to four descriptors (a to d), a selection rule (for example `ignore=FB;len=38,a;len=62,b` picks by incoming report length), a CRC of the original so the override only applies to that firmware, and a flag to treat the mouse interface as touch.
3. Manual layout for non-standard packets: `hid.N.mode` (serial, parallel or hybrid contact packing), `report_id`, `contacts_per_report`, `packet_length`, `contact_report_length`, bit offsets and widths for X, Y and Z, and bit positions for tip switch, in-range, barrel, eraser and invert.
4. Legacy masks for pre-HID serial protocols.

**Quirk flags, all per controller.** Descriptor handling: `hid.report_ids` (whitelist), `hid.ignore_interface`, `hid.priority_contact_type` (pen wins over touch, reverting 100 ms after the last pen packet), `hid.width.map` (classify a contact as pen or finger by width), `hid.parallel_epilog` (synthesise a lift for contacts that silently vanish), `hid.include_out_of_range`, `ignore_tip_switch`. Mode switching: `disable_set_device_mode`, `disable_get_max_contacts`. USB behaviour: `usb.macro.*` (raw control requests to send before probing or after start, for controllers that need a vendor wake-up), `usb.handle_stall`, `clear_stall_before_read`, `disable_set_config`, `clear_remote_wakeup` (on by default on macOS). Power: `power.reenumerate_after_wake` and `power.stop_after_wake` (restart the driver after sleep because some panels stop sending data).

**Layered settings.** Global (controller 0, 401 settings) → controller type (254 settings, each with a default) → connection (rows flagged connection-specific: calibration, monitor binding, stabilisation and similar). `setdefault` changes a type's default; `set` changes one unit. Gesture profiles are separate files layered the same way: default → application → UI element.

**Output interfaces are pluggable.** `active_touch_interface` chooses where touches go: the driver's own mouse emulation, a virtual HID device (Windows), uinput (Linux), the gesture engine, or none. The docs say third parties can add an interface. TUIO network output is built in.

The shape to copy: match by ID with ranges; parse from the descriptor by default; allow a per-device data record to override the descriptor and to add init steps and flags; keep per-unit state (display binding, calibration) separate from per-model facts; keep output behind an interface.

## 9. Delivering input on macOS 26 (brief item 6)

Honest status of the evidence: I did not run event-posting code on this Mac (out of scope). "Works" below means one or more of: (a) the API is public and present in the macOS 26.4 SDK headers on this machine; (b) open-source projects updated in October and November 2026 use it and state macOS 26 support; (c) Touch-Base documents doing it. The first build spike should confirm each row on this Mac (section 13).

### 9.1 What cannot be done

macOS has no public way for third-party software to deliver touch points to apps. Touch-Base: "Since macOS 10.10.2, positional touch events (and force click) are ignored unless sourced from Apple trackpads, meaning UPDD Commander cannot deliver these events to apps. While gesture events (e.g. swipe, zoom, rotate) still work, low-level multi-touch events like touchesBegan ... are unsupported" (docs: Commander → Usage Considerations). Force Touch is in the same position. Apps that want raw touches from UPDD use its API or TUIO.

### 9.2 Pointer: public API

- `CGEventCreateMouseEvent` and `CGEventPost(kCGHIDEventTap, event)` with absolute positions in global display points. Left or right down, dragged, up, and moved.
- Set `kCGMouseEventClickState` (field 1, `CGEventTypes.h` line 148) to 2 or 3 for double and triple clicks; macOS does not infer it for synthetic events.
- UPDD documents the same choice as its `simpletouch_cg` interface: "the newer core graphics interface is used to post 'mouse' messages into the system" (Documentation/50355).
- Posted events do not count as user activity. kashmeister/mactouch calls `IOPMAssertionDeclareUserActivity` on every touch-down so the display stays awake and wakes from sleep.
- There is an optional tablet-event mode in UPDD ("simulate tablet input") for inking apps. Not needed for v1.

### 9.3 Scroll with phases and momentum: public API

- `CGEventCreateScrollWheelEvent2(NULL, kCGScrollEventUnitPixel, 2, dy, dx, 0)` (`CGEvent.h` line 107, macOS 10.13+).
- Fields, all in the public header `CGEventTypes.h`: `kCGScrollWheelEventScrollPhase` = 99 (line 237), `kCGScrollWheelEventMomentumPhase` = 123 (line 242), `kCGScrollWheelEventIsContinuous` = 88 (line 374).
- Phase values (lines 53 to 65): scroll phase began 1, changed 2, ended 4, cancelled 8, may-begin 128; momentum phase begin 1, continue 2, end 3.
- Sequence: began → changed ... → ended while fingers are down; then, if the release speed is high enough, momentum begin → continue ... → end, generated by our own timer. With phases set, apps treat the events as trackpad scrolling: rubber-banding at the ends, the scroll stays with the window it started in, and Safari's two-finger back/forward swipe works.
- Carry sub-pixel remainders between events, or slow drags stutter (touchMyMac).
- touchMyMac also sets undocumented field 137 to 1 ("direction inverted from device") so views that follow the finger, such as the picture-in-picture window, move the right way. Optional.
- Used with the same fields by kashmeister/mactouch, touchMyMac, touchrelay and lukasbaxter/mactouch.

### 9.4 Pinch, rotate, smart zoom: private fields on a CGEvent

AppKit's event types are public: `NSEventTypeGesture` = 29, `NSEventTypeMagnify` = 30, `NSEventTypeSwipe` = 31, `NSEventTypeRotate` = 18, `NSEventTypeSmartMagnify` = 32 (`NSEvent.h` lines 49 to 56). Posting them is not: `CGEventType` has no gesture members, and there is no public constructor.

The technique all the projects share:

```
event = CGEventCreate(NULL)
set event type to 29                      (NSEventTypeGesture)
set integer field 110 to 8                (the HID event subtype: zoom)
set double  field 113 to magnification    (the change since the last event, e.g. 0.02)
set integer field 132 to phase            (1 began, 2 changed, 4 ended, 8 cancelled)
set location to the pinch centre, post at kCGHIDEventTap
```

Sources: kashmeister/mactouch `Sources/Gestures.swift` lines 289 to 301 (which credits Mac Mouse Fix for the technique), touchrelay `src/ffi.rs` lines 208 to 210, touchMyMac `Core/TUCCursorUtilities.m` lines 1013 to 1050 (which also sets fields 114, 116 and 118 to the magnification, and fields 50 and 101). kashmeister's README reports that Safari, Preview, Maps "and most native apps" respond. Touch-Base's docs say Commander posts zoom and rotate gestures on macOS; how it does so is not documented and I did not look inside its binaries.

Rotate and smart zoom follow the same pattern with a different subtype in field 110. None of the projects I read implements them, so I have no verified field values. Treat them as a later spike.

Caveats: the field numbers are undocumented and could change in any macOS release, and apps that do not handle magnify events ignore them. A fallback that always works is per-app keystrokes: Cmd-plus and Cmd-minus (kashmeister's "zoom key apps"), or Control + scroll for the system zoom.

### 9.5 Spaces, Mission Control, Notification Centre

| Route | How | Robustness |
|---|---|---|
| **Keyboard shortcuts (recommended)** | Post Control + Left/Right with correct modifier down/up ordering. Start `/System/Applications/Mission Control.app` for Mission Control; with argument `2` for App Exposé (kashmeister `Gestures.swift` lines 304 to 327). | Public API. Depends on the shortcuts being enabled in System Settings. Switches a whole Space at a time; it does not follow the fingers. |
| Synthetic "dock swipe" events | Private event type 30 carrying a private IOHIDEvent of type 23, attached with the private SkyLight function `SLEventSetIOHIDEvent` (touchMyMac `TUCCursorUtilities.m` lines 1276 to 1360). Gives the trackpad feel: Spaces follow the fingers and spring back. | Fragile. touchMyMac's own comment says the mechanism changed in macOS 27, and another project (joshuarli/iss) says macOS 27 needs a different payload again. The vTouch download folder is named "support MacOS10.14 - 27.x", so macOS 27 already exists; this Mac is on 26.4. |
| Accessibility actions | UPDD's Dock preset sends commands such as show-menu to the element under the finger | Public, needs Accessibility |

Note: Launchpad no longer exists in macOS 26, so UPDD's five-finger pinch default has no equivalent to copy.

### 9.6 Reading the device, permissions, and DriverKit

**Reading.** `IOHIDManager` with a matching dictionary for usage page 0x0D, usage 0x04 (Touch Screen). Register input-report callbacks and parse raw reports with our own descriptor parser, or use element values. To switch the panel to multi-touch, write the Device Mode feature: either `IOHIDDeviceSetValue` on the Device Mode element (touchMyMac `Core/HIDInterpreter.c` lines 670 to 677, which lets IOKit build the report) or `IOHIDDeviceSetReport(kIOHIDReportTypeFeature, 7, ...)` (Touch-Up SiS fork, `TouchUpCore/HIDInterpreter.c` lines 666 to 740).

**Permissions (TCC).**

| Permission | Needed for | API |
|---|---|---|
| Input Monitoring | Opening the HID device. This device has `RequiresTCCAuthorization = Yes`. | `IOHIDCheckAccess(kIOHIDRequestTypeListenEvent)` and `IOHIDRequestAccess(...)`, `IOKit/hidsystem/IOHIDLib.h` lines 147 to 213 |
| Accessibility | Posting CGEvents to other apps, an active event tap, and reading the UI element under the finger for context rules | `AXIsProcessTrustedWithOptions`; or the narrower `CGPreflightPostEventAccess` / `CGRequestPostEventAccess` (`CGEvent.h` lines 405 to 408, macOS 10.15+) if only posting is needed |
| Screen Recording | Only for a magnifier feature | Not needed for v1 |

Touch-Base asks for the same: Accessibility for the driver process and Commander, Input Monitoring "in rare cases", Screen Recording for the Smart Magnifier (docs: Permissions Issues, Smart Magnifier).

Practical points: permissions attach to the code signature, so an unsigned or ad-hoc-signed development build loses its grants on every rebuild. Sign development builds with a stable identity. A command-line binary inherits the terminal's grants, which is convenient for test tools.

**Is DriverKit ever needed?** Not for v1, and not for anything in the recommended design. It would only be needed to:

- claim the USB interface before Apple's HID driver (UPDD's approach), for example if a device cannot be seized or must work at the login window; or
- present a virtual HID device to the system.

Both need restricted entitlements granted by Apple per developer team (`com.apple.developer.driverkit.transport.usb` or `.transport.hid`, `.family.hid.device`; or `com.apple.developer.hid.virtual.device` for a user-space virtual device). Developer reports describe requests waiting 10 weeks or more, and some being declined. Those reports are forum anecdotes, not Apple policy, but they are consistent. An open-source project also cannot hand those entitlements to people who build it themselves. And a virtual HID touchscreen would not help: macOS would treat it the way it treats this panel today.

One cheaper low-level route exists if a controller exposes an interface that macOS attaches no driver to: kashmeister/mactouch opens such interfaces directly with the public `IOUSBHost` framework, which it says "needs no driver or entitlement for an interface nobody has claimed" (`Sources/RawUSB.swift`). Not relevant to this panel.

## 10. Existing open-source macOS touchscreen drivers

All eight are MIT-licensed. Cloned at the commits shown, on 2026-11-30.

| Project | Commit, date | Language | Stars | What is useful in it |
|---|---|---|---|---|
| shueber/Touch-Up | 59a4fd2, 2026-10-06 | Objective-C core, Swift app | 216 | The established one (since 2024). `TouchUpCore` framework, notarised builds, iPad-style defaults, optional seize. |
| idkhanhvo272/Touch-Up (fork) | 3f5067a, 2026-10-01 | same | 0 | **Explicit support for SiS 0457:0819**: writes Device Mode before listening, opens with seize. Credits upstream pull request 36 by another author. |
| jinghuichen/touchMyMac (derived from Touch-Up) | 90607c1, 2026-11-08 | Objective-C, Swift | 36 | The most complete event posting: scroll with remainders, magnify, trackpad-style Space swipes, small-target assist, on-screen keyboard. |
| marinimauricio/MacTouchCentral (derived from touchMyMac) | de08df6, 2026-11-16 | same | 0 | Honest write-up of a panel stuck in single-touch |
| kashmeister/mactouch | 965dc41, 2026-11-04 | Swift, about 3,900 lines | 4 | Closest to what the captain describes: three device kinds, pairing a screen to a display by touch, calibration wizard, per-screen profiles, context rules (desktop, title bar, window edge), pointer return, `--check`, `--capture` and `--self-test` tools, a `KnownDevices.swift` table. |
| frank890417/openMacTouch | b0c4625, 2026-10-17 | Swift package | 1 | Cleanest separation: a pure core (descriptor parser, decoder, contact tracker, gestures, TUIO) with unit tests and a corpus of Linux multi-touch recordings as fixtures; a thin HID and posting layer. |
| fpt-duongtx/touchrelay | 5987447, 2026-11-25 | Rust | 0 | Seize by default, descriptor parser, Device Mode and Contact Count Maximum writes, 120 Hz momentum timer |
| lukasbaxter/mactouch | 93edaf8, 2026-10-19 | Swift | 1 | Fully remappable gestures (actions, shortcuts, shell commands), tuning struct with sensible defaults |

Older: astarasikov/osxhidtouch (2013, described as WTFPL, no licence file) and its forks kyewei (no licence) and daniel5151 (GPL-3.0). Not useful now.

Observations:

- Six of the eight appeared between September and November 2026, with few or no stars. They are single-author and unproven; I read their code but did not build or run any of them.
- **MIT lets us copy code with the copyright notice kept.** Four of them carry "Copyright (c) 2024 Sebastian Hueber" from Touch-Up.
- Mac Mouse Fix, the origin of the magnify technique, is under its own "MMF License", which is not a standard open-source licence. Use the field numbers (facts), not its code.
- The Linux kernel's `hid-multitouch` driver is the reference for device quirks, but it is GPL-2.0: read it for behaviour, do not port its code into an MIT or similar project.

## 11. Recommended v1 for mac-touch (brief item 7)

### 11.1 Shape

A menu bar app plus a command-line tool, in Swift, with these modules. Each has a narrow interface so it can be tested on its own, and so new devices and new outputs are additions rather than edits.

| Module | Job | Notes |
|---|---|---|
| Device source | Find touch screens (any HID device with a Touch Screen application collection, plus the profile table), open them, apply init steps, deliver raw reports | Real source: IOHIDManager. Test sources: a capture file, a synthetic generator. |
| Descriptor parser | Turn a report descriptor into a layout: per report ID, the contact slots (tip, contact ID, X, Y, optional width, height, pressure, confidence, in-range), contact count, scan time, logical ranges, feature reports for Device Mode and Contact Count Maximum | Pure. Test it with this panel's 923-byte descriptor and the Linux corpus. |
| Device profiles | Data file of per-model facts and overrides | Section 11.4 |
| Contact tracker | Raw reports → frames of contacts (id, down/moved/up, normalised 0..1 position, timestamp); lift-off timeout; hybrid-mode reassembly | Pure |
| Display binding and calibration | Normalised position → global screen points for the bound display, with rotation and calibration | Per unit, persisted |
| Gesture recogniser | Frames in, gesture events out. No OS calls. | Pure state machine; the main unit-test target |
| Action mapper | Gesture + context (global, app bundle ID, UI role) → action | Rules as data, layered like UPDD's presets |
| Event sink | Actions → CGEvents. A recording sink for tests. | TUIO or others can be added later |
| Shell | Menu bar UI, permission onboarding, pairing and calibration wizard, long-press ring overlay, settings | |

### 11.2 Default gesture set

| Gesture | v1 action | Why |
|---|---|---|
| One-finger tap | Left click on lift, at the resting position | UPDD default. Clicking on lift lets a hold become a right click. |
| Two quick taps | Double click; the second click is placed exactly on the first | UPDD's rule (no separate double-tap gesture) plus its assisted double click |
| One-finger drag | Click and drag ("Mac style"), by default | It is what the screen does today and what UPDD does outside scroll areas. It needs no Accessibility lookups, so it is the safe first milestone. |
| One-finger drag, with "one-finger scroll" switched on | Scroll in scrollable and web areas; long press then move drags; title bars, the desktop, menus and window edges still drag at once | UPDD's actual everyday behaviour (section 4). Build it as the second milestone; whether it becomes the default is a one-line change once it can be tried. |
| Long press, 600 ms, with a filling ring | Right click | UPDD default |
| Two-finger tap | Right click | A trackpad habit. UPDD uses this gesture for its magnifier, which v1 does not have. |
| Two-finger drag | Scroll, content follows the fingers, with momentum | UPDD default |
| Two-finger pinch | Zoom (magnify gesture), with a per-app keystroke fallback | UPDD default for content apps |
| Three-finger swipe left or right | Previous or next Space | UPDD default |
| Three-finger swipe up / down | Mission Control / App Exposé | UPDD default |
| Touch on a sleeping display | Wake only, no click | kashmeister's behaviour; UPDD has a wake setting |

Left for later, with the reason:

| Gesture | Why later |
|---|---|
| Two-finger rotate | No verified event recipe yet (section 9.4) |
| Edge swipes (Dock, Notification Centre) | The Dock already appears when a drag reaches the edge. Needs the 10 mm edge zone and good edge accuracy first. |
| Press-and-tap, three-finger tap (look up), four- and five-finger gestures | Low value, and more fingers on the glass means more accidental-touch handling |
| Click-nearest snapping | Valuable for small targets, but needs Accessibility queries with a time budget (UPDD allows 250 ms) |
| Smart magnifier, on-screen keyboard, TUIO, pen | Separate features |

### 11.3 Default thresholds

Distances are specified in millimetres and converted per display using its physical size, so they stay finger-sized on any panel. The points column is for this panel (about 5.6 points per mm).

| Parameter | v1 default | On this panel | Basis |
|---|---|---|---|
| Tap movement limit (beyond it, a touch is a drag) | 2 mm | 11 pt | UPDD 10 px; open-source 8 to 12 pt |
| A move must be confirmed by the next report | on | | kashmeister: panels often report a last position 10 pt away as the finger lifts |
| Long press | 600 ms, movement under 2 mm | | UPDD Commander 600; UPDD driver 550 |
| Long-press ring | appears at 200 ms, complete at 600 ms | | UPDD draws its circle during the hold |
| Double-click window | the system double-click interval (`NSEvent.doubleClickInterval`), at least 400 ms | | UPDD 400 ms; assisted double click 500 to 750 ms |
| Double-click distance | 5 mm; the second click is posted at the first position | 28 pt | UPDD assisted width 75 px; open-source 24 to 60 pt |
| Two-finger tap | both fingers lifted within 300 ms of the first touch-down, each moved under 3 mm | 17 pt | open-source 250 to 350 ms |
| Scroll start | centroid moves 1.5 mm | 8 pt | touchrelay 8 pt |
| Scroll gain | 1 point of scroll per point of finger travel; natural direction | | UPDD "drag model" |
| Momentum | release speed from the last 80 ms; start above 150 pt/s; speed multiplied by 0.998 per ms (half-life about 350 ms); stop below 10 pt/s; any new touch stops it and does not click | | kashmeister and touchrelay 0.998 per ms |
| Pinch start | finger distance changes by 4.5 mm and by more than the centroid has moved | 25 pt | touchrelay 25 pt |
| Pinch value | (distance now ÷ distance at last event) − 1 | | touchMyMac |
| Scroll and pinch | whichever starts first owns the gesture until all fingers lift | | Simplest; UPDD allows both at once in Maps |
| Three-finger swipe | 20 mm of travel within 600 ms; main axis at least 1.5 times the other; fires once | 112 pt | touchrelay 120 pt and 1.5 |
| Smoothing | none for one finger; light low-pass on the centroid and distance for two or more | | UPDD smooths only multi-finger gestures |
| Finger count change mid-gesture | re-baseline the centroid and distance; never jump | | |
| Lift-off timeout | 500 ms without a report → synthesise lifts | | UPDD `liftoff_time_ms` |
| Ghost contact timeout | off (settable in seconds) | | UPDD `contact_timeout_secs` |
| Accidental touches (this panel reports no size) | more than 5 contacts cancels the gesture and ignores input until all lift; contacts that arrive during a one-finger drag are ignored; if a profile's device reports width, reject contacts wider than 15 mm | | UPDD 15 mm, where size exists |
| Screen edges | clamp to the display; edge stretch with a 2% margin as a later option | | UPDD `edge_adjust_margin` |
| Pointer return | on: 500 ms after the last lift, put the pointer back where the mouse or trackpad left it, unless that was on the touch display | | UPDD anchor mouse (off by default there) with its 500 ms; kashmeister has it on |
| Several touch screens | only the screen whose touch started first drives gestures | | UPDD interlock |
| Calibration | none by default (descriptor range mapped to the full display); optional 4 points at a 10% margin with a 10 s timeout | | UPDD defaults |

### 11.4 Device profiles

One data file (JSON or TOML) checked into the repository, plus a user override file. A profile is only needed when a device does not behave from its descriptor alone. Suggested fields, with our own names:

| Field | Purpose | UPDD concept it mirrors |
|---|---|---|
| `match`: vendor ID, product IDs as single values, ranges or lists; optional product-name substring; optional descriptor checksum | Select the profile | `controller_matching`, the override CRC |
| `name`, `sold_as` | Human-readable, for the UI and bug reports | `known_devices` |
| `init`: ordered steps such as "set Device Mode to 2", "set Contact Count Maximum to N", "write feature report R with bytes ..."; and "never read a feature report first" | Wake multi-touch mode | `disable_set_device_mode`, `usb.macro.*` |
| `descriptor_override` with a selection rule | For devices that lie | `hid.report_descriptor.*` |
| `layout`: a manual report layout | Non-standard packets | `hid.N.*` |
| `native_handling`: seize, tap-filter or leave | How to stop macOS acting on it | the codeless extension |
| `flags`: swap or flip axes, ignore tip switch, synthesise missing lifts, restart after wake, treat the mouse interface as touch | Quirks | the flags in section 8 |
| `defaults`: any threshold override | Per-model tuning | per-controller setting defaults |

Per-unit state lives in user preferences, keyed by vendor ID, product ID, serial number if present, otherwise USB location: the bound display (by the display's vendor, model and serial from EDID, with a name-substring fallback), the calibration, and user-changed settings.

Binding flow: if the profile names a display that is connected, bind silently (UPDD's `monitor_bind.display_name`). If there is exactly one external display, bind to it. Otherwise ask the user to touch the screen they want (UPDD's Identify).

The first profile is this one: vendor 0457, product 0819; init: set Device Mode to multi-input; do not read a feature report first (the Touch-Up fork says this silicon can stall on a GET, and the Linux kernel carries no-GET quirks for other SiS product IDs; I did not confirm one for 0819); native handling: seize.

### 11.5 Verifying without touching the screen

UPDD's model is `TBApiInjectTouch`. For mac-touch:

1. **Capture format.** A text file holding the device IDs, the descriptor bytes, then timestamped raw reports. `mac-touch --capture` writes one from the real screen.
2. **Replay.** `mac-touch --replay file` feeds a capture through the same pipeline at recorded speed, into either the real event sink or a recording sink.
3. **Synthetic source.** A script language (tap at x,y; drag from a to b over t; two-finger scroll; pinch) that generates raw reports in a given descriptor's layout. Section 2 gives everything needed to generate this panel's report 16.
4. **Unit tests** on the pure modules, with captures as fixtures.
5. **A test window app** ("touch lab") that displays and logs every event it receives (mouse with click count, scroll with both phases, magnify with phase), plus the live contacts. An automated run is then: synthetic source → pipeline → real CGEvents → touch lab's log → assert. That exercises macOS's handling of the posted events with nobody at the screen.

A person is needed only for three things: the multi-touch test and first captures (about two minutes, once), judging how it feels, and granting permissions.

## 12. What can be reused from the installed files, and on what terms

| Item | Reuse? | Licensing note |
|---|---|---|
| The list of 1,692 devices | **No, not the list.** Use the idea of a device table and its matching grammar. | Individual facts (this VID/PID is in that monitor) are not copyrightable, but the collection is Touch-Base's database, and they are a UK company, where database right covers extracting a substantial part. Build our list from our own tests, user reports and public sources. |
| The 13 model names for 0457:0819 | Yes, as facts in our own words | Also stated publicly by the Touch-Up fork's README (MIT) |
| Setting names and help text | **No.** Reuse the concepts and numbers; write our own names and wording. | Touch-Base's copyrighted text. Default values (600 ms, 10 px and so on) are facts and are also on their public site. |
| The preset files | **No files.** Re-express the mappings as our own rules (sections 4 and 11.2). | Proprietary files in a proprietary format. Which gesture maps to which action is behaviour, which the brief says to copy. |
| The 12 override report descriptors | **No.** Capture descriptors from devices ourselves. | The bytes come from device makers' firmware; the curated collection is Touch-Base's. openMacTouch shows a cleaner source: public Linux recordings, with a notice file. |
| API headers | **No code or identifiers.** The event model (gesture type, phase, finger count, zoom, rotation, velocity) is a design idea. | "(c) 2019 Touch-Base" |
| The user guide | Ideas for the flow (identify by touching, calibrate) | ViewSonic's copyright |
| Icons, sounds, wording of dialogs | No | Assets |
| Code from the eight MIT projects | Yes, with their copyright and licence notice kept | MIT |
| Linux `hid-multitouch` and `hid-quirks` | Read for behaviour and device facts only | GPL-2.0 |
| The HID Usage Tables and Microsoft's Windows touchscreen HID requirements | Yes | Public specifications |
| Apple's undocumented event fields | The numbers, yes | Facts. They are not a stable interface; keep them in one file with a fallback. |

A suitable licence for mac-touch itself is MIT or Apache-2.0, so that MIT-licensed snippets can be included. That choice can wait until the code is published.

## 13. Risks, unknowns, and the first spikes

| # | Unknown | Why it matters | How to settle it |
|---|---|---|---|
| 1 | Does this panel send multi-touch reports (ID 16) on macOS, before or after Device Mode is written? | If it stays on the mouse report, only one-finger gestures are possible | Spike: open the device, log raw reports for one finger and two fingers, write Device Mode = 2, log again. Needs a person to touch the screen for about two minutes. |
| 2 | Does a seize open succeed from a normal user process on macOS 26.4, and does it stop the native tap-to-click? | It is the whole plan for not fighting macOS | Same spike: open with seize and check that a touch no longer moves the pointer. Fallback: event tap filter. |
| 3 | Do the magnify fields still work on 26.4, and on macOS 27? | Pinch zoom | Post a began/changed/ended sequence at a touch-lab window and at Safari; no finger needed |
| 4 | Will the UPDD system extension or daemon interfere? | The extension is active and matches vendor 0457 on interfaces 0 to 3. Today Apple's driver wins. After a replug or reboot it might not, and then the HID interface would disappear from IOHIDManager. | If the device stops appearing as a HID device, or opens fail, remove vTouch with its own uninstaller (Utilities → UPDD Uninstall, admin password, possibly a reboot). Everything worth keeping from it is in this report. |
| 5 | The exact bytes of the Device Mode write | The Touch-Up fork sends two payload bytes (mode 2, identifier 1) to feature report 7. Whether the buffer must start with the report ID differs between HID APIs. | Prefer setting the element value so IOKit builds the report; otherwise try both forms and read back |
| 6 | Does the panel resume after sleep? | UPDD has two settings for panels that go silent after wake | Test sleep and wake; re-run the init steps on wake |
| 7 | Report rate and jitter of this panel | Tunes the thresholds in 11.3 | Measure from the first capture |
| 8 | TCC grants on rebuilt binaries | Permissions reset on each unsigned rebuild | Sign development builds with a stable identity from the start |

## 14. Decision inventory for the captain

One genuine open decision. Everything else in this report is a recommendation the build can simply follow.

**Should we still build our own, now that free open-source drivers exist?**

- **A. Build mac-touch ourselves (recommended).** Our own structure, built for extension and hands-free testing from day one, reusing ideas and, where useful, MIT-licensed code from the eight projects. Cost: the full build, on the order of a few thousand lines of Swift (the closest comparable project is about 3,900), plus the two-minute finger test.
- **B. Fork one of the MIT projects** (kashmeister/mactouch or Touch-Up are the candidates) and extend it. Cost: less work to first use, but we inherit a young, single-author codebase and its structure. Touch-Up's is Objective-C; neither was designed around replayable tests.
- **C. Install one as it is** (the Touch-Up fork that names this controller, or Touch-Up itself, which has notarised builds). Cost: about 15 minutes and no build. It means granting Accessibility and Input Monitoring to someone else's app, and having no control over where it goes. It could also serve as a quick hardware check before option A.

Why A: the captain asked for something extensible, open-sourceable and verifiable without touching the screen. None of the existing projects combines all three, they are all MIT so nothing is lost by building, and v1 is small.

Not decisions, but things the build will need from the captain: about two minutes of touching the screen for the first capture; approving Accessibility and Input Monitoring for the app; and an admin password if vTouch has to be removed.

## 15. Sources

**Installed files (read only):** `/Library/Application Support/UPDD/bootstrap/dbms/updd/020_settings.sqlite` and `010_always_ddl.sqlite`; `.../commander presets/touch/` (16 preset files); `.../api/upddapi.h`, `TBTouchGestureConstants.h`, `gestures_event.inl`; `/Library/LaunchDaemons/com.touch-base.updd.plist`; `/Library/LaunchAgents/com.touch-base.updddaemon.plist` and `com.touch-base.upddcommander.plist`; `/Applications/Utilities/UPDD System Extension.app` (Info.plist and entitlements of the embedded extension); the vTouch user guide (rev 1c, 2023-06-19).

**Touch-Base public documentation:**

- Commander settings: https://support.touch-base.com/Documentation/50653/Commander-settings
- Commander overview: https://support.touch-base.com/Documentation/50592/Commander
- macOS system configuration: https://support.touch-base.com/Documentation/50355/MacOS
- System extension: https://support.touch-base.com/Documentation/50751/
- Newer documentation site, index at https://docs.touch-base.com/llms.txt. Pages used: Commander → Configuration → Gestures; Settings → Gestures and Global; Usage Considerations; Incidentals; OS Differences; Troubleshooting → Permissions Issues, Touch Issues on macOS, Unable to Move Windows; Features → Smart Magnifier, Edge Acceleration, Right Click Processing, Double Click Issues, Desktop Rotation, Touch Priority, Data Manipulation; Multi-monitor support; Calibration; Support → Known Hardware Issues; Technical → Driver and Device Functions.

**Apple (macOS 26.4 SDK headers on this Mac, under `/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk/System/Library/Frameworks/`):** `CoreGraphics.framework/Headers/CGEventTypes.h` (lines 53 to 75, 148, 237, 242, 374), `CGEvent.h` (lines 107, 353, 399 to 408), `IOKit.framework/Headers/hid/IOHIDKeys.h` (lines 230 to 244), `IOKit.framework/Headers/hidsystem/IOHIDLib.h` (lines 147 to 213), `AppKit.framework/Headers/NSEvent.h` (lines 49 to 60, 216 to 222). Entitlement reference: https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.hid.virtual.device

**Open-source projects:** https://github.com/shueber/Touch-Up, https://github.com/idkhanhvo272/Touch-Up, https://github.com/jinghuichen/touchMyMac, https://github.com/marinimauricio/MacTouchCentral, https://github.com/kashmeister/mactouch, https://github.com/frank890417/openMacTouch, https://github.com/fpt-duongtx/touchrelay, https://github.com/lukasbaxter/mactouch, https://github.com/noah-nuebling/mac-mouse-fix (licence only), https://github.com/joshuarli/iss (README claim about macOS 27 only), https://github.com/pqrs-org/Karabiner-DriverKit-VirtualHIDDevice (entitlement notes only).

**Confidence notes.** Read directly: everything in sections 2 to 8, the SDK header facts in section 9, and the code references in sections 9 and 10. Reported by others and not run by me: that the posting techniques work on macOS 26, the macOS 27 changes to Space swipes, the Device Mode behaviour of this controller, and the DriverKit entitlement waiting times.
