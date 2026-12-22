#!/bin/sh
# Upgrade only recognized controllers; keep a complete rollback snapshot.
set -eu
umask 077
ROOT=/data/zte-vpn
stage=${1:-}

helper_sha=6a933802323e0d9ac88c1525c5d7bcc5538f5d56bba87f142ce9b528ac636177
manager_sha=a69997c797596fee19b766d419a606cb7d718957f769e6c8f219234804a01ed0
configure_sha=4286f6c4b3d1ed516c394431fde602a03145b81f6c9ae3c10db977993a6b3102
firewall_sha=8ac16e66f4eaf4df17cf2f97b6ffb7e092398cbe75bfb032b4e57b0e9fbb2bee
nft_guard_sha=4616ff9a72c5e5c6c34e7936600bb161af757dd357ab14de34670db90b34f23a
dnsmasq_sha=a1c68c3e695b9f599bec5821871f6ba89a3543ac587627754573628ac9ca66b1
service_sha=a171e7764a2355b2ff86c0c0f87385f9029cddf92c5d1a2f8dd417f6f58b2af9
network_stock_sha=093e5461be5ea5d23d24522374a27b9a134c4932df3c89b3b756274f123ac508
# Keep the executable last: it verifies this complete set of runtime bytes.
base_runtime_files='manager.sh firewall.sh configure.lua nft-guard.nft dnsmasq.conf service.sh vpnctl'
new_runtime_files='ikev2.sh ikev2-updown.sh nft-ikev2-guard.nft'
runtime_files="manager.sh firewall.sh configure.lua nft-guard.nft dnsmasq.conf service.sh $new_runtime_files vpnctl"
ikev2_sha=29c8807f4761b6f9a086c22fce46967e8247d059cf64a07926f91580f24daa7e
ikev2_updown_sha=4cf9e55f0730a34a8d5be0b5c3297b042ec367a7cf851c6e841cbebca89c3b32
nft_ikev2_sha=28e1a636ff4f806eb17d79f14c95c11b740dc80826a123635896e664fedf64d1
hash() { sha256sum "$1" | awk '{print $1}'; }
known() {
    case "$1" in 8f9e82ca45177fc19ffd4d7663764fa44750e05eed86ef83567ed2dec5ce7827|96a4717fe085a80479675486d23b260c3254084638d195d933d4d9d944b98e88|48b9af93098b4b1b31754a48707ac066a39977bcc0db0cc438ead64c62322bd4|572e2e1133cebb690584bda8b5ac047336451bc26c6a5e37522a756b6254fac5|80f16fafe203d661d6a90686c90a25c61eea38cf9e83e002c1cdffea85d02f23|3c8a139d9ba6f3372b009e9e0fb5ed9ff27faf1675dcb654f09eedec851661f3|e2ffd02708220d332bf31f7f1f4c3abe369fbc2af1665af885c1f4375a884ff0|c67f5fdc44ee1f90c38dca15fd452c18743def22f776018aaac270863eafb229|bdc6aa07f217ce38e34e113d279e0d983d307fefd0f58027a9c221861f953dbf|9c2e3c21eecace7031c4029c969efdec44241f000716447df805f3020dfce95e|29e98c9301609b4f20ea94c7e8b208c25786690be451bae05145721a35b91179|9e8b1a737888468a4be6a010a915524b84440037802c6cfc6a5e251abf0e81ce|cdb01d27775d61bcb3ae14a8d124ccbab683f940f1dcfd2adffa43a6b7b462f0|3142fb503e64ddba79d523be3c87f0344d6efa78673e30a4b740714d8e9389ca|f620dab27f951c7de2de77a89376975b51c79f57f8a8a24cec95392c9c61eea4|1cc33e3825a556a825e83392675c254ef22f738660d1016ae1413f7669f88231|a388d8fa771b3e4bb46d500202ff750df410b4e6608d0f4902288b6aad16d731|7a12d8b869d064229270a264e8de9adf64f620337995fb186854c35cadbee068|7a8b84c3502e711c6b66c943f883a984dd9ed82da41455fc083ed0cc7d44b6fb|1c0e3e6d308a6c4b161faf896a00437b8e011fe5b7eff7969b9870c85d8d0c5c|f5e1c9e627e3e978ff535de79b95ff920d7318e7ea3ce713e5b174efe313ca0c|cf15a6290316dd6832873e35972831a590d70cf0734eb93dbcd96aab87fab6f1|b2c3fcfafeccd50fa3000ad5f8f66f1e42ff157b295cdda11dddd31571612af7|fe1f6d535ccee6ec0f9333c01108b00f35006209850ed641023dbb937dd30b48|82a8b6655ff6cd43938ffe3735e8841599ef6116bf33079d8d203db9415ca3f2|82b2ef604c40bf523affa42f7ee85bd41155fac50a2e24af51a97a01b25dc7b9|0cccacc9fbaf10c16e6d6279e5d2972c5d2096dda8d6cf90c85e236d944f6ddf|b5f581427afd423be3931473db2ce4b496a387b685ab3c48adf26cc597000f9a|e00749ed2a6273c95a4b0563212313c81e54928f6564fdbd8f9616d12a4df6ba|8aaece533e2503c7a501497bb1bf191f37a0ffbba067e7a7ff3a4c6f9623673f|3b572cf943d16a66dae1d62515b216eceaf77d397035320eb3c08a5db0e21fc4|a35d788005d4150cd909f85afc667073a03febd24b50a708facf506b051c8a65|ff5859edb44d83fad9723ccdc142f28ce918b02fae3da929667726d32746986c|4e8b92cc5089200f3fced24130e47e0918bf8931989af034f709344a42cd5b0d|61ccaf5fa0361178dd6fe4a0104d964168f4f79a8453a8617a80a7403240d393|46257e8e24397f097b3ce3e53067ad59b265803f66aeb2da6d216b05dd2e5db7|dbf07f7551415816a66ac18148d45c582649c76529282902533d154f5299c58e|cbcdb1ce6b5a94f7a5868c81f1dd920831e68074fcf3c1588148b5d33b954ba8|6b0012fa060b4c64707d537ec1f0fd0a1b68c11a82a1c59c843d50e8e7e5c476|f855efcae795ede354bfccf33b155792dc92c84cf86cdfce170edb0949e4bcac|4ac4526e643afa63bb4a9d59405c35e7496c5dba825df82fb6be7990f067be85|dbe5027504366f24bf9da3e3fc7605027aae375018a365d17645c239d096ab31|b29d2c2b91fa9d4e5c659473728c13577e8b1a8cae4447231be31ba382511776|fb6a965a016953e6b0be10983045f9c1df1dc80a3cc19a69db8e0311728919e7|bfce3f936a7fa9303cdcc7b7f2312f009a7d99cc2d4d99ed12adad1326743244|76ea4ee6e471a1db60f5a8ced7f141fae58a63e21f36dae2c4f4bbb940370510|9093baba3b72f62094b298d336806d2b373e9c32431785caeaa089a7ba818618|"$helper_sha") return 0;; *) return 1;; esac
}

