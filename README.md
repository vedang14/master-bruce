# Master Bruce

**Put the mouse down.** Look at a screen and your pointer is there. Flick your fingers to change desktops. Ask Alfred for the rest.

Master Bruce is a free, open-source Mac app. Alfred is the butler inside it. The camera picture and the sound of your voice never leave your Mac.

> **Early software.** It has been tuned on one person's face, hands and voice, so expect mistakes.

## Set it up
**You need** an Apple silicon Mac with a camera and macOS 26. Two or more screens let the pointer follow your eyes; gestures and voice work with one.

**1. Get Apple's build tools** (skip this if you have them)
```sh
xcode-select --install
```
**2. Download, build and open**
```sh
git clone https://github.com/vedang14/master-bruce.git
cd master-bruce
./build.sh && open "build/Master Bruce.app"
```
The build takes a few minutes. The app then lives in your menu bar.

**3. Say yes to three permissions**

| Permission | Why |
|---|---|
| Camera | to see where you look and what your hand does |
| Accessibility | to work windows and pages for you |
| Microphone | to hear you, only while you talk to Alfred or have listening turned on |

**4. Follow the dot** if you have several screens: about 30 seconds for each. Then practise the gestures.

**Try this first:** hold `⌃⌥V` (Control + Option + V) and say *"show numbers"*. Let go, then do it again and say a number to click it.

## What you can do

### Look
Look at another screen and the pointer goes there. `⌃⌥G` pauses it.

### Gesture
| Do this | It does this |
|---|---|
| Two fingers out, quick flick sideways | next desktop |
| Pinch thumb and index finger twice | minimise the window |
| Fingertips together, then open wide | full screen |
| Point up, hold briefly, raise your hand | bring the window back |

`⌃⌥Z` undoes the last one. **Practice Gestures…** in the menu lets you try them safely.

### Speak
Hold `⌃⌥V` and talk. Or press `⌃⌥L` to keep Alfred listening, or turn on **Listen for "Alfred, …"** in the menu and use no keys at all.

| For | Say |
|---|---|
| Windows and the Mac | "close this window", "side by side", "volume to 40", "turn off the screen" |
| Anything you can click | "show numbers", then "14"; "click Subscribe"; "type hello" |
| The page in front of you | "which of these is the cheapest?", "summarise this article" |
| Forms | "from Dubai to Mumbai on the fifth, two adults" |
| Videos and searches | "play Despacito", "search for lofi music on YouTube" |
| Questions and notes | "who won the last Formula 1 title?", "write a note saying …" |

Voice is in English. General questions need [Claude Code](https://claude.com/claude-code), installed and signed in. Free wording works best with Apple Intelligence turned on.

## If something does not work
- **Gestures are missed:** put more light on your hand and hold it at chest height, in view of the camera.
- **Nothing happens at all:** check that Master Bruce is allowed under System Settings → Privacy & Security → Accessibility.
- **It asks for permissions after every build:** macOS sees each build as a new app. The top of `build.sh` says how to avoid that.
- **Alfred's voice is missing at first:** the voice downloads once, about 480 MB.
- **An older macOS:** the app runs on macOS 14 for eyes and gestures, and on 15 for spoken answers too, but building it needs 26.

## Private and careful
- **No account, no analytics, no server of ours.** Pictures and sound are never saved. The text of general questions, searches and things to play does go online; [PRIVACY.md](PRIVACY.md) lists all of it.
- **It does not press buttons it recognises as costing money**, and it asks before it sends or deletes.
- **It does not fill in passwords, codes or cards.**
- **Do not rely on it as a safeguard.** It judges a button by its words and can be fooled. Anyone it can hear can give it commands while it listens.

Found a security problem? Please report it privately: [SECURITY.md](SECURITY.md).

## Build on it
Fork it, change it, send it back. [NOTES.md](NOTES.md) explains how it works and why, and [CONTRIBUTING.md](CONTRIBUTING.md) how to help. `./build.sh` runs every check and keeps the old app if one fails.

- `.build/release/alfred-checks forms`: only language, dates, pages and safety
- `.build/release/alfred-checks ask Checks/pages/flights.json "which is the cheapest?"`: ask about a page
- `.build/release/alfred-checks eval`: how good your own calibration is

## Licence
[MIT](LICENSE). The voice and the libraries have their own: [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). Not connected with Apple, Anthropic, or the owners of any character of a similar name.
