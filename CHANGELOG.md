# Changelog

Every release of RealAVR for Denon AVR-X2600H. Lines are written for owners and
dealers, with the issue number.

## Unreleased

- Project start: design and research (#1).
- The driver talks to the receiver: one telnet connection on port 23 with spaced, coalesced commands, a heartbeat, reconnect with backoff, a silent read of the receiver at every connect, and the properties Connection, Last Refused, Command Spacing (ms) and Input Change Pause (ms) (#9).
