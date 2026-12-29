#!/system/bin/sh
# Read-only snapshot and ownership check for /vendor/etc/vivo_config.ini.
# Source this file from apply.sh or invoke it as `sh ini-state.sh status`.

INI_DST=${INI_DST:-${DST_INI:-/vendor/etc/vivo_config.ini}}
INI_MOUNTINFO=${INI_MOUNTINFO:-/proc/self/mountinfo}

ini_hash_text() {
    _ih_sum=$(printf '%s' "$1" | sha256sum 2>/dev/null) || return 1
    printf '%s\n' "${_ih_sum%% *}"
}

ini_file_sha() {
    _ih_sum=$(sha256sum "$1" 2>/dev/null) || return 1
    printf '%s\n' "${_ih_sum%% *}"
}

ini_file_id() {
    stat -L -c '%d:%i' "$1" 2>/dev/null
}

ini_file_bytes() {
    stat -L -c '%s' "$1" 2>/dev/null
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

# Parse one frozen view. Mount IDs can be recycled and do not encode stack
# order. Require a single parent chain covering the file, including ancestors.
ini_parse_cover() {
    _ip_layout=$(printf '%s\n' "$1" | awk -v p="$INI_DST" '
        NF<10 || $1!~/^[1-9][0-9]*$/ || $2!~/^[0-9]+$/ || $1 in row {bad=1; next}
        {
            row[$1]=$0; parent[$1]=$2; path[$1]=$5
            if ($1!=$2 || $5!="/") covered[$2]=1
            for (i=7; i<=NF && $i!="-"; i++);
            if (i+3>NF) bad=1
            if ($5==p) {
                exact++
                if ($4 ~ /(^|\/)vivo_config[.]memc[.]/) module[$1]=1
            } else if ($5=="/vendor") {
                vendor++
                if ($4!="/" || $(i+1)=="overlay") foreign=1
            } else if ($5!="/") specific=1
            else if ($(i+1)=="overlay") foreign=1
        }
        END {
            for (id in row) if (!(id in covered)) {top=id; leaves++}
            if (bad || leaves!=1) exit 1
            for (id=top; id in row; id=parent[id]) {
                if (++depth>NR || length(path[parent[id]])>length(path[id])) exit 1
                if (id in module) {if (id==top) own_root=1; else buried=1}
                if (id==parent[id]) break
            }
            if (depth!=NR || (exact && path[top]!=p)) exit 1
            kind=(exact || specific ? "foreign" : vendor>1 ? "unknown" : foreign ? "foreign" : "none")
            print exact+0, kind, own_root+0, buried+0, top, (exact ? row[top] : "")
        }
    ') || return 1
    read -r INI_EXACT_COUNT INI_VIEW INI_PRIVATE_TOP INI_PRIVATE_LOWER INI_COVER_ID INI_EXACT_RECORD <<EOF
$_ip_layout
EOF
    INI_EXACT_ID=
    [ "$INI_EXACT_COUNT" = 0 ] || INI_EXACT_ID=$INI_COVER_ID
    INI_EXACT_FP=$(ini_hash_text "$INI_EXACT_RECORD") || return 1
}

ini_exact_top_record() {
    ( ini_parse_cover "$(ini_cover_records)" && printf '%s\n' "$INI_EXACT_RECORD" )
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

ini_receipt_fp() {
    [ ! -L "$INI_RECEIPT" ] || return 1
    if [ ! -e "$INI_RECEIPT" ]; then echo absent; return; fi
    [ -f "$INI_RECEIPT" ] && ini_file_sha "$INI_RECEIPT"
}

ini_load_receipt() {
    [ -n "${STATE_DIR:-}" ] || return 1
    case "${1:-}" in retire) INI_RECEIPT=$STATE_DIR/ini-retire.receipt ;; *) INI_RECEIPT=$STATE_DIR/ini-own.receipt ;; esac
    [ -f "$INI_RECEIPT" ] && [ ! -L "$INI_RECEIPT" ] || return 1
    # Read one complete v3.1.0 receipt, never a mixture of two generations.
    _il_fields=$(awk -F= '
        NF!=2 || $2=="" || $2~/[[:space:]]/ || $1 in f {bad=1; next}
        {f[$1]=$2}
        END {
            if (bad || NR!=10 || f["source"]!~/\/vivo_config[.]memc[.][a-zA-Z0-9_-]+$/ ||
                f["source_id"]!~/^[0-9]+:[0-9]+$/ || f["baseline_id"]!~/^[0-9]+:[0-9]+$/ ||
                f["mount_id"]!~/^[1-9][0-9]*$/) exit 1
            print f["source"], f["source_sha"], f["source_id"], f["mount_id"], f["mount_fp"],
                f["baseline_token"], f["baseline_mount"], f["baseline_sha"], f["baseline_bytes"], f["baseline_id"]
        }' "$INI_RECEIPT" 2>/dev/null) || return 1
    read -r INI_OWN_SOURCE INI_OWN_SHA INI_OWN_ID INI_OWN_MOUNT_ID INI_OWN_MOUNT_FP \
        INI_BASELINE_TOKEN INI_BASELINE_MOUNT INI_BASELINE_SHA INI_BASELINE_BYTES INI_BASELINE_ID <<EOF
$_il_fields
EOF
    case "$INI_OWN_SOURCE" in "$STATE_DIR"/vivo_config.memc.*) : ;; *) return 1 ;; esac
    [ "${INI_OWN_SOURCE%/*}" = "$STATE_DIR" ] || return 1
    case "$INI_OWN_SHA$INI_OWN_MOUNT_FP$INI_BASELINE_TOKEN$INI_BASELINE_SHA" in *[!0-9a-f]*|'') return 1 ;; esac
    [ "${#INI_OWN_SHA}" -eq 64 ] && [ "${#INI_OWN_MOUNT_FP}" -eq 64 ] &&
        [ "${#INI_BASELINE_TOKEN}" -eq 64 ] && [ "${#INI_BASELINE_SHA}" -eq 64 ] || return 1
    case "$INI_BASELINE_MOUNT" in none|own|foreign) : ;; *) return 1 ;; esac
    case "$INI_BASELINE_BYTES" in ''|*[!0-9]*) return 1 ;; esac
    [ -n "$INI_OWN_ID" ] && [ -n "$INI_BASELINE_ID" ] || return 1
}

