# Repository, documents and dealer manual: the standard (#43)

Owner's request (2026-12-09): RealAVR's GitHub setup, its documents and its
Documentation tab meet the standard of the sister Control4 driver projects.
The model is the AWOL Vision driver (`~/projects/c4-awolvision-driver`): one
AV device, a clean-room replacement for the maker's own driver. The Hue
driver (`~/projects/c4-hue-driver`) is the origin of the standard, and VIZIO
(`~/projects/c4-vizio-e65-e1`) is a second example of the manual.

## D1. What is ported and what is not

The shared rules of 2026-12-08 freeze process tooling: no tool is ported
between repos. So this work brings over:

- the **static GitHub setup**: community files, templates, configuration;
- the **documents**: README, docs index, status, release checklist;
- the **dealer manual's** structure and quality.

It does **not** bring over the drift, deploy, Scorecard, code-scanning
triage, labels or release workflows, `tools/changelog.py`,
`tools/check_links.py`, `tools/deploy.py`, or any other tool.

- **CI** stays one job.
- **Releases** are `gh release create vX.Y --title "X.Y Name" --notes "<codename blurb>" --generate-notes` with the `.c4z` attached.
- **Labels** come from `.github/labels.json`. The coordinator applies them once, with `gh label`; there is no workflow for them.

## D2. Files and owners (one writer per file)

| Owner | Files |
|---|---|
| A, GitHub setup | `CODE_OF_CONDUCT.md`, `CONTRIBUTING.md`, `SECURITY.md`, `.github/ISSUE_TEMPLATE/{bug_report.yml,feature_request.yml,beta-feedback.yml,config.yml}`, `.github/PULL_REQUEST_TEMPLATE.md`, `.github/CODEOWNERS`, `.github/dependabot.yml`, `.github/labels.json`, `.github/release.yml`, `.github/codenames.json`, `.github/codename-notes.json`, `docs/release-checklist.md` |
| B, dealer manual | `src/realavr_x2600h/www/documentation.html` |
| C, project docs | `README.md`, `docs/README.md`, `docs/status.md` |
| Coordinator | `CLAUDE.md`, `CHANGELOG.md`, `NOTICE`, `.github/workflows/ci.yml`, repository settings, this file |

**Codename files.** `.github/codenames.json` and `codename-notes.json` start
as `{}`. The coordinator fills them when a theme is chosen. Never write how
names are picked anywhere.

## D3. Rules for every writer

1. **Clean room.** Never open anything under `local/`. Never quote, paraphrase
   in detail or reconstruct Denon's Control4 driver. Describe RealAVR from its
   own sources only: `src/`, `docs/design.md`, the `docs/*-design.md`
   contracts, `docs/research/` except `behaviour-spec.md`, and `CHANGELOG.md`.
2. **Public repo, so no private data.** No LAN addresses, serials, MACs,
   Control4 device ids, room or project names. Placeholders: receiver
   10.0.2.170, controller 10.0.2.10, serial `DNTEST0000001`, rooms "Room A"
   and "Room B".
3. **Trademarks.**
   - Keep NOTICE's non-affiliation line, and repeat it in the README and the
     manual: "Not affiliated with, endorsed by or supported by Denon, Sound
     United, D&M Holdings or Snap One. Denon is a trademark of Sound United,
     LLC; Control4 is a trademark of Snap One, LLC." (as NOTICE; name no
     parent company.)
   - Brand is **RealAVR**. "Denon" only names the receiver.
4. **No copied material.** Never copy passages from Snap One, Denon or the
   sister projects' texts. Adapt the structure and the level of detail, and
   write RealAVR's content in its own words. Sister-project files may be
   read as models.
5. **Accuracy over volume.** Every property, command, variable, event and
   conditional named must exist in `src/realavr_x2600h/driver.xml` and
   `dn/surface.lua`, spelled exactly. Where behaviour is uncertain, read the
   module; never guess. Where a hardware check is still open
   (`docs/status.md`), say "not yet confirmed on hardware".
6. **Links must work.** Relative links point at files that exist.
7. **Style.** Plain English for a dealer or a careful owner. Short sentences,
   numbered steps for procedures, no marketing.

## D4. The dealer manual (B)

Model:
`~/projects/c4-awolvision-driver/src/awol_ltv3500/www/documentation.html`.
Its CSS, layout, numbered chapters, contents list and tone are the standard.
Read it with `grep -n '<h[1-3]'` and then sections with `sed -n`.
`~/projects/c4-hue-driver/docs/documentation-plan.md` (first 60 lines) says
what a manual must achieve: a layman can install and use **all** of the
driver from it alone.

**Chapters (numbered, with a contents list):**

1. **What the driver does, and what it does not.** Also covers: which
   receiver and firmware; OS 3.x and 4.x; why it was written.
