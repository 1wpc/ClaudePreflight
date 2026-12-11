#!/bin/sh
# Clash Verge Rev restore workflow example. Supply paths for your own backup and account.
set -u
umask 077
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
unset HTTPS_PROXY https_proxy HTTP_PROXY http_proxy ALL_PROXY all_proxy NO_PROXY no_proxy
account="${CLASH_REAPPLY_ACCOUNT:?Set CLASH_REAPPLY_ACCOUNT to the local macOS account}"
home="${CLASH_REAPPLY_HOME:?Set CLASH_REAPPLY_HOME to the local account home directory}"
uid=$(/usr/bin/id -u "$account") || exit 1
who=$(/usr/bin/id -u)
assets="$home/Library/Application Support/clash-guard-reapply"
app='/Applications/Clash Verge.app'
config="$home/Library/Application Support/io.github.clash-verge-rev.clash-verge-rev"
base="$home/clash-guard-backup"
launcher="$home/Desktop/恢复 Clash 最新配置.sh"
emergency="$home/Desktop/断网急救.txt"
original="${CLASH_REAPPLY_RESTORE_SCRIPT:?Set CLASH_REAPPLY_RESTORE_SCRIPT to the original restore script}"
guard='/Library/Application Support/clash-guard'
job='system/local.clash-guard'
anchor='com.apple/clash-guard'
plist='/Library/LaunchDaemons/local.clash-guard.plist'