ini_classify_view() {
    INI_MOUNT=unknown
    INI_RECEIPT_VALID=0
    [ "$INI_PRIVATE_LOWER" = 0 ] || return 1
    if [ "$INI_RECEIPT_FP" != absent ]; then
        ini_load_receipt && [ -f "$INI_OWN_SOURCE" ] && [ ! -L "$INI_OWN_SOURCE" ] &&
            [ "$(ini_file_id "$INI_OWN_SOURCE")" = "$INI_OWN_ID" ] &&
            [ "$(ini_file_sha "$INI_OWN_SOURCE")" = "$INI_OWN_SHA" ] || return 1
    fi
    INI_RECEIPT_VALID=1
    if [ "$INI_RECEIPT_FP" != absent ]; then
        if [ "$INI_DST" -ef "$INI_OWN_SOURCE" ]; then
            [ "$INI_EXACT_ID" = "$INI_OWN_MOUNT_ID" ] && [ "$INI_EXACT_FP" = "$INI_OWN_MOUNT_FP" ] || return 1
            INI_MOUNT=own
            return 0
        fi
        # A recycled numeric ID alone is not evidence of an active old bind.
        if [ "$INI_EXACT_COUNT" -gt 0 ]; then
            _ic_old=$(printf '%s\n' "$INI_COVER" | awk -v id="$INI_OWN_MOUNT_ID" -v p="$INI_DST" '$1==id && $5==p') || return 1
            [ -z "$_ic_old" ] || [ "$(ini_hash_text "$_ic_old")" != "$INI_OWN_MOUNT_FP" ] || return 1
        fi
    fi
    # A module source with no matching receipt (including a buried/deleted
    # layer) is never foreign and cannot be adopted by comparing file hashes.
    [ "$INI_PRIVATE_TOP" = 0 ] || return 1
    for _ic_source in "${STATE_DIR:-/nonexistent}"/vivo_config.memc.* /data/local/tmp/vivo_config.memc.ini; do
        if [ -f "$_ic_source" ] && [ "$INI_DST" -ef "$_ic_source" ]; then return 1; fi
    done
    INI_MOUNT=$INI_VIEW
}