2. **Setting up the receiver:**
   - network control on, and Network Standby / IP control kept on in standby;
   - the Web Setup page and Setup Lock (HTTP 423);
   - one telnet client at a time.
3. **Adding the receiver in Composer:**
   - bind the Network connection to the receiver's discovered (SDDP) entry,
     not a static IP;
   - identity check;
   - updating the driver in place (never delete and re-add);
   - a `<capabilities>` change needs the controller rebooted from System
     Manager.
4. **Connections and rooms:**
   - every connection by name: the HDMI video inputs, which carry the sound;
     the audio inputs (coax, optical, stereo); the HDMI monitor output; the
     Main Zone and Zone 2 room outputs; the speaker outputs; the antennas;
   - the Tuner, HEOS Music and Bluetooth proxies, and their outputs bound
     by hand to the receiver's Tuner, HEOS Music and Bluetooth inputs;
   - behind a projector or TV;
   - Zone 2.
5. **Replacing Denon's driver, step by step, with the way back.** Facts
   learned on the house:
   - add RealAVR as a new device;
   - clear the old driver's network binding first, because only one telnet
     client is allowed;
   - move each source, output and room connection from the old proxies to
     RealAVR's;
   - bind the three internal links;
   - the old driver can stay in the project, unbound, as the way back;
   - save the project only when satisfied.
   Describe RealAVR's side only; nothing about how Denon's driver is built.
6. **Power, inputs, volume and zones:** how rooms power zones, input
   selection, volume ramps, mute, Zone 2, standby behaviour.
7. **Surround modes, tone and settings.**
8. **On-screen displays.** Fold in the existing section.
9. **Front panel follows the room's light.** Fold in the existing section.
10. **Tuner, HEOS and Bluetooth.**
11. **Programming:** every command with its parameters, every variable,
    event and conditional, from `dn/surface.lua`. Tables are fine.
12. **Properties:** every property in driver.xml, what it does, its values
    and its default.
13. **Troubleshooting:** Connection and Last Refused properties, Debug Mode,
    common symptoms (no input switching after an update → controller
    reboot, Setup Lock, "Not read" statuses, one telnet client).
14. **Limits and known issues:** open issues by number.
15. **Glossary.**

The page carries its own CSS and no external resources. `tools/build.sh`
appends the changelog; check how before editing the end of the file.

## D5. Project docs (C)

**`README.md`, after AWOL's.** It has, in order:
- title;
- badges: CI, Changelog, License;
- the **Documents** line: Changelog, Current state, Design notes,
  Contributing, Security policy, Code of conduct, License and notice;
- a status callout;
- what it is;
- what it adds over the stock driver (in our words, no detail of its
  internals);
- requirements;
- installation, pointing at the manual's chapters;
- building from source (`tools/check.sh`, `tools/build.sh`);
- how the project is run: issues, board, releases with codenames, without
  the naming rule;
- clean-room statement;
- licence and non-affiliation.
The files A writes exist once the PR lands; link them.

**`docs/README.md`.** An index of every file in `docs/`, `docs/research/` and
`docs/reviews/`, each with one line.

**`docs/status.md`.** At most about 8 KB of current state:
- what runs on the house: build 45 test install, not yet saved; the stock
  driver kept, unbound;
- stage 4 hardware checks done and open (from issues #28, #36, #39);
- open issues with links (`gh issue list -R corytron/c4-denon-driver`);
- next steps.

## D6. GitHub setup (A)

Model: `~/projects/c4-awolvision-driver` (same file names). Adapt each to
RealAVR:
- **SECURITY.md:** private vulnerability reporting, scope: the driver, its
  telnet and Web Setup use, the build.
- **CONTRIBUTING.md:**
  - setup (`tools/check.sh`, `tools/build.sh`);
  - the GitHub flow;
  - the clean-room rule stated for contributors: never submit code or text
    from Denon's driver;
  - the private-data placeholders.
- **CODE_OF_CONDUCT.md.**
- **Issue templates:** a bug report that asks for receiver firmware, the
  controller OS, the Driver Version, the Connection property and a Debug
  Mode log, with a reminder to remove addresses.
- **labels.json:** AWOL's set, adapted (keep `question`, `security`,
  `deploy`).
- **release.yml:** categories for generated notes.
- **dependabot.yml:** github-actions only.
- **CODEOWNERS:** `* @corytron`.
- **`docs/release-checklist.md`:** the minimal flow of D1, including the
  codename blurb as the first sentence of the notes and prereleases
  `vX.Y-beta.N` that never move.

## D7. Done

`tools/check.sh` passes (the coordinator runs it). No file outside the
writer's row is touched. Each writer reports in ≤1.5k characters: files
written, anything uncertain, anything left out and why.
