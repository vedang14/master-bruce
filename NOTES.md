# Notes for developers

How it works, what was decided and why, and what bites. Update this when you decide something.

## The parts
- `Sources/AlfredCore`: everything that can be checked without a Mac in front of you: gaze, gestures, language, pages, safety.
- `Sources/Alfred`: the app: camera, microphone, windows, Accessibility, the pill.
- `Sources/alfred-checks`: the checks, a plain program, because Command Line Tools have no XCTest.
- `Voice`: how the recorded replies are made (`lines.py`), chosen (`check.py`) and how the voice model is pinned (`pin.py`).

## Eyes
Camera frame → Apple Vision face pose and eye landmarks (11 numbers) → logistic regression trained on your calibration → smoothing and dwell → pointer.
- **It picks the screen, not the point on it.** A webcam is several degrees off: enough for a monitor, not for a button.
- Logistic regression, not nearest centre: a very wide screen beside a narrow one puts the middle between their centres inside the wide one.
- Calibration runs twice with other dots. Accuracy is trained on one pass and tested on the other.
- Going back to the screen you just left needs more certainty. That removes most flicker at a shared edge.
- A click is a label: you look where you click. Clicks that contradict the calibration are dropped.
- With one screen there is nothing to choose, so there is no calibration.

## Hands
- Swipes go by speed, not distance. The hand's way back is ignored.
- A single pinch cannot be a gesture: people open their fingers just before pinching.
- `HandTracker` follows one hand. Things on a wall can look like one: small, low or motionless "hands" do not count.
- At the face a gesture must be made more clearly. Blocking everything there breaks real ones.
- A slide is sent once and then checked. macOS reports it only when it ends, so trying again would go two desktops over.
- **Never count on 30 pictures a second.** In dim light webcams send 20 or 15 to let in more light, and many ignore a request for 30 (`Camera.hurry`). Swipes fill in the lost pictures (`HandFrame.between`); pinches go by real pictures only, or false ones appear. `alfred-checks effort` replays recordings at 30, 20 and 15. The log says what the camera sent and what was lost.
- A hand swinging back after a swipe often goes past its start. It counts as a swipe only if it goes well past or pauses first. One swing back taken for a swipe turns the next real one into "the way back", and so on.
- The face is checked on a queue of its own, and less often while a hand moves.
- Test gestures in sequences, never one at a time, and never tune on a single recording.

## Language
Order: the answer to what it asked → numbers shown → `VoiceCommand.desk` (whole sentences only) → questions about the page → page and form rules → the app's menu items by exact name → Apple's on-device model.
- **Rules first, the model last.** The model takes talk for commands and does not hear "don't". `Doubt.swift` stops it: negated, hedged and postponed sentences do nothing, and it may close a window only when you plainly said so.
- It gets eager with every action added, so new actions become rules, not choices for the model.
- Names must be words you said, and text you did not say is never typed.
- Rules are for sentences up to 240 characters. Some patterns take seconds on longer ones.
- "Again" never closes, quits, types or deletes, and forgets after a minute.
- How long a pause ends a request depends on the request (`VoiceCommand.patience`).

## Pages
Accessibility tree → `PageNode` → lists and tables (`Listing`, `PageView`) → exact code compares and counts. Free wording goes to Apple's model, which must quote the page (`PageView.quoted`, `backed`).
- Whatever comes from a page can be hostile: any length, digits of any script, any number. No forced unwraps; `Int(sane:)`; text is cut in `Page.walk`.
- Prices in different currencies are not compared.

## Safety
- `Picker.care` is the one rule for pressing, and `Page.press` applies it whoever asks. A yes belongs to one label on one element for 45 seconds.
- Return is a press too: on a focused button, in a chat, in a terminal.
- While dozing and without its name, only `isHarmless` commands count.
- An action reports what the window did, never only that it was sent.

## Voice out
Recorded replies start at once. New sentences come from PocketTTS in a helper process (`Alfred --speak`), as a fault in Core ML must not take the app along; it gives back its memory after five idle minutes. A sentence that does not begin within 8 seconds is only shown. The voice was made by computer. **Do not imitate a real person.**

To change replies: edit `Voice/lines.py`, `python3 Voice/lines.py CLIPS`, then with the tools build `Alfred --voice CLIPS 1`, then `Voice/check.py CLIPS --install Resources/Replies`.

## What bites
- Shortcuts are sent as key positions. `Windows.press` takes American ones and finds the right key on yours (`Keyboard`).
- Browsers describe a page only after an assistive app asked. The first time takes 1 to 3 seconds.
- Do not scroll to something before pressing it: Chrome then drops the press. In Chrome, `AXUIElementsForSearchPredicate` returns dead elements: walk the tree.
- The focus arrives a moment after a press. Typing before that overwrites the previous field.
- Chrome in full screen is two windows, a toolbar strip over the page. `Windows.content(on:)` gives the page.
- Screen sleep and lock are two things. A nudge of the mouse wakes the screens of a locked Mac.
- The first speech after a new build takes long, up to a minute, while macOS prepares the model.
- Some things have no public interface and are looked up at run time or may change: `Spaces` (which desktop), `SACLockScreenImmediate`, `_AXUIElementGetWindow`. So this cannot go into the App Store.
- The camera picture is not mirrored: your hand going to your right makes x smaller.

## Tools
`./build.sh tools` makes a separate app that can be driven from the command line, for example `open -n "build/Master Bruce Tools.app" --args --test windows OUTPUT`. The comments in `Tools.swift` list the rest. Use a separate browser profile, never windows someone is working in.

## Not done yet
- Tried on more than one person; other languages; Intel Macs.
- Drag and drop, selecting text by voice.
- A signed and notarised release.
