#!/system/bin/sh
# Read-only snapshot and ownership check for /vendor/etc/vivo_config.ini.
# Source this file from apply.sh or invoke it as `sh ini-state.sh status`.

INI_DST=${INI_DST:-${DST_INI:-/vendor/etc/vivo_config.ini}}
INI_MOUNTINFO=${INI_MOUNTINFO:-/proc/self/mountinfo}

ini_hash_text() {
    printf '%s' "$1" | sha256sum 2>/dev/null | awk 'NR==1 {print $1}'
}

ini_file_sha() {
    sha256sum "$1" 2>/dev/null | awk 'NR==1 {print $1}'
}

ini_file_id() {
    stat -L -c '%d:%i' "$1" 2>/dev/null
}

ini_file_bytes() {
    wc -c < "$1" 2>/dev/null | tr -d '[:space:]'
}

ini_cover_records() {
    awk -v p="$INI_DST" '
        $5=="/" || $5==p || index(p,$5 "/")==1 {print}
    ' "$INI_MOUNTINFO" 2>/dev/null
}

ini_exact_records() {
    awk -v p="$INI_DST" '$5==p {print}' "$INI_MOUNTINFO" 2>/dev/null
}

ini_exact_count() {
    awk -v p="$INI_DST" '$5==p {n++} END {print n+0}' "$INI_MOUNTINFO" 2>/dev/null
}

ini_exact_top_record() {
    awk -v p="$INI_DST" '
        $5==p {
            if ($1 !~ /^[0-9]+$/) {bad=1; next}
            if (!found || $1+0>max) {max=$1+0; top=$0; found=1}
        }
        END {if (found && !bad) print top}
    ' "$INI_MOUNTINFO" 2>/dev/null
}

ini_exact_top_id() {
    ini_exact_top_record | awk 'NR==1 {print $1}'
}

ini_exact_has_id() {
    awk -v p="$INI_DST" -v id="$1" '$1==id && $5==p {found=1} END {exit !found}' "$INI_MOUNTINFO" 2>/dev/null
}

ini_receipt_value() {
    awk -F= -v key="$1" '$1==key {sub(/^[^=]*=/, ""); print; exit}' "$INI_RECEIPT" 2>/dev/null
}

ini_load_receipt() {
    [ -n "${STATE_DIR:-}" ] || return 1
    INI_RECEIPT=$STATE_DIR/ini-own.receipt
    [ -f "$INI_RECEIPT" ] && [ ! -L "$INI_RECEIPT" ] || return 1
    INI_OWN_SOURCE=$(ini_receipt_value source)
    INI_OWN_SHA=$(ini_receipt_value source_sha)
    INI_OWN_ID=$(ini_receipt_value source_id)
    INI_OWN_MOUNT_ID=$(ini_receipt_value mount_id)
    INI_OWN_MOUNT_FP=$(ini_receipt_value mount_fp)
    INI_BASELINE_TOKEN=$(ini_receipt_value baseline_token)
    INI_BASELINE_MOUNT=$(ini_receipt_value baseline_mount)
    INI_BASELINE_SHA=$(ini_receipt_value baseline_sha)
    INI_BASELINE_BYTES=$(ini_receipt_value baseline_bytes)
    INI_BASELINE_ID=$(ini_receipt_value baseline_id)
    case "$INI_OWN_SOURCE" in "$STATE_DIR"/vivo_config.memc.*) : ;; *) return 1 ;; esac
    case "$INI_OWN_MOUNT_ID" in ''|*[!0-9]*) return 1 ;; esac
    case "$INI_OWN_SHA$INI_OWN_MOUNT_FP$INI_BASELINE_TOKEN$INI_BASELINE_SHA" in *[!0-9a-f]*|'') return 1 ;; esac
    [ "${#INI_OWN_SHA}" -eq 64 ] && [ "${#INI_OWN_MOUNT_FP}" -eq 64 ] &&
        [ "${#INI_BASELINE_TOKEN}" -eq 64 ] && [ "${#INI_BASELINE_SHA}" -eq 64 ] || return 1
    case "$INI_BASELINE_MOUNT" in none|own|foreign) : ;; *) return 1 ;; esac
    case "$INI_BASELINE_BYTES" in ''|*[!0-9]*) return 1 ;; esac
    [ -n "$INI_OWN_ID" ] && [ -n "$INI_BASELINE_ID" ] || return 1
}

