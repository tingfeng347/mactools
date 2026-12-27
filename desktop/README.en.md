# MacTools desktop

[简体中文](README.md) · [CLI guide](../docs/USAGE.en.md)

The SwiftUI app provides Overview, Monitor, Uninstall and Clean. These native window captures use isolated demo data. When you run the app, it reads your Mac’s hardware and usage.

| Light | Dark |
| --- | --- |
| ![Light overview](../docs/images/desktop/dashboard-light.png) | ![Dark overview](../docs/images/desktop/dashboard-dark.png) |

## Build locally

Use macOS 14 or later, a Swift 6 toolchain and Python 3.9+. Homebrew powers update checks and Homebrew cleanup. Some terminal selectors use fzf. From the repository root, run these commands.

```bash
scripts/build_desktop.sh
open desktop/.build/MacTools.app
```

The script builds for the current architecture, copies the matching CLI modules, Mole source archive and licenses, then checks the ad hoc signature. It only replaces the local build in `desktop/.build/MacTools.app`. Your installed CLI and Applications folder remain unchanged. The build is unnotarized. At runtime it looks for Python 3 in the standard Homebrew directories and `/usr/bin`.

In Settings, pick a preview for System, Light or Dark. Set the language to System, Simplified Chinese or English. Page and appearance changes respect Reduce Motion. Preferences are separate from CLI settings. Use ⌘, for Settings, ⌘F to focus search and ⌘R to refresh. Sampling defaults to 2 seconds. Choose a preset from the menu or adjust the interval in half-second steps from 0.5 to 60 seconds.

## Pages

| Monitor | Uninstall |
| --- | --- |
| ![Processes and graphs](../docs/images/desktop/monitor-light.png) | ![Review application leftovers](../docs/images/desktop/uninstall-light.png) |
| Clean | Settings |
| ![Cleanup estimates](../docs/images/desktop/cleanup.png) | ![English settings](../docs/images/desktop/settings-en.png) |

- **Overview** shows one minute of load and network history, memory and disk use. A dash indicates an unavailable measurement, including rates during warm-up. Shortcuts reflect the latest checks in the current session.
- **Monitor** supports pause, search by name, PID or user, sortable columns and process details. Command lines are read on demand. Quit and Force Quit recheck the PID and start time. Force Quit can lose unsaved work.
- **Uninstall** scans a selected app and groups its leftovers. Expand a group to review paths. Personal data starts unchecked. Expand the list of kept paths to see excluded items such as symbolic links or unreadable directories. If the app or a selected file fails verification, the plan stops. Open Error details to inspect the reason and retry. Save work before confirming because the app may be forced to quit. Homebrew manages removals of its casks. The existing engine moves other eligible apps to the Trash.
- **Clean** scans only selected categories. Sizes describe the current contents. Savings vary and unknown sizes remain unavailable. Review the plan before confirming. Some actions cannot be undone.
- **Software and Tools** lists available updates and runs diagnostics, including network checks. Install, upgrade, package removal, AI clients, mirrors and optimization open the bundled CLI in Terminal.

## Confirmation and permissions

A dedicated Python process owns each preview. Dismissing a preview, leaving a page or quitting discards any unconfirmed plan. Uninstall rechecks the app, ownership and selected paths. Clean uses the reviewed commands and plan objects. The window blocks duplicate submissions and dismissal while applying a plan. Actions that require interactive authorization must be selected and confirmed again in Terminal. The app never collects administrator passwords.

macOS may request Automation access to quit selected apps or ask Finder to move them to the Trash. The app includes [localized usage descriptions](Resources/Info.plist) for [Apple events](https://developer.apple.com/documentation/bundleresources/information-property-list/nsappleeventsusagedescription). If access is denied or an operation fails, refresh to check the current state before retrying.

## Development

```bash
scripts/test_desktop.sh
python3 -m unittest discover -s tests -v
scripts/build_desktop.sh debug
desktop/.build/MacTools.app/Contents/MacOS/MacTools --page dashboard --language en --appearance dark
```

The complete CLI suite also uses fzf and fish. Available launch pages are `dashboard`, `monitor`, `uninstall`, `clean`, `software`, `tools` and `settings`. Language or appearance overrides disable preference writes for the preview. Only Debug builds support an absolute `MACTOOLS_TEST_BRIDGE` path to a trusted test script. This mode disables Terminal launches.

The [bridge](Bridge/mactools_desktop.py) exchanges newline-delimited JSON over dedicated descriptors, separate from command output. [Swift tests](Tests/MacToolsTests) and [Python tests](../tests/test_desktop.py) cover selection, review, cancellation, errors and read-only sampling. Follow the [repository test policy](../docs/SPEC.md) for operations that change system state.
