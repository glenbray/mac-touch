# Touch investigation handoff

This is a snapshot of ongoing work. The SiS 0457:0819 panel reports held or missing contacts and sometimes reveals motion only on lift. The recognizer has to work across applications without application-specific code. Automated replay is useful, but it cannot prove the feel or reliability of physical gestures.

## Current findings and open issues

The numbers below come from replays into a disposable Helium window and a plain AppKit scroll view through `Scripts/measure-helium.mjs`, on one PM1561P display. No finger touched the panel for them, so feel and physical reliability are still unproven.

- **Stuck overscroll:** A physical two-finger scroll left a persistent blank band above a job list in an Electron app. Replay never recreated a band that stays. It did show how a page can be left stretched: Chromium holds its top-edge stretch until the finger phase of the scroll ends, the whole coast used to run in the finger phase, and a finger-phase end posted after the pointer had moved went to another window. The finger phase now ends 0.3 s after the lift, in the window it ran in, and every scroll closes with a may-begin and cancelled pair. On a Helium page already at the top, a swipe past the top shows a band of at most 14 px, a reversal 11 px and two swipes 0.3 s apart 25 px. Each band is 0 px when the replay ends, and each replay ends on the cancelled phase. Not retested: real fingers, and the Electron job list.
- **Mouse movement during coast:** The physical report is that the pointer locks or snaps while scrolling. A real-hardware capture with a physical mouse moved through several coasts does not show it. The mouse sent 1,284 reports while scroll events were being posted, and the pointer travelled 28,588 px. Of 586 scroll events posted while the mouse was in motion, 576 carried the pointer's latest position. The other 10 carried a position read just before a mouse report took effect, 2.5 to 43 px behind, and after each of them the next mouse report continued from the mouse's own position. So a wheel event's location does not hold a hardware pointer, although it does change the position `CGEvent(source: nil)` reports, which is why a test that warps the pointer sees a jump. Posted events reached a session event tap in 0.35 ms (median) and under 1 ms (99th percentile).
- **Coast routing:** Finger-phase wheel events go to the window under each event. Momentum-phase events stay with the window, and in Chromium the scroller, that the scroll ran in. Before the fix, a pointer warped to the menu bar 0.1 s after the lift, while the coast was still in the finger phase, left a Helium page with 267 of 573 px and no scroll end. The poster now ends the finger phase as soon as the pointer has moved after the lift, and posts that end and the momentum begin at the last wheel event's location. Measured with a second process warping the pointer: sweeping 1 px per millisecond near the fingers, and taken to the menu bar about 0.1, 0.25 and 0.45 s after the lift, the page gets all 573 px each time. A flick on a sidebar scroller inside the page moves the sidebar 573 px and the page 0 px in the same cases with the pointer taken onto the page's text, where the momentum events are then posted. A wheel event takes the reported pointer to its location. A sweeping pointer is taken back 2 to 12 px once, at the handover. A pointer that sat still and was warped away 0.13 s after the lift returns to the scroll's location at the handover and stays there, because nothing moves it again. A hardware mouse cannot jump like that, and in the capture above each mouse report continued from the mouse's own position, so on a real mouse the expected effect is one frame of travel, undone by its next report. Not measured: a physical mouse on a build with this change, and pointer return with two displays. Pointer return applies only when the pointer started on another display. It fires 0.5 s after the lift, after the 0.3 s handover, so the coast should stay with its window.
- **Pinch:** Recorded spreads (`guided-pinch-out`) zoom a Helium page in 4 of 5 gestures, to 2.82, 2.42, 2.01 and 1.6x. In the fifth the panel reported one finger that never moved, and the page scrolled 610 px with no zoom. From 3x, recorded squeezes return the page to 1x (`guided-pinch-in` #2, `capture-squeezes` #0 and #1), 1.1x (`guided-pinch-in` #3) and 1.08x (`capture-still-thumb-squeeze`). `guided-pinch-in` #0 and #1 could not be played on screen because a system dialog sat at their recorded position; in the engine test they reach 0.27 and 0.17 of the starting scale with no scroll. A simulated spread zooms 1 to 1.6x and a simulated squeeze 3x to 1x. A pinch the panel reports as one moving contact beside a frozen one can be indistinguishable from a swipe; `panel-simulator --prove-motion-ambiguity` shows why. Not proven: live spreads on the panel. Pinch posting uses undocumented Quartz fields.
- **Speed and coast:** A coast is capped by the travel the panel showed. It runs at most 2 to 8 times as far as the fingers moved; the ratio rises with the swipe's length and reaches 8 at 60 mm. Fingers that rested 0.15 s before the lift leave no coast. Drags after a zoom-in pinch leave no coast either; zoom is estimated from touchscreen pinches only and lapses 60 s after the last one (`capture-zoomed-drags` replays a hardware recording). Simulated swipes moved a Helium page 70 px for a nudge (22 px under the fingers plus 48 px of coast), 425 px for a slow swipe (216 + 209), 966 px for a medium swipe (216 + 750) and 573 px for a flick (114 px seen by the panel plus 459). The simulated flick scrolls less than the medium swipe because the panel model hides half of its travel. Two flicks 0.3 s apart moved 912 px. Recorded fast flicks of 260 to 370 px under the fingers posted 2,183 to 3,294 px. Helium matched the offline engine (`touch-replay --trace`) within 1 px on every row. Not proven: feel, and a matched-distance comparison against a trackpad.

- **Coast delivery:** A simulated flick (114 px under the fingers, 459 px of coast) was replayed into a Helium page and into a plain AppKit scroll view. With the whole coast in the finger phase both moved 573 px, and Helium held its top-edge overscroll stretch for the 1.5 to 2.2 s of the coast. With a trackpad's sequence (ended at the lift, then momentum phases) Helium released the stretch within 0.5 s and still moved 573 px, but the AppKit view moved 145 to 210 px. It moved the same distance when no momentum events were sent at all, so it ignores their deltas and coasts by itself from the speed at which the finger phase ended. Coast events carrying both a finger phase and a momentum phase moved the AppKit view 804 px. Keeping the first 0.3 s of the coast in the finger phase gives Helium 573 px with the stretch gone about 0.3 s after the lift, and the AppKit view 393 px; six recorded fast flicks of 1,351 to 3,294 px moved the AppKit view 72 to 74% as far. Without a may-begin and cancelled pair after the end, a touch 0.15 s into a coast left the AppKit view drifting 107 px; with the pair it stopped where the posted deltas stopped. `Scripts/measure-helium.mjs native` repeats the AppKit measurements. These comparisons predate the replay timing fix below. On-time replay moves the AppKit view 386 or 387 of 573 px for the simulated flick, 50 of 70 for a nudge, 337 of 425 for a slow swipe and 688 of 965 for a medium one. Recorded fast flicks move it 72 to 76% of what was posted. A touch 0.15 s into a coast stops both targets after 185 px.
- **Selection and clicks:** Simulated two-finger scrolls starting over selectable text in Helium (nudge, slow, medium, flick, and a reversal at the top) selected nothing, clicked nothing and opened no menu. A recorded swipe whose second finger was reported late scrolled 744 px with nothing selected. A one-finger hold and drag selected 416 characters with no menu. Not retested with real fingers over links.
- **Context menu:** A stationary long press opens a context menu, in simulation and in 3 of 3 recorded long presses. A simulated two-finger tap at rest opens one. Recorded two-finger taps open one in 9 of 10: `capture-two-finger-taps` #0 to #3 and all five of `guided-two-finger-tap`. In `capture-two-finger-taps` #4 a finger slid 6 mm, and it opens none. A pair that lands during or within 0.5 s of scrolling is ignored: pairs 0.3 and 0.9 s into a coast and three recorded frozen pairs after a scroll opened nothing. A completely frozen swipe at rest is indistinguishable from the tap and may open a menu.
- **Replay timing:** Earlier replays did not recognise the recorded taps. `DispatchQueue.main.asyncAfter` ran a report up to a tenth of its delay late, so after the 2 s lead-in the app received reports in 0.1 s bursts, and a 70 to 95 ms tap arrived as a touch of no duration. Replay now uses strict timers and writes `lateMs`, the worst lateness of a report, into its result (usually under 6 ms). Everything in this list was measured after that fix unless it says otherwise.
- **Interrupted scroll and missing lift:** Repeated empty reports no longer keep a released scroll or pinch open; tests exercise closure and interruption. Consecutive real swipes and device reconnect still need hands-on checks.
- **Simulator gate:** `panel-simulator --split dev|test|train` is not part of `swift test`. Two changes had dropped it from 340 to 291 of 340 cases unnoticed: the shipped coast decay (2.002) and the rest rule. The panel model froze a contact in swipes of up to 0.4 s. In 144 recorded two-finger swipes the panel did that only in swipes shorter than 0.24 s, so the model now freezes below 0.25 s. The lowest accepted coast launch speed went from 0.75 to 0.7 of the finger's true speed, because 0.75 was set under a decay the app never shipped. All three splits pass 340 of 340 again. Both changes are to the model and the gate, not the recognizer, and deserve a second look.

## Build and permissions

From the repository root, run `swift test`, then `Scripts/build-app.sh`. The default signature is ad hoc. For a stable development identity run `MAC_TOUCH_SIGN_IDENTITY='Apple Development: NAME (TEAMID)' Scripts/build-app.sh`; select an installed identity from `security find-identity -v -p codesigning`. Open `.build/MacTouch.app`. Grant the app in **System Settings → Privacy & Security → Accessibility** and **Input Monitoring**. If a certificate changes, remove the old entries and add the newly signed app again; a visible old grant may still refer to the expired signing requirement. Relaunch after changing permissions. The app automatically enables the device when permissions and the panel are available.

## Reproduce and capture

Captures contain device reports, touch locations and pointer positions. Use a new destination each time; do not commit raw captures without reviewing them. Quit the normal app before the recording commands; start it again when done.

```sh
# Pure unit and deterministic panel simulation
swift test
swift run panel-simulator --split dev
swift run panel-simulator --split test
swift run panel-simulator --split train
swift run panel-simulator --prove-motion-ambiguity

# Generate a replayable synthetic HID path. Supported scenarios include slow,
# flick, reverse, pinch, pinch-in, two-tap and long-press.
swift run panel-simulator --emit /tmp/touch-flick.json --scenario flick --target-x 300 --target-y 290
open -W -n .build/MacTouch.app --args --replay-touch /tmp/touch-flick.json --trace /tmp/touch-flick-events.jsonl

# Measure replays in a disposable Helium window or a plain AppKit scroll view.
# Needs Node, the built app and the simulator; the script's header lists the options.
node Scripts/measure-helium.mjs replay flick nudge:top two-tap:tap --out /tmp/mac-touch-measure
node Scripts/measure-helium.mjs replay Tests/MacTouchCoreTests/Fixtures/guided-two-finger-tap.json
node Scripts/measure-helium.mjs native flick flick,tap@0.15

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

The measuring script splits a recorded capture at gaps of 0.1 s and replays each gesture alone, at its recorded position, into a fresh engine. A dialog or another window at that position stops the replay with `targetMismatch`. During replays the page keeps its context menu shut and counts the request, because an open menu takes the wheel events of every replay after it.

### Re-record the trackpad ground truth

Quit mac-touch, open a new event output file and use **only the built-in trackpad**, not the touch panel or another mouse:

```sh
open -W -n .build/MacTouch.app --args --record-trackpad /tmp/trackpad-only.jsonl
```

During the 20 seconds perform slow two-finger scrolls, fast flicks and pinch gestures. The earlier clean capture contained 598 scroll-wheel events, 1,471 type-29 gesture events and 124 type-30 magnify events. Scroll phases were commonly began → changed → ended followed by momentum began → changed → ended, at a median 16.67 ms between nearby scroll events. It is an event stream, not a recording of finger paths, so it cannot establish matched-distance finger speed or identify which system component generated momentum. The capture is not included in the repository.

## Fixtures and next steps

`Tests/MacTouchCoreTests/Fixtures/` contains `sis-descriptor.bin`, `sis-captured-tap.jsonl`, `sis-raw-reports.json`, `sis-raw-retest.json`, `sis-real-scroll.json`, and labelled `guided-{slow,fast}-{up,down}.json`, `guided-pinch-{in,out}.json`, `guided-long-press.json` and `guided-two-finger-tap.json`. The `capture-*.json` files are single gestures cut from hardware captures, with positions coarsened: two-finger taps, frozen pairs after a scroll, one-contact flicks, a second finger reported late, a contact that landed again mid-scroll, squeezes, and swipes that slowed or rested before the lift. The panel simulator also has its own descriptor fixture. Tests replay those inputs and exercise lift, cancellation, pinch, context-menu and flick behavior.

What still needs fingers on the panel: a swipe past the top edge in Helium and in the Electron job list; short nudges and fast flicks for feel, in menus and a sidebar; a physical mouse moved while a sidebar coasts; spreads and squeezes; two-finger taps at rest; a two-finger scroll over links. `node Scripts/measure-helium.mjs guided` walks through these in Helium and records each step. If a symptom shows, capture it with `--diagnose-touch-until-quit` and compare raw contact and lift reports, gesture transitions, posted scroll phases and locations, and observed mouse events on the same clock. Cut the relevant HID reports into a privacy-reviewed fixture and add a regression test before changing behavior. Also unmeasured: pointer return with two displays, an xterm.js or Electron scroll area on this build, and a matched-distance comparison against a trackpad. Do not loosen native mouse filtering while fingers are down without evidence.
