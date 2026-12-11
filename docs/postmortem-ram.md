# Postmortem: memory errors after the RAM upgrade

- Dates: 2026-11-25 (upgrade) to 2026-12-10 (resolved)
- Host: `pve1` (MSI MPG B550 Gaming Plus, Ryzen 7 5800X3D)
- Impact: none on data. The test failed before any VM stored real data, so nothing had to be restored.
- Status: resolved. Final configuration 3 x 16 GB = 48 GB at 3200 MT/s, full Memtest86+ run passed.

## Summary

After upgrading from 2 to 4 sticks (4 x 16 GB), Memtest86+ found 91,281 errors around the 46.1 GB address. A retest at the default JEDEC speed still failed at the same address, which ruled out the overclock (XMP) as the cause. Testing each stick alone in the same slot found one faulty stick. The host now runs on the three good sticks.

## Why this mattered

A hypervisor trusts its RAM completely. A bad bit is not reported, it is just written to disk: into a VM image, into LVM thin-pool metadata, or into the Proxmox cluster database (`/etc/pve`). The corruption can stay invisible for weeks and then show up as a VM that will not boot or a backup that will not restore. This is why the Phase 1 exit list says the memory test must pass before any VM stores real data.

## Starting point

Two kits were mixed, which is the first thing to note:

| Slots (as reported by `dmidecode`) | Kit | Rated speed (JEDEC) |
|---|---|---|
| 0 and 1 | Corsair, 2 x 16 GB | DDR4-2133 |
| 2 and 3 | HyperX, 2 x 16 GB | DDR4-2400 |

All four sticks ran together at 3200 MT/s with the XMP/DOCP profile turned on. The board needed the sticks added one at a time before it would boot with all four (2026-11-25).

## Timeline

| Date | Action | Result |
|---|---|---|
| 2026-11-25 | Installed 4 x 16 GB, XMP at 3200 MT/s | Boots, 62 GiB usable |
| 2026-11-28 | Memtest86+ v7.20, all 4 sticks at 3200 | **Fail**: pass 0, test #8, 91,281 errors, all near 46.1 GB |
| 2026-12-10 | Same test with XMP off (DDR4-2133) | **Fail**: test #3, same 46.1 GB address |
| 2026-12-10 | Each stick alone in slot A2 | Both Corsair pass, one HyperX passes, **the other HyperX fails** |
| 2026-12-10 | 3 good sticks (48 GB), default speed | Full run **passes** |
| 2026-12-10 | 3 good sticks, 3600 MT/s | Does not train (no boot) |
| 2026-12-10 | 3 good sticks, XMP 3200 MT/s | Full run **passes**. Final configuration |

## How the fault was isolated

The method was to change one variable at a time and read what each result rules out.

1. **Errors in one address range, not everywhere.** Random errors across all memory usually mean an unstable setting (speed, voltage, timings). Errors packed around one address point to one physical stick or rank. This was a hint, not proof: the memory controller interleaves addresses across channels and ranks, so an address alone does not say which slot is at fault.
2. **Remove the overclock (XMP off).** Four sticks from two different kits at 3200 MT/s is a lot to ask of the memory controller, so this was the most likely cause and the cheapest to test. If the errors had disappeared, the fix would have been a lower speed or looser timings. They did not: the same address failed at the slowest standard speed, and in an earlier test of the sequence. That points to hardware, not tuning.
3. **One stick at a time, in the same slot (A2).** Keeping the slot fixed means only the stick changes between runs. If a stick fails in a slot where another stick passes, the stick is faulty, not the slot or the board. Three sticks passed and one HyperX failed.

Alternative considered: testing two sticks at a time (halving). It needs fewer runs with many sticks, but with only four sticks, single-stick tests give a clearer answer and also check the slot.

## Final configuration and its tradeoff

| Slot | Stick |
|---|---|
| A1 | HyperX 16 GB (good) |
| A2 | Corsair 16 GB |
| B1 | empty |
| B2 | Corsair 16 GB |

- The two Corsair sticks sit in A2 and B2, the slots MSI recommends for two sticks, so they form a proper dual-channel pair.
- The third stick makes the channels uneven (32 GB on channel A, 16 GB on B). AMD handles this in a mixed mode: the first 32 GB is interleaved across both channels (full bandwidth), the last 16 GB is single-channel (about half the bandwidth). For a lab hypervisor, where running more VMs matters more than peak memory bandwidth, 48 GB beats 32 GB.
- Alternatives: 2 x 16 GB Corsair only (32 GB, fully symmetric), or a new matched 4 x 16 GB or 2 x 32 GB kit (64 GB, symmetric, one product, best stability). The matched kit is the long-term option.
- 3600 MT/s did not train, so 3200 MT/s is the ceiling with this mix. It was verified with a full Memtest86+ run, not assumed.

## What went well

- The memory test was part of the Phase 1 exit criteria, so the fault was found before any VM stored data.
- Each test changed only one variable, so every result could be read without guessing.
- The results were written in the journal on the day, which made this postmortem easy to write.

## What to do differently

- Run a full memory test **right after any RAM change**, before booting the hypervisor for real work. A successful boot proves almost nothing about memory.
- Avoid mixing kits. Sticks sold together are tested together. Mixed kits with different rated speeds and chips make an XMP setting a gamble.
- Treat "it boots after adding sticks one at a time" as a warning sign, not as success.

## Follow-ups

- [ ] Warranty claim for the faulty HyperX stick.
- [x] Re-enable Secure Boot in the BIOS (turned off while testing). Verified 2026-12-10: `mokutil --sb-state` prints `SecureBoot enabled`.
- [x] Check that the `proxmox` entry is still first in the EFI boot order after the BIOS changes (`efibootmgr`). Verified 2026-12-10: `BootOrder: 0004,...`, entry 0004 is `proxmox` (signed shim), and `free -h` shows 46Gi.
- [ ] Later: replace the mixed sticks with a matched kit.
