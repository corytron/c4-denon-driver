<!-- Keep it short. The flow is the one in CONTRIBUTING.md. -->

## What

<!-- The change in a sentence or two. -->

Closes #<!-- the issue this pull request fixes; open one first for anything bigger than a typo -->

## Why

<!-- The problem it solves or the behaviour it changes. If the driver would act on
     its own over the life of the system, name the contract under docs/ that
     decided it. -->

## How it was tested

- [ ] `tools/check.sh` passes (luacheck, busted, ruff, build: the one job CI runs)
- [ ] A change of behaviour comes with a spec
- [ ] `tools/build.sh` builds `build/realavr_x2600h.c4z`
- [ ] On hardware: <!-- controller OS, Composer Pro version, receiver firmware, what you
      did and saw; or "not run on a controller", which is fine if said -->

## Checklist

- [ ] **Capabilities.** This PR does not change the `<capabilities>` block of
      `driver.xml`. If it does, say so prominently above: Composer asks "Restart
      Director?" and the owner must reboot the controller from System Manager.
- [ ] **No private data.** No real LAN address, serial number, MAC, room or project
      name, or screenshot of a real project; placeholders only.
- [ ] **Clean room.** Nothing taken from Denon's Control4 driver, from Snap One's
      documentation or code, or from other drivers' texts.
- [ ] **Manual.** `src/realavr_x2600h/www/documentation.html` is updated if behaviour,
      a property, an action or a status text changed.
- [ ] **Changelog.** A change to what the driver does or what its documentation says
      has a line under `## Unreleased` in `CHANGELOG.md`, with the issue number.
- [ ] **Status.** `docs/status.md` is updated if what runs or what is open changed.
