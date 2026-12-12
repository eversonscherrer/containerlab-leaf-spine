# Multivendor leaf-spine lab with containerlab

A small data-center fabric that runs on a laptop (tested on an Apple Silicon Mac with Docker Desktop).
It follows the reference figure on the [containerlab.dev](https://containerlab.dev) home page: a border-leaf, two spines from different vendors, two leafs, two test clients and one dual-homed client.

All routers run eBGP, and traffic is load-balanced over both spines (ECMP).

```mermaid
flowchart TD
    BL["border-leaf<br/>FRR · AS 65000"]
    S1["spine1<br/>Nokia SR Linux · AS 65100"]
    S2["spine2<br/>FRR · AS 65100"]
    L1["leaf1<br/>Nokia SR Linux · AS 65101"]
    L2["leaf2<br/>Nokia SR Linux · AS 65102"]
    TC1(["tc1 · iperf3<br/>192.168.11.10"])
    CL(["client · dual-homed<br/>192.168.12.10 / 192.168.22.10"])
    TC2(["tc2 · iperf3<br/>192.168.21.10"])

    BL --- S1
    BL --- S2
    S1 --- L1
    S1 --- L2
    S2 --- L1
    S2 --- L2
    L1 --- TC1
    L1 --- CL
    L2 --- CL
    L2 --- TC2

    classDef frr fill:#5bc0f8,stroke:#1b6fa8,color:#000
    classDef srl fill:#0b1f4d,stroke:#5bc0f8,color:#fff
    classDef host fill:#f4f4f4,stroke:#888,color:#000
    class BL,S2 frr
    class S1,L1,L2 srl
    class TC1,TC2,CL host
```

## Mapping to the reference figure

| Role in the figure | In this lab | Why |
|---|---|---|
| Containerized NOS, vendor B (spine1, leaf1, leaf2) | Nokia SR Linux 25.3.3 | Free image with native arm64 support |
| Containerized NOS, vendor A (spine2) | FRRouting 10.2.1 | Arista cEOS requires an Arista account to download |
| Traditional virtual router in a container (border-leaf) | FRRouting 10.2.1 | vrnetlab VMs need KVM, which Docker Desktop on macOS does not provide |
| Test clients and client | netshoot (iperf3, ping, traceroute) | Small image with the usual network tools |

## Requirements

- Docker Desktop with about 8 GB of memory assigned to it, and about 4 GB of free disk for the images.
- Nothing else: containerlab itself runs in a container (see `clab.sh`).

## Usage

```bash
./clab.sh deploy             # start the lab
./test.sh                    # run the checks; output is also saved to results-<timestamp>.txt
./clab.sh destroy --cleanup  # stop and remove everything
```

Log in to the nodes:

```bash
docker exec -it clab-leaf-spine-leaf1 sr_cli     # SR Linux CLI
docker exec -it clab-leaf-spine-spine2 vtysh     # FRR CLI
docker exec -it clab-leaf-spine-tc1 bash         # test client shell
```

## Visualizing the lab

| Command | What you get |
|---|---|
| `./clab.sh graph` | Interactive view of the running lab at http://localhost:50080 (stop with Ctrl+C) |
| `./clab.sh graph --drawio` | `leaf-spine.clab.drawio`, an editable diagram for slides (open it at [app.diagrams.net](https://app.diagrams.net) or with the Draw.io VS Code extension) |
| `./clab.sh graph --mermaid` | A Mermaid flowchart printed to the terminal, like the diagram above |

## Packet capture

`capture.sh` streams a live capture from any lab interface into Wireshark (it must be installed on the Mac) and can run a test at the same time.
A helper container joins the node's network namespace, so this works the same way on SR Linux, FRR and Linux nodes.
Every capture is also saved to `captures/`.

```bash
./capture.sh list                    # nodes and their interfaces
./capture.sh leaf1 e1-1 ping         # tc1's access port while tc1 pings tc2
./capture.sh spine2 eth2 bgp         # spine2 <-> leaf1 link while spine2's BGP sessions reset
./capture.sh spine1 e1-3 traceroute  # TTL-expired replies from each hop
./capture.sh spine1 e1-3 iperf       # does this TCP flow go through spine1 or spine2?
./capture.sh spine2 eth2 bgp --no-gui   # no Wireshark: 15 s capture, summary in the terminal
```

| Test | What to look at in Wireshark | Display filter |
|---|---|---|
| `ping` | ICMP echo request/reply; TTL drops from 64 to 61 across leaf1 → spine → leaf2 | `icmp` |
| `traceroute` | UDP probes with increasing TTL and an ICMP "time exceeded" reply from each hop | `icmp or udp` |
| `iperf` | TCP handshake, window growth, retransmissions | `tcp.port == 5201` |
| `bgp` | NOTIFICATION, a new TCP session on port 179, then OPEN, KEEPALIVE and UPDATE | `bgp` |
| (none) | Background traffic: BGP keepalives and LLDP announcements from SR Linux | `bgp or lldp` |

Interface names: SR Linux nodes use `e1-N`, FRR and Linux nodes use `ethN`.
Because of ECMP, a single flow goes through only one spine. To see which one, capture on the spine1 and spine2 links that lead to the same leaf.

## What `test.sh` checks

| Check | Expected result |
|---|---|
| BGP sessions | All sessions Established within about 30 s to 3 min after deploy |
| border-leaf route to tc2 | Two next hops, one through each spine (ECMP) |
| Ping tc1 → tc2 | 0% loss, about 1–2 ms |
| Traceroute tc1 → tc2 | tc1 → leaf1 → spine1 **or** spine2 → leaf2 → tc2; hop 2 shows both spines |
| iperf3 tc1 → tc2 | About 60–90 Mbit/s; SR Linux forwards in software inside a container, so this is not a performance benchmark |
| Dual-homed client | Reaches tc1 through leaf1 and tc2 through leaf2 |

## Addressing

| Segment | Prefix |
|---|---|
| border-leaf ↔ spines | 10.0.0.0/31, 10.0.0.2/31 |
| spine1 ↔ leafs | 10.0.1.0/31, 10.0.1.2/31 |
| spine2 ↔ leafs | 10.0.2.0/31, 10.0.2.2/31 |
| leaf1 ↔ tc1 / client | 192.168.11.0/24, 192.168.12.0/24 |
| leaf2 ↔ tc2 / client | 192.168.21.0/24, 192.168.22.0/24 |
| Router loopbacks | 10.255.0.0/24 |

## Files

| File | Purpose |
|---|---|
| `leaf-spine.clab.yml` | Topology: nodes, images, links and client setup |
| `configs/*.cli` | SR Linux startup configs (interfaces and BGP) |
| `configs/*.frr.conf`, `daemons`, `vtysh.conf` | FRR configs |
| `clab.sh` | Wrapper that runs containerlab in a container |
| `test.sh` | Connectivity and performance checks |
| `capture.sh` | Live packet capture into Wireshark, optionally while running a test |

## Known issues on macOS (already handled)

- **SR Linux 25.10 and 26.x do not boot on Docker Desktop for Mac.** `net_inst_mgr` aborts with `File exists` while creating the `gateway` veth, and the node never becomes ready. Others have reported the same issue ([example](https://github.com/jp2195/network-automation-demo/issues/38)). The lab is pinned to 25.3.3, which works.
- **MTU mismatch.** containerlab creates links with MTU 9500, while SR Linux uses an IP MTU of 1500. Ping works, but TCP transfers stall. The Linux and FRR nodes set their data interfaces to MTU 1500.
- **Boot time.** SR Linux takes from 30 s to a few minutes to boot, so `test.sh` waits for BGP before testing.
