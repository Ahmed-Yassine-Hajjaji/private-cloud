# Phase 2b: Remote access with Tailscale

Goal: reach the Proxmox host and the lab networks from your laptop anywhere, **without opening any port** on the home router, and with access limited to your own devices.
Do this after Phase 2 (the lab networks must exist). Same format as before: answer each *Think* question in your journal before running the step.

## How it works

```
laptop (anywhere) ──outbound──▶ Tailscale coordination ◀──outbound── pve1 (at home)
        └───────────── encrypted WireGuard tunnel (direct or relayed) ─────────────┘
                                                   pve1 forwards to 10.20.0.0/16
```

- Both ends make **outgoing** connections, so no port forwarding is needed. This is why it works behind the box (ADR-008).
- Traffic is encrypted end to end with WireGuard. Tailscale's servers coordinate keys and, if a direct path is impossible, relay encrypted packets they cannot read.
- `pve1` becomes a **subnet router**: it shares the lab networks `10.20.0.0/16` with your tailnet (your private Tailscale network).

**Accepted tradeoff**: you depend on a third-party service for remote admin. If Tailscale is down, you can still administer from home.

## 0. Before you start

- Phase 2 finished (`ip -br addr | grep -E '^v(pub|app|data|ops|llm)'` shows five interfaces).
- Monitor and keyboard on the PC: this phase changes networking and the firewall.

## 1. Secure the Tailscale account first

> **Why**: whoever controls your Tailscale account can add a device to your tailnet and reach your lab. The account is now a door into your infrastructure, so it gets protected before anything is connected.
> **Threat**: a phished or reused password on the account means remote access to the hypervisor.
> **Think**: list every way someone could get into your lab once this phase is done. Which one is now the weakest?

1. Create a Tailscale account by signing in with an identity provider that has 2FA turned on (GitHub or Google), or with a passkey.
2. In the admin console, **Settings > Device management**: turn on **Device approval**, so a new device cannot join until you approve it.

**Checkpoint**: account created. 2FA confirmed on the login provider. Device approval on.

## 2. Write the access policy before adding the host

> **Why**: *secure by default*. Tailscale's default policy lets every device reach every other device on every port. You replace it with a policy that allows exactly what you need, before the hypervisor joins.
> **Threat**: with the default policy, a compromised phone on your tailnet could reach every port of the hypervisor and every VM.
> **Think**: why is the hypervisor given a **tag** instead of being owned by your user account?

In the admin console, **Access controls > JSON editor**, replace the policy with the content of [`host/tailscale-policy.hujson`](../host/tailscale-policy.hujson):

```json
{
  // Only an admin can put the "lab" tag on a device.
  "tagOwners": {
    "tag:lab": ["autogroup:admin"],
  },
  "grants": [
    // Your devices may reach the host's SSH and web UI only.
    {"src": ["autogroup:member"], "dst": ["tag:lab"],      "ip": ["tcp:22", "tcp:8006"]},
    // Your devices may reach the lab networks behind the host.
    {"src": ["autogroup:member"], "dst": ["10.20.0.0/16"], "ip": ["*"]},
  ],
  // Routes advertised by a tag:lab device are approved automatically.
  "autoApprovers": {
    "routes": {"10.20.0.0/16": ["tag:lab"]},
  },
}
```

- `tagOwners`: the host will be owned by the tag `lab` (a role), not by a person. Only an admin can hand out the tag, so a random device cannot claim to be a lab server.
- `grants`: the allow-list. There is no rule from the lab to your devices, so a compromised VM cannot open connections back to your laptop (replies to your own connections still flow).
- `autoApprovers`: only `10.20.0.0/16`, and only from a `tag:lab` device, is approved without a click. A rogue device cannot advertise your home LAN.