ini_receipt_matches() {
    ini_load_receipt || return 1
    [ -f "$INI_OWN_SOURCE" ] && [ ! -L "$INI_OWN_SOURCE" ] && [ "$INI_DST" -ef "$INI_OWN_SOURCE" ] || return 1
    [ "$(ini_file_sha "$INI_OWN_SOURCE")" = "$INI_OWN_SHA" ] || return 1
    [ "$(ini_file_id "$INI_OWN_SOURCE")" = "$INI_OWN_ID" ] || return 1
    [ "$(ini_exact_top_id)" = "$INI_OWN_MOUNT_ID" ] || return 1
    [ "$(ini_hash_text "$(ini_exact_top_record)")" = "$INI_OWN_MOUNT_FP" ] || return 1
    return 0
}

ini_classify_mount() {
    _ic_exact=$(ini_exact_count)
    case "$_ic_exact" in
        0) ;;
        *[!0-9]*|'') echo unknown; return ;;
        *)
            [ -n "$(ini_exact_top_record)" ] || { echo unknown; return; }
            if ini_load_receipt; then
                if ini_exact_has_id "$INI_OWN_MOUNT_ID"; then
                    if [ "$(ini_exact_top_id)" = "$INI_OWN_MOUNT_ID" ] && ini_receipt_matches; then echo own
                    else echo unknown; fi
                    return
                fi
                echo unknown
                return
            fi
            if [ -e "${STATE_DIR:-/nonexistent}/ini-own.receipt" ] ||
               [ -e "${STATE_DIR:-/nonexistent}/vivo_config.memc.ini" ] ||
               [ -e /data/local/tmp/vivo_config.memc.ini ]; then
                for _ic_legacy in "${STATE_DIR:-/nonexistent}/vivo_config.memc.ini" /data/local/tmp/vivo_config.memc.ini; do
                    if [ -f "$_ic_legacy" ] && [ "$INI_DST" -ef "$_ic_legacy" ]; then echo unknown; return; fi
                done
                [ -e "${STATE_DIR:-/nonexistent}/ini-own.receipt" ] && { echo unknown; return; }
            fi
            echo foreign
            return ;;
    esac

    # Mounts at /vendor/etc (or a deeper ancestor of the file) can replace
    # this INI without creating a mountpoint at the file itself.
    awk -v p="$INI_DST" '
        $5!="/" && $5!="/vendor" && (p==$5 || index(p,$5 "/")==1) {specific++}
        $5=="/vendor" {
            n++
            if ($4!="/") vendor_bind=1
            for (i=7; i<=NF; i++) if ($i=="-") {
                if ($(i+1)=="overlay") vendor_overlay=1
                break
            }
        }
        $5=="/" {
            for (i=7; i<=NF; i++) if ($i=="-") {
                if ($(i+1)=="overlay") root_overlay=1
                break
            }
        }
        END {
            if (specific) print "foreign"
            else if (n>1) print "unknown"
            else if (vendor_bind || vendor_overlay || root_overlay) print "foreign"
            else print "none"
        }
    ' "$INI_MOUNTINFO" 2>/dev/null
}

ini_snapshot() {
    INI_MOUNT=unknown
    INI_DECL=unreadable
    INI_BYTES=0
    INI_SHA=$(ini_hash_text 'unreadable')
    INI_FILE_ID=unknown
    INI_TOKEN=$(ini_hash_text "ini-state-v1|unreadable|$INI_DST")
    INI_EXACT_COUNT=unknown
    INI_EXACT_FP=$(ini_hash_text '')
    INI_EXACT_ID=
    INI_OWN_SOURCE=

    [ -r "$INI_MOUNTINFO" ] && [ -r "$INI_DST" ] && [ -f "$INI_DST" ] || return 0
    _is_records_before=$(ini_cover_records) || return 0
    _is_id_before=$(ini_file_id "$INI_DST") || return 0
    _is_sha_before=$(ini_file_sha "$INI_DST") || return 0
    _is_bytes_before=$(ini_file_bytes "$INI_DST") || return 0
    [ -n "$_is_sha_before" ] && [ -n "$_is_bytes_before" ] && [ -n "$_is_id_before" ] || return 0
    if command -v declaration_state >/dev/null 2>&1; then
        INI_DECL=$(declaration_state "$INI_DST")
    else
        INI_DECL=unknown
    fi
    _is_records_after=$(ini_cover_records) || return 0
    _is_id_after=$(ini_file_id "$INI_DST") || return 0
    _is_sha_after=$(ini_file_sha "$INI_DST") || return 0
    _is_bytes_after=$(ini_file_bytes "$INI_DST") || return 0
    INI_EXACT_COUNT=$(ini_exact_count)
    INI_EXACT_ID=$(ini_exact_top_id)
    INI_EXACT_FP=$(ini_hash_text "$(ini_exact_top_record)")
    if [ "$_is_records_before" != "$_is_records_after" ] ||
       [ "$_is_id_before" != "$_is_id_after" ] ||
       [ "$_is_sha_before" != "$_is_sha_after" ] ||
       [ "$_is_bytes_before" != "$_is_bytes_after" ]; then
        INI_DECL=unknown
        INI_MOUNT=unknown
        INI_SHA=$_is_sha_after
        INI_BYTES=$_is_bytes_after
        INI_FILE_ID=$_is_id_after
        INI_TOKEN=$(ini_hash_text "ini-state-v1|unstable|$_is_records_after|$_is_sha_after|$_is_bytes_after|$_is_id_after")
        return 0
    fi
    INI_SHA=$_is_sha_after
    INI_BYTES=$_is_bytes_after
    INI_FILE_ID=$_is_id_after
    INI_MOUNT=$(ini_classify_mount)
    [ -n "$INI_MOUNT" ] || INI_MOUNT=unknown
    if [ "$INI_MOUNT" = own ] && ! ini_receipt_matches; then INI_MOUNT=unknown; fi
    INI_TOKEN=$(ini_hash_text "ini-state-v1|$_is_records_after|$_is_sha_after|$_is_bytes_after|$_is_id_after")
}

