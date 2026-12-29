#!/system/bin/sh
# PD2337 only. No writes on status/games. Existing Fold2/Fold6 dispatch remains independent.
v3_compatible() {
    [ "$PROFILE" = xfold3pro ] || return 1
    [ "${MAIN_USER:-unknown}" = 1 ] || return 1
    _vc_sdk=$(getprop ro.build.version.sdk) && [ "$_vc_sdk" = 37 ] || return 1
    _vc_overseas=$(getprop ro.vivo.product.overseas) && [ "$_vc_overseas" = no ] || return 1
    _vc_ic=$(getprop persist.vivo.displayic.ver) && [ "$_vc_ic" = NT72327_IC3.0_V3.5 ] || return 1
    # APK 版本只记日志。实际写入仍须通过对应数据库和应用归属检查。
    _vc_extic=$(cat /sys/lcm/extic_enable 2>/dev/null) || return 1
    case "$_vc_extic" in 1|01) return 0 ;; *) return 1 ;; esac
}

v3_display_path() {
    if ! awk '
        {sub(/\r$/, ""); sub(/[;#].*$/, ""); gsub(/[ \t]/, "")}
        /^\[/ {section=($0=="[vivo.hardware.game.aisr]"); if(section) n++; next}
        section && /^version=/ {version=substr($0,9)}
        END {exit !(n==1 && version=="nova")}' /proc/1/root/vendor/etc/vivo_config.ini 2>/dev/null; then
        echo unknown; return
    fi
    if ! v3_db_file "$DB" || { [ -e "$SR_DB" ] && ! v3_db_file "$SR_DB"; }; then
        echo unknown; return
    fi
    v3_sr_path
}

v3_db_file() {
    [ -f "$1" ] && [ -s "$1" ] || return 1
    for _vf in "$1" "$1-wal" "$1-shm" "$1-journal"; do
        [ ! -L "$_vf" ] || return 1
        [ ! -e "$_vf" ] || { [ -f "$_vf" ] && [ "$(stat -c '%u:%g' "$_vf")" = 1000:1000 ]; } || return 1
    done
}

# 不信任前端系统标记。仅手动导入及联动允许系统包；接管（含备份前后复核）默认只查第三方。
V3_CHECKED_PKG=
v3_target() {
    V3_INSTANCE=; V3_CHECKED_PKG=
    vs_valid_pkg "$1" && [ "${#1}" -le 220 ] || return 1
    case "$1" in com.vivo.gamecube|com.vivo.gamewatch) return 1 ;; esac
    _vt_kinds=-3
    if [ "${2:-}" = include-system ]; then
        _vt_kinds='-3 -s'
        case "$1" in com.android.camera|com.vivo.gallery) _vt_kinds=-s ;; esac
    fi
    for _vt_kind in $_vt_kinds; do
        _vt_rows=$(pm list packages -U "$_vt_kind" --user 0 "$1" 2>/dev/null) || return 1
        _vt_uid=$(awk -v p="package:$1" '
          $1==p {if (++n!=1 || $2!~/^uid:[1-9][0-9]*$/) exit 1; print substr($2,5)}' <<UID_ROWS
$_vt_rows
UID_ROWS
        ) || return 1
        [ -z "$_vt_uid" ] || break
    done
    # 系统应用可能共用低 UID。只以包名查找启动项和写库，UID 仅用于核实主用户安装实例。
    [ -n "$_vt_uid" ] && [ "${#_vt_uid}" -le 5 ] || return 1
    [ "$_vt_kind" = -s ] || [ "$_vt_uid" -ge 10000 ] || return 1
    _vt_launch=$(cmd package resolve-activity --brief --user 0 -a android.intent.action.MAIN -c android.intent.category.LAUNCHER -p "$1" 2>/dev/null) || return 1
    case "${_vt_launch##*$'\n'}" in "$1"/?*) : ;; *) return 1 ;; esac
    _vt_first=$({ dumpsys package "$1" 2>/dev/null && echo __target_ok__; } | awk '
      {complete=($0=="__target_ok__")}
      $1=="User" && $2~/^[0-9]+:$/ {hit=($2=="0:" && !seen++ && / installed=true( |$)/ && / hidden=false( |$)/ && / suspended=false( |$)/)}
      hit && $1~/^firstInstallTime=[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]$/ && $2~/^[0-9][0-9]:[0-9][0-9]:[0-9][0-9]$/ {first=$1 " " $2; hit=0}
      END {if (complete && first!="") print first}')
    [ -n "$_vt_first" ] || return 1
    V3_INSTANCE=$(printf '%s\n' "$1" "$_vt_uid" "$_vt_first" | sha256sum | awk '{print $1}')
    [ "${#V3_INSTANCE}" = 64 ] || return 1
    V3_CHECKED_PKG=$1
}

# Batched list view. Writers re-check the complete receipt and installation
# instance immediately before acting, even when a client holds a stale view.
v3_receipts() {
    _vr_dbid=$(vs_db_identity) || return 1
    _vr_mino=; _vr_mver=
    if v3_db_file "$MEMBER_DB"; then
        _vr_mino=$(stat -c '%i' "$MEMBER_DB" 2>/dev/null) || _vr_mino=
        _vr_mver=$(read_db "$MEMBER_DB" 'PRAGMA schema_version;' 2>/dev/null) || _vr_mver=
    fi
    for _vr_type in sr members; do
        _vr_root=$STATE_DIR/$_vr_type
        [ ! -L "$_vr_root" ] && [ ! -L "$_vr_root/.pending" ] || return 1
        for _vr_file in "$_vr_root"/* "$_vr_root"/.pending/*; do
            [ -e "$_vr_file" ] || [ -L "$_vr_file" ] || continue
            _vr_pkg=${_vr_file##*/}
            [ -z "${1:-}" ] || [ "$_vr_pkg" = "$1" ] || continue
            frame_pkg_ok "$_vr_pkg" || continue
            _vr_id=; _vr_instance=; _vr_key=; _vr_tail=
            if [ "$_vr_file" = "$_vr_root/$_vr_pkg" ] && [ -f "$_vr_file" ] && [ ! -L "$_vr_file" ]; then
                IFS=' ' read -r _vr_id _vr_instance _vr_key _vr_tail < "$_vr_file" || _vr_id=
                if [ "$_vr_type" = members ]; then
                    [ "$_vr_key" = "$PROFILE" ] && [ "$_vr_tail" = "$_vr_mino $_vr_mver" ] || _vr_id=bad
                else
                    [ "$_vr_tail" = "$_vr_dbid" ] || _vr_id=bad
                    case "$_vr_key" in ''|*[!0-9A-F]*) _vr_id=bad; _vr_key= ;; esac
                fi
            fi
            case "$_vr_id" in ''|0*|*[!0-9]*) _vr_id=bad ;; esac
            [ "${#_vr_instance}" = 64 ] || _vr_id=bad
            printf '%s\t%s\t%s\t%s\n' "$_vr_type" "$_vr_pkg" "$_vr_id" "$_vr_key"
        done
    done
    for _vr_file in "$STATE_DIR"/frame/*; do
        [ -e "$_vr_file" ] || [ -L "$_vr_file" ] || continue
        _vr_pkg=${_vr_file##*/}; frame_pkg_ok "$_vr_pkg" || continue
        [ -z "${1:-}" ] || [ "$_vr_pkg" = "$1" ] || continue
        if read_frame_state "$_vr_pkg"; then
            printf 'frame\t%s\t%s\t%s\t%s\t%.0f\t%.0f\t%s\n' "$_vr_pkg" "$FS_BOOST" "$FS_POWER" "$FS_THERMAL" "$FRAME_HOT" "$FRAME_COOL" "$FS_ENABLED"
        else
            printf 'frame\t%s\tbad\n' "$_vr_pkg"
        fi
    done
}

