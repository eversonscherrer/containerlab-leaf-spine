#!/bin/zsh
# Post-deploy checks. Container names: clab-leaf-spine-<node>
cd ${0:A:h}
X() { docker exec clab-leaf-spine-$1 "${@:2}"; }
# Wait for BGP: spine1/spine2 with 3 sessions, leafs with 2 each (SR Linux takes ~30 s to 3 min to boot)
est() { case $1 in spine2|border-leaf) X $1 vtysh -c 'show bgp summary json' 2>/dev/null | grep -c '"state":"Established"';;
  *) X $1 sr_cli 'show network-instance default protocols bgp neighbor' 2>/dev/null | grep -c established;; esac; }
echo -n "Waiting for BGP"; t=0
until [ $(est spine2) -ge 3 ] && [ $(est leaf1) -ge 2 ] && [ $(est leaf2) -ge 2 ] && [ $(est spine1) -ge 3 ]; do
  [ $t -ge 300 ] && { echo " timeout"; break; }; echo -n "."; sleep 5; t=$((t+5)); done; echo " ok (${t}s)"
# Sessions up is not enough: also wait until border-leaf has both spines as next hops (ECMP)
echo -n "Waiting for ECMP routes"; t=0
until [ $(X border-leaf vtysh -c 'show ip route 192.168.21.0/24' 2>/dev/null | grep -c '\* 10.0.0') -ge 2 ]; do
  [ $t -ge 120 ] && { echo " timeout"; break; }; echo -n "."; sleep 3; t=$((t+3)); done; echo " ok (${t}s)"
OUT=results-$(date +%Y%m%d-%H%M%S).txt
{
echo "== BGP sessions on spine2 (FRR)";          X spine2 vtysh -c 'show bgp summary'
echo "\n== BGP sessions on leaf1 (SR Linux)";   X leaf1 sr_cli 'show network-instance default protocols bgp neighbor'
echo "\n== border-leaf routes to tc2 (ECMP over both spines)"; X border-leaf vtysh -c 'show ip route 192.168.21.0/24'
echo "\n== Ping tc1 -> tc2 (leaf1 -> spine -> leaf2)"; X tc1 ping -c 5 192.168.21.10
echo "\n== Traceroute tc1 -> tc2";              X tc1 traceroute -n -w 1 -m 8 192.168.21.10
echo "\n== iperf3 tc1 -> tc2, 10 s";            X tc1 iperf3 -c 192.168.21.10 -t 10
echo "\n== Dual-homed client -> tc1 and tc2";   X client ping -c 3 192.168.11.10; X client ping -c 3 192.168.21.10
} 2>&1 | tee $OUT
echo "\nResults saved to $PWD/$OUT"
