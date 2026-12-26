#!/bin/bash
# Mole - pkgutil receipt helpers.
# Finds package-installed app bundles outside the standard app locations.

set -euo pipefail

if [[ -n "${MOLE_PKG_RECEIPTS_LOADED:-}" ]]; then
    return 0
fi
readonly MOLE_PKG_RECEIPTS_LOADED=1

pkg_receipt_nonstandard_app_paths() {
    if ! command -v pkgutil > /dev/null 2>&1; then
        return 0
    fi

    local require_complete=0
    [[ "${1:-}" == "--require-complete" ]] && require_complete=1
    local cache_file="${MOLE_PKG_RECEIPT_CACHE_FILE:-$HOME/.cache/mactools/mole/pkg_receipt_apps_v2}"
    local cache_ttl="${MOLE_PKG_RECEIPT_CACHE_TTL:-3600}"
    local now_epoch=0
    if declare -f get_epoch_seconds > /dev/null 2>&1; then
        now_epoch=$(get_epoch_seconds)
    else
        now_epoch=$(date +%s 2> /dev/null || echo 0)
    fi

    # `pkgutil --pkgs` is one cheap call; what costs seconds on an Xcode Mac is
    # the per-receipt `--files` walk below (#1383). So the receipt list is read
    # first and doubles as the cache key: installing a package always adds a
    # receipt, which changes the fingerprint and forces a rescan.
    local pkgs_output=""
    local pkgs_rc=0
    if declare -f run_with_timeout > /dev/null 2>&1; then
        pkgs_output=$(run_with_timeout "${MOLE_PKG_RECEIPT_LIST_TIMEOUT:-3}" \
            pkgutil --pkgs 2> /dev/null) || pkgs_rc=$?
    else
        pkgs_output=$(pkgutil --pkgs 2> /dev/null) || pkgs_rc=$?
    fi
    if [[ $pkgs_rc -ne 0 ]]; then
        if [[ "$require_complete" == "1" ]]; then
            mole_rc_timeout_or_signal "$pkgs_rc" && return "$pkgs_rc"
            return 2
        fi
        return 0
    fi
    [[ -n "$pkgs_output" ]] || return 0

    # The list alone misses an upgrade or reinstall that keeps its package id,
    # which can still add an app at a new path. The installer rewrites that
    # receipt's plist every time, so its mtime joins the key. Only a key that
    # covers both may outlive the short TTL.
    local receipts_dir="${MOLE_PKG_RECEIPT_DB_DIR:-/var/db/receipts}"
    local receipt_stamps=""
    receipt_stamps=$(LC_ALL=C "$STAT_BSD" -f '%m %N' "$receipts_dir"/*.plist 2> /dev/null) || receipt_stamps=""
    if [[ -n "$receipt_stamps" && -z "${MOLE_PKG_RECEIPT_CACHE_TTL:-}" ]]; then
        cache_ttl=604800
    fi

    local receipts_fingerprint=""
    receipts_fingerprint=$(printf '%s\n%s\n' "$pkgs_output" "$receipt_stamps" | LC_ALL=C cksum 2> /dev/null |
        LC_ALL=C tr -cd '0-9 ' | LC_ALL=C tr ' ' '-') || receipts_fingerprint=""
    receipts_fingerprint="${receipts_fingerprint%-}"

    # A caller asking for a complete answer is asking for proof, and the TTL
    # alone cannot supply it: a sibling installed since the last write would be
    # missing from a cache that still looks fresh, and uninstall reads that
    # absence as "no other install owns these leftovers". The fingerprint closes
    # that window, so an unfingerprintable cache is unusable to those callers.
    if [[ "${MOLE_PKG_RECEIPT_CACHE_DISABLE:-0}" != "1" && -r "$cache_file" ]] &&
        [[ -n "$receipts_fingerprint" || "$require_complete" != "1" ]]; then
        local cache_mtime=0
        if declare -f get_file_mtime > /dev/null 2>&1; then
            cache_mtime=$(get_file_mtime "$cache_file")
        else
            cache_mtime=$("$STAT_BSD" -f "%m" "$cache_file" 2> /dev/null || echo 0)
        fi
        if [[ "$cache_ttl" =~ ^[0-9]+$ && "$cache_mtime" =~ ^[0-9]+$ &&
            "$now_epoch" =~ ^[0-9]+$ && $cache_ttl -gt 0 &&
            $((now_epoch - cache_mtime)) -ge 0 &&
            $((now_epoch - cache_mtime)) -lt $cache_ttl ]]; then
            local cache_header=""
            IFS= read -r cache_header < "$cache_file" || cache_header=""
            if [[ "$cache_header" == "#receipts:$receipts_fingerprint" ]]; then
                local cache_line_no=0
                while IFS= read -r cached_app_path; do
                    cache_line_no=$((cache_line_no + 1))
                    [[ $cache_line_no -eq 1 ]] && continue
                    [[ -n "$cached_app_path" && -d "$cached_app_path" ]] && printf '%s\n' "$cached_app_path"
                done < "$cache_file"
                return 0
            fi
        fi
    fi

    local -a seen_apps=()
    # Only a scan that read every receipt may be cached: a complete caller
    # reads a cache hit as proof that no other package owns an app.
    local scan_complete=1
    local scan_start=$SECONDS
    local scan_timeout="${MOLE_PKG_RECEIPT_SCAN_TIMEOUT:-8}"
    local scan_deadline=0
    if [[ "$scan_timeout" =~ ^[0-9]+$ && $scan_timeout -gt 0 ]]; then
        scan_deadline=$((scan_start + scan_timeout))
    elif [[ "$require_complete" == "1" ]]; then
        return 2
    fi
    local pkg_id
    while IFS= read -r pkg_id; do
        if [[ "$scan_timeout" =~ ^[0-9]+$ && $scan_timeout -gt 0 && $((SECONDS - scan_start)) -ge $scan_timeout ]]; then
            [[ "$require_complete" == "1" ]] && return 124
            scan_complete=0
            break
        fi

        [[ -n "$pkg_id" ]] || continue
        [[ "$pkg_id" =~ ^com\.apple\. ]] && continue

        local pkg_files=""
        local pkg_files_rc=0
        if [[ "$require_complete" == "1" ]]; then
            local remaining=$((scan_deadline - SECONDS))
            [[ $remaining -gt 0 ]] || return 124
            if declare -f run_with_timeout > /dev/null 2>&1; then
                pkg_files=$(run_with_timeout "$remaining" \
                    pkgutil --files "$pkg_id" 2> /dev/null) || pkg_files_rc=$?
            else
                pkg_files=$(pkgutil --files "$pkg_id" 2> /dev/null) || pkg_files_rc=$?
            fi
            if [[ $pkg_files_rc -ne 0 ]]; then
                mole_rc_timeout_or_signal "$pkg_files_rc" && return "$pkg_files_rc"
                return 2
            fi
        else
            if [[ $scan_deadline -gt 0 ]]; then
                local remaining=$((scan_deadline - SECONDS))
                if [[ $remaining -le 0 ]]; then
                    scan_complete=0
                    break
                fi
                if declare -f run_with_timeout > /dev/null 2>&1; then
                    pkg_files=$(run_with_timeout "$remaining" \
                        pkgutil --files "$pkg_id" 2> /dev/null) || pkg_files_rc=$?
                else
                    pkg_files=$(pkgutil --files "$pkg_id" 2> /dev/null) || pkg_files_rc=$?
                fi
            else
                pkg_files=$(pkgutil --files "$pkg_id" 2> /dev/null) || pkg_files_rc=$?
            fi
            [[ $pkg_files_rc -eq 0 ]] || scan_complete=0
        fi
        [[ -n "$pkg_files" ]] || continue

        # Large receipts can contain hundreds of thousands of unrelated files.
        # Extract the first whole .app component in one pass, preserving case
        # and spaces. Cache even currently absent apps and check existence on use.
        local pkg_extracted="" app_path extract_rc=0
        pkg_extracted=$(LC_ALL=C /usr/bin/awk '
            {
                sub(/^\//, "")
                if (index($0, "usr/local/") != 1 && index($0, "opt/") != 1) next
                if (!match($0, /\.[aA][pP][pP](\/|$)/)) next
                app = "/" substr($0, 1, RSTART + 3)
                if (!seen[app]++) print app
            }
        ' <<< "$pkg_files") || extract_rc=$?
        if [[ $extract_rc -ne 0 ]]; then
            [[ $extract_rc -lt 128 ]] || return "$extract_rc"
            [[ "$require_complete" != "1" ]] || return 2
            scan_complete=0
            continue
        fi
        if [[ $scan_deadline -gt 0 && $SECONDS -ge $scan_deadline ]]; then
            [[ "$require_complete" != "1" ]] || return 124
            scan_complete=0
            break
        fi
        while IFS= read -r app_path; do
            [[ -z "$app_path" ]] || seen_apps+=("$app_path")
        done <<< "$pkg_extracted"
    done <<< "$pkgs_output"

    if [[ ${#seen_apps[@]} -gt 0 ]]; then
        local seen_app
        if ! for seen_app in "${seen_apps[@]}"; do
            if [[ -d "$seen_app" ]]; then
                printf '%s\n' "$seen_app"
            fi
        done | sort -u; then
            [[ "$require_complete" == "1" ]] && return 2
        fi
    fi

    # No fingerprint means no verifiable cache entry, so skip the write rather
    # than leave a file that can never match on read.
    if [[ "${MOLE_PKG_RECEIPT_CACHE_DISABLE:-0}" != "1" && -n "$cache_file" &&
        -n "$receipts_fingerprint" && $scan_complete -eq 1 ]]; then
        local cache_dir="${cache_file%/*}"
        if [[ -n "$cache_dir" && "$cache_dir" != "$cache_file" ]]; then
            if declare -f ensure_user_dir > /dev/null 2>&1; then
                ensure_user_dir "$cache_dir"
            else
                mkdir -p "$cache_dir" 2> /dev/null || true
            fi
        fi
        # Publish only a complete file, on the same filesystem as the cache.
        local cache_tmp
        cache_tmp=$(mktemp "${cache_file}.XXXXXX" 2> /dev/null || true)
        if [[ -n "$cache_tmp" ]]; then
            if printf '#receipts:%s\n' "$receipts_fingerprint" > "$cache_tmp" &&
                { [[ ${#seen_apps[@]} -eq 0 ]] || printf '%s\n' "${seen_apps[@]}" | sort -u >> "$cache_tmp"; }; then
                mv -f "$cache_tmp" "$cache_file" 2> /dev/null && return 0
            fi
            rm -f "$cache_tmp" 2> /dev/null || true
        fi
    fi
}