ini_classify_mount() {
    (
        INI_RECEIPT=${STATE_DIR:-/nonexistent}/ini-own.receipt
        INI_RECEIPT_FP=$(ini_receipt_fp) && INI_COVER=$(ini_cover_records) && ini_parse_cover "$INI_COVER" &&
            ini_classify_view && echo "$INI_MOUNT" || echo unknown
    )
}

ini_receipt_matches() {
    ini_snapshot
    [ "$INI_MOUNT" = own ]
}

ini_snapshot() {
    INI_STABLE=0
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
    INI_RECEIPT=${STATE_DIR:-/nonexistent}/ini-own.receipt
    INI_RECEIPT_FP=$(ini_receipt_fp) || return 0

    [ -r "$INI_MOUNTINFO" ] && [ -r "$INI_DST" ] && [ -f "$INI_DST" ] || return 0
    INI_COVER=$(ini_cover_records) || return 0
    _is_id_before=$(ini_file_id "$INI_DST") || return 0
    _is_sha_before=$(ini_file_sha "$INI_DST") || return 0
    _is_bytes_before=$(ini_file_bytes "$INI_DST") || return 0
    [ -n "$_is_sha_before" ] && [ -n "$_is_bytes_before" ] && [ -n "$_is_id_before" ] || return 0
    ini_parse_cover "$INI_COVER" || return 0
    ini_classify_view || :
    _is_mount=$INI_MOUNT
    INI_MOUNT=unknown
    if command -v declaration_state >/dev/null 2>&1; then
        INI_DECL=$(declaration_state "$INI_DST")
    else
        INI_DECL=unknown
    fi
    _is_id_after=$(ini_file_id "$INI_DST") || return 0
    _is_sha_after=$(ini_file_sha "$INI_DST") || return 0
    _is_bytes_after=$(ini_file_bytes "$INI_DST") || return 0
    _is_records_after=$(ini_cover_records) || return 0
    if [ "$INI_COVER" != "$_is_records_after" ] ||
       [ "$INI_RECEIPT_FP" != "$(ini_receipt_fp)" ] ||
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
    INI_TOKEN=$(ini_hash_text "ini-state-v1|$_is_records_after|$_is_sha_after|$_is_bytes_after|$_is_id_after") || return 0
    INI_MOUNT=$_is_mount
    INI_STABLE=1
}

# Capture identity before bind. Keep the visible file open so a concurrent
# write to the now-hidden lower inode is still observable after bind.
ini_prepare_bind() {
    case "$INI_MOUNT" in none|foreign) ;; *) return 1 ;; esac
    [ "$INI_STABLE" = 1 ] && [ -f "$1" ] && [ ! -L "$1" ] && [ ! "$INI_DST" -ef "$1" ] || return 1
    _ib_source=$1
    _ib_id=$(ini_file_id "$1") && _ib_sha=$(ini_file_sha "$1") || return 1
    _ib_count=$INI_EXACT_COUNT
    _ib_cover=$INI_COVER
    _ib_receipt=$INI_RECEIPT_FP
    _ib_lower_id=$INI_FILE_ID
    _ib_lower_sha=$INI_SHA
    exec 6<"$INI_DST" || return 1
    [ "$(ini_file_id /proc/self/fd/0 <&6)" = "$_ib_lower_id" ] && [ "${#_ib_sha}" = 64 ]
}

ini_verify_bind() {
    # The new bind is unreceipted by definition. Only the exact delta, not
    # its classification against yesterday's receipt, may establish ownership.
    ini_snapshot
    [ "$INI_STABLE" = 1 ] && [ "$INI_RECEIPT_VALID" = 1 ] && [ "$INI_RECEIPT_FP" = "$_ib_receipt" ] &&
        [ "$INI_EXACT_COUNT" -eq "$((_ib_count+1))" ] && [ -n "$INI_EXACT_ID" ] &&
        [ "$INI_FILE_ID" = "$_ib_id" ] && [ "$INI_SHA" = "$_ib_sha" ] &&
        [ ! -L "$_ib_source" ] && [ "$INI_DST" -ef "$_ib_source" ] &&
        [ "$(ini_file_sha /proc/self/fd/0 <&6)" = "$_ib_lower_sha" ] || return 1
    _ib_lower=$(printf '%s\n' "$INI_COVER" | awk -v id="$INI_EXACT_ID" '$1!=id') || return 1
    [ "$_ib_lower" = "$_ib_cover" ]
}

