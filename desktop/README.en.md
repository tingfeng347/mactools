# MacTools desktop

[简体中文](README.md) · [CLI guide](../docs/USAGE.en.md)

The SwiftUI app provides Overview, Monitor, Uninstall and Clean. These native window captures use isolated demo data. When you run the app, it reads your Mac’s hardware and usage.

| Light | Dark |
| --- | --- |
| ![Light overview](../docs/images/desktop/dashboard-light.png) | ![Dark overview](../docs/images/desktop/dashboard-dark.png) |

## Build locally

The app runs on macOS 14 or later. Building it requires Swift 6. Software management and Homebrew cleanup require Homebrew. Some terminal selectors use fzf. From the repository root, run these commands.

```bash
scripts/build_desktop.sh
open desktop/.build/MacTools.app
```

The script builds for the current architecture, copies the matching CLI modules, Mole source archive and licenses, then checks the ad hoc signature. It only replaces the local build in `desktop/.build/MacTools.app`. Your installed CLI and Applications folder remain unchanged. The build is unnotarized. Release builds include [CPython 3.12.16](https://github.com/astral-sh/python-build-standalone/releases/tag/20261110). The build script downloads it once, verifies the architecture-specific SHA-256 digest and caches the archive. Debug builds and source tests still use local Python 3.9+.

In Settings, pick a preview for System, Light or Dark. Set the language to System, Simplified Chinese or English. Page and appearance changes respect Reduce Motion. Preferences are separate from CLI settings. Use ⌘1 through ⌘7 to follow the sidebar order, ⌘, for Settings, ⌘F to open search and ⌘R to refresh. The upper-left sidebar button restores navigation in narrow windows. Sampling defaults to 2 seconds. Choose a preset from the menu or adjust the interval in half-second steps from 0.5 to 60 seconds.

## Pages

| Monitor | Uninstall |
| --- | --- |
| ![Processes and graphs](../docs/images/desktop/monitor-light.png) | ![Review application leftovers](../docs/images/desktop/uninstall-light.png) |
| Clean | Settings |
| ![Cleanup estimates](../docs/images/desktop/cleanup.png) | ![English settings](../docs/images/desktop/settings-en.png) |

- **Overview** shows up to one minute of CPU history, current GPU load and network rates, memory and disk use. A dash indicates an unavailable measurement, including rates during warm-up. Shortcuts reflect the latest checks in the current session.
- **Monitor** keeps the process list in place while switching between CPU, memory, disk and network charts. Disk and network rates refer to the sampled device or interface. It supports pause, search by name, PID or user, sortable columns and process details. Command lines are read on demand. Quit and Force Quit recheck the PID and start time. Force Quit can lose unsaved work.
- **Uninstall** checks the local app bundle by default. Enable Scan leftovers to search external volumes, other installations and app data. Expand a group to review paths. Personal data starts unchecked. Expand the list of kept paths to see excluded items such as symbolic links or unreadable directories. If the app or a selected file fails verification, the plan stops. Open Error details to inspect the reason and retry. Save work before confirming because the app may be forced to quit. Homebrew manages removals of its casks. The existing engine moves other eligible apps to the Trash.
- **Clean** starts with common caches. Turn on Extended scan for additional categories including Trash, Downloads and containers. Changing scope clears the selection. Sizes describe the current contents. Savings vary and unknown sizes remain unavailable. Review the plan before confirming. Some actions cannot be undone.
- **Software** lets you start a single update with the button on its row. Check multiple rows or select all filtered results for a batch. Searches preserve selections. Use Show selected to check the entire batch. Changing tabs or refreshing clears the selection. Search the Homebrew catalog under Install. Select a result for details, then review one installation or add it to a list. The list survives returning from compact details. Use Installed to remove Homebrew packages. Other apps are managed in Uninstall.
- **Tools** checks Homebrew, caches and connectivity. AI clients, mirrors and optimization appear under Advanced tools and require explicit confirmation to open Terminal. Issues appear first. Expand the report for details or open the in-app guide.

| Select updates | Search the catalog |
| --- | --- |
| ![Select packages](../docs/images/desktop/software-updates.png) | ![Search packages](../docs/images/desktop/software-install.png) |

Review and confirm installs and removals in the window. Update buttons submit work immediately. Names, sources and available version information are checked again before execution. Only Homebrew updates appear here. Installed apps use local icons when available, with category icons as fallbacks. Homebrew may also handle dependencies. A failed batch can leave earlier groups completed, so refresh and check the list before retrying.

| Dark mode | Compact layout |
| --- | --- |
| ![Updates in dark mode](../docs/images/desktop/software-dark.png) | ![Compact updates](../docs/images/desktop/software-compact.png) |

[Example diagnostic results](../docs/images/desktop/tools-light.png)

## Background updates

Click Update on a row or Update selected for a batch. Updates go directly to the background queue without a second prompt. Batches run in order and recheck package identity and versions before starting. If a batch fails, the queue continues.

While an update runs, use Update or Update selected as usual. Submitted packages show Queued or Updating. Select all excludes running and queued items. The top-right indicator shows progress, lets you remove waiting batches and lists the latest ten results for this session. Keep MacTools running. You can navigate and minimize the window while waiting. Installs, removals and cleanup must wait until the queue finishes.

![Update queue](../docs/images/desktop/update-queue.png)

Results appear only in the app, without system notification permission. macOS may ask for permission to change other applications. Check [System Settings → Privacy & Security → App Management](https://support.apple.com/guide/mac-help/mchl211c911f/mac). Relevant failures include a shortcut to settings. MacTools does not automatically elevate privileges.

![Background update completion banner](../docs/images/desktop/update-notice.png)

## Confirmation and permissions

Both options reset when you leave the page. Extended scans and actual operations may trigger macOS permission prompts. Basic scans do not require granting Full Disk Access in advance.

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
