#!/bin/sh
# Read capabilities or control only verified application services for this boot.
set -eu
umask 077
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
fail() { printf 'ACCESS_ERROR %s\n' "$1" >&2; exit 1; }
hash() { sha256sum "$1" | awk '{print $1}'; }
plain() {
    test -f "$1" && test ! -L "$1" && test "$(stat -c %u "$1")" = 0 || return 1
    case "$(stat -c %a "$1")" in 600|644|700|755) ;; *) return 1;; esac
}
safe_dir() {
    test -d "$1" && test ! -L "$1" && test "$(stat -c %u "$1")" = 0 || return 1
    case "$(stat -c %a "$1")" in 700|750|755) ;; *) return 1;; esac
}
identity() {
    test "$(id -u)" = 0 && test "$(uname -s)" = Linux && test "$(uname -m)" = aarch64 &&
    test "$(cat /sys/block/mmcblk0/device/cid)" = "$cid"
}
# Only PIDs that own a LISTEN socket at the selected port. No name-based kill.
listeners() {
    inodes=$(awk -v port="$1" '$2 ~ (":" port "$") && $4=="0A" {print $10}' /proc/net/tcp /proc/net/tcp6 | sort -u)
    test -n "$inodes" || return 0
    for process in /proc/[0-9]*; do
        test -d "$process/fd" || continue
        matched=0
        for fd in "$process"/fd/*; do
            link=$(readlink "$fd" 2>/dev/null || true)
            for inode in $inodes; do if test "$link" = "socket:[$inode]"; then matched=1; break; fi; done
            test "$matched" = 0 || break
        done
        test "$matched" = 0 || printf '%s\n' "${process#/proc/}"
    done
}
port_open() { awk -v port="$1" '$2 ~ (":" port "$") && $4=="0A" {found=1} END{exit !found}' /proc/net/tcp /proc/net/tcp6; }
# Generated from BundledAgent's independently verified release registry.
# BEGIN_REVIEWED_AGENT_HASHES
known_agent_hash() {
    case "$1" in
      0563f12c64311bf1058cd3a4136a0b328d07e1cba7b8e92b962ec5bf3c7e4215|05a8cb3bef40728c2edbacf12e8dba18231c5585688b525a0197d9dfffb8317a|07154bffefb022eff87c46deb51b73501110edd6e6bf9248ccbec248b2fbe56e|076824a90eec46702744ae0f383872841d3c4704216ae32de4725f906f86a550|0ab7839ccd1b5930d8dcc74665f1ccfc30d0ad74746f73130760da66343c6659|0ba6748ff3cf3c9938b4cad3dc8b3f029a12ca7cd08fd073d1b58712c7a3f49d|0fb443a2d4bda4428b1a563953ec2d75bd851b229acdbeb7c61ae81a1ea6c11e|10919284afa5c72fd1401fa7514d50e17e246cd3b29b54b899d6453493658c23|14a13967eb95d8ec211a4d3f5bb67684592b86fdb4ff36f7e77d0a91337b374c|1883f4677a0cefe6a6dd4289b8577a9539f5020df68fd7bab3a7f259420f196b|1a691eeaa1b34859d934802135feb9b0310c65e03836a69228df2c91f296747a|26a685235b521910056fc2a3b6b9a678e000c1f8944a775158af95e03bb4e739|2dd19f6e482e269a22c515e6dc0baa507ace98d78067a6a56c0af8c515f021e4|2ec45ff1e10ceed0029de9b77740c95185b19b4d068a9153555ade0686babd3e|383997ea3cb6ae01536baa34273f73da4dbbf7554504cdf6105a2e5c2fef41ea|3da0915669ca101fe8b2faef3d683405957a2fbd49000a58257d28868321b3df|413ba4b0a07540d6901e87e74c9730196eb3373cf35b8914e31a8194bfe5a839|43ecb851c163a0575cdcb0e21561ae5097bb52026daac33cb46c85deba6a278d|4d28622aa277c5407b142dea7f3c919c992b8beda9ec622a889a02bd7ab721eb|52324f0c99f13a3445c08431f8b4ed15b468352f5b20709e3304cf4d32577b48|58343b20c918d6a329b60a73e9f2328803ce44008a949799b645a2f95108c20c|59af7b0b45ff2f0d280b6998fb573bd88f2b0d9c28017d8e6f2860b6c29bcbbd|5bcf685b87439b856a92c7f1e41a4d05c87056c32eefd95b76fec22d828fcc1d|5deb5e93ee7d37403b0a931f0e127c64e4d9b4825855653e5b890572b02848aa|61265282f129109a86bd8f9d39cb0d47fc425ca73a3c5831a9ee3099650eb12c|6168ae6c539bb3ca7136eb40a1d4cae03d75aa18900be105f2ff2d5016da4b5c|6565d96d14b2e9ae4efa032c776b1ef1f82e1e95704aec3b9d5f6350e045f380|66c3fb83f3db5b194a39db563a453d421f6a4f3ccb9228cf360883ce2fed1629|7603050662473543b01e4cf7529e2ff9e29e7cd615ff1af4be67e77c96d593a6|761da4414bce173edd98712d87470069a32d70c53680da61b5a30e26fa7bd012|775afcaaeadd59e0fa33e8d64a63e16c68c556d0e833e27827bcb74a27ba1203|7a2d1a517d564a3d66dfe98e6622be6ca2428635aa9cbd83cbf02c179dd7703e|7cdddfbf529a0de70726cafbfacbd56d77286b001feb1efcf123ef323b07d433|8d72032d37fff80195a106b257cc1f72ec76a4085224b0161a4bc81cd0167a4e|8ee8073b684613f358a5b857f7ed85ac165fc96f0d74980b04be006659ebea67|8f17bc22c09e2e5315b61a583cf8a6cd8b6ecfda42009c395a6db57b1ab6b12a|959f95362b1be7acd931dc3f711a2c1a29d4b8c2bb57b3a2a280e09acb81ce9e|9def1ae625eeee2d3357c5583b441c3a910ef546513d10c80355536b3b5146e7|a01ac1968f3cbbefcddabd1e3dfa5d5f90e05566df20843c92eca1d3e8fc6ef7|b082c8dfc8238d73dc0bdee7453cd60e0816f7f16b2febbf42d16ac7b6bfd466|b23d57c223e898df9d26574fdfbd01a0b6f4d3835ebe9752ed642b0484625ef7|b5c27d398e85db8a87d454d729cb36f22e54a2d832fb1117b27aa055e5032537|b7b7281a71dff7fb242b6e03e12f454bef5e2e60231e7fe90ad3d51426ef24d4|b8179aae6ede2c72808f351577aa3fd1cc457f04b18af56c82c30dae4b53d897|be945c0a7181070aa69be3bb579a1e967a1cf147b2af2987f31ae5d242b10a66|c0506cb59856efd628dc44853c2169420e4f5c458b7ffc8ef426a003c5eb6206|c50ba6b7ac6f77c581c2b657ba769f976d8d20aca0c6b7d08c9254ef2de9d346|c7fd7f594db16c71f67ba066d112fefabca4290f74cc3f2506350260479a19f6|cde0597c9595d6e5d97875976e6cce4ead450fd7771dafe1e4bb2e15441552cf|ce21d487745511e303b8bdcd9e8703c2e8146514547e9ee8b8a852df19056c90|d3fd8a8316eb1f63d6e737ef99f8cf7e3a2946cf80acb8df6c3d8bd16911bce4|d86af6dcfaffd7248056130157a084fcdc8c5dd080e2a8afe9b9179bb795a5b9|d92d63caedb0d72c50014f54d6817420d2561482e34364c60b8c80979c556319|e138c8eca5612c02e8b40e2af53eb6bfb65f138b0992f2f5dca4a02cc4cac762|e258b90032b3b3cb2af7e434f4c2cb83e01777aaf08f0d9b2e3c0c73bbd42ca6|e9f3e2170a7a2fa80a4836fd7d0db92c4aa119b4b8cceaa0907450123de29d19|ec4c21f70c666d28b016445eb9ab391e05d21b0974d3c6553671aa73acd183da|f216938ee8c0134c65d7b93b596a0cc98ba4b515b2f8ac83c8fc5e5633650dfb|f2e0404c2c1be4c058c27b0a19c99c1d380e1c91d61503661424d53e799e235b|f85bd358b6d2b8d418375d45b52472f13e5a25942ed670d6671c275c33204d68|fce918180873c2c96e573bc395059316f3bf2a4733fe798ed93d9fad96c615a1|fd5babee29e63366fb743c76c72f2a29eec47377ccda32659a85ce6e5effd959) return 0;;
      *) return 1;;
    esac
}
# END_REVIEWED_AGENT_HASHES
agent_launcher_valid() {
    plain "$1" && test "$(stat -c %h "$1")" = 1 || return 1
    case "$(stat -c %a "$1")" in 600|700) ;; *) return 1;; esac
    size=$(stat -c %s "$1") || return 1
    test "$size" -gt 0 && test "$size" -le 16384 || return 1
    test "$(LC_ALL=C tr -d '\000' < "$1" | wc -c)" -eq "$size" || return 1
    # Accept current startup plus the exact formats generated by earlier releases.
    # The password is parsed as literal shell-quoted data, never evaluated.
    LC_ALL=C awk '
      function reject() {bad=1;exit 1}
      function quoted(value, i,q,bs) {
        q=sprintf("%c",39);bs=sprintf("%c",92)
        if(length(value)<3 || substr(value,1,1)!=q || substr(value,length(value),1)!=q)return 0
        for(i=2;i<length(value);i++)if(substr(value,i,1)==q) {
          if(substr(value,i,4)!=q bs q q || i+3>=length(value))return 0;i+=3
        }
        return 1
      }
      function bind_valid(line, prefix,value,ip,a,n,i) {
        prefix="export ZTE_AGENT_BIND=";if(index(line,prefix)!=1)return 0
        value=substr(line,length(prefix)+1);if(!quoted(value))return 0
        ip=substr(value,2,length(value)-2);if(ip !~ /:9090$/)return 0
        sub(/:9090$/,"",ip);n=split(ip,a,".");if(n!=4)return 0
        for(i=1;i<=4;i++)if(a[i] !~ /^[0-9]+$/ || (length(a[i])>1 && substr(a[i],1,1)=="0") || a[i]+0>255)return 0
        return 1
      }
      /\r/ {reject()}
      /^[ \t]*$/ || /^#/ {next}
      /[[:cntrl:]]/ {reject()}
      {lines[++n]=$0;if(n>8)reject()}
      END {
        if(bad || (n!=4 && n!=5 && n!=6 && n!=8))exit 1
        prefix="export ZTE_AGENT_PASSWORD="
        if(index(lines[1],prefix)!=1 || !quoted(substr(lines[1],length(prefix)+1)))exit 1
        next_line=2
        if(lines[next_line]=="unset ZTE_AGENT_MODE" && lines[next_line+1]=="unset ZTE_AGENT_BIND")next_line+=2
        q=sprintf("%c",39)
        if(lines[next_line]=="export ZTE_AGENT_MODE=" q "discovery" q) {
          if(!bind_valid(lines[next_line+1]))exit 1
          next_line+=2
        } else if(bind_valid(lines[next_line]))next_line++
        if(n!=next_line+2 || lines[next_line]!="unset ZTE_AGENT_PIN" || lines[next_line+1]!="trap " sprintf("%c%c",39,39) " HUP")exit 1
        if(lines[next_line+2]!="nohup sh -c " q "/data/zte-agent 2>&1 | logger -t zte-agent" q " >/dev/null 2>&1 </dev/null &")exit 1
      }' "$1"
}
dashboard_root() {
    # Validate the selected document root before granting controls or stopping a
    # running listener. The installed release uses www.current, not /data/www.
    docroot=/data/www
    if test -e /data/www.current || test -L /data/www.current; then
        test -L /data/www.current || return 1
        docroot=$(readlink -f /data/www.current) || return 1
    fi
    case "$docroot" in
      /data/www) ;;
      /data/open-u60-dashboards/*) safe_dir /data/open-u60-dashboards || return 1;;
      /data/open-u60-agent-releases/2.4.1-ru-ttl.1/dashboard)
        safe_dir /data/open-u60-agent-releases && safe_dir /data/open-u60-agent-releases/2.4.1-ru-ttl.1 || return 1;;
      *) return 1;;
    esac
    safe_dir "$docroot" && plain "$docroot/index.html"
}
service_info() {
    service=$1; controlled=0; exe=; port=; launch=
    case "$service" in
      stockWeb) port=0050;;
      dashboard)
        port=1F90; exe=/data/bin/dashboard-uhttpd; launch=/data/local/tmp/start_dashboard.sh
        if safe_dir /data && safe_dir /data/bin && plain "$exe" && test "$(hash "$exe")" = 76f021c43a02eab5bb634b01461370fcb8bfb270b1f14e348e5b57acb43b1d12 &&
           plain "$launch" && test "$(hash "$launch")" = 2f4c2b45dd6142fcc5b6b7aeaf5c0fc5923ba647f4cb3b95fe45e6b1f665c301 &&
           plain /data/local/tmp/stop_open_u60_listener.sh && test "$(hash /data/local/tmp/stop_open_u60_listener.sh)" = 82474a9f2ee061d105041986efb904c2cb0ee43353a7be94cd2ad18f450d9d08 && dashboard_root; then controlled=1; fi;;
      agent)
        port=2382; exe=/data/zte-agent; launch=/data/zte-imei-studio/start_zte_agent.sh
        if safe_dir /data && safe_dir /data/zte-imei-studio && test "$(stat -c %a /data/zte-imei-studio)" = 700 && plain "$exe" && test -x "$exe" && known_agent_hash "$(hash "$exe")" && agent_launcher_valid "$launch"; then controlled=1; fi;;
      managementSSH) port=08AE;;
      userSSH)
        port=08AF; exe=/data/zte-imei-admin/bin/dropbear; launch=/data/zte-imei-admin/start-ssh-users.sh
        if safe_dir /data && safe_dir /data/zte-imei-admin && safe_dir /data/zte-imei-admin/bin && safe_dir /etc/zte-imei-admin && plain "$exe" && test "$(hash "$exe")" = e3833acdaa8b11e6150f82a35d3dc53d685561d5504ef337ad4af5e530345378 &&
           plain "$launch" && test "$(hash "$launch")" = 35d0e51c65f0ba3499c62d16df1447b91c67e4e0cca26bc9c0e05efb712ef297 &&
           plain /etc/zte-imei-admin/listen-address && test "$(cat /etc/zte-imei-admin/listen-address)" = "$address"; then controlled=1; fi;;
      adb) ;; *) return 1;;
    esac
}
owned_pids() {
    pids=$(listeners "$port")
    if port_open "$port" && test -z "$pids"; then return 1; fi
    count=0
    for pid in $pids; do
        count=$((count+1)); test "$count" = 1 || return 1
        test "$(readlink "/proc/$pid/exe" 2>/dev/null || true)" = "$exe" || return 1
        if test "$service" = userSSH; then
            tr '\000' '\n' < "/proc/$pid/cmdline" | grep -qFx "$address:2223" &&
            tr '\000' '\n' < "/proc/$pid/cmdline" | grep -qFx -- -w &&
            tr '\000' '\n' < "/proc/$pid/cmdline" | awk 'prev=="-G" && $0=="zteimei" {yes=1} {prev=$0} END{exit !yes}' || return 1
        fi
    done
}
report() {
    printf 'ACCESS_SCHEMA 1\n'
    for item in stockWeb dashboard agent managementSSH userSSH adb; do
        service_info "$item" || return 1
        state=stopped; capability=readonly
        if test "$item" = adb; then
            state=unavailable
            for process in /proc/[0-9]*; do
                case "$(readlink "$process/exe" 2>/dev/null || true)" in /sbin/adbd|/usr/bin/adbd|/usr/sbin/adbd|/system/bin/adbd) state=running;; esac
            done
        else
            if port_open "$port"; then state=running
            elif test -n "$exe" && ! test -f "$exe"; then state=unavailable; fi
            if test "$controlled" = 1; then
                if owned_pids; then capability=control; else state=unknown; fi
            fi
        fi
        test "$item" != managementSSH || capability=protected
        printf 'ACCESS_SERVICE %s %s %s\n' "$item" "$state" "$capability"
    done
}
mode=${1:-}; cid=${2:-}; address=${3:-}
printf '%s\n' "$cid" | grep -Eq '^[a-f0-9]{32}$' || fail CID_FORMAT
printf '%s\n' "$address" | awk -F. 'NF==4 {for(i=1;i<=4;i++)if($i!~/^[0-9]+$/||$i>255)exit 1;exit 0}{exit 1}' || fail ADDRESS
identity || fail IDENTITY
case "$mode" in status) test "$#" = 3 || fail ARGUMENTS; report; exit 0;; action) test "$#" = 7 || fail ARGUMENTS;; *) fail ARGUMENTS;; esac
chosen=$4; action=$5; stage=$6; lock_token=$7
case "$chosen" in agent|dashboard|userSSH) ;; *) fail PROTECTED_SERVICE;; esac
case "$action" in start|stop|restart) ;; *) fail ACTION;; esac
case "$stage" in /tmp/zte-access-*) ;; *) fail STAGE;; esac
stage_token=${stage#/tmp/zte-access-}
test "${#stage_token}" = 36 && case "$stage_token" in *[!a-f0-9-]*) false;; *) true;; esac || fail STAGE_TOKEN
test "${#lock_token}" = 36 && case "$lock_token" in *[!a-f0-9-]*) false;; *) true;; esac || fail LOCK_TOKEN
safe_dir "$stage" && test "$(stat -c %a "$stage")" = 700 || fail STAGE_MODE
safe_dir /tmp/zte-imei-app.lock && plain /tmp/zte-imei-app.lock/owner && test "$(cat /tmp/zte-imei-app.lock/owner)" = "$lock_token" || fail GLOBAL_LOCK
# The calling SSH transport must remain on the protected application endpoint.
port_open 08AE || fail MANAGEMENT_CHANNEL
for pending in /data/zte-imei-admin/active /data/zte-imei-studio/installations/active /data/local/tmp/zte-imei-installations/active /data/local/tmp/open-u60-transactions/active /tmp/fota_install_processing; do test ! -e "$pending" && test ! -L "$pending" || fail OTHER_TRANSACTION; done
service_info "$chosen" && test "$controlled" = 1 && owned_pids || fail UNVERIFIED_SERVICE
was_running=0; test -z "$pids" || was_running=1
# Copy the validated launcher into the private stage and validate the copy too.
cp "$launch" "$stage/launcher.private.sh"
if test "$chosen" = agent; then agent_launcher_valid "$stage/launcher.private.sh" || fail LAUNCHER_CHANGED
elif test "$chosen" = dashboard; then test "$(hash "$stage/launcher.private.sh")" = 2f4c2b45dd6142fcc5b6b7aeaf5c0fc5923ba647f4cb3b95fe45e6b1f665c301 || fail LAUNCHER_CHANGED
else test "$(hash "$stage/launcher.private.sh")" = 35d0e51c65f0ba3499c62d16df1447b91c67e4e0cca26bc9c0e05efb712ef297 || fail LAUNCHER_CHANGED; fi
cleanup() { rm -f "$stage/launcher.private.sh"; }
trap cleanup EXIT
trap 'exit 130' HUP INT TERM
if test "$action" != start && test "$was_running" = 1; then
    identity && service_info "$chosen" && test "$controlled" = 1 && owned_pids && test -n "$pids" || fail SERVICE_CHANGED
    for pid in $pids; do kill -TERM "$pid" || fail STOP; done
    attempts=0
    while port_open "$port"; do attempts=$((attempts+1)); test "$attempts" -le 8 || fail STOP_TIMEOUT; sleep 1; done
fi
if test "$action" != stop; then
    # Never run a launcher if a foreign process took the port during the stop.
    service_info "$chosen" && test "$controlled" = 1 && owned_pids || fail SERVICE_CHANGED
    if test -z "$pids"; then
        identity || fail IDENTITY_CHANGED
        if test "$chosen" = dashboard; then
            dashboard_root || fail DOCROOT
            nohup "$exe" -f -h "$docroot" -p 0.0.0.0:8080 -D >/dev/null 2>&1 </dev/null &
        else sh "$stage/launcher.private.sh" >/dev/null 2>&1 || fail START; fi
        attempts=0
        until port_open "$port"; do attempts=$((attempts+1)); test "$attempts" -le 10 || fail START_TIMEOUT; sleep 1; done
    fi
    service_info "$chosen" && owned_pids && test -n "$pids" || fail START_VERIFY
    stable=$pids; sleep 1; owned_pids && test "$pids" = "$stable" || fail UNSTABLE_SERVICE
fi
report