# Only fixed codes leave this script. Never echo helper output, state or profiles.
phase=INVALID_STAGE
fail() { phase=$1; exit 1; }
plain() {
    [ -f "$1" ] && [ ! -L "$1" ] && [ "$(stat -c %u:%h "$1")" = 0:1 ] || return 1
    perm=$(stat -c %a "$1") || return 1
    [ "$((0$perm & 022))" = 0 ]
}
private_dir() { [ -d "$1" ] && [ ! -L "$1" ] && [ "$(stat -c %u:%a "$1")" = 0:700 ]; }
integrity() {
    if reply=$("$ROOT/vpnctl" integrity); then return 0; fi
    case "$reply" in
      '{"code":"VPN_NOT_INSTALLED","ok":false}') cause=VPN_NOT_INSTALLED;;
      '{"code":"VPN_FILE_UNAVAILABLE","ok":false}') cause=VPN_FILE_UNAVAILABLE;;
      '{"code":"VPN_UNSAFE_FILE","ok":false}') cause=VPN_UNSAFE_FILE;;
      '{"code":"VPN_INTEGRITY","ok":false}') cause=VPN_INTEGRITY;;
      '{"code":"VPN_DEVICE_CHANGED","ok":false}') cause=VPN_DEVICE_CHANGED;;
      '{"code":"VPN_CORE_INTEGRITY","ok":false}') cause=VPN_CORE_INTEGRITY;;
      '{"code":"VPN_UNSUPPORTED_FIRMWARE","ok":false}')
        # A known old controller can reject a newly measured platform even when
        # every installed byte is intact. The new pinned controller must verify
        # an exact embedded historical payload manifest, owner, CID and core.
        # Any unknown or altered package still fails; no integrity check is skipped.
        if "$stage/vpnctl" previous-payload-integrity >/dev/null; then return 0; fi
        cause=VPN_UNSUPPORTED_FIRMWARE;;
      '{"code":"VPN_IPA_UNSUPPORTED","ok":false}') cause=VPN_IPA_UNSUPPORTED;;
      *) cause=VPN_INTEGRITY;;
    esac
    printf 'VPN_UPGRADE_CAUSE %s\n' "$cause" >&2
    return 1
}
same_device() { [ "$(cat "$ROOT/cid")" = "$(cat /sys/block/mmcblk0/device/cid)" ] && [ "$(cat "$ROOT/cid")" = "$cid" ]; }
service=/etc/init.d/zte_vpn
links='S99zte_vpn K01zte_vpn'
state_names='configured configuring network-init.sha256 backup backup-deltas uci ipa-backup ipa-restored ipa-uci ipa-runtime runtime-disabled cable-guest cable-attached'
backup="$ROOT/controller-upgrade"
restore() {
    [ -f "$backup/ready" ] && [ ! -L "$backup/ready" ] || return 0
    known "$(hash "$backup/vpnctl")" || return 1
    (cd "$backup" && sha256sum -c SHA256SUMS >/dev/null) || return 1
    # Older releases backed up only these three files. Their untouched runtime
    # files must remain in place when recovering an interrupted old update.
    restore_files='manager.sh configure.lua vpnctl'
    if [ -e "$backup/runtime-v2" ]; then
        plain "$backup/runtime-v2" && [ "$(cat "$backup/runtime-v2")" = 2 ] || return 1
        restore_files=$base_runtime_files
    fi
    if [ -e "$backup/runtime-v3" ]; then
        plain "$backup/runtime-v3" && [ "$(cat "$backup/runtime-v3")" = 3 ] || return 1
        restore_files=$runtime_files
    fi
    if [ -d "$backup/planned" ]; then
        # A failed update does not authorize overwriting another writer. Every
        # present target must still be either its snapshot or our planned bytes.
        for name in $restore_files network service; do
            case "$name" in network) target=/etc/init.d/network;; service) target=$service;; *) target=$ROOT/$name;; esac
            if [ -e "$target" ] || [ -L "$target" ]; then
                plain "$target" || return 1
                observed=$(hash "$target") || return 1
                previous=; planned=
                [ ! -f "$backup/$name" ] || previous=$(hash "$backup/$name")
                [ ! -f "$backup/planned/$name" ] || planned=$(cat "$backup/planned/$name")
                [ "$observed" = "$previous" ] || [ "$observed" = "$planned" ] || return 1
            elif [ -f "$backup/$name" ]; then return 1
            fi
        done
        for name in $links; do
            link=/etc/rc.d/$name
            if [ -e "$link" ] || [ -L "$link" ]; then
                [ -L "$link" ] && [ "$(stat -c %u "$link")" = 0 ] && [ "$(readlink "$link")" = ../init.d/zte_vpn ] || return 1
            fi
        done
    fi
    # New snapshots include absence and renamed stale configuration. Refuse a
    # concurrent replacement before restoring any of these objects.
    if [ -f "$backup/reset-v1" ]; then
        for name in $state_names; do
            if [ -e "$backup/reset-state/$name" ] || [ -L "$backup/reset-state/$name" ]; then
                [ ! -e "$ROOT/$name" ] && [ ! -L "$ROOT/$name" ] || return 1
            fi
        done
    fi
    for name in $restore_files; do
        if [ -f "$backup/$name" ]; then
            cp -p "$backup/$name" "$ROOT/$name.restore" || return 1
            mv "$ROOT/$name.restore" "$ROOT/$name" || return 1
        else
            case " $new_runtime_files " in *" $name "*) ;; *) return 1;; esac
            plain "$backup/absent-$name" || return 1
            rm -f "$ROOT/$name" || return 1
        fi
    done
    cp -p "$backup/network" /etc/init.d/network.vpn-restore && mv /etc/init.d/network.vpn-restore /etc/init.d/network || return 1
    if [ -f "$backup/service-v1" ]; then
        if [ -f "$backup/service" ]; then cp -p "$backup/service" "$service.vpn-restore" && mv "$service.vpn-restore" "$service" || return 1
        else
            # service.sh may already have been restored to its previous bytes.
            # Only remove the installed init script if it is our planned file.
            if [ -e "$service" ] || [ -L "$service" ]; then
                plain "$service" || return 1
                if [ -f "$backup/planned/service" ]; then
                    [ "$(hash "$service")" = "$(cat "$backup/planned/service")" ] || return 1
                else cmp -s "$service" "$ROOT/service.sh" || return 1; fi
                rm "$service" || return 1
            fi
        fi
        for name in $links; do
            link=/etc/rc.d/$name
            if [ -f "$backup/link-$name" ]; then
                if [ -L "$link" ]; then [ "$(readlink "$link")" = ../init.d/zte_vpn ] || return 1
                else [ ! -e "$link" ] && ln -s ../init.d/zte_vpn "$link" || return 1; fi
            elif [ -e "$link" ] || [ -L "$link" ]; then
                [ -L "$link" ] && [ "$(readlink "$link")" = ../init.d/zte_vpn ] && rm "$link" || return 1
            fi
        done
    fi
    if [ -f "$backup/reset-v1" ]; then
        for name in $state_names; do
            if [ -e "$backup/reset-state/$name" ]; then mv "$backup/reset-state/$name" "$ROOT/$name" || return 1; fi
        done
    elif [ -f "$backup/network-init.sha256" ]; then cp -p "$backup/network-init.sha256" "$ROOT/network-init.sha256" || return 1
    elif [ -f "$backup/service-v1" ]; then rm -f "$ROOT/network-init.sha256" || return 1
    fi
    sync
    integrity || return 1
    rm -rf "$backup"
}
committed=0
transaction_started=0
finish() {
    result=$?; trap - EXIT HUP INT TERM
    if [ "$result" != 0 ]; then
        if [ "$transaction_started" = 1 ] && [ "$committed" = 0 ]; then
            if same_device && restore; then printf 'VPN_UPGRADE_ROLLBACK restored\n' >&2
            else phase=ROLLBACK_UNKNOWN; fi
        fi
        printf 'VPN_UPGRADE_ERROR %s\n' "$phase" >&2
    fi
    exit "$result"
}
trap finish EXIT
trap 'exit 1' HUP INT TERM
case "$stage" in /tmp/zte-vpn-agent-????????-????-????-????-????????????) ;; *) fail INVALID_STAGE;; esac
private_dir "$ROOT" && private_dir "$stage" || fail UNSAFE_LAYOUT
for name in transaction transaction.preparing transaction.done catalog.delete-pending; do
    [ ! -e "$ROOT/$name" ] && [ ! -L "$ROOT/$name" ] || fail VPN_PENDING