v3_games() (
    set -o pipefail || exit 1
    # Only shell functions receive the inventory. A normal member-history
    # projection already exceeds Android's single-argument limit for printf.
    case "$#" in 0) : ;; 1) frame_pkg_ok "$1" || die '无效包名' ;; *) die '回读参数数量不符' ;; esac
    if [ "$#" -eq 1 ]; then _vg_installed=$1
    else _vg_installed=$(installed) || die '安装包读取失败'; fi
    _vg_base=$(list_games "$_vg_installed") || die '插帧名单读取失败'
    _vg_own=$(v3_receipts "$@") || die '记录目录异常，未修改名单'
    _vg_camera=legacy
    if [ "${1:-com.android.camera}" = com.android.camera ] && [ -s "$STATE_DIR/imports/com.android.camera" ]; then
        if camera_import_current; then _vg_camera=current; else _vg_camera=conflict; fi
    fi
    _vg_member_ok=0; _vg_member=
    if v3_db_file "$MEMBER_DB" && [ "$(read_db "$MEMBER_DB" 'PRAGMA user_version;' 2>/dev/null)" = 18 ]; then
        if _vg_member=$(read_db "$MEMBER_DB" "SELECT 'member'||char(9)||package_name||char(9)||_id||char(9)||(visiable IS 0 AND data_1 IS NULL) FROM supportGamesTable
            UNION ALL SELECT 'history'||char(9)||package_name FROM operatedSupportGamesTable
            UNION ALL SELECT 'removed'||char(9)||package_name FROM removedGamesTable;" 2>/dev/null); then _vg_member_ok=1
        else die '成员历史记录读取失败'; fi
    fi
    _vg_sr=$(read_db "$DB" "SELECT 'resolution'||char(9)||pkg_name||char(9)||game_id||char(9)||coalesce(($vs_sig),0)||char(9)||hex(label) FROM game_dimen WHERE function='super_resolution' AND pkg_name IS NOT NULL;") || die '超分资格读取失败'
    _vg_fi=$(read_db "$FRAME_DB" "SELECT 'actual'||char(9)||pkg_name||char(9)||
        CASE boost_frame_values WHEN '[]' THEN 'off'
        WHEN '[{\"a\":60,\"b\":60,\"c\":120},{\"a\":30,\"b\":30,\"c\":60}]' THEN 'dual'
        WHEN '[{\"a\":60,\"b\":60,\"c\":120}]' THEN '60-120' WHEN '[{\"a\":30,\"b\":30,\"c\":60}]' THEN '30-60'
        WHEN '[{\"a\":30,\"b\":30,\"c\":120}]' THEN '30-120' WHEN '[{\"a\":60,\"b\":40,\"c\":120}]' THEN '40-120'
        WHEN '[{\"a\":60,\"b\":45,\"c\":90}]' THEN '45-90' ELSE 'unknown' END||char(9)||
        CASE opti_power_values WHEN '[]' THEN 'off' WHEN '[{\"a\":60,\"b\":30,\"c\":60}]' THEN 'on' ELSE 'unknown' END||char(9)||
        over_heat_temperature||char(9)||cool_down_temperature||char(9)||temperature_type||char(9)||
        (channel IS '#' AND game_index IS 9)||char(9)||support_sdk FROM frame_inter_support_game WHERE pkg_name IS NOT NULL;") || die '插帧参数读取失败'
    _vg_current=; _vg_req=$(settings get system gamecube_frame_interpolation 2>/dev/null)
    case "$_vg_req" in
        1:*:*:*:*) _vg_pid=${_vg_req#*:*:}; _vg_pid=${_vg_pid%%:*}
            case "$_vg_pid" in ''|0*|*[!0-9]*) : ;; *) _vg_current=$(tr '\000' '\n' 2>/dev/null < "/proc/$_vg_pid/cmdline" | head -n 1) ;; esac ;;
    esac
    awk -F '\t' -v available="$_vg_member_ok" -v current="$_vg_current" -v camera="$_vg_camera" '
        BEGIN {OFS="\t"}
        $0=="--states" {phase=1; next} $0=="--games" {phase=2; next} !NF {next}
        phase==0 {installed[$1]=1; next}
        phase==1 && $2 in installed {
            p=$2
            if ($1=="member") {mid[p]=$3; clean[p]=$4}
            if ($1=="history") hist[p]=1
            if ($1=="removed") removed[p]=1
            if ($1=="members") {own[p]=$3; extra[p]=1}
            if ($1=="resolution") {sid[p]=$3; sig[p]=$4; scount[p]++; label[p]="x" $5}
            if ($1=="sr") {sr[p]=$3; extra[p]=1; check[p]="x" $4}
            if ($1=="actual") {boost[p]=$3; power[p]=$4; hot[p]=$5; cool[p]=$6; kind[p]=$7; matchFi[p]=$8; sdk[p]=$9; count[p]++}
            if ($1=="frame") {saved[p]=$3; ps[p]=$4; policy[p]=$5; hs[p]=$6; cs[p]=$7; enabled[p]=$8}
            next
        }
        phase==2 && $1 in installed {base[$1]=$0; order[++n]=$1; next}
        END {
          if (phase!=2) exit 2
          for(p in extra) if(!(p in base)) {base[p]=p OFS p OFS "none" OFS "extra"; order[++n]=p}
          for(i=1;i<=n;i++) {
            p=order[i]; split(base[p],f,"\t"); b=boost[p]; e=power[p]; t="unknown"; h=c="-"; link="ok"
            fi="unknown"; managed=(f[4] ~ /(^| )managed( |$)/)
            if(p=="com.android.camera" && camera=="conflict") link="conflict"
            if(f[4]=="extra") {b=e="off"}
            else if(count[p]!=1) {b=e="unknown"; if(count[p]>1) link="conflict"}
            else if(kind[p]==0 && hot[p]==-1 && cool[p]==-1) t="stock"
            if(p=="com.android.camera" && camera!="current" && managed) {
              # 旧空登记只允许显式移除，不把历史档位显示成已启用。
              fi="unknown"
            } else if(p in saved) {
              paused=(enabled[p]=="off")
              if (!managed || count[p]!=1 || !matchFi[p] || sdk[p]!=0 || saved[p]=="bad" ||
                  (paused ? (b!="off" || e!="off") : (enabled[p]!="on" || saved[p]!=b || ps[p]!=e)) ||
                  hot[p]!=hs[p]+0 || cool[p]!=cs[p]+0 || kind[p]!=0) link="conflict"
              else {
                fi=enabled[p]; b=saved[p]; e=ps[p]; t=policy[p]
                if(t!="stock") {h=hs[p]; c=cs[p]}
              }
            } else if(managed && count[p]==1) {
              # 双空没有有效暂停记录时不能当成可恢复的配置。
              if (!matchFi[p] || b=="unknown" || e=="unknown" || (b=="off" && e=="off") || t!="stock") link="conflict"
              else fi="on"
            }
            m=available!=1?"unknown":(p in mid?"existing":((p in hist || p in removed)?"conflict":"absent"))
            if(p in own) {
              # An otherwise matching row with OEM operation history is read-only.
              # Never clear an independent FI/SR conflict, pending intent or removal marker.
              if (available!=1 || !(p in mid) || own[p]=="bad" || ("id" own[p])!=("id" mid[p]) || clean[p]!=1 || p in removed) {
                m="conflict"; link="conflict"
              } else if (!(p in hist)) {
                m="owned"; if(link=="ok") link="pending"
              }
            }
            r=(p in sid?"vendor":"off")
            if(p in sr) {
              if(sr[p]==sid[p] && sig[p]==1 && scount[p]==1 && check[p]==label[p]) r="owned"
              else {r="unknown"; link="conflict"}
            }
            print base[p],b,e,t,h,c,r,m,link,(p==current?"active":"unknown"),fi
          }
        }' <<EOF || die '无法生成应用状态摘要'
$_vg_installed
--states
$_vg_member
$_vg_sr
$_vg_fi
$_vg_own
--games
$_vg_base
EOF
)
