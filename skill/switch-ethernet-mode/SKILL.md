---
name: switch-ethernet-mode
description: Diagnose and switch a Windows PC's Ethernet between receiving upstream Internet by DHCP and sharing an upstream adapter to an access point through Windows Internet Connection Sharing (ICS). Use for requests to inspect, verify, or change this local Ethernet/router/access-point topology; do not use for unrelated general network troubleshooting.
---

# Switch Ethernet Mode

Manage the two supported topologies through [`scripts/ethernet-mode.ps1`](scripts/ethernet-mode.ps1). Auto-detect one physical Wi-Fi and one Ethernet port. If ambiguous, inspect Get-NetAdapter -Physical and supply exact -SourceAdapter and -TargetAdapter names consistently, including during verification.

## Workflow

1. Run `ethernet-mode.ps1 -Action Status` before interpreting labels such as “router” or “access point.” Trust observed DHCP, addresses, routes, and ICS roles.
2. Report the current and requested topology. Immediately before a mutation, obtain explicit confirmation because either transition can interrupt connectivity and remote access.
3. After confirmation, run the requested action with `-Apply -Elevate`. Tell the user to accept UAC. Do not alter adapters other than `SourceAdapter` and `TargetAdapter`.
4. Run `-Action Verify -Elevate` and report each failed check. A configured state is not a verified Internet path.
5. If UAC is declined, the cable is disconnected, DHCP supplies no lease, or verification fails, stop and report the observed state. Do not repeatedly toggle modes.

```powershell
# Read-only diagnosis
powershell -ExecutionPolicy Bypass -File .\scripts\ethernet-mode.ps1 -Action Status

# Router supplies Internet to this PC
powershell -ExecutionPolicy Bypass -File .\scripts\ethernet-mode.ps1 -Action Receive -Apply -Elevate

# This PC supplies Internet to a downstream access point
powershell -ExecutionPolicy Bypass -File .\scripts\ethernet-mode.ps1 -Action Share -Apply -Elevate

# Validate the active topology
powershell -ExecutionPolicy Bypass -File .\scripts\ethernet-mode.ps1 -Action Verify -Elevate
```

Resolve the script path relative to this `SKILL.md`; do not assume the current directory is the skill folder.

## Mode invariants

`Receive` means the target is a DHCP/DNS client with a non-link-local address and an upstream default route. ICS must be disabled for the selected pair.

`Share` means the source is the ICS public interface, the target is the ICS private interface, and the target owns `192.168.137.1/24` without an upstream default route. The physical access point must be in AP/bridge mode with its DHCP server disabled. A router still serving DHCP on `192.168.137.0/24` conflicts with Windows ICS.

Do not infer outbound sharing merely because the `SharedAccess` service is running. Conversely, failure to ping a gateway does not prove lack of Internet; use route, DNS, and bound HTTP checks from `Verify`.

## Visual operation

The repository's `EthernetModeSwitcher.exe` embeds this same PowerShell engine. When the user wants a GUI, launch that executable; use this helper for agent-driven status and switching. The executable is unsigned, so UAC may identify the publisher as unknown.