done
for file in $runtime_files; do plain "$stage/$file" || fail PAYLOAD; done
[ "$(hash "$stage/vpnctl")" = "$helper_sha" ] && [ "$(hash "$stage/manager.sh")" = "$manager_sha" ] &&
[ "$(hash "$stage/configure.lua")" = "$configure_sha" ] && [ "$(hash "$stage/firewall.sh")" = "$firewall_sha" ] &&
[ "$(hash "$stage/nft-guard.nft")" = "$nft_guard_sha" ] && [ "$(hash "$stage/dnsmasq.conf")" = "$dnsmasq_sha" ] &&
[ "$(hash "$stage/service.sh")" = "$service_sha" ] &&
[ "$(hash "$stage/ikev2.sh")" = "$ikev2_sha" ] && [ "$(hash "$stage/ikev2-updown.sh")" = "$ikev2_updown_sha" ] &&
[ "$(hash "$stage/nft-ikev2-guard.nft")" = "$nft_ikev2_sha" ] || fail PAYLOAD
# Transport may upload every candidate as data (0600). Execute only verified bytes.
chmod 700 "$stage/vpnctl" && [ -x "$stage/vpnctl" ] || fail CONTROLLER_EXECUTION
[ ! -e /tmp/zte-vpn-screen ] && [ ! -L /tmp/zte-vpn-screen ] || fail SCREEN_BUSY
plain "$ROOT/cid" || fail DEVICE_CHANGED
cid=$(cat "$ROOT/cid"); same_device || fail DEVICE_CHANGED
if [ -e "$backup" ] || [ -L "$backup" ]; then
    private_dir "$backup" || fail RECOVERY_REQUIRED
    restore || fail RECOVERY_REQUIRED
    [ ! -e "$backup" ] || fail RECOVERY_REQUIRED
