# Changelog

Every release of RealAVR for Denon AVR-X2600H. Lines are written for owners and
dealers, with the issue number.

## Unreleased

- Matches Denon's own driver where RealAVR had differed (#49-#56):
  - commands are spaced 250 ms apart, and timing settings apply without reconnecting;
  - a silent receiver is noticed within about 30 s, with a retry every 5 s;
  - a repeated input skips the input pause;
  - the main volume step defaults to 0.5 dB, with faster ramps at low volume and a new Volume Ramp Rate setting;
  - after a zone turns on, its state is read again, and the receiver proxy follows the whole unit's power;
  - the menu keys drive the receiver's on-screen menu;
  - play, pause, stop and skip work on HEOS Music and Bluetooth;
  - the tuner pauses after a band change, the Tuner proxy shows on and off, channel and skip keys tune, and the AM minimum is 520 kHz;
  - Debug Mode turns itself off after 90 minutes;
  - the power-management and FM/AM declarations of Denon's driver are added.
- Follow-ups to the Denon parity work (#61, #11, #14, #17, #23, #31, #35, #39):
  - the heartbeat waits its turn behind other commands, and a long Power On Pause no longer drops the connection;
  - after a short silence that swallowed answers, the receiver is read once more;
  - if a zone that was turned on switches itself off and the driver turns it back on, the last volume the user asked for is sent again;
  - held menu and transport keys never build a backlog;
  - the receiver proxy and the tuner treat a receiver in standby as off;
  - the setup page is retried once after a brief error, and the On-Screen Display status keeps the last good reading;
  - Picture Mode, Audio Input Mode, the tuner frequency and the Programming variables no longer flicker on unrelated lines; bass and treble go out in whole dB;
  - the Tuner, HEOS Music and Bluetooth links bind themselves when the driver is added;
  - after power-on the receiver is no longer asked the same questions twice.
- Project start: design and research (#1).
- The driver talks to the receiver: one telnet connection on port 23 with spaced, coalesced commands, a heartbeat, reconnect with backoff, a silent read of the receiver at every connect, and the properties Connection, Last Refused, Command Spacing (ms) and Input Change Pause (ms) (#9).
- Found by the new session simulation and fixed: Control4 commands no longer wait behind the connect-time read, the receiver is read again after it powers on, the heartbeat keeps the command spacing, a driver restart no longer drops its fresh connection, and a Zone 2 answer no longer ends the connect read early (#12).
- The receiver proxy: rooms turn the main zone and Zone 2 on and off, select inputs (HEOS Music and Bluetooth as their own sources) and set volume and mute; volume uses Max Volume (dB) (default 0 dB), with Enforce Max Volume, Volume Step and Standby When All Zones Are Off properties and the Reconnect and Receiver Standby actions (#15).
- Volume uses the same scale as Denon's driver: the level is the receiver's volume number (80 = 0 dB, +18 dB shows as 100), so programming, scenes and room presets keep their meaning when you move from it; Max Volume (dB) still caps it (#18).
- Surround modes (every mode the X2600H can select or report), bass and treble in Navigator, the AM/FM tuner with 56 presets, and the Programming commands with their variables, events and conditionals (#20).
- Bind the receiver by its discovered (SDDP) entry on the Network page, as with Denon's driver: the connection follows address changes and reconnects as soon as the receiver reappears. The driver shows the receiver's Model, Serial Number and Firmware, notices a different receiver and waits for Confirm New Receiver before controlling it, and adds the Refresh State action (#21).
- Optional: the receiver's front-panel display follows the ambient light sensor of a Control4 wall dimmer or switch in the room. Bind its Ambient Light Level (Source) to the new Ambient Light Level (Follower) and set Panel Follows Room Light to On. The display uses Dark, Dim and Bright across the room's learned range, never Off, and pauses after a manual change until the receiver next turns on (#25). After a restart it reconnects the sensor only on the output it saw being connected, since Control4's switches and dimmers number that output differently (#25).
- Optional control of the receiver's on-screen pop-ups: where the volume bar shows, and per input whether the receiver shows it or the source shows its own (so an Apple TV's own volume overlay is not doubled); the Info banners, Now Playing, the ECO meter and Denon's notification alerts. Programming gets Set Info OSD and Set Volume OSD with their variables. Uses the receiver's own setup page on HTTPS port 10443; every setting starts at Leave as set (#28).
- The driver has its own icons: a low-poly picture of the AVR-X2600H in Composer, on Navigators, in the app and on Halo remotes. The Tuner, HEOS Music and Bluetooth sources show the same receiver with a radio, note or wireless badge. Updating in place needs a controller reboot from System Manager, then File > Refresh Navigators; an existing device's Composer tree icon may keep the old picture (#38).
- The audio inputs no longer offer an HDMI connection: on a receiver, the HDMI video inputs and the HDMI monitor output already carry the sound, so each source has one HDMI place to bind (#41).
- The repository now has contribution, security and conduct guides, issue templates and a release checklist, and the Documentation tab is rewritten as a full manual: setup, connections, moving from Denon's driver, every property and programming command, and troubleshooting (#43).
- Fixed: a room turned on from standby could stay on the receiver's previous input, because the input was sent while the receiver was still waking. The driver now waits 4 s after turning a zone on (new property Power On Pause (ms)) and 1.25 s after an input change (#47).
- Surround modes: the Navigator list now holds only what the X2600H can choose (16 modes and the 8 Quick Selects, instead of 113 entries); Set Surround Mode offers the 42 modes the manual lists for it; Movie, Music and Game become the Recall Sound Category command; the receiver's speaker layout is read from its setup page (new read-only property Speaker Layout) and a mode it would refuse for lack of speakers, such as DTS Virtual:X with height speakers, is not sent and is named in Last Refused. Modes the model does not have are refused ("Surround mode not on this model"); every mode keeps its number. This release changes capabilities: after updating, reboot the controller from System Manager, then refresh Navigators (#57).
- The Navigator surround list no longer shows the Quick Selects; they stay as the Quick Select Recall and Store commands in Programming (#64).
- The Documentation tab shows Composer screenshots of the install menu, properties, actions, connections, speaker layout and programming (#68).
- Small fixes from the follow-ups review: nothing is sent while the driver shuts its connection down, Stop drops a volume ramp's last level even after the ramp ended by itself, and an intermediate web answer never mixes into the setup page's reply (#67).
- The dealer manual (the Documentation tab) is rewritten and expanded to about 47,000 words in the Hue driver's layout and style: how every feature works and its timing, worked examples, step-by-step setup and migration, a detailed entry per property, Programming recipes and troubleshooting by symptom; the README follows the Hue and Apple TV companion pages (#62).
