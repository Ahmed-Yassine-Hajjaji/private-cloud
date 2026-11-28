#!/bin/bash
# Creates the SDN zone "lab" and its five virtual networks (VNets).
# Includes a guard that stops the script if the zone already exists
# (running it twice would fail halfway).
# Run as root on the Proxmox host.
set -euo pipefail

# Guard: do nothing if zone "lab" already exists.
if pvesh get /cluster/sdn/zones --output-format json | grep -q '"lab"'; then
  echo "Zone 'lab' already exists, nothing to do." >&2
  exit 1
fi

# The SDN starts its own dnsmasq (DHCP server) for each network, so the program
# must be installed, but the default system service must stay off.
apt-get install -y dnsmasq
systemctl disable --now dnsmasq

# Zone = the container that groups the networks.
#   --type simple   one node, no tunnels between hosts
#   --dhcp dnsmasq  built-in DHCP service
#   --ipam pve      Proxmox records which IP each VM got (required for DHCP)
pvesh create /cluster/sdn/zones --type simple --zone lab --dhcp dnsmasq --ipam pve

# Five networks, one per trust level. Names are limited to 8 characters.
#   vpub  10.20.0.0/24   proxy, honeypot
#   vapp  10.20.1.0/24   API, client VMs
#   vdata 10.20.2.0/24   object storage
#   vops  10.20.3.0/24   CI runner, monitoring, SIEM
#   vllm  10.20.4.0/24   LLM VM (GPU)
i=0
for vnet in vpub vapp vdata vops vllm; do
  # The VNet is a virtual switch (a Linux bridge) named after it.
  pvesh create /cluster/sdn/vnets --vnet "$vnet" --zone lab

  # The subnet gives it an address range:
  #   --gateway   the host's own address in this network (.1)
  #   --snat 1    the host rewrites the source address of VM traffic going out
  #   --dhcp-range  addresses handed out automatically (.100 to .200);
  #                 .10 to .20 stay free for fixed addresses
  #   --dhcp-dns-server  DNS server given to the VMs
  pvesh create "/cluster/sdn/vnets/$vnet/subnets" --type subnet \
    --subnet "10.20.$i.0/24" --gateway "10.20.$i.1" --snat 1 \
    --dhcp-range "start-address=10.20.$i.100,end-address=10.20.$i.200" \
    --dhcp-dns-server 1.1.1.1
  i=$((i + 1))
done

# Everything above only edited the pending configuration. This applies it.
pvesh set /cluster/sdn

echo "SDN applied. Interfaces present: $(ls /sys/class/net | grep -E '^v(pub|app|data|ops|llm)$' | xargs)"
