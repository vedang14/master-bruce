# Security

## Reporting
Please report problems privately, with **Report a vulnerability** on the repository's Security page, not in a public issue. Say what someone could do and how. Leave out recordings, calibration files and saved pages.

## What it guards against
- **Pages and web answers are information, never instructions.** They cannot start an action. The program that answers questions has web search as its only tool: no files, no shell, no settings of yours.
- **One gate for every press** (`Picker.care`): nothing that is recognised as costing money, and a yes to exactly that button for what sends or deletes.
- **The voice model is pinned** to one revision, and every file is checked against its SHA-256 before use.
- **Nothing runs through a shell.** Words you say are passed on as data.
- **The released app cannot be driven from the command line.** The tools for that are in a separate development build.

## What it cannot guard against
- **Whoever can be heard can give commands** while it listens. There is no voice recognition of persons. A video that says "Alfred, …" is heard too. While dozing, only harmless commands work without the name.
- **It judges buttons by their words.** See the README.
- **An app without a Developer ID signature** has only a weak identity to macOS. Prefer building it yourself over running a copy from someone else. `KEEP_PERMISSIONS` in `build.local` weakens it further and says so.
- **Programs that already run as you** can read its files, like those of any app outside the App Store sandbox. It cannot be sandboxed: Accessibility does not allow it.

## For whoever makes releases
Build in a clean account or in CI, never on a personal Mac: SwiftPM writes the path of the build folder, with your user name, into the program. Sign with a Developer ID and notarise.