**Why `grants` and not `acls`**: both work. `grants` is the syntax Tailscale now recommends and it covers more cases later (see Tailscale's "Grants vs. ACLs" page). An `acls` version of the same policy would be `{"action": "accept", "src": ["autogroup:member"], "dst": ["tag:lab:22,8006", "10.20.0.0/16:*"]}`.

Save it. Tailscale validates the policy and refuses it if the syntax is wrong.

**Checkpoint**: the policy is saved (Save and Discard turn grey). It is versioned in the repo as `host/tailscale-policy.hujson`, so a change to who can reach the lab shows up in Git history like any other change.

## 3. Join your laptop

1. Install Tailscale on the laptop from the official site and log in.
2. Approve the laptop in the admin console (device approval is on).
3. Note the laptop's Tailscale address: `tailscale ip -4` (it looks like `100.x.y.z`). It is called `<LAPTOP_TS_IP>` below.
4. In the admin console, open the laptop's menu and choose **Disable key expiry** only if you accept re-logging less often. Otherwise leave expiry on (safer, it forces a login every few months).

**Checkpoint**: the laptop shows as *Connected* in the admin console.

## 4. Install Tailscale on the host from the signed repository

> **Why**: *verify what you install*. The one-line `curl ... | sh` installer runs a script from the Internet as root without you seeing it. Adding the signed package repository means every install and every update is checked against Tailscale's signing key, and updates arrive through `apt` like the rest of the host.
> **Threat**: a tampered install script, or a host that never receives Tailscale security updates.
> **Think**: what does the `Signed-By` keyring protect against, and what does it *not* protect against?

On the host (browser shell, as root):

```bash
curl -fsSL https://pkgs.tailscale.com/stable/debian/trixie.noarmor.gpg \
  -o /usr/share/keyrings/tailscale-archive-keyring.gpg
curl -fsSL https://pkgs.tailscale.com/stable/debian/trixie.tailscale-keyring.list \
  -o /etc/apt/sources.list.d/tailscale.list
cat /etc/apt/sources.list.d/tailscale.list   # read it: one line pointing at pkgs.tailscale.com with signed-by
apt update && apt install -y tailscale
```

If either URL returns an error, Tailscale may have changed the path for Debian 13: check the Debian instructions on Tailscale's install page rather than guessing.

**Checkpoint**: `tailscale version` prints a version.

## 5. Connect the host as a subnet router

> **Why**: `--advertise-routes` shares only the lab networks, not your whole home LAN (*least privilege*). `--snat-subnet-routes=false` keeps your laptop's real Tailscale address as the source of its packets, so VM firewalls can allow *your laptop* specifically, instead of seeing everything as coming from the host.
> **Threat**: advertising `192.168.8.0/24` too would expose the router and every device on your LAN to the tailnet.
> **Think**: with SNAT turned off, how do the VMs' replies find their way back to your laptop? (Hint: what is every VM's default gateway?)

```bash
tailscale up \
  --advertise-tags=tag:lab \
  --advertise-routes=10.20.0.0/16 \
  --snat-subnet-routes=false \
  --accept-dns=false \
  --netfilter-mode=off
```