ini_status() {
    _is_init=$(readlink /proc/1/ns/mnt 2>/dev/null) || _is_init=
    _is_self=$(readlink /proc/self/ns/mnt 2>/dev/null) || _is_self=
    if [ -n "$_is_init" ] && [ -n "$_is_self" ] && [ "$_is_init" != "$_is_self" ]; then
        _is_status=$(/system/bin/nsenter -t 1 -m /system/bin/sh "$MODDIR/bin/ini-state.sh" status 2>/dev/null) || _is_status=
        case "$_is_status" in
            *'ini_token='*) printf '%s\n' "$_is_status"; return 0 ;;
            *) : ;;
        esac
        _is_bad_token=$(ini_hash_text "ini-state-v1|namespace-unavailable|$INI_DST")
        echo 'ini_mount=unknown'
        echo "ini_token=$_is_bad_token"
        echo 'ini_bytes=0'
        echo "ini_sha=$(ini_hash_text 'unreadable')"
        echo 'declaration=unreadable'
        return 0
    fi
    ini_snapshot
    echo "ini_mount=$INI_MOUNT"
    echo "ini_token=$INI_TOKEN"
    echo "ini_bytes=$INI_BYTES"
    echo "ini_sha=$INI_SHA"
    echo "declaration=$INI_DECL"
}

ini_write_receipt() {
    _iw_source=$1
    _iw_sha=$2
    _iw_id=$3
    _iw_mount=$4
    _iw_baseline_token=$5
    _iw_baseline_mount=$6
    _iw_baseline_sha=$7
    _iw_baseline_bytes=$8
    _iw_baseline_id=$9
    [ -n "${STATE_DIR:-}" ] && [ -d "$STATE_DIR" ] && [ ! -L "$STATE_DIR" ] || return 1
    case "$_iw_source" in "$STATE_DIR"/vivo_config.memc.*) : ;; *) return 1 ;; esac
    [ "${#_iw_sha}" -eq 64 ] && [ "${#_iw_mount}" -eq 64 ] && [ "${#_iw_baseline_token}" -eq 64 ] && [ "${#_iw_baseline_sha}" -eq 64 ] || return 1
    case "$_iw_baseline_mount" in none|own|foreign) : ;; *) return 1 ;; esac
    INI_RECEIPT=$STATE_DIR/ini-own.receipt
    _iw_tmp=$INI_RECEIPT.part
    umask 077
    {
        echo "source=$_iw_source"
        echo "source_sha=$_iw_sha"
        echo "source_id=$_iw_id"
        echo "mount_id=$INI_EXACT_ID"
        echo "mount_fp=$_iw_mount"
        echo "baseline_token=$_iw_baseline_token"
        echo "baseline_mount=$_iw_baseline_mount"
        echo "baseline_sha=$_iw_baseline_sha"
        echo "baseline_bytes=$_iw_baseline_bytes"
        echo "baseline_id=$_iw_baseline_id"
    } > "$_iw_tmp" || { rm -f "$_iw_tmp"; return 1; }
    chmod 600 "$_iw_tmp" && mv -f "$_iw_tmp" "$INI_RECEIPT" || { rm -f "$_iw_tmp"; return 1; }
}