fi
plain "$ROOT/vpnctl" && known "$(hash "$ROOT/vpnctl")" || fail CONTROLLER_UNKNOWN
# Check the new policy before snapshots, stopping services or replacing files.
if compatibility=$("$stage/vpnctl" compatibility); then :; else
    case $? in 126|127) fail CONTROLLER_EXECUTION;; esac
    case "$compatibility" in
      *'"code":"VPN_IPA_UNSUPPORTED"'*) fail IPA_UNSUPPORTED;;
      *'"code":"VPN_UNSUPPORTED_FIRMWARE"'*) fail UNSUPPORTED_FIRMWARE;;
      *'"code":"VPN_UNSAFE_FILE"'*|*'"code":"VPN_FILE_UNAVAILABLE"'*) fail SYSTEM_FILES;;
      *) fail COMPATIBILITY;;
    esac
fi
integrity || fail OLD_INTEGRITY
plain /etc/init.d/network || fail NETWORK_CHANGED
network_before=$(hash /etc/init.d/network)
reset=0
repair_hook=0
stock_layout() {
    for pkg in network wireless firewall dhcp; do
        changes=$(uci changes "$pkg") && [ -z "$changes" ] || return 1
    done
    lua "$stage/configure.lua" layout "$stage/layout-uci"
}
verified_original() {
    private_dir "$ROOT/backup" && plain "$ROOT/backup/SHA256SUMS" || return 1
    for name in network wireless firewall dhcp network.init; do
        f="$ROOT/backup/$name"
        [ -f "$f" ] && [ ! -L "$f" ] && [ "$(stat -c %u:%h "$f")" = 0:1 ] || return 1
    done
    awk 'NF!=2 || $2!~/^(network|wireless|firewall|dhcp|network.init)$/ || length($1)!=64 || $1~/[^0-9a-f]/ || seen[$2]++ {bad=1} END{exit bad||NR!=5}' "$ROOT/backup/SHA256SUMS" &&
        (cd "$ROOT/backup" && sha256sum -c SHA256SUMS >/dev/null) &&
        [ "$(hash "$ROOT/backup/network.init")" = "$network_stock_sha" ] &&
        [ "$(lua "$stage/configure.lua" original-layout "$stage/layout-uci")" = stock ]
}
if [ -e "$ROOT/configured" ] || [ -L "$ROOT/configured" ]; then
    plain "$ROOT/configured" || fail STATE_UNSAFE
    if [ "$network_before" = "$network_stock_sha" ]; then
        mkdir -p "$stage/layout-uci" && private_dir "$stage/layout-uci" && [ -z "$(ls -A "$stage/layout-uci")" ] || fail STATE_UNSAFE
        layout=$(stock_layout) || fail CONFIGURATION_CHANGED
        case "$layout" in
          stock) reset=1;;
          configured) verified_original || fail STATE_UNSAFE; repair_hook=1;;
          *) fail CONFIGURATION_CHANGED;;
        esac
    else
        plain "$ROOT/network-init.sha256" && [ "$network_before" = "$(cat "$ROOT/network-init.sha256")" ] &&
        grep -q 'BEGIN zte-vpn-v1:' /etc/init.d/network || fail NETWORK_CHANGED
    fi