# Activation is separate from the v3.1.0 mount receipt and never authorizes
# a bind. Scope it to the current kernel boot, receipt and visible INI token.
ini_boot_id() {
    IFS= read -r _ib_boot < /proc/sys/kernel/random/boot_id || return 1
    case "$_ib_boot" in *[!0-9a-f-]*) return 1 ;; esac
    case "$_ib_boot" in ????????-????-????-????-????????????) echo "$_ib_boot" ;; *) return 1 ;; esac
}

ini_activation_status() {
    INI_CONFIRM_TOKEN=$INI_TOKEN
    INI_ACTIVATION=unknown
    INI_ACT_REASON=unverified
    INI_ACT_RECORD=
    case "$INI_MOUNT:$INI_DECL" in
        own:ready)
            # Missing, stale or malformed evidence is unknown, not proof of a
            # failed activation. Its token is fresh for this boot only.
            INI_ACTIVATION=unknown
            INI_ACT_REASON=unverified
            _ia_boot=$(ini_boot_id 2>/dev/null) || _ia_boot=unavailable
            INI_CONFIRM_TOKEN=$(ini_hash_text "ini-confirm-v1|$INI_TOKEN|$_ia_boot|$INI_RECEIPT_FP|unverified") || INI_CONFIRM_TOKEN=$INI_TOKEN ;;
        unknown:*) INI_ACT_REASON=ownership_unknown; return 0 ;;
        *:ready) INI_ACT_REASON=external; return 0 ;;
        *) INI_ACT_REASON=not_declared; return 0 ;;
    esac
    _ia_path=$STATE_DIR/ini-activation
    [ -f "$_ia_path" ] && [ ! -L "$_ia_path" ] || return 0
    _ia_boot=$(ini_boot_id 2>/dev/null) || return 0
    _ia_line=$(awk 'NR!=1 || NF!=7 {exit 1} {print}' "$_ia_path" 2>/dev/null) || return 0
    read -r _ia_ver _ia_id _ia_receipt _ia_token _ia_nonce _ia_state _ia_reason <<EOF
$_ia_line
EOF
    [ "$_ia_ver" = v1 ] && [ "$_ia_id" = "$_ia_boot" ] && [ "$_ia_receipt" = "$INI_RECEIPT_FP" ] &&
        [ "$_ia_token" = "$INI_TOKEN" ] && [ "${#_ia_nonce}" = 8 ] || return 0
    case "$_ia_nonce" in *[!a-zA-Z0-9]*) return 0 ;; esac
    case "$_ia_state:$_ia_reason" in
        ready:verified|failed:hal_request|failed:hal_timeout|failed:hal_changed|failed:server_unavailable|failed:server_changed|failed:zygote_request|failed:zygote_timeout|failed:zygote_skipped|failed:interrupted) ;;
        pending:hal_wait|pending:zygote_delay|pending:zygote_wait)
            # The worker owns fd 7 through the last verification. A released
            # lock with no final result is an interruption, never success.
            _ia_lock=$STATE_DIR/declaration.lock
            if [ "${1:-}" = locked ] || { [ -f "$_ia_lock" ] && [ ! -L "$_ia_lock" ] && flock -n 0 <"$_ia_lock" 2>/dev/null; }; then
                _ia_state=failed; _ia_reason=interrupted
            fi ;;
        *) return 0 ;;
    esac
    # A previous failure's confirmation must not authorize another attempt
    # after a concurrent retry, even if both failed with the same reason.
    INI_CONFIRM_TOKEN=$(ini_hash_text "ini-activation-v1|$_ia_line|$_ia_state") || return 0
    INI_ACT_RECORD=$_ia_line
    INI_ACTIVATION=$_ia_state
    INI_ACT_REASON=$_ia_reason
}

