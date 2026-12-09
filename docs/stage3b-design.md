# Stage 3b contract: finding the receiver and knowing it is the same one (#21)

Status: **built**, 2026-12-09 (review fixes of #24 folded in), branch `feature/stage3b-21`. It implements [`design.md`](design.md) D2 (address), D15 and D18, and settles D9. Conventions as in [`stage3-design.md`](stage3-design.md). Built inline by the coordinator (small, closely coupled pieces).

## 1. The address comes from SDDP (D2)

**Owner, 2026-12-09:** the receiver is bound in Composer's Connections ▸ Network tab by its **SDDP** entry, as the owner does with Denon's driver, not by a static address. SDDP follows the receiver through address changes.

- The receiver announces itself over SDDP as type `"Denon:AVR-X2600H"`, with the primary proxy `receiver` and the proxies `receiver,tuner,media_player`. This was read on 2026-12-09 with one read-only SDDP search from the VM.
- The stock driver declares the same type, in the singular `<search_type>` form. RealAVR declares it in that form, and also in the `<search_types><type>` form that XML `15_common_xml/_21_searchtypes` documents. Either way Composer's Network tab can match the discovered receiver to this driver.
- `<identify_text>` (in `<config>`) tells the dealer how to make the receiver identify itself. The front-panel combination is a hardware fact: hold DIMMER and ZONE2 ON/OFF together for 3 seconds. The wording is ours.
- **No "IP Address" property.** The first design offered it as an override. Composer's Network tab already accepts a typed address for a house without SDDP, and a second place to set the address could disagree with the first. design.md D2 is updated.
- **Reconnect when the receiver comes back.**
  - The driver registers for the system event `OnSDDPDeviceStatus` (API `7_event/_5.5`) for device 0, the documented "all devices" (`7_event/_1`). Filtering by its own device id is not documented.
  - On any such event while the link is `lost` or `refused`, it reconnects at once (`session:retry_now()`) instead of waiting out the backoff. It does this at most once every 10 s.
  - The event's data format is not documented beyond "uuid and online", so the driver does not parse it: another device's event costs at most one connect attempt.
  - Otherwise the backoff (5-60 s) already follows a changed address, because every connect uses the binding's current address.

## 2. Identity (D15)

- **Read:** `VIALL2?` is the first query of the probe. The stock driver uses this query for model, serial and firmware. Its reply lines and what they become:

  | Line | Event | State |
  |---|---|---|
  | `VIALL2S/N.<serial>` | `{kind="info", key="serial", value=<serial>}` | `info.serial` |
  | `VIALL2<NAME>:<version>` (e.g. `MAIN:`, `MAINFBL:`, `DSP:`) | `{kind="info", key="fw." .. NAME, value=<version>}` | `info.fw.<NAME>` (flat key) |
  | `VIALL2<model>` (no colon, not `S/N.`) | `{kind="info", key="model", value=<model>}` | `info.model` |

  A reply the parser cannot place stays `other`. Hardware check 14 reads it once.
- **Routing:** identity lines go to the session's own `on_identity` hook, both in the silent read and after it, and never to `on_change`, whose debug log would carry the serial. `state.info` is cleared at every connect, so only this connection's answer counts.
- **`dn.identity`**: `identity.new(deps, store, show)`.
  - `store` is `{get(name), set(name, value)}` over `C4:PersistGetValue`/`PersistSetValue` (API `26.5_persistence`).
  - `show(status, model, serial, firmware)` updates the read-only properties.
  - `:on_change(path, value)` handles `info.*`. `:blocked()` returns a boolean. `:confirm()` is the action.
- **Rules:**
  - The first serial ever read is stored and becomes the receiver's identity, with no click (the first connect claims it).
  - A later serial that matches: status `"<model>, serial confirmed"`.
  - A serial that differs: status `"Receiver changed: run Confirm New Receiver"`, and the driver **controls nothing** until the action. It still reads the receiver and shows its state; proxy commands and Programming commands are refused and logged. This covers R38 and R42.
  - **Confirm New Receiver** stores the current serial and unblocks.
  - A model that does not contain `X2600H` gets the status `"<model>: tested on the AVR-X2600H only"` and keeps working (R39).
  - **While a serial is stored, control waits for this connection's serial.** This covers the time from driver start, and from every change of the link, until `VIALL2?` is answered. `VIALL2?` goes first, so the wait is about one command spacing.
    - Commands in that window are refused, not held (#24 review). That includes commands that arrive while the link is down.
    - Identity runs first in `on_probe_done`, so the power-on sets avproxy holds are not released to an unchecked receiver.
  - No reply to `VIALL2?` never blocks: a connect read that ends without one opens the gate. The status stays `"Not read yet"` until a serial is read.
  - Allowed while blocked: the Max Volume enforcement (`avproxy` `_enforce`), which only lowers the volume to the cap. It is protective, so it is not gated.
  - The serial is never written to the log. It is shown only in the Composer property, behaviour spec C5.
- **Properties** (read-only): Receiver Identity (the status), Model, Serial Number, Firmware (the `MAIN` version).
- **Actions:**
  - Confirm New Receiver.
  - Refresh State (`session:refresh()`: the probe again, behind commands, when connected).

## 3. Duplicate instances (D18), simplified

The receiver takes one telnet client. A second RealAVR, or Denon's driver, on the same receiver is already reported by the link as `Refused: another client may hold the receiver` (stage 1), and the Documentation tab says what to do. Comparing siblings by serial would need an undocumented way to read another device's property, so it is left out. design.md D18 is updated.

## 4. Network Control in standby (D9)

Neither the protocol inventory nor the probe has a telnet command to read or set "Network Control". So v1 has no property and no action for it. The Documentation tab keeps its line: set it to Always On on the receiver. design.md D9 is updated.

## 5. Pieces

- `dn/link.lua`: `Link:retry_now()`. When the link is `lost` or `refused`, it cancels the reconnect timer, resets the backoff and connects.
- `dn/session.lua`: `retry_now()`, `refresh()`, and `VIALL2?` in `PROBE`.
- `dn/parser.lua`, `dn/state.lua`: the `info` rows.
- `dn/identity.lua`: new (`on_link`, `on_change`, `on_probe_done`, `blocked`, `why`, `confirm`).
- `dn/runtime.lua`: `store()`.
- `driver.lua`:
  - the identity, its properties and the gate on `ReceivedFromProxy` and `ExecuteCommand`;
  - the two actions;
  - `OnSystemEvent`, and `RegisterSystemEvent` in `OnDriverInit`.
- `driver.xml`: search types, `identify_text`, 4 properties, 2 actions.
- **Specs:** every rule of §2, `retry_now` in each link state, the parser rows, and end-to-end through `driver.lua`.
- **avrsim:** `VIALL2?` gets a fixed reply. Parity is rerun.

## 6. Compared with the stock Denon driver

| Area | Stock driver | RealAVR | Why |
|---|---|---|---|
| SDDP type | `Denon:AVR-X2600H` (`<search_type>`) | the same, in both XML forms | the owner binds by SDDP |
| Identity read | `VIALL2?`, shown as properties | the same query; the serial is also stored and compared | D15 |
| Serial or RS-232 | both, the last bound wins | network only | D1 |
| Receiver swapped | not noticed | blocks control until confirmed | R38 |
| Firmware update commands | present | absent (never-send list D8) | D8 |

## 7. Hardware checks added

- **14** (receiver, read-only): one `VIALL2?`, to confirm the line formats of §2.
- **C11** (test install):
  - The Network tab offers the SDDP entry to RealAVR.
  - After binding by SDDP and a forced address change (DHCP renew), the driver reconnects on its own.
