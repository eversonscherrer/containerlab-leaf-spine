#!/bin/zsh
# Live packet capture on any lab interface, streamed into Wireshark, optionally while running a test.
#
# Usage:
#   ./capture.sh list                                  # show every node and its capturable interfaces
#   ./capture.sh <node> <interface> [test] [--no-gui]
#
# Tests (optional, start ~4 s after Wireshark opens):
#   ping        tc1 -> tc2, 10 pings
#   traceroute  tc1 -> tc2 (shows TTL expiry at each hop and the ECMP split)
#   iperf       tc1 -> tc2, 5 s TCP flow
#   bgp         resets spine2's BGP sessions (OPEN / KEEPALIVE / UPDATE messages)
#
# Examples:
#   ./capture.sh leaf1 e1-1 ping          # tc1's access port on leaf1
#   ./capture.sh spine2 eth2 bgp          # spine2 <-> leaf1 link during a BGP reset
#   ./capture.sh spine1 e1-3 iperf        # does this iperf flow take spine1 or spine2?
#
# Interface names: SR Linux nodes use e1-N, FRR and Linux nodes use ethN.
# Every capture is also saved to captures/<node>-<interface>-<timestamp>.pcap
# With --no-gui, nothing opens: the capture lasts 15 s and is summarised in the terminal with tshark.
cd ${0:A:h}
WS=/Applications/Wireshark.app/Contents/MacOS
LAB=clab-leaf-spine

if [[ $1 == list || -z $1 ]]; then
  echo "node          interfaces (from leaf-spine.clab.yml)"
  grep -oE '"[a-z0-9-]+:[a-z0-9-]+", "[a-z0-9-]+:[a-z0-9-]+"' leaf-spine.clab.yml | tr -d '"' | tr ',' '\n' | tr -d ' ' |
    awk -F: '{a[$1]=a[$1]" "$2} END {for (n in a) printf "%-13s%s\n", n, a[n]}' | sort
  [[ -z $1 ]] && echo "\nUsage: ./capture.sh <node> <interface> [ping|traceroute|iperf|bgp] [--no-gui]"
  exit 0
fi

NODE=$1; IF=$2; TEST=$3; GUI=1
[[ $TEST == --no-gui ]] && { TEST=""; GUI=0; }; [[ $4 == --no-gui ]] && GUI=0
docker inspect $LAB-$NODE >/dev/null 2>&1 || { echo "Node '$NODE' is not running. Try: ./capture.sh list"; exit 1; }

mkdir -p captures
PCAP=captures/$NODE-$IF-$(date +%Y%m%d-%H%M%S).pcap
# A helper container joins the node's network namespace, so this works the same for SR Linux, FRR and Linux nodes.
# For iperf, snaplen 256 keeps the file small while keeping every header; other tests capture full packets.
DUR=(); [[ $GUI == 0 ]] && DUR=(timeout 15)
SNAP=0; [[ $TEST == iperf ]] && SNAP=256
cap() { docker run --rm --net container:$LAB-$NODE nicolaka/netshoot $DUR tcpdump -U -nni $IF -s $SNAP -w - 2>/dev/null; }

run_test() {
  sleep 4
  echo ">> running test: $1"
  case $1 in
    ping)       docker exec $LAB-tc1 ping -c 10 192.168.21.10 ;;
    traceroute) docker exec $LAB-tc1 traceroute -n -w 1 -m 8 192.168.21.10 ;;
    iperf)      docker exec $LAB-tc1 iperf3 -c 192.168.21.10 -t 5 ;;
    bgp)        docker exec $LAB-spine2 vtysh -c 'clear bgp *' && echo "spine2 BGP sessions reset; they re-establish in a few seconds" ;;
    *)          echo "unknown test '$1' (use ping, traceroute, iperf or bgp)" ;;
  esac
}

echo "Capturing $NODE:$IF -> $PCAP"
if [[ $GUI == 1 ]]; then
  echo "Wireshark is opening; close its window (or stop the capture) to end."
  cap | tee $PCAP | $WS/Wireshark -k -i - >/dev/null 2>&1 &
  [[ -n $TEST ]] && run_test $TEST
  wait
else
  cap > $PCAP &
  [[ -n $TEST ]] && run_test $TEST
  wait
  echo "\n== Protocol summary"; $WS/tshark -r $PCAP -q -z io,phs 2>/dev/null | sed -n '/Filter/,$p'
  echo "== First packets";     $WS/tshark -r $PCAP 2>/dev/null | head -15
fi
echo "Saved: $PWD/$PCAP"