ini_status() {
    _is_init=$(readlink /proc/1/ns/mnt 2>/dev/null) || _is_init=
    _is_self=$(readlink /proc/self/ns/mnt 2>/dev/null) || _is_self=
    if [ -z "$_is_init" ] || [ -z "$_is_self" ] || [ "$_is_init" != "$_is_self" ]; then
        _is_status=
        if [ -n "$_is_init" ] && [ -n "$_is_self" ] && [ "${1:-}" != init ]; then
            _is_status=$(/system/bin/nsenter -t 1 -m /system/bin/sh "$MODDIR/bin/ini-state.sh" status init 2>/dev/null) || _is_status=
        fi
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
        echo 'activation=unknown'
        echo 'activation_reason=namespace_unavailable'
        return 0
    fi
    ini_snapshot
    ini_activation_status
    echo "ini_mount=$INI_MOUNT"
    echo "ini_token=$INI_CONFIRM_TOKEN"
    echo "ini_bytes=$INI_BYTES"
    echo "ini_sha=$INI_SHA"
    echo "declaration=$INI_DECL"
    echo "activation=$INI_ACTIVATION"
    echo "activation_reason=$INI_ACT_REASON"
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
    umask 077
    _iw_tmp=$(mktemp "$INI_RECEIPT.XXXXXXXX") || return 1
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
    chmod 600 "$_iw_tmp" && [ ! -L "$_iw_source" ] && [ "$INI_DST" -ef "$_iw_source" ] &&
        [ "$(ini_file_id "$_iw_source")" = "$_iw_id" ] && [ "$(ini_file_sha "$_iw_source")" = "$_iw_sha" ] &&
        [ "$(ini_cover_records)" = "$INI_COVER" ] && [ "$(ini_receipt_fp)" = "$INI_RECEIPT_FP" ] &&
        mv -f "$_iw_tmp" "$INI_RECEIPT" || { rm -f "$_iw_tmp"; return 1; }
}

# Only retire a single source identified by a previously verified receipt.
# Scan one mountinfo per visible mount namespace, not just the INI's cover:
# a detached copy may still be bound elsewhere. Any incomplete scan vetoes GC.
ini_source_unmounted() {
    { stat -L -c '%i %n' /proc/[0-9]*/ns/mnt 2>/dev/null && echo __stat_ok__; } |
        awk -v name="${1##*/}" '
            $0=="__stat_ok__" {complete=1; next}
            NF!=2 || $1!~/^[1-9][0-9]*$/ || $2!~/(^|\/)[0-9]+\/ns\/mnt$/ {bad=1; next}
            /(^|\/)1\/ns\/mnt$/ {init=1}
            !seen[$1]++ {
                path=$2; sub(/ns\/mnt$/, "mountinfo", path); root=0
                while ((r=(getline line < path))>0) {
                    n=split(line,a," ")
                    if (n<10 || a[1]!~/^[1-9][0-9]*$/ || a[2]!~/^[0-9]+$/ || !index(line," - ") || index(line,name)) bad=1
                    if (a[5]=="/") root=1
                }
                close(path)
                if (r<0 || !root) bad=1
            }
            END {if (!complete || !init || bad) exit 1}' 2>/dev/null
}