- `--advertise-tags=tag:lab`: the host is owned by the tag, not by your user. Tagged devices also have key expiry turned off, which suits a server.
- `--accept-dns=false`: Tailscale does not rewrite the host's DNS settings.
- `--netfilter-mode=off`: Tailscale writes no iptables rules, so the Proxmox firewall is the only packet filter on the host. Without it, Tailscale inserts `ts-input` and `ts-forward` at the top of `INPUT` and `FORWARD` and **accepts everything that arrives on `tailscale0`** before the Proxmox rules are read. The Tailscale access policy still applies, because `tailscaled` enforces it itself. Added on 2026-12-12, see [AIOps 1, step 8](aiops-1-monitoring.md#8-restrict-mon-01s-ports-with-the-proxmox-firewall). On a host that already joined: `tailscale set --netfilter-mode=off`.

It prints a login link: open it on the laptop and approve. Then approve the host in **Machines** if device approval asks.

Before running it, check that the host forwards packets (Phase 2 turned this on): `sysctl net.ipv4.ip_forward` must print `= 1`.

`tailscale up` may print two warnings. Neither blocks this phase:

- *IPv6 forwarding is disabled*: only an IPv4 route is advertised and the lab has no IPv6. Turning IPv6 forwarding on would make Linux ignore router advertisements on `vmbr0` by default and could break the host's own IPv6. Left off on purpose.
- *UDP GRO forwarding is suboptimally configured on vmbr0*: a throughput optimisation (`ethtool` offload settings) that matters at much higher speeds than a home uplink, and that does not survive a reboot unless made persistent. Left for later.

**Checkpoint**: in the admin console, `pve1` shows the tag `lab` and the route `10.20.0.0/16` as approved. On the host: `tailscale status` lists your laptop.

## 6. Let your laptop's Tailscale address through the firewall

> **Why**: the datacenter firewall only trusts `192.168.8.0/24`. Over Tailscale, your laptop arrives from `<LAPTOP_TS_IP>`, which is not in that list. You add **exactly one address**, not the whole Tailscale range `100.64.0.0/10`.
> **Threat**: allowing the whole range would trust every device that ever joins your tailnet, including a stolen phone.
> **Think**: Tailscale's policy (step 2) already restricts who can reach the host. Why also restrict it in the Proxmox firewall? What is this principle called?

Edit `/etc/pve/firewall/cluster.fw` (keep the Phase 1 safety net in mind) and add your laptop's address in two places:

```
[IPSET management]
192.168.8.0/24
<LAPTOP_TS_IP>          # laptop over Tailscale

[group sg-admin]
IN ACCEPT -source 192.168.8.0/24 -p tcp -dport 22
IN ACCEPT -source 192.168.8.0/24 -p icmp
IN ACCEPT -source <LAPTOP_TS_IP> -p tcp -dport 22   # laptop over Tailscale
IN ACCEPT -source <LAPTOP_TS_IP> -p icmp
```

Back up the file first (`cp /etc/pve/firewall/cluster.fw /root/cluster.fw.bak`). Also add the address to `sg-admin`: because SNAT is off, future VMs see the laptop's real address too.

The repo's `host/cluster.home.fw` carries the same lines with the placeholder `<LAPTOP_TS_IP>`. The address is not a secret, but it is personal and this repository is public.

**Checkpoint**: `pve-firewall compile > /dev/null && echo OK` prints `OK`.

## 7. Test from outside

> **Why**: a remote access setup is only proven when tested from a network that is really outside.
> **Think**: when you are at home, both the static route (Phase 2) and Tailscale can reach `10.20.0.0/16`. Which path does the laptop use, and does it matter?

1. Disconnect the laptop from the home Wi-Fi and connect it to your phone's hotspot.
2. On a Linux laptop, accept the subnet routes once: `sudo tailscale set --accept-routes`. (Windows and macOS clients use them by default.)
3. Test:

```bash
tailscale ping pve1                       # direct or relayed path to the host
ssh <you>@<host Tailscale IP>             # SSH over Tailscale (see the note on ~/.ssh/config below)
# browser: https://<host Tailscale IP>:8006
```

If a Phase 2 test container is still running, `ping` it on its `10.20.x.x` address too.

Negative test for the Tailscale policy: port 111 (rpcbind) listens on every Proxmox host, but the policy only allows 22 and 8006, so this must time out:

```bash
nc -zv -w 5 <host Tailscale IP> 111    # blocked by both the policy and the Proxmox firewall (the firewall only since netfilter-mode=off)
nc -zv -w 5 <host Tailscale IP> 3128   # blocked by the policy only
```

Port 111 proves that *something* blocks it, since neither layer allows it. Port 3128 (Proxmox's SPICE proxy) isolates the Tailscale layer: the Proxmox firewall allows it from the `management` set, which now contains the laptop, so only the policy can stop it. Run each command from the **laptop**: run on the host itself, the connection never leaves the machine and both checks show `open`. Control test from home: `nc -zv 192.168.8.10 3128` should connect.

**SSH config note**: if `~/.ssh/config` has a `Host pve1` block with `HostName 192.168.8.10`, then `ssh pve1` still goes to the home address and simply times out on a hotspot. And `ssh <host Tailscale IP>` matches no block, so the right key is not offered (`Permission denied (publickey)`). Add a second alias rather than changing the first, so the LAN path stays as a fallback that does not depend on Tailscale:

```
Host pve1-ts
  HostName <host Tailscale IP>
  User <you>
  IdentityFile ~/.ssh/<lab key>
  IdentitiesOnly yes
```

**Checkpoint**: from the hotspot, SSH and the web UI work. Then check the negative case: from another device on your tailnet that is **not** your laptop (for example your phone with the Tailscale app), the web UI must **not** load, because the Proxmox firewall only trusts the laptop's address.

## 8. Phase 2b exit criteria

- [x] Tailscale account protected by 2FA, device approval on
- [x] Access policy in place before the host joined, copied to `host/tailscale-policy.hujson`
- [x] Host installed from the signed repository
- [x] Host tagged `lab`, only `10.20.0.0/16` advertised
- [x] Firewall trusts the laptop's Tailscale address only, repo file updated
- [x] Positive test from outside (hotspot): `tailscale ping`, SSH and web UI
- [x] Negative tests from the laptop: ports 111 and 3128 time out (3128 proves the Tailscale policy on its own)
- [ ] Optional: web UI refused from another tailnet device (proves the Proxmox firewall on its own)
- [x] Journal entry written

Results of the run on 2026-12-10 are in the [journal](journal.md).

## Things to verify rather than trust

- Tailscale and the Proxmox firewall must not both manage packet filtering. This was verified the hard way on 2026-12-12: with Tailscale's default netfilter mode, `iptables -S FORWARD` showed `-j ts-forward` above `-j PVEFW-FORWARD`, and `ts-forward` accepted every packet from `tailscale0`. Traffic over Tailscale skipped both the host rules and every VM firewall. The 2026-12-10 result for port 111 therefore only proved the Tailscale policy. Check with `iptables -S FORWARD | head -3`: only `PVEFW-FORWARD` should appear.
- If a direct connection is impossible from a given network, Tailscale relays the traffic: it still works, only slower. `tailscale ping` tells you which path is used.
