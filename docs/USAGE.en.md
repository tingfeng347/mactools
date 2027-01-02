# mactools usage guide

Full details for installation, commands, cleanup scopes, and every feature. For a quick start see the [README](../README.en.md).

## Install and uninstall

| Install method | Check | Uninstall |
|---|---|---|
| Homebrew | `brew list --versions mactools` prints a version | `brew uninstall mactools` |
| Script | `command -v ma` points to `~/.local/bin/ma` | Run `bash uninstall.sh` in the checkout |

### Homebrew

The desktop app is available as a separate [Homebrew cask](https://github.com/tingfeng347/homebrew-tap/blob/main/Casks/mactools-gui.rb) for macOS 14 or later. Install with `brew install --cask tingfeng347/tap/mactools-gui` or update with `brew upgrade --cask tingfeng347/tap/mactools-gui`. The CLI formula below provides `ma` and its shortcuts.

Install with Homebrew to configure Python and fzf dependencies automatically:

```bash
brew install tingfeng347/tap/mactools
```

Alternatively, add the tap first:

```bash
brew tap tingfeng347/tap
brew install mactools
```

Upgrade or uninstall:

```bash
brew update
brew upgrade mactools
brew uninstall mactools
```

`brew uninstall mactools` removes the commands, shared modules, and shell completions. Caches are kept by default; remove them manually if desired:

```bash
rm -rf "${XDG_CACHE_HOME:-$HOME/Library/Caches}/mactools"
```

If you no longer use the tap, run `brew untap tingfeng347/tap`.

Tap: [tingfeng347/homebrew-tap](https://github.com/tingfeng347/homebrew-tap).

### Script install

Clone the project and install:

```bash
git clone https://github.com/tingfeng347/mactools.git
cd mactools
brew install python fzf       # Skip dependencies already installed
bash install.sh
```

If Homebrew, Python 3.9+, and fzf are already installed, use the standalone installer:

```bash
curl -fsSL https://raw.githubusercontent.com/tingfeng347/mactools/main/install.sh | bash
```

The script installs to `~/.local/bin` by default, without sudo. If this directory is missing from PATH, run the following and add it to your `~/.zshrc` as needed:

```bash
export PATH="$HOME/.local/bin:$PATH"
```

The installer can explicitly install dependencies or use a custom directory:

```bash
bash install.sh --install-deps
bash install.sh --bin-dir "$HOME/bin"
bash install.sh --dry-run
```

Install Homebrew separately using its [official instructions](https://brew.sh). The installer stages and validates all files before deploying commands and shared modules, and attempts to restore old files if deployment fails. You can also run `./bin/ma` or `./bin/maci` directly from the source directory.

The standalone installer tries GitHub Raw and then jsDelivr, downloading and validating the full payload before deployment. Override download bases with `MACTOOLS_DOWNLOAD_BASES` (space separated).

Keep `.mactools-install.json` in the install directory. Check conflicts with `bash install.sh --dry-run` before upgrading. Back up unmanaged or modified files before using `--replace-existing`. A piped install always downloads its payload. Legacy installs without a manifest require the same conflict review. The scripts lock the destination during changes. Uninstall checks file identities and hashes, preserves modified or replaced files and leaves commands intact if the manifest is missing.

### Script uninstall

```bash
bash uninstall.sh --dry-run
bash uninstall.sh
bash uninstall.sh --purge-cache
bash uninstall.sh --bin-dir "$HOME/bin"
```

If `brew uninstall mactools` reports that it is not installed but `ma` still runs, the current copy was installed by the script. Check `command -v ma`, then run `bash uninstall.sh` from the checkout. Without a checkout, run:

```bash
curl -fsSL https://raw.githubusercontent.com/tingfeng347/mactools/main/uninstall.sh | bash
```

The uninstaller removes only mactools commands and modules. It preserves applications, dependencies, AI logins and sessions, language settings, mirror snippets, and mirror backups. `--purge-cache` removes only known cache files. Unknown files remain. Relative or symlinked cache directories and directories overlapping configuration or state are skipped.

## Interface demo

Search and select packages: white names, right-aligned versions, and green `✓` marks for installed packages. Blue types indicate official Homebrew sources; purple indicates third-party taps. Use `Tab` for multiple selections, `Ctrl+A` to select all matches, and `Ctrl+/` to toggle details.

![maci searching for fish with installed versions and package details](images/install-status-en.png)

<details>
<summary>More interfaces: app removal, disk cleanup, and system optimization</summary>

**App removal with `macr`**: native apps appear first with yellow `app` labels. Press Enter to scan leftovers, then select individual paths before confirming removal.

![macr searching for Google Chrome with native app and removal details](images/remove-color-en.png)

**Disk cleanup with `macc`**: select Homebrew caches, unused dependencies, build output, and application caches; inspect the scope on the right.

![macc cleanup selector showing action names, scopes, and details](images/clean-color-en.png)

**System optimization with `maco`**: choose from 19 tasks for DNS, system caches, and services, then review permissions and effects.

![maco optimization selector showing tasks and required permissions](images/optimize-color-en.png)

</details>

<details>
<summary>All commands and shortcuts</summary>

![Colorful ma help showing features and shortcuts](images/commands-color-en.png)

</details>

## Commands and shortcuts

| Feature | Full command | Shortcut |
|---|---|---|
| Search and install packages | `ma install` | `maci` |
| Remove packages, apps and leftovers | `ma remove` | `macr` |
| Review and update packages | `ma update` | `macu` |
| Check environment, caches, and connectivity | `ma doctor` | `macd` |
| Preview and clean disk space | `ma clean` | `macc` |
| Find large or duplicate files in a folder | `ma files large DIR` / `ma files duplicates DIR` | — |
| Keep your Mac awake for 30 minutes | `ma awake 30` | — |
| Refresh caches and services, optimize system | `ma optimize` | `maco` |
| Benchmark, switch, and restore mirrors | `ma mirror` | `macm` |
| Manage AI coding tools | `ma ai` | `maca` |
| Monitor resources and manage processes | `ma top` | `mato` |

```bash
ma --help
ma help mirror
ma update --help
ma --version
ma setup en                  # Save English as the interface language
ma setup zh                  # Save Chinese (the default)
```

`MACTOOLS_LANG=zh|en` temporarily overrides the saved language. Configuration defaults to `~/.config/mactools` and respects `XDG_CONFIG_HOME`.

## Search, install, remove, and update

```bash
maci firefox                 # Search Formula + Cask names and select interactively
maci --formula wget          # Command-line tools; --brew aliases --formula
maci --cask firefox          # macOS applications
maci --formula --cask python # Combine sources
maci --exact wget            # Contiguous substring matching; fuzzy by default
maci --list firefox          # List matches without opening the selector
maci --refresh               # Fetch the name catalog again

macr                        # Native apps first, then Homebrew packages
macr --apps                 # Native applications and leftovers only
macr --apps --with-data      # Also select name matches. Use Tab to adjust
macr --apps --keep-data      # Keep personal data while cleaning caches and logs
macr --apps --clean-leftovers # Uninstall apps and clean previewed leftovers
macr --apps --keep-leftovers # Uninstall apps and explicitly keep leftovers
macr --cask firefox          # Homebrew casks only
macr --dry-run firefox      # Show the removal plan after selection

macu                        # Select updates with current and target versions
macu --formula
macu --list                 # List available updates without changes
macu --dry-run              # Preview selected update commands
macu --refresh-index        # Confirm and run brew update before listing updates
```

Install, remove, and update operations display a plan and request confirmation. `--yes` skips only mactools confirmation; Homebrew retains its own transaction prompts. It never decides whether to clean app leftovers for you; scripts that want cleanup must pass `--clean-leftovers` explicitly. Commands never use `sudo brew`, and removal does not pass `--zap`.

The install selector shows package source, name, and installed version, with Homebrew details in the preview. The update selector shows installed and target versions. Search matches only names, excluding source, version, and installation status.

Keyboard hints and column headings appear on separate lines. Types use `formula` / `cask` for Homebrew packages and `app` for native applications in both languages. Wide terminals show details on the right; narrower terminals place them below. Preview labels follow the interface language, while package names and upstream descriptions retain their original text.

| Key | Action |
|---|---|
| `Tab` / `Shift+Tab` | Toggle selection and move down / up |
| `Ctrl+A` | Select all current matches |
| `Enter` | Continue to the operation plan and confirmation |
| `Ctrl+R` | Refresh the current list |
| `Ctrl+E` | Switch between contiguous substring and fuzzy matching |
| `Ctrl+/` | Show / hide package details |
| `Esc` | Exit and stop background package queries |

`macr` lists native apps first. A cask merges with an app only when the absolute bundle path identifies a unique owner. Search by app name, short token or full tap name after the inventory loads. Combine `--apps` with `--formula` or `--cask` as needed. `maci` skips confirmed App Store duplicates and warns when lookup fails.

Native apps move to Trash. The preview checks parent directory permissions. Store receipts and root ownership alone do not require administrator privileges. Homebrew removes its own casks once each. The preview shows required permissions and running apps before confirmation.

**Choosing personal data during removal**

1. Select an app with `macr --apps`. The preview separates selected and retained data. By default it selects settings, containers, cookies and web storage that match the exact ID of the app or its own embedded extensions. Name-only matches stay unselected.
2. A second fzf menu opens automatically when selectable leftovers are found. Search by app, category or path. Use `Tab` to toggle individual caches, logs and personal data, `Ctrl+A` to select matches and `Ctrl+D` to clear all selections, including hidden ones. Press `Enter` to review the final plan before confirming. An empty selection keeps all leftovers. `Esc` cancels removal entirely.
3. `--with-data` (alias `--app-data`) preselects additional personal folders. Recognized browser profiles and App Group containers still require manual selection. Check whether other apps use a shared folder before selecting it. Use `--keep-data` to preserve personal data or `--keep-leftovers` to keep caches and logs too.

The menu shows per-path sizes and a live count and size estimate for all checked leftovers. Estimates sum regular file lengths and exclude the app itself. Moving files to Trash does not immediately free space. These shortcuts clear the search and replace the entire selection.

| Shortcut | Selection |
|---|---|
| `Ctrl+L` | Caches and logs only |
| `Ctrl+P` | All selectable personal data only, including any listed browser profiles and shared directories. Check whether other apps need them first |
| `Ctrl+R` | Restore the starting selection |

After removal, macr checks the original user leftover paths and reports removed, retained and unexpected results. A selected path still present, a missing unselected path or an inaccessible path produces a warning with the path and a nonzero exit code. This check never retries deletion or searches new locations. The interactive menu has been tested with fzf 0.75 and 0.76. Upgrade fzf if an older version reports an unsupported action.

Use `macr --cask` to review and remove an entire multi-app suite. Removing one app from such a suite is blocked. If the Homebrew command fails, MacTools stops without deleting the app manually.

Native app removal ignores piped confirmation answers. For unattended removal, `--yes` alone keeps all leftovers. `--yes --clean-leftovers` keeps personal data unless you add `--with-data`. Add `--dry-run` to preview the same options first. Cleanup covers the listed local paths and leaves Keychain credentials and cloud accounts alone.

`maci`, `macu` and `macr` first show a list snapshot from the last 24 hours, then refresh it in the background without restarting the selector. After an install, remove, or update runs, only the affected rows are patched in place: removed packages are dropped from the snapshot and installed or upgraded packages get their real version, so the rest of the cache stays warm and the next run is still fast. A snapshot is discarded and rebuilt live only when it is expired, corrupt, or cannot be patched safely. First use still loads live data. Search and selection remain available during refresh; recent fzf versions retain selected packages. Pressing Enter early waits for the refresh to verify the selection. Removed packages and updates no longer needed are skipped; cached state never authorizes a package change. Single-type `--formula` / `--cask` selectors can reuse a combined snapshot, and live queries request only the required type. Switching details cancels the old preview query to avoid accumulating background work. Name catalogs are cached for one hour; `Ctrl+R` forces a catalog refresh. Cache defaults to `~/Library/Caches/mactools` and respects `XDG_CACHE_HOME`. `--list` always uses live state. `--list` and `--dry-run` neither write mactools cache nor change packages.

Package queries time out after 15 seconds per request by default; adjust with `--timeout 30`. App details show metadata immediately; leftover discovery starts after Enter, with a separate 120-second budget per app, added together for multiple selections. Adjust it with `macr --scan-timeout 240`. A timed-out scan cancels the plan without uninstalling anything. Only an explicit `ma update --refresh-index` refreshes the Homebrew index. It cannot be combined with `--list` or `--dry-run`.

Installed Cask versions prefer the application's own version, falling back to the Homebrew installation record when unavailable. Details separate the installed version, Homebrew record, Homebrew available version and tap. After an app updates itself, `macu` skips Homebrew versions confidently identified as equal or older. Build-qualified versions also check build numbers; formats that cannot be compared reliably retain Homebrew's update decision. Homebrew availability may lag behind the app's own updater.

## Find files and keep your Mac awake

```bash
ma files large ~/Downloads
ma files large ~/Downloads --min-size 500MB --limit 20
ma files duplicates ~/Pictures
ma files duplicates ~/Pictures --min-size 1MB --json
ma awake 30
```

Choose a folder explicitly. These [read-only tools](../bin/mactools_tools.py) use the same scanner as the desktop app. They never delete or move files. Large files start at 100 MB. Duplicate search checks nonempty files by content, including copies with different names. The total counts the logical size of extra copies. Actual disk savings can differ.

`--min-size` accepts a positive byte count or B, KB, MB, GB or TB using decimal units. Results are sorted by size. The default is 100 results, adjustable with `--limit` from 1 to 500. Each group lists up to 20 paths and reports its full count. The scanner skips hidden items, common app and document packages, symbolic links, cloud placeholders marked as offline and other volumes. Hard links count once. Very large or deep trees return partial results. Choose a smaller subfolder to narrow the search.

`ma awake` prevents idle system sleep for 30 minutes by default. Choose 1 to 1440 minutes or press Ctrl+C to stop. The display can still sleep. Closing the lid or putting the Mac to sleep manually can interrupt a download. These commands work without Homebrew.

## Diagnostics and cleanup

```bash
macd
macd --offline               # Local checks only
macd --formula --timeout 5

macc                         # Select cleanup actions, preview, then confirm
macc --list                  # List cleanup actions only
macc --dry-run               # Preview without deleting files
macc --cask --dry-run
macc --dev                   # Developer-tool and build caches only
macc npm-cache --dry-run     # Preview npm downloads only
macc autoremove              # Preview and confirm unused Homebrew dependencies
macc brew-cache --dry-run    # Preview deep Homebrew cleanup
macc browser-cache --dry-run # Preview Mole browser-cache rules
macc ai-cache               # Preview and confirm AI versions and caches
macc project-artifacts --dry-run # Inactive dependencies and build output
```

Diagnostics report dependencies, architecture, Homebrew prefix, Xcode Command Line Tools, package lists, cache age, and connectivity using `OK`, `WARN`, `FAIL`, or `SKIP`, with elapsed time. `FAIL` returns a nonzero exit status. Missing optional tools are marked `SKIP`; Homebrew's own recommendations are marked `WARN`.

Select from the following actions, then preview and confirm:

| Action ID | Scope |
| --- | --- |
| `formula-cache` / `cask-cache` | Old installed versions and removable Homebrew caches |
| `autoremove` | Formula dependencies Homebrew considers no longer needed |
| `brew-cache` | Global Homebrew cleanup with `cleanup --prune=all --scrub`; downloads for installed packages are retained |
| `pip-cache` | pip HTTP and wheel caches |
| `npm-cache` | npm package downloads |
| `pnpm-store` | Unreferenced packages in the pnpm store |
| `uv-cache` | Dangling uv cache entries and cached environments |
| `go-cache` | Go build cache, preserving downloaded modules |
| `ccache` | C/C++ compilation cache, preserving configuration |
| `xcode-derived` | Default `~/Library/Developer/Xcode/DerivedData` build cache, preserving Archives and device data |
| `user-cache` / `app-cache` | User Library caches, logs and sandboxed application caches |
| `browser-cache` | Browser web, code and graphics caches |
| `cloud-cache` / `office-cache` | Rebuildable cloud-storage and Office / WPS caches |
| `app-tools` / `vm-cache` / `app-logs` | Utility-app caches, virtualization caches and logs; VM disks are preserved |
| `rust-cache` / `jvm-cache` / `frontend-cache` / `ruby-cache` | Rust, Gradle, frontend build and Ruby / Perl caches |
| `cloud-cli-cache` / `build-tools-cache` / `language-cache` | Cloud CLI, build, CI, shell and other language-tool caches |
| `ai-cache` / `editor-cache` | AI tool superseded versions and caches, editor caches and logs |
| `orphan-browsers` | Orphaned Playwright browser processes. `ai-cache` never signals processes. |
| `xcode-extra` | Eligible XCTest devices only. System documentation caches are skipped. |
| `project-cache` | Rebuildable project caches, with tracked-file and nested-repository guards |
| `project-artifacts` | Dependencies and build output inactive for at least 7 days and passing activity/content checks |
| `installers` | Installer DMG, PKG, ISO, XIP and similar files under home; ZIPs must contain installer content |
| `trash` / `saved-state` | Trash and closed-app window restoration state |
| `recent-items` / `finder-metadata` | Review recent records and Finder metadata; preserve history and `.DS_Store` protected by Mole |
| `mail-downloads` / `incomplete-downloads` | Old Mail download copies and idle incomplete downloads |
| `old-app-versions` / `orphan-app-data` / `orphan-services` | Old app versions, app leftovers and stale system registrations |
| `system-cache` / `group-cache` / `silicon-cache` | Old system, group container and Rosetta / Metal caches |
| `device-firmware` / `failed-backups` | Old firmware downloads and stale inactive incomplete backups |
| `mobile-cache` / `toolbox-cache` / `nix-garbage` | Unavailable simulators and device support, old Toolbox versions and dead Nix store paths |
| `local-snapshots` / `system-updates` / `large-files` | Review snapshots, update staging and large files without automatic deletion |
| `periodic-maintenance` / `disk-verify` | System periodic tasks and filesystem verification; disk verification requires `MOLE_ENABLE_DISK_VERIFY=1` |

For unattended cleanup, pass one exact category ID, such as `macc pip-cache --yes`. A search term or an empty selection cannot authorize cleanup. Replaced cache directories require another preview. Failures return a nonzero status.

Homebrew uses its native `--dry-run`. Developer-cache previews only query paths and perform a bounded size scan; they never invoke cleanup commands. Sizes show current cache totals, not estimated savings. Missing optional tools show `SKIP`. Future installs or builds may recreate caches; stop Xcode builds before cleaning DerivedData.

`--formula` / `--cask` restrict cleanup to the corresponding Homebrew actions. `--dev` selects developer actions without requiring Homebrew and cannot be combined with those flags. Cleanup does not use `--zap`. Ordinary cache actions preserve personal app data, sources and Xcode Archives. Trash, Mail downloads, recent items and saved state are separate opt-in categories that identify the affected data. `project-artifacts` can remove eligible inactive `node_modules`, `.venv`, `target`, `dist` and similar directories after preview and confirmation; dependencies or build output will need to be recreated.

Extended cleanup bundles and reuses [Mole](https://github.com/tw93/Mole) source; no separate Mole installation is required. Upstream whitelist, process, open-file and path guards are retained. Preview scans without deleting; apply additionally checks the previewed target identities and skips new or replaced targets. mactools provides the selector and confirmation; detailed Mole diagnostics retain upstream English text. System cache and orphan-service actions request administrator access after confirmation when needed; previews do not request access. Snapshot, OS update staging and large-file actions only review or suggest candidates without deleting them, matching the vendored Mole version.

Protect paths in `~/.config/mactools/mole/whitelist`, one absolute path per line (`~` is supported). Cleanup records are under `~/Library/Logs/mactools/mole/`, isolated from a separate Mole installation. Preview can write tool-owned diagnostics and temporary scan files, but never deletes cleanup targets. See [Mole integration](MOLE.md) for the pinned source, coverage and rebuild steps. Distributed under [GPL-3.0](../LICENSE); attribution is in [NOTICE](../NOTICE.md).

The cleanup menu opens before querying installed packages. Selection and preview query only the chosen package type; `autoremove` needs no package listing. Execution uses a freshly generated cleanup plan.

The cleanup selector follows `maci`: search at the top, aligned type/name/scope columns, and descriptions with previews on the right. Use `Ctrl+/` to toggle details and `Ctrl+A` to select all. Repeated warnings about packages without the latest version installed are grouped in the details pane; the full plan and confirmation still appear before cleanup.

## System optimization

```bash
maco                              # Select tasks, preview, then confirm
ma optimize --list                # List tasks without scanning the system
maco cache-refresh --dry-run      # Preview QuickLook and icon-cache refresh
maco network-optimization         # Refresh DNS after VPN checks
maco sqlite-vacuum --dry-run      # Preview database compaction
```

Reuses Mole's 19 optimization tasks without a separate `mo` installation. The selector follows the `maci` search, multi-select and detail layout. Opening it performs no optimization. `--dry-run` previews only; confirmed runs execute selected tasks and request administrator access only when needed. Noninteractive runs default to preview; applying requires explicit `--yes`.

| Tasks | Effects |
| --- | --- |
| `cache-refresh` / `saved-state-cleanup` | Refresh QuickLook and icon caches; remove app states older than 30 days |
| `fix-broken-configs` / `shared-file-list-repair` | Repair corrupted preferences and eligible Finder shared lists; preserve recent-document data |
| `network-optimization` / `network-stack-optimize` | Refresh DNS, routing and ARP caches; may briefly reconnect networking; retains VPN checks |
| `sqlite-vacuum` | Compact eligible databases of closed apps. Skip protected Mail indexes. |
| `prevent-network-dsstore` / `legacy-overrides-audit` | Set persistent Finder preferences for network/external volumes; audit old hidden overrides |
| `disk-permissions-repair` | Detect and repair user-directory permissions using upstream rules |
| `spotlight-index-optimize` / `spotlight-orphan-rules-cleanup` | Rebuild Spotlight indexes when needed; remove orphaned app search rules |
| `periodic-maintenance` / `disk-verify` | Run supported maintenance; explicitly enabled filesystem verification does not repair disks |
| `login-items-audit` / `launch-agents-cleanup` | Audit broken login items and LaunchAgents, retaining upstream report-only behavior |
| `quarantine-cleanup` / `notification-cleanup` / `coreduet-cleanup` | Skip protected download history. Clean eligible old notifications and usage records. |

Details and the final preview explain persistent preference changes, history processing and service refreshes. Filesystem verification requires `MOLE_ENABLE_DISK_VERIFY=1`. Detailed diagnostics retain upstream wording. See [Mole integration](MOLE.md) for source and protection details.

## Mirrors

```bash
macm                         # Benchmark, then confirm whether to apply
macm test                    # Benchmark only
macm test --json
macm auto --dry-run          # Preview the fastest mirror configuration
macm auto                    # Back up, confirm, and apply the fastest mirror
macm restore                 # Restore the most recent configuration
macm restore --dry-run
macm restore --force         # Explicitly allow overwriting manual snippet edits
```

Default candidates are official GHCR, Tsinghua, and USTC, with up to four concurrent checks. The benchmark uses the official Homebrew API to find a `hello` bottle, preferring the local architecture and falling back to another macOS architecture when unavailable (samples are never executed), verifies the complete sample's SHA-256, and compares download speeds using the same sample. Samples are limited to 8 MiB; results reflect small-file performance on the current network. The selected mirror's API is also checked before applying it.

```bash
macm test --mirror official --mirror tuna --timeout 5 --limit 4
macm test --mirror https://your-mirror.example/homebrew-bottles
```

Custom mirrors must provide standard Homebrew bottle paths. Automatic switching also requires Homebrew API endpoints under `/api`. Automatic selection checks API metadata in speed order among checksum-verified candidates. All candidates share one API verification timeout. If all fail, the configuration remains intact.

Mirror switching writes a shell-specific snippet without editing shell startup files: bash/zsh use `~/.config/mactools/mirrors.sh`, and fish uses `~/.config/mactools/mirrors.fish`. After completion, the command displays the `source` command for your current terminal:

```sh
source "$HOME/.config/mactools/mirrors.sh"
```

In fish:

```fish
source ~/.config/mactools/mirrors.fish
```

Add this `source` line to your shell configuration to enable it in new terminals. Backups default to `~/Library/Application Support/mactools` and respect `XDG_STATE_HOME`. Use `--config-dir` and `--state-dir` for isolated directories. Writes are locked and rolled back on failure. Restore validates the backup and current snippet, refusing to overwrite manual edits unless `--force` is explicitly supplied.

This changes bottle and API download domains. The Homebrew installer, third-party tap Git remotes, and upstream Cask download URLs remain managed by their respective projects. If official reference data cannot be fetched, benchmarking fails and preserves the existing configuration.

## AI coding tools

```bash
maca                         # Open the install selector
maca install codex claude opencode pi qodercn gemini qwen zcode
maca install --all --dry-run
maca status                  # Local versions, sources, and all installed copies
maca status --latest          # Also query the latest npm releases
maca update                  # Select installed tools to update
maca update codex --check     # Check upstream versions without updating
maca update --all
maca remove                  # Select copies to remove by installation path
maca remove codex --path "$HOME/.local/bin/codex"
maca remove --all --dry-run
maca doctor --offline
```

An explicit `--path` requires one tool and a nonempty path. It cannot be combined with `--all`.

![AI client selector](images/ai-color-en.png)

Supports Codex, Claude Code, OpenCode, Pi, Qoder CN, Gemini CLI, Qwen Code and official ZCode CLI. The selector matches `maci`, with a centered name heading, left-aligned names, aligned status/source columns and a details pane toggled with `Ctrl+/`.

Codex, Claude, OpenCode, Pi and Qoder CN use official installer scripts, downloaded before execution. Gemini and Qwen use official npm packages. Qoder CN recognizes both `qodercn` and the legacy `qoderclicn` binary. Updates follow the detected Homebrew, npm, pnpm, Bun or native installation method.

ZCode CLI follows the [official source-build workflow](https://github.com/zai-org/ZCode#readme). It requires Git, Node.js 24.14+ and the repository-pinned pnpm (currently 10.33.2); builds can take some time. The build runs in a temporary directory before switching the runtime under `~/.local/share/mactools/zcode` and creating `~/.local/bin/zcode`. Failed builds preserve the previous version; removal preserves `~/.zcode`. Preview with `maca install zcode --dry-run`.

Homebrew installations are identified by their actual target files, Formula/Cask names, and installation directories to avoid mixing Intel and Apple Silicon Homebrew installations. Symlinks to the same executable are merged into one entry; distinct copies are displayed separately. Unknown installation sources are not automatically updated or removed. Removal preserves client configuration, credentials, and sessions.

`status --latest` and `update --check` compare the official source version for ZCode and upstream npm SemVer for other tools, which can differ from Homebrew or native release channels. Without fzf, specify client names or `--all` directly. The AI selector supports `Tab` to toggle selection, `Ctrl+A` to select all, `Ctrl+D` to deselect all, `Enter` to continue, and `Esc` to exit.

AI status, version and connectivity checks run for up to four tools concurrently, with results displayed in request order. Download endpoint checks read only the first 1 KiB. Plain `status` and `doctor --offline` make no network queries; installation, updates and removal still run sequentially.

Review the full path before removing a copy. Managed aliases of one native binary appear together. Other versions and unknown files in shared runtime directories are preserved. A changed launcher, binary or manager requires a new preview.

## Shell completion

```bash
# Bash
eval "$(ma completion bash)"

# Zsh
autoload -Uz compinit && compinit
source <(ma completion zsh)

# Fish
ma completion fish | source
```

Completion covers `ma` and all nine shortcuts, without network queries during completion.

## Development and validation

Tests run on your Mac. Use Python 3.9 or later, a Swift 6 toolchain, fzf, fish and zsh. Run the [local test script](../scripts/test_macos.sh) from the repository root.

```bash
scripts/test_macos.sh
```

The script checks Bash syntax, then runs the Python and Swift suites. Tests use temporary directories, fake package managers, local HTTP servers and pseudo-terminals. The script leaves installed software alone and does not install dependencies.

Run `scripts/test_macos.sh --release` to also rebuild `desktop/.build/MacTools.app` and verify the signature, bundled CLI and desktop bridge. The first build may download the Python runtime. Run `python3 -m unittest discover -s tests -v` for Python alone or `scripts/test_desktop.sh` for Swift alone.

See the [functional specification](SPEC.md) for scope and development contracts, and the [review report](REVIEW.md) for the initial integration review.

macOS adaptation references: [Homebrew commands](https://docs.brew.sh/Manpage), [Homebrew JSON API](https://docs.brew.sh/Querying-Brew), [Tsinghua bottle mirror](https://mirrors.tuna.tsinghua.edu.cn/help/homebrew-bottles/), and [USTC bottle mirror](https://mirrors.ustc.edu.cn/help/homebrew-bottles.html).

## Live resource and process monitoring

```bash
mato
ma top --sort memory
mato --search chrome --min-memory 500MiB
mato --theme nord --interval 2
mato --json --samples 2
```

Use `/` to search names, PIDs and readable commands, `f` to filter RSS/user, `m`/`c` to sort memory/CPU, Enter for details, `k` to terminate and `K` to force kill (both require confirmation). Use `t` for themes, Tab for narrow-screen pages and `?` for shortcuts. Run `./bin/mato` from a source checkout. See [metric definitions and verification](TOP.md).