ini_retire_source() {
    # source, dev:ino, digest, original prefix length/digest, expected live receipt
    [ "${1%/*}" = "$STATE_DIR" ] && [ ! -L "$STATE_DIR" ] || return 1
    case "${1##*/}" in vivo_config.memc.????????) ;; *) return 1 ;; esac
    case "${1##*.}" in *[!a-zA-Z0-9]*) return 1 ;; esac
    [ -f "$1" ] && [ ! -L "$1" ] && [ ! "$INI_DST" -ef "$1" ] &&
        [ "$(ini_file_id "$1")" = "$2" ] && [ "$(ini_file_sha "$1")" = "$3" ] || return 1
    _it_prefix=$(head -c "$4" "$1" | sha256sum) && [ "${_it_prefix%% *}" = "$5" ] || return 1
    _it_expected=$({ head -c "$4" "$1"; printf '\n[vivo.hardware.game.memc]\nversion=nova\nsdk_version=nova\n'; } | sha256sum)
    [ "${_it_expected%% *}" = "$3" ] && ini_source_unmounted "$1" || return 1
    for _it_ref in "$STATE_DIR"/*.receipt*; do
        [ ! -L "$_it_ref" ] || return 1
        [ -e "$_it_ref" ] || continue
        if [ "$_it_ref" = "$STATE_DIR/ini-retire.receipt" ]; then
            _it_candidate_fp=$(ini_file_sha "$_it_ref") || return 1
            _it_saved_receipt=$INI_RECEIPT
            INI_RECEIPT=$_it_ref
            ini_load_receipt retire || { INI_RECEIPT=$_it_saved_receipt; return 1; }
            _it_candidate_matches=0
            [ "$INI_OWN_SOURCE" = "$1" ] && [ "$INI_OWN_ID" = "$2" ] && [ "$INI_OWN_SHA" = "$3" ] && _it_candidate_matches=1
            INI_RECEIPT=$_it_saved_receipt
            [ "$_it_candidate_matches" = 1 ] && [ "$(ini_file_sha "$_it_ref")" = "$_it_candidate_fp" ] || return 1
            continue
        fi
        [ -f "$_it_ref" ] && awk -v name="${1##*/}" -v ident="$2" 'index($0,name) || $0=="source_id="ident {exit 1}' "$_it_ref" || return 1
    done
    [ "$(ini_receipt_fp)" = "$6" ] && [ ! -L "$1" ] && [ "$(stat -L -c '%d:%i:%h' "$1")" = "$2:1" ] &&
        [ "$(ini_file_sha "$1")" = "$3" ] && [ ! "$INI_DST" -ef "$1" ] && ini_source_unmounted "$1" &&
        [ ! -L "$1" ] && [ "$(stat -L -c '%d:%i:%h' "$1")" = "$2:1" ] && rm -f "$1" &&
        { [ ! -f "$STATE_DIR/ini-retire.receipt" ] || {
            [ ! -L "$STATE_DIR/ini-retire.receipt" ] && [ "$(ini_file_sha "$STATE_DIR/ini-retire.receipt")" = "$_it_candidate_fp" ] &&
                rm -f "$STATE_DIR/ini-retire.receipt";
        }; }
}

ini_retire_candidate_store() {
    [ -n "${OLD_SOURCE:-}" ] && [ "${PRE_RECEIPT:-absent}" != absent ] || return 0
    _ics_path=$STATE_DIR/ini-retire.receipt
    [ ! -L "$_ics_path" ] || return 1
    if [ -e "$_ics_path" ]; then
        _ics_saved=$INI_RECEIPT
        INI_RECEIPT=$_ics_path
        ini_load_receipt retire || { INI_RECEIPT=$_ics_saved; return 1; }
        [ "$INI_OWN_SOURCE" = "$OLD_SOURCE" ] && [ "$INI_OWN_ID" = "$OLD_ID" ] && [ "$INI_OWN_SHA" = "$OLD_SHA" ] || {
            INI_RECEIPT=$_ics_saved; return 1;
        }
        INI_RECEIPT=$_ics_saved
        return 0
    fi
    [ -f "$INI_RECEIPT" ] && [ ! -L "$INI_RECEIPT" ] && [ "$(ini_receipt_fp)" = "$PRE_RECEIPT" ] || return 1
    umask 077
    _ics_tmp=$(mktemp "$_ics_path.XXXXXXXX") || return 1
    cat "$INI_RECEIPT" > "$_ics_tmp" && chmod 600 "$_ics_tmp" && [ "$(ini_file_sha "$_ics_tmp")" = "$PRE_RECEIPT" ] &&
        [ "$(ini_receipt_fp)" = "$PRE_RECEIPT" ] && mv -f "$_ics_tmp" "$_ics_path" || { rm -f "$_ics_tmp"; return 1; }
}

