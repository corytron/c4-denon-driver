# Changelog

Every release of RealAVR for Denon AVR-X2600H. Lines are written for owners and
dealers, with the issue number.

## Unreleased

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
