# Touch investigation handoff

This is a snapshot of ongoing work. The SiS 0457:0819 panel reports held or missing contacts and sometimes reveals motion only on lift. The recognizer has to work across applications without application-specific code. Automated replay is useful, but it cannot prove the feel or reliability of physical gestures.

## Current findings and open issues

- **Stuck overscroll:** A physical two-finger scroll left a persistent blank band above a job list. The band was still present when the app was reopened. A synthetic upward flick cleared it; repeated fast and slow edge replays did not recreate it. An event-tap capture of a replay showed a scroll end (phase 4). This does not rule out missing or late end events in physical input, interruption, or a target-specific response. Capture the real sequence before deciding on a fix.
- **Mouse movement during coast:** The physical report is that the pointer locks or snaps while scrolling. A real-hardware capture with a physical mouse moved through several coasts does not show it. The mouse sent 1,284 reports while scroll events were being posted, and the pointer travelled 28,588 px. Of 586 scroll events posted while the mouse was in motion, 576 carried the pointer's latest position. The other 10 carried a position read just before a mouse report took effect, 2.5 to 43 px behind, and after each of them the next mouse report continued from the mouse's own position. So a wheel event's location does not hold a hardware pointer, although it does change the position `CGEvent(source: nil)` reports, which is why a test that warps the pointer sees a jump. Posted events reached a session event tap in 0.35 ms (median) and under 1 ms (99th percentile).
- **Coast routing:** Finger-phase wheel events go to the window under each event. Momentum-phase events stay with the window the scroll ran in: a pointer warped to the menu bar 0.45 s after the lift still left a Helium page with all 573 px of a simulated coast. Warped there 0.1 s after the lift, while the coast was still in the finger phase, the page got 267 px and never saw the scroll end. The poster now ends the finger phase where it ran as soon as the pointer has moved after the lift, and the page gets all 573 px. Not measured: a physical mouse on a build with this change, and pointer return with two displays. Pointer return fires 0.5 s after the lift, after the 0.3 s handover, so the coast should stay with its window.
- **Pinch:** Labelled hardware-report replay recognizes 7 of 9 sessions versus 5 of 9 before the latest pinch changes. The two remaining sessions have a contact frozen even at lift; their reports can be indistinguishable from a swipe. Some recognized pinches scroll before opposing evidence appears. Synthetic Helium replay zoomed from 1 to 1.675 and back to 1; replay of two recovered recorded pinches reached 2.02 and returned to 1. Physical reliability remains open. Pinch posting uses undocumented Quartz fields.
- **Speed and coast:** On matched-distance synthetic input, an earlier recognizer moved a separate AppKit scroll view 375/545 pt (slow/flick), a Helium page 382/558 px and xterm.js 30/41 lines. The subsequent output moved 515/1,434 pt, 312/749 px and 25/55 lines respectively. Display arrangements differed across browser runs, so compare slow and flick within each run. A later Helium replay on the current branch moved 350/802 px. Physical short nudges can still feel too fast in either direction; a cap based on observed travel was added, with simulation measuring 21.6 pt direct plus 48.9 pt coast instead of 72.3 pt, while a long flick's simulated coast stayed 944.4 pt. Feel and physical motion require validation.

- **Coast delivery:** A simulated flick (114 px under the fingers, 459 px of coast) was replayed into a Helium page and into a plain AppKit scroll view. With the whole coast in the finger phase both moved 573 px, and Helium held its top-edge overscroll stretch for the 1.5 to 2.2 s of the coast. With a trackpad's sequence (ended at the lift, then momentum phases) Helium released the stretch within 0.5 s and still moved 573 px, but the AppKit view moved 145 to 210 px. It moved the same distance when no momentum events were sent at all, so it ignores their deltas and coasts by itself from the speed at which the finger phase ended. Coast events carrying both a finger phase and a momentum phase moved the AppKit view 804 px. Keeping the first 0.3 s of the coast in the finger phase gives Helium 573 px with the stretch gone about 0.3 s after the lift, and the AppKit view 393 px; six recorded fast flicks of 1,351 to 3,294 px moved the AppKit view 72 to 74% as far. Without a may-begin and cancelled pair after the end, a touch 0.15 s into a coast left the AppKit view drifting 107 px; with the pair it stopped where the posted deltas stopped. `Scripts/measure-helium.mjs native` repeats the AppKit measurements.
- **Selection and clicks:** In a synthetic two-finger scroll starting over selectable text in Helium, selection length and click count were zero. Recorded swipe tests also guard against clicks and unwanted zoom. This is not a substitute for a physical retest over links and text.
- **Context menu:** A stationary long press opens a context menu in replay. A synthetic frozen two-finger tap at rest opens it too; ambiguous frozen pairs during or within 0.5 seconds of scrolling are suppressed. The guided physical two-finger-tap recordings were not recognized; investigate their timing and contact reports. A completely frozen swipe at rest is indistinguishable from the selected tap behavior and may produce a context menu.
- **Interrupted scroll and missing lift:** Repeated empty reports no longer keep a released scroll or pinch open; tests exercise closure and interruption. Consecutive real swipes and device reconnect still need hands-on checks.