ini_retire_candidate_load() {
    _icl_path=$STATE_DIR/ini-retire.receipt
    [ -f "$_icl_path" ] && [ ! -L "$_icl_path" ] || return 1
    _icl_main=$INI_RECEIPT
    INI_RECEIPT=$_icl_path
    ini_load_receipt retire || { INI_RECEIPT=$_icl_main; return 1; }
    OLD_SOURCE=$INI_OWN_SOURCE
    OLD_SHA=$INI_OWN_SHA
    OLD_ID=$INI_OWN_ID
    OLD_BYTES=$INI_BASELINE_BYTES
    OLD_PREFIX=$INI_BASELINE_SHA
    INI_RECEIPT=$_icl_main
    [ -n "$OLD_SOURCE" ]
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
    [ -n "${STATE_DIR:-}" ] && [ ! -L "$STATE_DIR" ] || { echo 'ERROR: invalid INI state directory'; return 1; }
    INI_RECEIPT=$STATE_DIR/ini-own.receipt
    if [ ! -e "$INI_RECEIPT" ]; then
        ini_snapshot
        case "$INI_MOUNT" in
            none) echo ini_restore=none; return 0 ;;
            foreign) echo ini_restore=foreign_untouched; return 0 ;;
            *) echo 'ERROR: INI mount ownership is unknown; left unchanged. 请整机重启后重试。'; return 1 ;;
        esac
    fi
    [ -f "$INI_RECEIPT" ] && [ ! -L "$INI_RECEIPT" ] || { echo 'ERROR: INI ownership receipt is not a regular file'; return 1; }
    exec 7<>"$STATE_DIR/declaration.lock" || { echo 'ERROR: cannot open declaration lock for INI restore'; return 1; }
    flock -x 0 <&7 || { echo 'ERROR: declaration lock failed for INI restore'; return 1; }
    ini_snapshot
    case "$INI_MOUNT" in
        none) echo ini_restore=none; return 0 ;;
        foreign) echo ini_restore=foreign_untouched; return 0 ;;
    esac
    if [ "$INI_MOUNT" != own ] || [ "$INI_RECEIPT_FP" != "$(ini_receipt_fp)" ] ||
       [ "$INI_COVER" != "$(ini_cover_records)" ] || [ ! "$INI_DST" -ef "$INI_OWN_SOURCE" ]; then
        echo 'ERROR: current vivo_config top mount no longer matches the module receipt; left unchanged. 请整机重启后重试。'
        return 1
    fi
    _ir_source=$INI_OWN_SOURCE
    _ir_receipt=$INI_RECEIPT_FP
    _ir_sha=$INI_OWN_SHA
    _ir_id=$INI_OWN_ID
    _ir_baseline_token=$INI_BASELINE_TOKEN
    _ir_baseline_mount=$INI_BASELINE_MOUNT
    _ir_baseline_sha=$INI_BASELINE_SHA
    _ir_baseline_bytes=$INI_BASELINE_BYTES
    _ir_baseline_id=$INI_BASELINE_ID
    umount "$INI_DST" || { echo 'ERROR: could not remove the verified module-owned top mount'; return 1; }
    ini_snapshot
    [ "$INI_RECEIPT_FP" = "$_ir_receipt" ] || { echo 'ERROR: ownership receipt changed during restore'; return 1; }
    if [ "$INI_TOKEN" = "$_ir_baseline_token" ] && [ "$INI_MOUNT" = "$_ir_baseline_mount" ] &&
       [ "$INI_SHA" = "$_ir_baseline_sha" ] && [ "$INI_BYTES" = "$_ir_baseline_bytes" ] && [ "$INI_FILE_ID" = "$_ir_baseline_id" ]; then
        rm -f "$INI_RECEIPT" || { echo 'ERROR: exposed baseline verified but receipt cleanup failed'; return 1; }
        ini_retire_source "$_ir_source" "$_ir_id" "$_ir_sha" "$_ir_baseline_bytes" "$_ir_baseline_sha" absent ||
            echo "INI source retained: $_ir_source" >&2
        echo ini_restore=verified
        return 0
    fi
    # A third party may have changed the hidden layer. Re-cover it with our
    # verified source so restore does not unexpectedly expose a changed view.
    ini_prepare_bind "$_ir_source" && [ "$_ib_sha" = "$_ir_sha" ] && [ "$_ib_id" = "$_ir_id" ] &&
        mount --bind "$_ir_source" "$INI_DST" || { echo 'ERROR: lower INI changed and module overlay could not be restored'; return 1; }
    ini_verify_bind || {
        echo 'ERROR: rebound INI overlay ownership could not be verified'
        return 1
    }
    exec 6<&-
    ini_write_receipt "$_ir_source" "$_ir_sha" "$_ir_id" "$INI_EXACT_FP" \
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
        status) ini_status "${2:-}" ;;
        restore) ini_restore ;;
        *) echo 'ERROR: unsupported ini-state command' ; exit 2 ;;
    esac
fi
