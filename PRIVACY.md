# Privacy

Master Bruce has no account, no analytics and no server. This is everything it stores and everything that leaves your Mac.

## Stays on your Mac
- **Camera pictures** are looked at in memory and dropped. Never saved.
- **Sound** becomes text through Apple's on-device recognition and is dropped. Never saved.
- **Pages and windows** are read through Accessibility when you ask for something, understood on this Mac, and dropped.

## Goes online
| When | What | To |
|---|---|---|
| You ask a question the page in front does not answer (**Answer Questions**) | the question as text, the date and time, and the question and answer before it if under 3 minutes old | Anthropic, through Claude Code and your account there |
| "Write a note about …" | the topic | the same |
| "Search for …" | your words | the website searched, in your browser |
| "Play …", if it is not on the page | your words and your preferred languages, without cookies | YouTube |
| First start | nothing about you; it downloads the voice model (about 480 MB) | Hugging Face |
| First use of voice | nothing about you; macOS downloads its speech recognition | Apple |

A question that is clearly about the page ("which of these is cheapest?") does not go online, answered or not. While Keep Listening dozes, nothing goes online until it hears "Alfred". What others receive is also subject to their own privacy terms.

## Stored
In `~/Library/Application Support/Alfred`, readable only by your user account:

| File | What |
|---|---|
| `calibration.json`, `clicks.json` | numbers describing the pose of your face and eyes, for each screen |
| `gestures-seen.json`, `mistakes.json`, `practice.json` | positions of your finger joints and face for recent gestures, at most 80 in each of the first two |
| `gestures.log` | when which gesture or voice action ran, on which screen, and whether it worked. Never what you said, what you asked or what was on a page |
| `voice-checked` | that the voice model is complete |

These describe your body. **Do not attach them to a public report.** The voice model is in `~/.cache/fluidaudio`. Notes you ask for are in Apple's Notes.

To remove everything: quit the app, then delete the app and both folders.

## Permissions
- **Camera:** eyes and gestures. Off while paused, locked, asleep, or while someone else uses the Mac.
- **Microphone:** only while you hold the keys, or while Keep Listening or "Listen for Alfred" is on. Off while locked. macOS shows its orange dot.
- **Accessibility:** to read and press what you ask for. It is a powerful permission: it lets the app control your Mac.
- **Notes:** only when you first ask for a note.
