# The receiver's Web Setup interface: inventory (2026-12-09)

**What was read.** On 2026-12-09 every menu of the AVR-X2600H's browser setup was read from the VM, read-only.
- **Port:** HTTPS port 10443, with a self-signed certificate. The [2026-12-08 probe](probe-2026-12-08.md) saw this port and set it aside, because it does not answer `AppCommand.xml`.
- **Where the meanings come from:** the page's own scripts (`*ServerInterface.js`, `*Settings.js`) and its English string table.
- **One write:** Video ▸ On Screen Display ▸ Volume was set to Bottom and back to Top. That proved writes work.
- **Kept out of this file:** addresses, serial, MAC, account and network details. The raw answers are in the gitignored `local/websetup-2026-12-09/`.

## How it works

- **Read:** `GET https://<receiver>:10443/ajax/<menu>/get_config?type=<n>`. The answer is a small XML document.
- **Write:** `GET https://<receiver>:10443/ajax/<menu>/set_config?type=<n>&data=<url-encoded XML>`.
  - The XML wraps only the changed leaf in its parent tags, for example `<OnScreenDisplay><Volume>3</Volume></OnScreenDisplay>`.
  - It answers HTTP 200, and a read-back shows the new value.
  - HTTP 423 means Setup Lock is on.
- **Menus:** `<menu>` is one of `audio`, `video`, `general`, `inputs`, `speakers`, `network`, `account`, `globals` or `home`. `type=1` of a menu lists its items.
- **The `display` attribute:** 1 means the item is not on this model, 2 means it is shown greyed out, and 3 means it is selectable.
- **Telnet is not involved:** this interface works beside the one telnet client. It does not need the telnet socket. It answered while Denon's driver held telnet and a DTS:X film was playing.

## What each menu exposes

Values were read on the owner's receiver. "Telnet" says whether the published telnet protocol covers the same setting.

| Menu ▸ item (type) | Settings and codes | Telnet |
|---|---|---|
| **Video ▸ On Screen Display (7)** | Volume 1 Bottom, 2 Top, 3 Off · Info 0 Off, 1 On · Now Playing 1 Always On, 2 Auto Off | only Now Playing, undocumented (`SSOSDPBS`, used by Denon's driver) |
| Video ▸ HDMI Setup (3) | HDMI Audio Out · HDMI Pass Through and its source · RC Source Select (1 Power On + Source, 2 Source Select Only) · **HDMI Control (CEC)** · ARC · TV Audio Switching · Power Off Control (1 All, 2 Video, 3 Off) · Power Saving · Smart Menu | no |
| Video ▸ Output Settings (4) | Video Mode (1 Auto, 2 Game, 3 Movie, 4 Bypass) · i/p Scaler · Resolution · Sharpness · Progressive Mode · Aspect | partly (`VSVPM`, `VSSC`) |
| Video ▸ Picture Adjust (2), 4K Signal Format (8), TV Format (9), HDMI Scaler (13) | picture mode, 4K format (1 Standard, 2 Enhanced), TV format | partly (`PV`) |
| **General ▸ ECO (3)** | ECO Mode (1 On, 2 Auto, 3 Off) · Power On Default (1 On, 2 Auto, 3 Last, 4 Off) · **ECO meter On Screen Display (1 Always On, 2 Auto, 3 Off)** · Auto Standby | ECO Mode and Standby only |
| General ▸ Zone 2 Setup (4) | Volume Limit · Power On Volume · Mute Level · L/R level · High-pass filter | no |
| General ▸ Front Display (10) | Dimmer (3 = Dark at reading) | yes (`DIM`) |
| **General ▸ Information (12)** | **live signal status:** sound mode, input signal, sample rate, format; video resolution in ▸ out, HDR in ▸ out, color space, bit depth; monitor capabilities; per-zone source and volume; firmware version; **Notification Alerts (0 Off, 1 On)**, and Status (whether a message from Denon is waiting) | sound mode only |
| General ▸ Usage Data (14), Auto Standby (17), Zone Rename (6), Quick Select Names (7) | as named | Standby and Quick Select only |
| Audio ▸ Volume (7) | Scale · **Volume Limit (1 Off, 2 60, 3 70, 4 80)** · **Power On Level (99 Last, 0 Mute, else a level)** · Mute Level | no |
| Audio ▸ Audio Delay (6) | Auto Lip Sync · Adjust · Lip Sync display · TV Delay | `PSDELAY` only |
| Audio ▸ Center Level (2), Subwoofer Level (3), Surround Parameter (4), Restorer (5), Audyssey (9), Graphic EQ (10) | surround parameters, Cinema EQ, Neural:X, LFE, Restorer, MultEQ, Dynamic EQ, Reference Level Offset, Dynamic Volume, LFC | yes (`PS…`) |
| Inputs ▸ Source Rename (3), Hide Sources (4), Source Level (5), Input Select (6), Input Assign (2) | each input's default and custom names; hidden or shown; level; input mode | no |
| Network ▸ **Network Control (5)** | 1 Always On, 2 Off In Standby | no (settles D9: it can be read and set) |
| Network ▸ AirPlay (9), Spotify Connect (10), Roon Ready (11), TIDAL Connect (12), Qobuz Connect (13) | on or off | no |
| Network ▸ Information (2), Settings (4), Friendly Name (6), Crestron Connected (8) | addresses, DHCP, name | no |
| Speakers (2-19) | amp assign, speaker configuration, distances, levels, crossovers, bass, subwoofer, 2-channel playback, XLR, tactile transducer | partly (levels `CV`) |
| Globals (1-11) | brand, language, friendly name, **zone power**, model type, zone names, **source list with the custom names**, setup lock, speaker preset, system flags | power only |
| Home (1) | each zone's name and current source name | yes |

## New things the driver could control or show

1. **On-screen displays:**
   - The three Video OSD settings: Volume Top, Bottom or Off; Info On or Off; Now Playing Always or Auto Off.
   - The ECO meter OSD.
   - The Notification Alerts (Denon's own messages).

   These are the pop-ups the owner finds intrusive. This is #28.
2. **Live signal status** (Information): incoming audio format, sample rate, and video resolution, HDR and color in and out. Useful as read-only properties or variables, for example "is the TV getting Dolby Vision".
3. **Network Control:** it can be read and set. D9 assumed neither.
4. **HDMI Control (CEC), ARC, Power Off Control and TV Audio Switching:** Control4 setups often turn CEC off. These could be a status, plus an action to set them.
5. **Volume Limit and Power On Level, for both zones:** these could agree with the driver's Max Volume.
6. **Source names and hidden sources:** the receiver's own renamed inputs could be shown or checked.
7. **Streaming endpoints:** AirPlay, Spotify Connect, Roon, TIDAL and Qobuz on or off.
8. **Setup Lock:** can be read, to explain a refused write.

## Limits and open points

- **The certificate:** the driver must turn off certificate checks for this one host (`C4:url():SetOptions{ssl_verify_peer=false, ssl_verify_host=false}`, API `35_url/_12`). Alternatively, it pins the receiver's certificate on first use.
- **No push:** this interface sends no events, so a change made at the receiver is seen only on the next read.
- **Value codes:** they come from the page's scripts. Only the Volume OSD write has been tested.
- **Never write from the driver:** General's Reset, Firmware and Save/Load, Network Diagnostics, and the HEOS account actions. None of them was read either.
