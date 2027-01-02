# MacTools desktop

[简体中文](README.md) · [CLI guide](../docs/USAGE.en.md)

The SwiftUI app includes Overview, Monitor, Software, Uninstall, Cleanup, Tools and Settings. These native window captures use isolated demo data. The app reads your Mac’s hardware and usage when you run it.

| Light | Dark |
| --- | --- |
| ![Light overview](../docs/images/desktop/dashboard-light.png) | ![Dark overview](../docs/images/desktop/dashboard-dark.png) |

## Download or upgrade

Download the [universal disk image](https://github.com/tingfeng347/mactools/releases/latest) and drag MacTools into Applications, or run `brew install --cask tingfeng347/tap/mactools-gui`. To update an existing cask, quit the app and run `brew update` followed by `brew upgrade --cask tingfeng347/tap/mactools-gui`. The native app has a new bundle identifier. You may need to choose your preferences again.

This is an ad hoc signed build without Apple notarization. macOS may block the first launch. Verify the download against the SHA-256 in the release notes. See [Apple’s guidance for opening downloaded apps](https://support.apple.com/en-us/102445).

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
- **Monitor** keeps the process list in place while switching between CPU, memory, disk and network charts. The graph names the active disk or network interface. Choose another device from the graph menu or use automatic selection. Switching devices starts a separate trend. Missing process CPU samples appear as a dash. It supports pause, search by name, PID or user, sortable columns and process details. Command lines are read on demand. Quit and Force Quit recheck the PID and start time. Force Quit can lose unsaved work.
- **Uninstall** checks the local app bundle by default and confirms removal inline. Duplicate app names show their directories. Review a multi-app cask as a complete suite in Software → Installed. Enable Scan leftovers to search external volumes, other installations and app data. Expand a group to review paths. Personal data starts unchecked. Expand the list of kept paths to see excluded items such as symbolic links or unreadable directories. If the app or a selected file fails verification, the plan stops. Open Error details to inspect the reason and retry. Save work before confirming because the app may be forced to quit. Homebrew manages removals of its casks. The existing engine moves other eligible apps to the Trash.
- **Clean** starts with common caches. Turn on Extended scan for additional categories including Trash, Downloads and containers. Changing scope clears the selection. Sizes describe the current contents. Savings vary and unknown sizes remain unavailable. Review selected categories before confirming. Expand details if needed. Some actions cannot be undone.
- **Software** lets you start a single update with the button on its row. Check multiple rows or select all filtered results for a batch. Searches preserve selections. Use Show selected to check the entire batch. Changing tabs or refreshing clears the selection. Search the Homebrew catalog under Install. Select a result for details or click Install directly. The list survives returning from compact details. Use Installed to remove Homebrew packages. Other apps are managed in Uninstall.
- **Tools** lets you select a folder to look for large files and identical copies. Click Show in Finder to locate any result. Nothing is moved or deleted. The large file threshold starts at 100 MB and can be changed in the results. Keep awake runs for 15, 30, 60 or 120 minutes and continues across pages. Stop it early or quit to release it. If software installs or updates fail, check the connection and software list on demand. Expand the report for details.

| Select updates | Search the catalog |
| --- | --- |
| ![Select packages](../docs/images/desktop/software-updates.png) | ![Search packages](../docs/images/desktop/software-install.png) |

Click Install on a search result to start in the background, or click a name to inspect details and add it to a list. Use Install selected for a batch. Removals still require confirmation. Homebrew provides update information and may also install dependencies. Installed apps use local icons when available, with category icons as fallbacks. If a batch fails, check which items finished before retrying.

| Dark mode | Compact layout |
| --- | --- |
| ![Updates in dark mode](../docs/images/desktop/software-dark.png) | ![Compact updates](../docs/images/desktop/software-compact.png) |

| Tools | Duplicate files |
| --- | --- |
| ![Tools](../docs/images/desktop/tools-light.png) | ![Duplicate files](../docs/images/desktop/duplicates.png) |

Scans distinguish missing tools, skipped categories, failed scans and preview-only entries. Deselect failed categories to review a new cleanup plan. File searches support paging, copying full paths and exporting all scanned results as JSON. Review the paths before sharing an export.

The matching commands are `ma files large DIR`, `ma files duplicates DIR` and `ma awake 30`. See [Find files and keep your Mac awake](../docs/USAGE.en.md#find-files-and-keep-your-mac-awake).

## Background installs and updates

Install and Update submit work directly to the background queue. Batches run in order and recheck package identity and available versions before starting. Later batches continue if an earlier one fails.

MacTools checks the selected package versions when submitted and again before installing. Packages labeled latest have no fixed version. The running MacTools app is protected. The activity menu retains an unread failure count and shows individual outcomes. Recheck and retry failed items only submits failures and changes that did not take effect.

Keep choosing other installs and updates while tasks run. Select all excludes running and queued items. Use the top-right progress button to cancel waiting batches or see the latest ten results for this session. Keep MacTools running. You can change pages or minimize the window. Removals and cleanup must wait for the queue to finish.

![Update queue](../docs/images/desktop/update-queue.png)

Results appear only in the app, without system notification permission. macOS may ask for permission to change other applications. Check [System Settings → Privacy & Security → App Management](https://support.apple.com/guide/mac-help/mchl211c911f/mac). Relevant failures include a shortcut to settings. MacTools does not automatically elevate privileges.

![Background update completion banner](../docs/images/desktop/update-notice.png)

## Confirmation and permissions

Both options reset when you leave the page. Extended scans and actual operations may trigger macOS permission prompts. Basic scans do not require granting Full Disk Access in advance.

A dedicated Python process owns each preview. Dismissing a preview, leaving a page or quitting discards any unconfirmed plan. Uninstall rechecks the app, ownership and selected paths. Clean uses the reviewed commands and plan objects. The window blocks duplicate submissions and dismissal while applying a plan. Cleanup requiring interactive authorization is available only in the CLI. The app never opens Terminal or collects administrator passwords.

macOS may request Automation access to quit selected apps or ask Finder to move them to the Trash. The app includes [localized usage descriptions](Resources/Info.plist) for [Apple events](https://developer.apple.com/documentation/bundleresources/information-property-list/nsappleeventsusagedescription). If access is denied or an operation fails, refresh to check the current state before retrying.

## Development

Run `scripts/package_desktop.sh` to build a universal disk image and checksum in `desktop/.build/`. It builds the Swift executable for both architectures and verifies both copies of Python before merging their native modules.

```bash
scripts/test_macos.sh
scripts/build_desktop.sh debug
desktop/.build/MacTools.app/Contents/MacOS/MacTools --page dashboard --language en --appearance dark
```

See the [local test guide](../docs/USAGE.en.md#development-and-validation) for dependencies and optional release checks. Run `scripts/test_desktop.sh` for Swift tests alone. Available launch pages are `dashboard`, `monitor`, `uninstall`, `clean`, `software`, `tools` and `settings`. Language or appearance overrides disable preference writes for the preview. Only Debug builds support an absolute `MACTOOLS_TEST_BRIDGE` path to a trusted test script.

The [bridge](Bridge/mactools_desktop.py) exchanges newline-delimited JSON over dedicated descriptors, separate from command output. [Swift tests](Tests/MacToolsTests) and [Python tests](../tests/test_desktop.py) cover selection, review, cancellation, errors and read-only sampling. Follow the [repository test policy](../docs/SPEC.md) for operations that change system state.
