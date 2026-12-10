# Icons: the AVR-X2600H itself in Composer, on Navigators and on Halo (#38)

Status: contract, 2026-12-09, issue #38, branch `feature/icons-38`. The
PNG files it specifies are committed, rendered on the GPU by
[`tools/icons/render_avr.py`](../tools/icons/render_avr.py) and checked by
[`tools/tests/test_icons.py`](../tools/tests/test_icons.py). The look is the
owner's to approve; the declarations in `driver.xml` do not wait for that.

The owner's brief (2026-12-09): "The icon for avr-2600H should be a crisp low
poly version of an actual avr-2600H that is unmistakable and uses the gpu to
generate the icons, and shows up on navigators, in composer, as well as on
halo remotes". And, while it was written: "make sure to look at icon rules for
awol projector project", "and xbox project".

The rules are those of the owner's AWOL projector driver
(`corytron/c4-awolvision-driver`, `docs/icons-design.md`, rules R1 to R29,
round 5 being the crisp low-poly style he chose) and the look of his Xbox
driver (`corytron/c4-xbox-driver`, `tools/make_icons.py`: chamfered edges, one
lit signature detail, the `media_player` proxy's Navigator icon). Where this
file differs from them, this file wins for this driver, and every difference
is listed in §6.

## 0. The decisions

| # | Decision | Why |
| --- | --- | --- |
| I1 | The icon is **the receiver itself**: the wide, low black chassis of the AVR-X2600H on its four feet, the large MASTER VOLUME knob at the right, the smaller SOURCE SELECT knob at the left with the power button under it, the recessed centre panel holding the display window (lit), the remote sensor, the row of ten buttons and the four front ports, as a crisp low-poly figure of flat facets, seen from the front right and a little above. | The owner's brief. These are the features that tell this receiver from any other box (§4.1). |
| I2 | **Every slot the driver can fill is filled**, for all four proxies: the Composer pair in the header and on each proxy, and a Navigator set on each proxy (§2). | "Shows up on navigators, in composer, as well as on halo remotes". |
| I3 | The Tuner, HEOS Music and Bluetooth proxies show **the same receiver with a round badge** at its lower right: a radio for the Tuner, a note for HEOS Music, radio waves for Bluetooth. | They are three sources of the same box. In the Listen list they sit side by side, and three identical pictures would not tell them apart. The badge glyphs are generic: no HEOS or Bluetooth logo (I6). |
| I4 | **Every file is rendered at its own size** from one model, each with its own level of detail (§4.4). None is an enlargement or reduction of another, and the 16 and 32 px files are simplified, not downscaled. | AWOL R1, R15, R26: crisp at every size. |
| I5 | **Rendered on the GPU**: the model is projected and shaded in numpy, and every polygon is rasterized by `gpu_toolkit.render` (supersampled, box-averaged) under `gpu_toolkit.gpu.acquire()`, on the CPU only when the card is busy. | The owner's brief; the toolkit's rules (its README). |
| I6 | **No text, letter, logo, wordmark or serial plate**: Denon's, HEOS's, Bluetooth's, Snap One's, Control4's or anyone's. The display shows abstract lit segments, not characters. | The repository is public; `NOTICE` carries the trademark lines. AWOL R11. |
| I7 | **Made from numbers, not pictures** (AWOL R12): the model is Denon's published size and positions read off the front-panel line drawing in Denon's online manual, held as numbers in the renderer. No photograph or drawing is traced, sampled or used as an underlay. No image is committed but the shipped files. | Public repository; provenance. |
| I8 | **The committed PNGs are the source of truth.** The renderer needs the gpu-toolkit's venv (numpy, torch, Pillow) and is run by hand when the art changes. `tools/build.sh` packages the committed files as it packages every file under `src/`. The test (standard library only) checks their properties in CI. | CI installs no numpy or torch (AWOL I8, VIZIO I5). |
| I9 | **No icon states.** | `<state>` inside `display_icons`, and the `ICON_CHANGED` notification that switches it, are documented for the UI Button proxy only (UIB 104). The receiver, tuner and media player proxies document no icon state. |
| I10 | **No OS 4 vector icon.** | No document read says where `driver.xml` names one (AWOL I5). |

## 1. Sources

| Short name | What, and what was verified there |
| --- | --- |
| FUND 19 | `~/c4-tools/reference/docs-driverworks-fundamentals/source/includes/19_driver_icon_management/_1-DRIVERICONMANAGEMENT.md`. **Verified:** <br>• Composer's tree and Items pane use the 16x16 "small" image, and the List View the 32x32 "large" one, both at 96 DPI. <br>• `<small image_source="c4z">` and `<large image_source="c4z">` take a path below the package's `www/`, whose folders are the driver's choice. <br>• Each `<proxy>` may carry `image_source="c4z" small_image="…" large_image="…"`; in a multi-proxy driver every proxy has its own pair. <br>• A proxy's pair overrides `<large>` in the List View. <br>• Without custom images the proxy's default icon shows. |
| XML 15 | `~/c4-tools/reference/docs-driverworks-xml/source/includes/15_common_xml/_26-small.md`, `_27-large.md`, `_32-proxy.md`. **Verified:** `<small>` and `<large>` are children of `<devicedata>`. `_32-proxy` lists only `proxybindingid`, `name` and `primary`; the image attributes are FUND 19's. |
| UIB 104 | `~/c4-tools/reference/docs-driverworks-proxyprotocol-uibutton/source/includes/104_ui_button_proxy_capabilities/_1-UIBUTTONCAPABILITIES.md`. **Verified:** <br>• `<capabilities>` holds `<navigator_display_option proxybindingid="…">`, which holds `<display_icons>` with `<Icon width height>`, and optional `<state id>` groups. <br>• Sizes 300, 90 and 70 px. <br>• `controller://driver/<name>/` is rooted at the package's `www/`, and `<name>` "MUST" be the driver's file name (`realavr_x2600h`). |
| FUND 21 | `~/c4-tools/reference/docs-driverworks-fundamentals/source/includes/21_universal_minidrivers/_1-OVERVIEW.md`. **Verified:** artwork in `www/icons/`, with `device/experience_70.png`, `_90` and `_300` alongside the 16 and 32 px pair. |
| SDK-OS3 | Snap One's icon templates as the sibling drivers read them (VIZIO `docs/icons-design.md` §1, AWOL §7.6). **Assumed** here (the templates are not in `~/c4-tools/reference/`): 512 and 1024 px are added for high-resolution app screens. |
| HOUSE | What the owner's house showed for the sibling drivers. **Assumed for this driver, verified for theirs:** <br>• AWOL `docs/composer-checklist.md` steps 62 and 68 (2026-12-04): a `display_icons` set on a display proxy, drawn in the Watch list on a Navigator, in the app and **on a Halo**, after File ▸ Refresh Navigators. <br>• The Xbox driver: the same set on a `media_player` proxy (its driver.xml comment names T3/T4, app, on-screen and Halo). <br>• AWOL F28 (`edge-cases-control4.md`): a device's Composer tree icon is fixed when the device is created. A device created under a build that declared a custom icon follows later changes of the file; one created without keeps Composer's default. |
| UNIT | **Published facts:** <br>• Denon's product information sheet: 434 x 167 x 339 mm (W x H x D, feet included). <br>• The front-panel page of Denon's online owner's manual: its item list and line drawing (power button and indicator, SOURCE SELECT, remote sensor, display, MASTER VOLUME, TUNER PRESET CH −/+, ZONE2 ON/OFF, ZONE2 SOURCE, DIMMER, STATUS, QUICK SELECT 1 to 4, PHONES, SETUP MIC, AUX1-HDMI, USB). <br>**Read off that drawing:** positions and sizes in millimetres, scaled to the published width (§4.2). Nothing of the drawing is in the repository. |

Halo is the one claim no Snap One document makes: no file under
`~/c4-tools/reference/` mentions Halo icons. That Halo draws the
`display_icons` set is the HOUSE observation above, made for the AWOL driver
and assumed for this one. It is checked on the hardware in §8.

## 2. What the package needs

Paths are inside `realavr_x2600h.c4z`; in the repository they are under
`src/realavr_x2600h/www/`. `image_source="c4z"` and
`controller://driver/realavr_x2600h/` are both rooted at `www/`. All names are
lower case. Four proxies × seven sizes = **28 files**.

| Proxy (binding) | 16 px (`small`, `small_image`) | 32 px (`large`, `large_image`) | Navigator set: 70, 90, 300, 512, 1024 px |
| --- | --- | --- | --- |
| Receiver (5001), and the header | `icons/devices_sm/realavr_x2600h_16.png` | `icons/devices_lg/realavr_x2600h_32.png` | `icons/device/experience_<size>.png` |
| Tuner (5002) | `icons/devices_sm/realavr_tuner_16.png` | `icons/devices_lg/realavr_tuner_32.png` | `icons/tuner/experience_<size>.png` |
| HEOS Music (5003) | `icons/devices_sm/realavr_heos_16.png` | `icons/devices_lg/realavr_heos_32.png` | `icons/heos/experience_<size>.png` |
| Bluetooth (5004) | `icons/devices_sm/realavr_bluetooth_16.png` | `icons/devices_lg/realavr_bluetooth_32.png` | `icons/bluetooth/experience_<size>.png` |

Where each appears:

| Where | Size | Slot |
| --- | --- | --- |
| Composer: System Design tree, Items ▸ My Drivers | 16 | `<small>`, each proxy's `small_image` |
| Composer: List View | 32 | `<large>`, each proxy's `large_image` |
| Navigators (T3/T4 touch screens, on-screen) and the Control4 app: the Listen and Watch lists, the room's device tiles | 70, 90, 300 (512, 1024 on high-resolution app screens) | `navigator_display_option` / `display_icons` of the proxy's binding |
| Halo remotes: the device list | the Navigator set (which size Halo picks is not documented) | as above (HOUSE) |

There are no separate room or "experience button" icons for a receiver: the
experience button a room shows for a source is the proxy's `display_icons`
set (UIB 104, FUND 21's `experience_<size>` names). No state groups (I9).
Not used: FUND 21's `device_sm.png` and `device_lg.png` names,
`<identify_image>`, and any undocumented attribute.

## 3. The `driver.xml` text

1. **Header**, after `<version>`:
   `<small image_source="c4z">icons/devices_sm/realavr_x2600h_16.png</small>` and
   `<large image_source="c4z">icons/devices_lg/realavr_x2600h_32.png</large>`.
2. **Each proxy** gains `image_source="c4z" small_image="…" large_image="…"`
   with its pair from §2.
3. **Inside `<capabilities>`**, one `navigator_display_option` per binding
   (5001 to 5004), each with five `Icon` entries (70, 90, 300, 512 and
   1024 px, addressed as
   `controller://driver/realavr_x2600h/icons/<folder>/experience_<size>.png`).

UIB 104 documents the element for the UI Button proxy. The HOUSE shows that
the controller honours it on a display proxy and on `media_player`. For
`receiver` and `tuner` it is **assumed**, and checked in §8.

**Install cost.** Items 1 and 2 are not capabilities. Item 3 changes
`<capabilities>`, so an update in place needs the owner to **reboot the
controller from System Manager** before the Navigator icons load. Then
File ▸ Refresh Navigators. The existing device's Composer tree icon may keep
its old picture (HOUSE, F28).

## 4. The art

### 4.1 What makes it unmistakable

From the front, at any size, in this order of weight:
- a wide, low, black box, about 2.6:1, on four box feet;
- two round knobs of unequal size at the two ends, the larger at the right;
- a lit display window at the top of a recessed centre panel;
- a long row of identical small buttons across that panel.

At 70 px and above the power button under the left knob, the remote sensor
left of the display and the four ports along the panel's foot are added.

### 4.2 The model (numbers, mm; x from the left edge, y down from the top of the front panel)

| Part | Value |
| --- | --- |
| Chassis | 434 wide, 147 high above 20 mm feet (167 overall), 339 deep; the front edge chamfered 4 mm. The top and the right side are cut into regular triangle lattices that are mirrored about the centre plane, shaded as a shallow pillow (AWOL R22, R25) |
| Feet | x 14 to 76 and 358 to 420, 20 high, 70 deep; the front pair 8 mm behind the face, the rear pair 30 mm in from the back |
| SOURCE SELECT | centre (53, 53); collar ring r 28.5; knob r 23, 22 proud |
| MASTER VOLUME | centre (386, 54); collar ring r 35; knob r 29, 26 proud |
| Power button | centre (53, 126), r 7.5, 3 proud; indicator (53, 107), lit green |
| Centre panel | x 99 to 338, y 23 to 147, recessed 2 mm, a darker iron ore |
| Display window | x 133 to 305, y 32 to 62, near-black glass; lit segments in two rows |
| Remote sensor | centre (115, 46), r 8 |
| Button row | x 100 to 336, y 71 to 79, ten buttons with 0.8 mm gaps, 1.5 proud |
| Ports | PHONES (124, 126) r 6; SETUP MIC (149, 126) r 3.2; AUX1-HDMI (287, 126) 16.5 x 5.5; USB (312, 126) 14.5 x 6 |

### 4.3 The look (AWOL R21 to R29, with §6's differences)

- **Materials.** Every facet is one flat colour: no gradient, grain or noise
  inside a facet. Two dark tones carry the body (ramps between two sRGB
  colours):
  - the chassis, knobs, feet and buttons: `#303338` to `#767b84`;
  - the front face and the centre panel: `#1c1e21` to `#41454b`.

  The detail colours are fixed:
  - glass `#0b0e12`, port holes `#08090a`;
  - the display's segments: pale blue `#bfe6ff`, and `#6fa8cc` for the dim row;
  - the power indicator: `#46d36a`.
- **Light.** A facet's place on its ramp is
  0.06 + 0.92 × key + 0.14 × fill + 0.04 × sky (AWOL R24). It is computed in
  camera space:
  - key (−0.60, 0.76, 0.18), from the upper left;
  - fill (0.95, 0.30, −0.05);
  - sky (0, 1, 0).

  So the top is the lightest plane, the face is dark, the right side darker,
  and the knobs' facets step round from light to dark.
- **Shadow.** A soft contact shadow: black with partial alpha, stacked
  translucent rounded footprints under the Navigator art. The pair has none.

### 4.4 Level of detail per size

| Size | View | Knob segments | Detail |
| --- | --- | --- | --- |
| 16 | straight on, 14° above, orthographic | 8 | chassis, both knobs enlarged ×1.55, one lit display bar, the panel; height ×1.25. No buttons, ports, feet detail or lattice |
| 32 | straight on, 16° above, orthographic | 10 | adds the button strip as one band and the power button; knobs ×1.3, height ×1.12 |
| 70, 90 | front right (yaw 18°, pitch 18°), perspective | 12 | everything in §4.2, display as two bars; top lattice 4 × 2 |
| 300, 512, 1024 | as 70 | 16, 20, 24 | everything; display segments in two rows; top lattice 8 × 4, side 4 × 2 |

Supersampling: 16 × 16 per pixel up to 512 px, 8 × 8 at 1024 px. The pair's
body coverage is firmed a little (AWOL R2) so its edge is crisp at 1x.

### 4.5 The badge (I3)

The badge is a disc with a dark rim and a light face, carrying a dark glyph
made of polygons:
- **Tuner:** a radio body with a dial window, its needle and an antenna;
- **HEOS Music:** an eighth note;
- **Bluetooth:** a dot between two pairs of arcs (generic radio waves, not the
  Bluetooth rune).

Placement is the same on every size, measured as fractions of the canvas:
- the Navigator set: centre (0.83, 0.80), radius 0.14, below the volume knob;
- the pair: centre (0.75, 0.69), radius 0.31 at 16 px and (0.77, 0.69), radius 0.27 at 32 px, glyph simplified.

The disc overlaps the receiver, so the picture stays one object (AWOL R6).

## 5. The rules of a committed file (T: checked by `tools/tests/test_icons.py`)

| # | Rule |
| --- | --- |
| R1 T | Every file `driver.xml` names exists under `www/`, is a PNG of exactly the declared size (16, 32, or the `Icon`'s `width` and `height`), RGBA with 8 bits a channel, not interlaced. |
| R2 T | Chunks exactly `IHDR`, `pHYs`, `IDAT`, `IEND`; `pHYs` 3780 × 3780 per metre (96 DPI, FUND 19): no text, time or profile travels in the file. |
| R3 T | Every fully transparent pixel is (0, 0, 0, 0). |
| R4 T | Every proxy has its pair and a five-size Navigator set; every `controller://` address names `realavr_x2600h`; no PNG under `www/icons/` is undeclared. |
| R5 T | The pair: ≥ 25 % of pixels opaque and ≥ 10 % fully transparent, both top corners transparent, the opaque box ≥ 7/8 of the width and ≥ 1/2 of the height (AWOL R5, R7). |
| R6 T | The Navigator set: border transparent all round, nothing clipped (AWOL R18); the opaque box spans 88 to 97 % of the width, centred within 1 % (AWOL R28); its middle row within 4 % of the canvas's height of row 476/1024 (the receiver's set; the badge sets draw the same receiver, their badge lowering the box), with its base below the centre; a partly transparent shadow below the art (AWOL R17). |
| R7 T | Contrast (WCAG relative-luminance ratio): the opaque pixels' mean colour holds 3:1 against white and #f0f0f0; on the dark Navigator wallpaper (24, 30, 44), the mean holds 1.5:1 and the lightest tenth of the opaque pixels holds 3:1 (AWOL R8 as amended by R27). |
| R8 T | From 300 px up, at least 50 % of the opaque pixels have exactly the colour of all four neighbours: flat facets, not grain (AWOL R21). |
| R9 T | One object: the opaque pixels are one 4-connected region (AWOL R6). |

## 6. Differences from the AWOL and Xbox rules

| Theirs | Here | Why |
| --- | --- | --- |
| AWOL R22: the whole mesh mirrored about x = 0 | The chassis, the feet and the lattices are mirrored; the front's details are not | The X2600H's front is not symmetric (a small knob at the left, a large one at the right, the power button under the left one). A mirrored front would be a different receiver. |
| AWOL R23: two tones, nothing else | Two tones plus fixed detail colours: the lit display, the glass, the port holes and the green power indicator | The lit display is this receiver's signature, as the green vent is the Xbox's: it is what "unmistakable" rests on at 16 px, where the knobs are three pixels wide. |
| AWOL I3: the pair under `www/images/` | Under `www/icons/` | FUND 19 leaves the folder to the driver. VIZIO's layout keeps every icon in one tree. |
| Xbox: cairo on the CPU, gradients inside facets | Flat facets rasterized on the GPU | The owner's brief ("uses the gpu") and AWOL round 5's flat facets. |
| AWOL: 8 × supersampling, 6 × at 1024 | 16 ×, 8 × at 1024 | The GPU rasterizer is cheap at 16 × (gpu-toolkit `results/render.md`). |

## 7. The tools

```
~/projects/gpu-toolkit/.venv/bin/python tools/icons/render_avr.py            render all 28 files into src/
~/projects/gpu-toolkit/.venv/bin/python tools/icons/render_avr.py --check    render, write nothing, exit 1 if a committed file differs
~/projects/gpu-toolkit/.venv/bin/python tools/icons/render_avr.py --sheet build/icons-sheet.png
                                                                            also write the contact sheet (never tracked)
```

- **GPU.** The renderer takes the GPU once through
  `gpu_toolkit.gpu.acquire(2000)`, rasterizes all 28 scenes, frees torch's
  cache and releases the turn. The whole set takes seconds, far under the
  two-minute turn. On the CPU (card busy or `GPU_TOOLKIT_DEVICE=cpu`) torch
  uses every core.
- **Parallel.** The CPU work runs in a thread pool sized `JOBS` (default
  `nproc`): building the 28 scenes, firming the pair, and encoding and writing
  the PNGs. The GPU work is one queue on one card, so it stays serial.
- **The test.** `tools/tests/test_icons.py` is standard library only and runs
  in `tools/check.sh` with the other Python tests.
- **The contact sheet.** It shows every file at 100 % on the dark wallpaper,
  white and #f0f0f0, with the pair also at 8×. It is written only on request,
  to an untracked path.

## 8. Control4 guidelines and what to see on the hardware

- **Guidelines.** The icon is the device's own shape and colours, simplified,
  with no text or logo and a soft shadow: Control4's template in subject and
  function. The faceted look departs from its smooth house style, the
  owner's choice for all his drivers (AWOL I10).
- **On the hardware** (the coordinator's install round, not this PR's):
  - after the controller reboot and File ▸ Refresh Navigators, the receiver,
    Tuner, HEOS Music and Bluetooth tiles show their icons on a Navigator, in
    the app and on a Halo;
  - Composer shows the pair in the List View and on new devices' tree
    entries.

  Report any proxy whose tile keeps Control4's default: that would mean the
  controller ignores `navigator_display_option` for that proxy type.

## 9. Compared with the stock Denon driver

From the coordinator's clean-room description (2026-12-09), in our words:

| Slot | Denon's driver | RealAVR | Kept, adopted or departed |
| --- | --- | --- | --- |
| Header `<small>` / `<large>` | Composer's built-in generic receiver images (the `devices_sm` and `devices_lg` folders, no `image_source`); no icon file in the package | The receiver's own pair from the package (`image_source="c4z"`) | Departed: the brief asks for the receiver itself |
| Proxy `small_image` / `large_image` | None, on any of its proxies (receiver, tuner, a `media_player` for Bluetooth) | Each of the four proxies has its own pair | Departed: in a multi-proxy driver each proxy has its own icon (FUND 19); the stock driver's proxies fall back to Control4's defaults |
| `navigator_display_option` / `display_icons` | None | A five-size set on each proxy | Departed: Navigators, the app and Halo otherwise show Control4's generic glyphs |
| Icon states (`<state>`) | None | None (I9) | Kept: no state is documented for these proxies |

The stock driver therefore shows Control4's generic receiver icon everywhere.
Every slot RealAVR fills is new ground, verified against the SDK documents of
§1 rather than copied from that driver. Owners moving from it see the new
pictures only after the controller reboot and a Refresh Navigators (§3). A
device created under Denon's driver is not affected: RealAVR is a different
driver, added as a new device.