say() {
    line_time=$(/bin/date '+%F %T')
    if [ -n "${root_log:-}" ]; then
        printf '%s %s\n' "$line_time" "$*" | /usr/bin/tee -a "$root_log"
    else
        printf '%s %s\n' "$line_time" "$*"
    fi
}
fail() { say "$*" >&2; exit 1; }
acquire_lock() {
    lock="$assets/.apply.lock"
    user /bin/mkdir -m 700 "$lock" 2>/dev/null || fail "另一个重配或还原程序正在运行。"
    trap release_lock EXIT
}
release_lock() {
    if [ -n "${lock:-}" ]; then user /bin/rmdir "$lock" 2>/dev/null || :; fi
}
user() {
    if [ "$who" -eq 0 ]; then
        /bin/launchctl asuser "$uid" /usr/bin/sudo -n -H -u "$account" /usr/bin/env HOME="$home" "$@"
    else
        "$@"
    fi
}
profile() { user /usr/bin/ruby "$assets/profile.rb" "$@"; }
running() { /usr/bin/pgrep -u "$uid" -x clash-verge >/dev/null 2>&1; }
port() { user /usr/bin/nc -z -G 1 127.0.0.1 7897 </dev/null >/dev/null 2>&1; }
open_client() { user /usr/bin/open -a "$app"; }
stop_client() {
    if running; then /usr/bin/pkill -TERM -u "$uid" -x clash-verge || return 1; fi
    stop_wait=0
    while running && [ "$stop_wait" -lt 15 ]; do
        /bin/sleep 1
        stop_wait=$((stop_wait + 1))
    done
    ! running
}
route_tun() {
    [ "$(/sbin/route -n get 1.1.1.1 2>/dev/null | /usr/bin/awk '/interface:/{print $2;exit}')" = utun1024 ]
}
https_status() {
    user /usr/bin/curl -q -4 --noproxy '*' -sS --connect-timeout 3 --max-time 6 -o /dev/null -w '%{http_code}' "$1" 2>/dev/null
}
network() {
    running && port && route_tun || return 1
    trace=$(user /usr/bin/curl -q -4 --noproxy '*' -fsS --connect-timeout 3 --max-time 5 'https://www.cloudflare.com/cdn-cgi/trace' 2>/dev/null) || return 1
    printf '%s\n' "$trace" | /usr/bin/grep -q '^loc=US$' || return 1
    claude=$(https_status 'https://claude.ai/') || return 1
    baidu=$(https_status 'https://www.baidu.com/') || return 1
    case "$claude:$baidu" in
        2??:2??|2??:3??|3??:2??|3??:3??|403:2??|403:3??)
            say "普通用户网络验收通过：美国出口，Claude HTTP ${claude}，百度 HTTP ${baidu}。"
            return 0 ;;
    esac
    return 1
}
ready() {
    deadline=$(( $(/bin/date +%s) + 120 ))
    while [ "$(/bin/date +%s)" -lt "$deadline" ]; do
        if running && port && route_tun && profile select >/dev/null 2>&1 && network; then
            [ "$(/bin/date +%s)" -le "$deadline" ] && return 0
        fi
        /bin/sleep 2
    done
    return 1
}
old_network() {
    restored_by=$(( $(/bin/date +%s) + 55 ))
    while [ "$(/bin/date +%s)" -lt "$restored_by" ]; do
        if running && port &&
            user /usr/bin/curl -q -4 --noproxy '' --proxy http://127.0.0.1:7897 -fsS                 --connect-timeout 3 --max-time 5 'https://www.cloudflare.com/cdn-cgi/trace' >/dev/null 2>&1; then
            say '已重新打开客户端，原有本地代理端口可联网。'
            return 0
        fi
        /bin/sleep 2
    done
    return 1
}
reopen_old() {
    open_client && old_network && return 0
    say '第一次重开未通过，等待原监听退出并再开一次。'
    if stop_client; then
        port_wait=0
        while port && [ "$port_wait" -lt 15 ]; do /bin/sleep 1; port_wait=$((port_wait+1)); done
    fi
    open_client && old_network
}
write_emergency() {
    emergency_new=$(/usr/bin/mktemp "$emergency.new.XXXXXX") || return 1
    /bin/cat >"$emergency_new" <<EOF
断网急救 · Clash Verge Rev · Wi-Fi（en0）

① 先打开 Clash Verge 等一分钟。
open -a "/Applications/Clash Verge.app"

② 如果还不通，先解除断网开关，再从最早备份还原。
sudo sh "/Library/Application Support/clash-guard/off.sh"
sudo sh "$original"

本次配置前的备份：
sudo sh "$1/restore.sh"

③ 如果解除脚本还不存在，逐条执行。提示服务不存在时仍执行下一条。
sudo launchctl bootout system/local.clash-guard
sudo pfctl -a com.apple/clash-guard -F all

④ 如果 Wi-Fi 系统代理还指向停止监听的端口，逐条关闭。
sudo networksetup -setwebproxystate "Wi-Fi" off
sudo networksetup -setsecurewebproxystate "Wi-Fi" off
sudo networksetup -setsocksfirewallproxystate "Wi-Fi" off
sudo networksetup -setautoproxystate "Wi-Fi" off
sudo networksetup -setproxyautodiscovery "Wi-Fi" off

⑤ 网络恢复后，可通过下面的命令恢复已验收的最新配置。若还遇到问题，
回到原对话说「网断过，先查现状再继续」。密码只在终端里输入。
sudo sh "$launcher"
EOF
    /bin/mv -f "$emergency_new" "$emergency"
}
backup_config() {
    previous_guard=$1
    [ -d "$config" ] && [ -r "$original" ] && [ -r "$launcher" ] || fail '缺少原配置、急救还原文件或桌面脚本。'
    /bin/mkdir -p -m 700 "$base" || exit 1
    new_backup=$(/usr/bin/mktemp -d "$base/$(/bin/date '+%Y-%m-%d_%H%M%S').XXXXXX") || exit 1
    /usr/bin/ditto "$config" "$new_backup/config" || fail '配置目录备份失败。'
    for item in verge.yaml config.yaml clash-verge.yaml profiles.yaml; do
        [ -s "$new_backup/config/$item" ] || fail '备份校验失败。'
    done
    /bin/cp "$launcher" "$new_backup/restore.sh" || exit 1
    printf '%s\n' "$previous_guard" >"$new_backup/guard-before" || exit 1
    /bin/cp "$emergency" "$new_backup/emergency-before.txt" 2>/dev/null || :
    write_emergency "$new_backup" || fail '写入断网急救文件失败，配置尚未修改。'
    printf '%s\n' "$new_backup"
}
rollback_user() {
    rollback_ok=0
    if stop_client; then
        if [ -f "$1/stage/writes-started" ]; then profile rollback "$1" || rollback_ok=1; fi
    else
        say '回滚时无法退出 Clash，跳过覆盖以防回写冲突。'
        rollback_ok=1
    fi
    reopen_old || rollback_ok=1
    return "$rollback_ok"
}
apply_user() {
    current=$1
    say "完整备份和独立还原命令已写入 $current"
    if profile verify >/dev/null 2>&1 && network; then
        say '现有 Clash 配置已是验收过的版本，无需重启。'
        return 0
    fi
    profile prepare "$current" || return 1
    profile delay || { say '原跳板未测速通过，保持配置。'; return 1; }
    profile unchanged "$current" || { say '当前配置刚被写回，保持配置并请重跑。'; return 1; }
    changed=0
    user_failure() {
        trap - EXIT HUP INT TERM
        say '应用或网络验证失败，正在恢复这次改动。'
        if [ "$changed" -eq 1 ]; then rollback_user "$current" || say '自动回滚未完全验证，请使用桌面急救。'
        else reopen_old || say '未确认旧代理已恢复，请使用桌面急救。'
        fi
        release_lock
        exit 1
    }
    trap user_failure EXIT
    trap 'exit 130' HUP INT TERM
    say '准备退出 Clash，再应用覆写并重开。'
    stop_client || exit 1
    profile unchanged "$current" || exit 1
    changed=1
    profile apply "$current" || exit 1
    open_client || exit 1
    ready || exit 1
    trap - HUP INT TERM
    trap release_lock EXIT
    say 'Clash 分流配置已恢复，订阅文件未修改。'
}

