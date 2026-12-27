# Mole source attribution

Source: https://github.com/tw93/Mole

Pinned revision: `7b2a196061e1be7fae4ba422cd9102313fcb321d` (retrieved 2026-10-20).

Copyright belongs to tw93 and the Mole contributors. Licensed under GNU GPL
version 3; the complete license is included in `LICENSE`. Original source
comments and attribution are retained.

This directory includes Mole's cleanup, project purge, installer detection, application uninstall, optimization tasks and
shared libraries. It is source reuse, not an external Mole installation.
The mactools distribution is licensed under GPL-3.0, including the adapter.
Corresponding source is supplied both here and inside `bin/mactools_mole.zip`.

Changes made by the mactools contributors on 2026-10-20:

- Isolated Mole state into `.config/mactools/mole`, `.cache/mactools/mole`
  and `Library/Logs/mactools/mole` to avoid mixing another installation's state.
- Installer entry point runs only when invoked directly, allowing safe sourcing.
- Added `mactools-bridge.sh`: selected cleanup functions run behind ma's fzf
  interface and confirmation. Shared cache categories disable unrelated data
  cleanup; dedicated categories expose Trash, recent items, Mail downloads,
  saved state, old app versions and guarded system cleanup explicitly.
- Preview records path identities and exact owner commands in a private ledger;
  execution refuses new or replaced targets and retains upstream deletion guards.
  Administrator access is requested only during confirmed execution when needed.
- System snapshots, OS update staging and large files remain review-only.
  Selected periodic maintenance and opt-in filesystem verification reuse upstream
  optimize tasks. Nix and simulator deletion is limited to reviewed instances.
- Added `mactools-apps.sh` and an import-safe uninstall entry point for ma remove.
  App removal previews exact bundles and leftovers, preserves personal data unless
  explicitly selected, and validates owning Homebrew executable and full cask
  identity instead of treating same-name apps as interchangeable installations.
- Added `mactools-optimize.sh` for ma optimize / maco. Only explicitly selected
  catalog tasks execute after preview and confirmation; native task conditions,
  VPN checks, running-application guards and disk-verification opt-in remain.
  Administrative commands are restricted to the selected task and acquire
  credentials only when an approved operation actually needs them.

On 2026-12-27 mactools added a desktop-only manual selection mode to
the app adapter. It snapshots candidates separately, excludes unverifiable
paths and rechecks the selected files before confirmation. In
`lib/uninstall/batch.sh`, path formatting falls back to sequential output
if a temporary worker directory cannot be created. The directory helper
in `lib/core/base.sh` preserves the exit status of `mktemp` to propagate interrupts.

On 2026-12-26 mactools backported parts of Mole V1.78.0
(`4dd5c5a7cd04e9e3d9f1d7a4c912fc546a0b938b`) for app removal.
The personal-data policy in `lib/uninstall/review.sh` selects app-owned
identifiers and holds back sensitive data. The menu has a localized title.
`lib/core/app_protection.sh` includes versioned app names, release channels,
shared family exclusions and UUID container discovery. `lib/uninstall/batch.sh`
and `lib/core/file_ops.sh` recheck UUID ownership at removal. The mactools
adapter lets users select scanned caches, logs and personal data in fzf and presents the chosen
paths before final confirmation. It measures file lengths during the tree
walk and snapshots unchecked candidates separately from approved targets. `lib/core/pkg_receipts.sh` adapts the same
release's batch receipt parsing for large packages, checks extraction errors
and stages the cache next to its destination. Other modules retain the base
revision above.

Rebuild the reproducible bundled source with `python3 scripts/build_mole_bundle.py`.
The bundle's checksum is embedded in `bin/mactools_mole.py` and checked by both
the standalone installer and the runtime. No download happens during cleanup.

MacTools desktop limits default application discovery to local installation
directories. In bundle-only mode the adapter reports other installations as
unchecked, retaining Mole's shared-data and login-item protections. Expanded
discovery remains available by explicit selection.
The desktop basic user-cache scan also skips redirected cache and log entries,
diagnostic reports and com.apple.* directories before sizing them.