## Build and permissions

From the repository root, run `swift test`, then `Scripts/build-app.sh`. The default signature is ad hoc. For a stable development identity run `MAC_TOUCH_SIGN_IDENTITY='Apple Development: NAME (TEAMID)' Scripts/build-app.sh`; select an installed identity from `security find-identity -v -p codesigning`. Open `.build/MacTouch.app`. Grant the app in **System Settings → Privacy & Security → Accessibility** and **Input Monitoring**. If a certificate changes, remove the old entries and add the newly signed app again; a visible old grant may still refer to the expired signing requirement. Relaunch after changing permissions. The app automatically enables the device when permissions and the panel are available.

## Reproduce and capture

Captures contain device reports, touch locations and pointer positions. Use a new destination each time; do not commit raw captures without reviewing them. Quit the normal app before the recording commands; start it again when done.

```sh
# Pure unit and deterministic panel simulation
swift test
swift run panel-simulator --split dev
swift run panel-simulator --split test
swift run panel-simulator --prove-motion-ambiguity

# Generate a replayable synthetic HID path. Supported scenarios include slow,
# flick, reverse, pinch, pinch-in, two-tap and long-press.
swift run panel-simulator --emit /tmp/touch-flick.json --scenario flick --target-x 300 --target-y 290
open -W -n .build/MacTouch.app --args --replay-touch /tmp/touch-flick.json --trace /tmp/touch-flick-events.jsonl

# Raw device recording and offline gesture replay; requires the SiS panel.
Scripts/record-session.sh /tmp/touch-session.jsonl --multitouch
swift run touch-replay /tmp/touch-session.jsonl

# Capture physical HID, gesture transitions, posted events and observed events.
open -W -n .build/MacTouch.app --args --diagnose-touch /tmp/touch-diagnostic.jsonl
# Or capture until the recording app is quit immediately after reproduction:
open -n .build/MacTouch.app --args --diagnose-touch-until-quit /tmp/touch-live.jsonl
osascript -e 'tell application id "org.mactouch.app" to quit'

# Guided, labelled physical capture, following on-screen prompts:
open -W -n .build/MacTouch.app --args --guided-touch /tmp/touch-guided.jsonl
```

Replay targets are screen coordinates; use a disposable test window. A replay JSON can additionally contain `targetPID`; when set, replay aborts if Accessibility hit-testing does not identify that process at the target. The `--trace` log includes posted event type, location, cursor location and scroll phases, plus a listen-only event tap. Replay feeds the HID decoder, recognizer and event poster, but does not simulate all aspects of physical delivery, mouse movement, or the live app's pointer-return logic.

### Re-record the trackpad ground truth

Quit mac-touch, open a new event output file and use **only the built-in trackpad**, not the touch panel or another mouse:

```sh
open -W -n .build/MacTouch.app --args --record-trackpad /tmp/trackpad-only.jsonl
```

During the 20 seconds perform slow two-finger scrolls, fast flicks and pinch gestures. The earlier clean capture contained 598 scroll-wheel events, 1,471 type-29 gesture events and 124 type-30 magnify events. Scroll phases were commonly began → changed → ended followed by momentum began → changed → ended, at a median 16.67 ms between nearby scroll events. It is an event stream, not a recording of finger paths, so it cannot establish matched-distance finger speed or identify which system component generated momentum. The capture is not included in the repository.

## Fixtures and next steps

`Tests/MacTouchCoreTests/Fixtures/` contains `sis-descriptor.bin`, `sis-captured-tap.jsonl`, `sis-raw-reports.json`, `sis-raw-retest.json`, `sis-real-scroll.json`, and labelled `guided-{slow,fast}-{up,down}.json`, `guided-pinch-{in,out}.json`, `guided-long-press.json` and `guided-two-finger-tap.json`. The panel simulator also has its own descriptor fixture. Tests replay those inputs and exercise lift, cancellation, pinch, context-menu and flick behavior.

On the next machine, first capture a physical slow drag and fast flick past the top edge where the persistent band occurs, then flick a sidebar and move a physical mouse while it coasts; separately capture at-rest two-finger taps and pinch in both directions. Compare raw contact and lift reports, gesture transitions, posted scroll phases and locations, and observed mouse events on the same clock. Record which symptom occurred, minimize the relevant HID reports into privacy-reviewed fixtures, and add a regression test before changing behavior. Check pointer return at 0.5 seconds after lift and verify that the event closing a scroll reaches the intended target. Validate changes in a separate AppKit scroll view, a Chromium page over clickable text, and an xterm.js or Electron scroll area; measure slow and fast same-distance gestures in both directions. Retest physical feel and both kinds of context menu. Do not loosen native mouse filtering while fingers are down without evidence.