pf_active() {
    /sbin/pfctl -s info 2>/dev/null | /usr/bin/grep -Eq '^Status: Enabled' &&
    /sbin/pfctl -a "$anchor" -sr 2>/dev/null | /usr/bin/grep -q 'clash-guard-block-v1' &&
    /bin/launchctl print "$job" >/dev/null 2>&1 && [ -f "$guard/armed" ]
}
guard_preflight() {
    /sbin/pfctl -sr 2>/dev/null | /usr/bin/grep -Eq '^anchor "com\.apple/\*"([[:space:]]|$)' || return 1
    if /sbin/pfctl -sr 2>/dev/null | /usr/bin/grep -Eq '^pass .* quick([[:space:]]|$)'; then return 1; fi
    # Refuse to interfere with another PF consumer's existing flow states.
    if /sbin/pfctl -s info 2>/dev/null | /usr/bin/grep -Eq '^Status: Enabled'; then
        alive_states=$(/sbin/pfctl -ss 2>/dev/null) || return 1
        [ -z "$alive_states" ] || return 1
    fi
    [ -z "$(/sbin/pfctl -a "$anchor" -sr 2>/dev/null)" ] || return 1
    ! /bin/launchctl print "$job" >/dev/null 2>&1
}
prepare_guard_assets() {
    # Copy before comparing pinned hashes so only the checked bytes can reach root-owned paths.
    root_stage=$(/usr/bin/mktemp -d /private/tmp/clash-guard-reapply.XXXXXX) || return 1
    for file in pf.rules watch.sh off.sh local.clash-guard.plist; do
        /bin/cp "$assets/pf/$file" "$root_stage/$file" || return 1
    done
    (
        cd "$root_stage" || exit 1
        /usr/bin/shasum -a 256 -c <<'HASHES'
c027d10f07d4f318adf2984e3b1103af2a20f0a72b83ebbee3d48147804ba4a8  pf.rules
c61a155a2fd14df15fce4f684b18712181b9403f12c327cda97aa7b1e776dfc6  watch.sh
6d5084ae378163c8aaefdf84f8bc93d035c632cdb08672f13de59315b87c5d12  off.sh
0161796714bca1f17620478253c4fdb696418e6eb2a0cc29bd1e88b6f524f8a6  local.clash-guard.plist
HASHES
    ) &&
        /sbin/pfctl -n -a "$anchor" -f "$root_stage/pf.rules"
}
arm_guard() {
    route_tun && /usr/bin/pgrep -u 0 -x verge-mihomo >/dev/null 2>&1 || return 1
    /usr/bin/install -d -o root -g wheel -m 0755 "$guard" &&
    /usr/bin/install -o root -g wheel -m 0755 "$root_stage/off.sh" "$guard/off.sh" &&
    /usr/bin/install -o root -g wheel -m 0755 "$root_stage/watch.sh" "$guard/watch.sh" &&
    /usr/bin/install -o root -g wheel -m 0644 "$root_stage/pf.rules" "$guard/pf.rules" &&
    /usr/bin/install -o root -g wheel -m 0644 "$root_stage/local.clash-guard.plist" "$plist" &&
    /usr/bin/touch "$guard/armed" && /bin/launchctl enable "$job" &&
    /bin/launchctl bootstrap system "$plist" || return 1
    pf_wait=0
    while ! pf_active && [ "$pf_wait" -lt 17 ]; do /bin/sleep 1; pf_wait=$((pf_wait+1)); done
    pf_active
}
guard_off() {
    if [ -x "$guard/off.sh" ]; then /bin/sh "$guard/off.sh"
    else
        /bin/launchctl bootout "$job" >/dev/null 2>&1 || :
        /sbin/pfctl -a "$anchor" -F all
    fi
}
restore_full() {
    previous=$1
    [ -d "$previous/config" ] && [ -r "$previous/guard-before" ] || fail '备份不完整。'
    log_restore="$previous/restore.log"
    exec 3>&1
    exec >>"$log_restore" 2>&1
    restored=0
    was=$(/bin/cat "$previous/guard-before")
    prepared=
    if [ "$was" = active ] && ! pf_active; then
        prepare_guard_assets && prepared=1 || restored=1
    fi
    if [ "$was" = inactive ]; then guard_off || restored=1; fi
    if ! stop_client; then
        say '客户端未退出，跳过覆盖。'; restored=1
    else
        restore_stage=$(user /usr/bin/mktemp -d "$config.restore.XXXXXX") || restore_stage=''
        if [ -n "$restore_stage" ] && user /usr/bin/ditto "$previous/config" "$restore_stage"; then
            former="$previous/replaced-$(/bin/date '+%Y%m%d-%H%M%S')-$$"
            if user /bin/mv "$config" "$former"; then
                user /bin/mv "$restore_stage" "$config" ||
                    { user /bin/mv "$former" "$config"; restored=1; }
            else restored=1
            fi
        else restored=1
        fi
    fi
    if ! reopen_old; then
        say '原代理端口未确认。'; restored=1
        for command in -setwebproxystate -setsecurewebproxystate -setsocksfirewallproxystate -setautoproxystate -setproxyautodiscovery; do
            /usr/sbin/networksetup "$command" 'Wi-Fi' off || :
        done
    fi
    if [ "$was" = active ] && ! pf_active; then
        if [ -n "$prepared" ] && guard_preflight && ready && arm_guard && network; then
            say '已恢复断网开关。'
        else
            guard_off || :
            say '断网开关未恢复。'; restored=1
        fi
    fi
    printf '还原结果 %s，日志 %s\n' "$restored" "$log_restore" >&3
    exit "$restored"
}

