# Changelog

Every release of RealAVR for Denon AVR-X2600H. Lines are written for owners and
dealers, with the issue number.

## Unreleased

- Project start: design and research (#1).
- The driver talks to the receiver: one telnet connection on port 23 with spaced, coalesced commands, a heartbeat, reconnect with backoff, a silent read of the receiver at every connect, and the properties Connection, Last Refused, Command Spacing (ms) and Input Change Pause (ms) (#9).
- Found by the new session simulation and fixed: Control4 commands no longer wait behind the connect-time read, the receiver is read again after it powers on, the heartbeat keeps the command spacing, a driver restart no longer drops its fresh connection, and a Zone 2 answer no longer ends the connect read early (#12).
- The receiver proxy: rooms turn the main zone and Zone 2 on and off, select inputs (HEOS Music and Bluetooth as their own sources) and set volume and mute; volume maps 0-100 % up to the new Max Volume (dB) property (default 0 dB), with Enforce Max Volume, Volume Step and Standby When All Zones Are Off properties and the Reconnect and Receiver Standby actions. Owners moving from the stock driver: "set volume to N %" means a different loudness (see the Documentation tab) (#15).