else
    [ "$network_before" = "$network_stock_sha" ] || {
        plain "$ROOT/network-init.sha256" && [ "$network_before" = "$(cat "$ROOT/network-init.sha256")" ] || fail NETWORK_CHANGED
    }
fi
service_missing=0
if [ -e "$service" ] || [ -L "$service" ]; then plain "$service" && cmp -s "$service" "$ROOT/service.sh" || fail SERVICE_CHANGED
else service_missing=1; fi
[ -d /etc/rc.d ] && [ ! -L /etc/rc.d ] && [ "$(stat -c %u /etc/rc.d)" = 0 ] || fail STARTUP_CHANGED
perm=$(stat -c %a /etc/rc.d); [ "$((0$perm & 022))" = 0 ] || fail STARTUP_CHANGED
for name in $links; do
    link=/etc/rc.d/$name
    if [ -e "$link" ] || [ -L "$link" ]; then
        [ -L "$link" ] && [ "$(stat -c %u "$link")" = 0 ] && [ "$(readlink "$link")" = ../init.d/zte_vpn ] || fail STARTUP_CHANGED
    fi
done
if [ "$reset" = 1 ]; then
    for name in $state_names; do
        if [ -e "$ROOT/$name" ] || [ -L "$ROOT/$name" ]; then
            case "$name" in backup|backup-deltas|uci|ipa-backup|ipa-restored|ipa-uci) private_dir "$ROOT/$name" || fail STATE_UNSAFE;;
                *) plain "$ROOT/$name" || fail STATE_UNSAFE;; esac
        fi
    done