[ "$who" -eq "$uid" ] || [ "$who" -eq 0 ] || fail '请在这台 Mac 的 wang 登录会话运行。'
case "${0##*/}" in
    restore.sh)
        [ "$who" -eq 0 ] || fail '在终端用 sudo sh 运行该还原脚本。'
        acquire_lock
        restore_full "$(/usr/bin/dirname "$0")" ;;
esac
case "${1:-}" in
    --check-syntax)
        /usr/bin/ruby -c "$assets/profile.rb" &&
        /sbin/pfctl -n -a "$anchor" -f "$assets/pf/pf.rules"
        exit $? ;;
    --user-backup)
        [ "$who" -eq "$uid" ] || exit 1
        case "${2:-}" in active|inactive) backup_config "$2" ;; *) exit 1 ;; esac
        exit $? ;;
    --user-apply)
        [ "$who" -eq "$uid" ] && [ -d "${2:-}/config" ] || exit 1
        apply_user "$2"
        exit $? ;;
    --user-only)
        [ "$who" -eq "$uid" ] || exit 1
        acquire_lock
        before=inactive
        if /bin/launchctl print "$job" >/dev/null 2>&1 && [ -f "$guard/armed" ]; then before=active; fi
        if [ -n "${2:-}" ]; then
            snapshot=$2
            case "$snapshot" in "$base"/20*) ;; *) fail '备份路径不符。' ;; esac
            [ -d "$snapshot/config" ] && [ -r "$snapshot/restore.sh" ] &&
                [ "$(/bin/cat "$snapshot/guard-before")" = "$before" ] || fail '指定备份未通过检查。'
        else
            snapshot=$(backup_config "$before") || exit 1
        fi
        exec 3>&1
        exec >>"$snapshot/apply.log" 2>&1
        if apply_user "$snapshot"; then
            printf '%s\n' success >"$snapshot/result"
            printf '%s\n' "$snapshot" >"$assets/last-applied"
            say "已恢复配置；管理员部分请用 sudo sh \"$launcher\"。" >&3
            exit 0
        fi
        printf '%s\n' failed >"$snapshot/result"
        say "恢复未通过，查看 $snapshot/apply.log" >&3
        exit 1 ;;
    '') ;;
    *) fail '运行方式：sudo sh "恢复 Clash 最新配置.sh"' ;;
