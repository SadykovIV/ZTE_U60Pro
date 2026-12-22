"""Exercise the production bridge-sysctl writes through boot-time node races."""
from pathlib import Path
import subprocess
import tempfile
import unittest

FIREWALL = Path(__file__).resolve().parents[1] / 'Resources/VPN/firewall.sh'


class BootFirewallTests(unittest.TestCase):
    def test_empty_guest_chain_is_restored_and_vendor_trailing_spaces_are_idempotent(self):
        source=FIREWALL.read_text()
        functions=source[source.index('eb_snapshot() {'):source.index('wifi_l2() {')]
        shell="""set -eu
ebtables() { if [ "$1" = -L ]; then cat "$snapshot"; else echo "$*"; fi; }
"""+functions+"""
snapshot=$1
eb_snapshot
eb_chain ZVPN_L2IN RETURN '-i wlan1 -j DROP'
eb_hook INPUT -j ZVPN_L2IN
"""
        prefix='ebtables -t filter '
        with tempfile.TemporaryDirectory() as tmp:
            snapshot=Path(tmp)/'snapshot'
            def verify(lines, changes):
                snapshot.write_text(''.join(prefix+line+'\n' for line in lines))
                result=subprocess.check_output(['sh','-c',shell,'fixture',str(snapshot)],text=True)
                self.assertEqual(result.splitlines(),changes)
            base=['-N ZVPN_L2IN','-A INPUT -j ZVPN_L2IN ']
            verify(base,['-P ZVPN_L2IN RETURN','-I ZVPN_L2IN 1 -i wlan1 -j DROP'])
            verify([*base,'-P ZVPN_L2IN RETURN','-A ZVPN_L2IN -i wlan1 -j DROP  '],[])

    def test_guest_intent_survives_failed_return_to_main(self):
        source=FIREWALL.read_text()
        functions=source[source.index('cable_hold() {'):source.index('cable_attach() {')]
        shell="""set -eu
ROOT=$1
eb_snapshot() { echo snapshot; }
cable_fence() { echo "fence $1"; }
cable_move() { echo "move $1"; [ "$mode" = success ]; }
cable_unfence() { echo unfence; }
mode=$2
"""+functions+'\ncable_main\n'
        with tempfile.TemporaryDirectory() as tmp:
            intent=Path(tmp)/'cable-guest';intent.touch()
            cmd=['sh','-c',shell,'fixture',tmp]
            failed=subprocess.run([*cmd,'fail'],text=True,capture_output=True)
            self.assertNotEqual(failed.returncode,0);self.assertTrue(intent.exists())
            self.assertNotIn('unfence',failed.stdout)
            fixed=subprocess.check_output([*cmd,'success'],text=True)
            self.assertEqual(fixed.splitlines(),['snapshot','fence hold','move br-lan','snapshot','unfence'])
            self.assertFalse(intent.exists())

    def test_ipv6_presence_does_not_require_ipv4_node_and_later_pass_sets_both(self):
        source=FIREWALL.read_text()
        region=source[source.index('bridge_sysctl() {'):source.index('\n# IPv4 guard remains')]
        with tempfile.TemporaryDirectory(prefix='vpn-boot-sysctl-') as temporary:
            root=Path(temporary)
            script=region.replace('/proc/sys/net/',str(root)+'/')
            ipv6=root/'ipv6/conf/br-vpn/disable_ipv6';ipv6.parent.mkdir(parents=True);ipv6.write_text('0\n')
            ipv4=root/'ipv4/conf/br-vpn/rp_filter'
            def run():return subprocess.run(['/bin/sh','-ec',script],capture_output=True,text=True)
            first=run();self.assertEqual(first.returncode,0,first.stderr);self.assertEqual(ipv6.read_text(),'1\n')
            self.assertFalse(ipv4.exists())
            ipv4.parent.mkdir(parents=True);ipv4.write_text('1\n')
            second=run();self.assertEqual(second.returncode,0,second.stderr);self.assertEqual(ipv4.read_text(),'0\n')

    def test_existing_unwritable_node_is_not_hidden(self):
        source=FIREWALL.read_text()
        function=source[source.index('bridge_sysctl() {'):source.index('\nbridge_sysctl /proc')]
        with tempfile.TemporaryDirectory(prefix='vpn-boot-sysctl-') as temporary:
            node=Path(temporary)/'rp_filter';node.mkdir()
            result=subprocess.run(['/bin/sh','-ec',function+'\nbridge_sysctl "$1" 0','fixture',str(node)],capture_output=True,text=True)
            self.assertNotEqual(result.returncode,0,'A real error writing an existing node was suppressed')

    def test_node_removed_during_write_is_retryable_next_pass(self):
        source=FIREWALL.read_text()
        function=source[source.index('bridge_sysctl() {'):source.index('\nbridge_sysctl /proc')]
        with tempfile.TemporaryDirectory(prefix='vpn-boot-sysctl-') as temporary:
            node=Path(temporary)/'rp_filter';node.write_text('1\n')
            # Redirection succeeds, then the interface disappears before the write.
            result=subprocess.run(['/bin/sh','-ec','printf() { rm "$NODE"; return 1; }\n'+function+'\nbridge_sysctl "$NODE" 0'],env={'NODE':str(node),'PATH':'/usr/bin:/bin'},capture_output=True,text=True)
            self.assertEqual(result.returncode,0,result.stderr);self.assertFalse(node.exists())


if __name__ == '__main__': unittest.main()