ini_restore() {
    _ir_init=$(readlink /proc/1/ns/mnt 2>/dev/null) || _ir_init=
    _ir_self=$(readlink /proc/self/ns/mnt 2>/dev/null) || _ir_self=
    [ -n "$_ir_init" ] && [ -n "$_ir_self" ] || { echo 'ERROR: cannot verify init mount namespace'; return 1; }
    if [ "$_ir_init" != "$_ir_self" ]; then
        _ir_result=$(/system/bin/nsenter -t 1 -m /system/bin/sh "$MODDIR/bin/ini-state.sh" restore 2>&1) || {
            printf '%s\n' "$_ir_result"
            return 1
        }
        printf '%s\n' "$_ir_result"
        return 0
    fi
    [ -n "${STATE_DIR:-}" ] && [ -d "$STATE_DIR" ] && [ ! -L "$STATE_DIR" ] || { echo ini_restore=none; return 0; }
    INI_RECEIPT=$STATE_DIR/ini-own.receipt
    if [ ! -e "$INI_RECEIPT" ]; then
        ini_snapshot
        case "$INI_MOUNT" in
            none) echo ini_restore=none; return 0 ;;
            foreign) echo ini_restore=foreign_untouched; return 0 ;;
            *) echo 'ERROR: INI mount ownership is unknown; left unchanged'; return 1 ;;
        esac
    fi
    [ -f "$INI_RECEIPT" ] && [ ! -L "$INI_RECEIPT" ] || { echo 'ERROR: INI ownership receipt is not a regular file'; return 1; }
    exec 7<>"$STATE_DIR/declaration.lock" || { echo 'ERROR: cannot open declaration lock for INI restore'; return 1; }
    flock -x 0 <&7 || { echo 'ERROR: declaration lock failed for INI restore'; return 1; }
    ini_snapshot
    if [ "$INI_MOUNT" != own ] || ! ini_load_receipt; then
        echo 'ERROR: current vivo_config top mount no longer matches the module receipt; left unchanged'
        return 1
    fi
    _ir_source=$INI_OWN_SOURCE
    _ir_baseline_token=$INI_BASELINE_TOKEN
    _ir_baseline_mount=$INI_BASELINE_MOUNT
    _ir_baseline_sha=$INI_BASELINE_SHA
    _ir_baseline_bytes=$INI_BASELINE_BYTES
    _ir_baseline_id=$INI_BASELINE_ID
    umount "$INI_DST" || { echo 'ERROR: could not remove the verified module-owned top mount'; return 1; }
    ini_snapshot
    if [ "$INI_TOKEN" = "$_ir_baseline_token" ] && [ "$INI_MOUNT" = "$_ir_baseline_mount" ] &&
       [ "$INI_SHA" = "$_ir_baseline_sha" ] && [ "$INI_BYTES" = "$_ir_baseline_bytes" ] && [ "$INI_FILE_ID" = "$_ir_baseline_id" ]; then
        rm -f "$INI_RECEIPT" || { echo 'ERROR: exposed baseline verified but receipt cleanup failed'; return 1; }
        echo ini_restore=verified
        return 0
    fi
    # A third party may have changed the hidden layer. Re-cover it with our
    # verified source so restore does not unexpectedly expose a changed view.
    mount --bind "$_ir_source" "$INI_DST" || { echo 'ERROR: lower INI changed and module overlay could not be restored'; return 1; }
    [ "$INI_DST" -ef "$_ir_source" ] || { echo 'ERROR: module overlay rebind could not be verified'; return 1; }
    ini_snapshot
    [ "$INI_EXACT_COUNT" -ge 1 ] && [ -n "$INI_EXACT_ID" ] && [ "$INI_DST" -ef "$_ir_source" ] || {
        echo 'ERROR: rebound INI overlay ownership could not be verified'
        return 1
    }
    ini_write_receipt "$_ir_source" "$(ini_file_sha "$_ir_source")" "$(ini_file_id "$_ir_source")" "$INI_EXACT_FP" \
        "$_ir_baseline_token" "$_ir_baseline_mount" "$_ir_baseline_sha" "$_ir_baseline_bytes" "$_ir_baseline_id" || {
        echo 'ERROR: rebound INI overlay receipt could not be updated'
        return 1
    }
    ini_snapshot
    [ "$INI_MOUNT" = own ] || { echo 'ERROR: rebound INI receipt did not verify'; return 1; }
    echo 'ERROR: exposed lower vivo_config differs from recorded baseline; module overlay restored and retained'
    return 1
}

if [ "${0##*/}" = ini-state.sh ]; then
    MODDIR=${0%/*}
    MODDIR=${MODDIR%/bin}
    . "$MODDIR/profiles/device.sh" || exit 1
    select_device || exit 1
    DST_INI=/vendor/etc/vivo_config.ini
    INI_DST=$DST_INI
    case "${1:-status}" in
        status) ini_status ;;
        restore) ini_restore ;;
        *) echo 'ERROR: unsupported ini-state command' ; exit 2 ;;
    esac
fi