fi
old_helper=$(hash "$ROOT/vpnctl"); old_manager=$(hash "$ROOT/manager.sh")
# Never discard USB isolation as a side effect of a stock layout reset.
if [ "$reset" = 1 ] && [ -e "$ROOT/cable-guest" ]; then fail STATE_UNSAFE; fi
archive="$ROOT/controller-reset-${stage##*/zte-vpn-agent-}"
[ "$reset" = 0 ] || { [ ! -e "$archive" ] && [ ! -L "$archive" ]; } || fail SNAPSHOT
phase=SNAPSHOT
mkdir "$backup"
for file in $runtime_files; do
    if [ -e "$ROOT/$file" ] || [ -L "$ROOT/$file" ]; then
        plain "$ROOT/$file" || fail SNAPSHOT
        cp -p "$ROOT/$file" "$backup/$file"
    else
        case " $new_runtime_files " in *" $file "*) : > "$backup/absent-$file";; *) fail SNAPSHOT;; esac
    fi
done
printf '2\n' > "$backup/runtime-v2"
printf '3\n' > "$backup/runtime-v3"
cp -p /etc/init.d/network "$backup/network"
if [ -e "$ROOT/network-init.sha256" ]; then plain "$ROOT/network-init.sha256" || fail STATE_UNSAFE; cp -p "$ROOT/network-init.sha256" "$backup/network-init.sha256"; fi
if [ "$service_missing" = 0 ]; then cp -p "$service" "$backup/service"; fi
for name in $links; do [ ! -L /etc/rc.d/$name ] || : > "$backup/link-$name"; done
: > "$backup/service-v1"
if [ "$reset" = 1 ]; then mkdir "$backup/reset-state"; : > "$backup/reset-v1"; fi
(cd "$backup" && sha256sum runtime-v2 runtime-v3 network > SHA256SUMS
 for file in $runtime_files; do
     if [ -f "$file" ]; then sha256sum "$file"; else sha256sum "absent-$file"; fi
 done >> SHA256SUMS
 for file in service network-init.sha256; do [ ! -f "$file" ] || sha256sum "$file" >> SHA256SUMS; done)
mkdir "$backup/planned"
for name in $runtime_files; do hash "$stage/$name" > "$backup/planned/$name"; done
hash "$stage/service.sh" > "$backup/planned/service"
if [ "$repair_hook" = 1 ]; then
    "$stage/vpnctl" plan-network-hook > "$backup/network.planned" || fail NETWORK_CHANGED
    grep -q 'BEGIN zte-vpn-v1:' "$backup/network.planned" || fail NETWORK_CHANGED