esac

[ "$who" -eq 0 ] || fail "请在终端运行：sudo sh \"$launcher\""
[ "${SUDO_USER:-}" = "$account" ] || fail '请在 wang 的终端登录会话中用 sudo sh 运行。'
acquire_lock
before=inactive
if pf_active; then
    before=active
else
    guard_preflight || fail 'PF 有其他规则或状态占用，尚未改动。'
    prepare_guard_assets || fail 'PF 部署模板校验失败，尚未改动。'
fi
snapshot=$(user /bin/sh "$launcher" --user-backup "$before") || exit 1
root_log="$snapshot/pf-enable.log"
user /usr/bin/touch "$snapshot/apply.log" "$root_log" || exit 1
say "还原命令：sudo sh \"$snapshot/restore.sh\""
say "应用日志：$snapshot/apply.log"
armed_here=0
configured=0
abort_root() {
    trap - HUP INT TERM
    if [ "$armed_here" -eq 1 ]; then
        say '防火墙验收中止，正在解除本次断网开关。'
        guard_off >>"$root_log" 2>&1 || say '解除本次断网开关失败，请用桌面急救。'
    fi
    if [ "$configured" -eq 1 ] && [ -f "$snapshot/stage/writes-started" ]; then
        rollback_user "$snapshot" || say '自动恢复未完全验证，请用备份还原命令。'
    fi
    exit 1
}
root_cleanup() {
    if [ -n "${root_stage:-}" ]; then
        for temp in pf.rules watch.sh off.sh local.clash-guard.plist; do
            [ ! -f "$root_stage/$temp" ] || /bin/unlink "$root_stage/$temp" 2>/dev/null || :
        done
        /bin/rmdir "$root_stage" 2>/dev/null || :
    fi
    release_lock
}
trap root_cleanup EXIT
trap abort_root HUP INT TERM
if ! user /bin/sh "$launcher" --user-apply "$snapshot" >>"$snapshot/apply.log" 2>&1; then
    say 'Clash 配置未通过验收，管理员步骤没有继续。'
    exit 1
fi
configured=1
if [ "$before" = inactive ]; then
    network || abort_root
    armed_here=1
    say '确认 TUN 与普通用户网络正常，正在启用断网开关。'
    arm_guard >>"$root_log" 2>&1 || abort_root
fi
if ! pf_active || ! network; then abort_root; fi
trap - HUP INT TERM
say '已验证：Clash 正常，PF 锚点已加载，断网开关巡检服务已注册。'