elif [ "$reset" = 0 ]; then
    sed -e "s/$old_helper/$helper_sha/g" -e "s/$old_manager/$manager_sha/g" "$backup/network" > "$backup/network.pins"
    # Extend the original managed S11 failure path while preserving the rest of the script.
    # A selected cable must stay isolated even when either signed helper cannot run.
    if grep -Fq '    if [ -f /data/zte-vpn/configured ]; then' "$backup/network.pins" &&
       ! grep -Fq '/data/zte-vpn/cable-guest' "$backup/network.pins"; then
        awk '
        /^    if \[ -f \/data\/zte-vpn\/configured \]; then$/ {
            print "    if [ -f /data/zte-vpn/configured ] || [ -f /data/zte-vpn/cable-guest ]; then"; next
        }
        /^            uci -q set wireless.guest_2g.disabled=1$/ {
            print "            if [ -f /data/zte-vpn/cable-guest ]; then"
            print "                echo > /sys/kernel/config/usb_gadget/g1/UDC || return 1"
            print "            fi"; inserted++
        }
        {print}
        END {if (inserted != 1) exit 1}
        ' "$backup/network.pins" > "$backup/network.planned" || fail NETWORK_CHANGED
    else cp "$backup/network.pins" "$backup/network.planned"; fi
else cp -p "$backup/network" "$backup/network.planned"; fi
sh -n "$backup/network.planned"
hash "$backup/network.planned" > "$backup/planned/network"
sync
: > "$backup/ready"; sync
transaction_started=1
same_device || fail DEVICE_CHANGED
[ "$(hash /etc/init.d/network)" = "$network_before" ] || fail NETWORK_CHANGED
if [ "$reset" = 1 ] || [ "$repair_hook" = 1 ]; then
    [ "$(stock_layout)" = "$layout" ] || fail CONFIGURATION_CHANGED
    [ "$repair_hook" = 0 ] || verified_original || fail STATE_UNSAFE
fi
phase=WRITE
if [ "$reset" = 1 ]; then
    for name in $state_names; do [ ! -e "$ROOT/$name" ] || mv "$ROOT/$name" "$backup/reset-state/$name"; done
fi
for file in $runtime_files; do cp "$stage/$file" "$ROOT/$file.new"; chmod 700 "$ROOT/$file.new"; done
if [ "$reset" = 0 ]; then
    cp "$backup/network.planned" /etc/init.d/network.vpn-new
    chmod 755 /etc/init.d/network.vpn-new; sh -n /etc/init.d/network.vpn-new
fi
for file in $runtime_files; do mv "$ROOT/$file.new" "$ROOT/$file"; done
integrity || fail NEW_INTEGRITY
if [ "$reset" = 0 ]; then
    mv /etc/init.d/network.vpn-new /etc/init.d/network
    hash /etc/init.d/network > "$ROOT/network-init.sha256"
fi
if [ "$service_missing" = 1 ] || ! cmp -s "$service" "$ROOT/service.sh"; then
    cp "$ROOT/service.sh" "$service.vpn-new"; chmod 755 "$service.vpn-new"; mv "$service.vpn-new" "$service"
fi
for name in $links; do
    link=/etc/rc.d/$name
    [ -L "$link" ] || ln -s ../init.d/zte_vpn "$link"
done
phase=VERIFY
same_device && cmp -s "$service" "$ROOT/service.sh" || fail VERIFY
for name in $links; do [ -L /etc/rc.d/$name ] && [ "$(readlink /etc/rc.d/$name)" = ../init.d/zte_vpn ] || fail VERIFY; done
if [ "$reset" = 1 ]; then
    [ "$(hash /etc/init.d/network)" = "$network_stock_sha" ] && [ ! -e "$ROOT/configured" ] || fail VERIFY
    # Preserve reset-era configuration and backups. A later explicit VPN action
    # backs up the current UCI settings before configuring; this update never does.
    printf 'complete\n' > "$backup/state"; sync
    mv "$backup" "$archive"; sync
else
    [ ! -e "$ROOT/controller-upgrade.done" ] || rm -rf "$ROOT/controller-upgrade.done"
    mv "$backup" "$ROOT/controller-upgrade.done"; sync
fi
committed=1
[ "$reset" = 1 ] || rm -rf "$ROOT/controller-upgrade.done"
printf 'VPN_CONTROLLER_UPDATED\n'
