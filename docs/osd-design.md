# On-screen displays: design contract (#28)

Status: **built**, 2026-12-09, branch `feature/osd-28`. Conventions as in [`stage3-design.md`](stage3-design.md). Built inline by the coordinator. It consists of two modules, `dn/websetup.lua` (the client) and `dn/osd.lua` (the rules), plus wiring and a Programming surface addition.

## The owner's request

The receiver's on-screen pop-ups should be switched on and off at will, and intelligently:
- **Info banners:** they show at power-on and on input or surround changes, and they are intrusive.
- **The volume bar:** it helps on a source that shows no volume of its own. It is in the way on a source that shows its own volume overlay while it controls the receiver, such as an Apple TV.

## The owner's decisions (#28, 2026-12-09)

- **Per-input property:** each receiver input has one property that says whose volume overlay that input uses, the receiver's or the source's own. The driver switches the receiver's Volume OSD as the input changes.
- **Volume changes from Control4:** on a "source's own" input, the receiver's volume OSD stays off, even for Control4 volume changes.
- **Info:** it has a property (On / Off / Leave as set), plus Programming commands and a variable.
- **Scope:** the ECO meter OSD and the Notification Alerts are included too.

## 1. The route

The route is the receiver's Web Setup. Source: [`research/websetup-inventory-2026-12-09.md`](research/websetup-inventory-2026-12-09.md). It was verified on the owner's AVR-X2600H, and a write was tested.

- **OS1 Transport:**
  - **Read:** `GET https://<host>:10443/ajax/<menu>/get_config?type=<n>`.
  - **Write:** `GET https://<host>:10443/ajax/<menu>/set_config?type=<n>&data=<url-encoded XML>`.
  - **The host:** it is the address of the telnet binding 6001, from `C4:GetBindingAddress` (API `32_serial_network_device/_2`). That works for an SDDP binding and a static one alike. The host must match `^[%w%.%-]+$`, or nothing is sent.
  - **Independent of telnet:** the route does not use or need the telnet socket.
- **OS2 Settings and codes:** they come from the page's own scripts and the read answers.

  | Setting | Menu, type | Write data | Codes |
  |---|---|---|---|
  | Volume OSD | video, 7 | `<OnScreenDisplay><Volume>v</Volume></OnScreenDisplay>` | 1 Bottom, 2 Top, 3 Off |
  | Info OSD | video, 7 | `<OnScreenDisplay><Info>v</Info></OnScreenDisplay>` | 0 Off, 1 On |
  | Now Playing OSD | video, 7 | `<OnScreenDisplay><NowPlaying>v</NowPlaying></OnScreenDisplay>` | 1 Always On, 2 Auto Off |
  | ECO Meter OSD | general, 3 | `<ECO><OnScreenDisplay>v</OnScreenDisplay></ECO>` | 1 Always On, 2 Auto, 3 Off |
  | Notification Alerts | general, 12 | `<Notifications><Alerts>v</Alerts></Notifications>` | 0 Off, 1 On |

  - **How a read is parsed:** the value is the first whole number in the leaf, found inside its parent element (`OnScreenDisplay`, `ECO`, `Notifications`).
  - **One leaf per write:** each write changes a single leaf, as the page itself does.
  - **Missing leaves:** a leaf missing from a read, or showing `display="1"`, does not exist on this model. It is never written.
  - **Greyed-out leaves:** a leaf with `display="2"` or `gray="1"` is shown greyed out and is never written. The receiver does send `gray="1"` on other items (#30 review m3).
- **OS3 Requests:**
  - **Timing:** one request at a time, queued in order, each with a 10 s total timeout.
  - **Answers:**
    - The answer to a request is the last response of its transfer.
    - **200:** the request succeeded.
    - **423:** "Setup Lock is on at the receiver". Nothing more is tried until the next trigger.
    - **A redirect (3xx):** the transfer is aborted in `OnHeaders` (API `35_url/_9`).
    - **Anything else, or a body over 16 KB:** a failure.
  - **After a write:** a pass that wrote is followed, 15 s later, by a read-only pass (the receiver answers a read with the old value for up to about 10 s after a write: measured on the owner's receiver, 2026-12-09), and only what that read shows is displayed and published. A write alone is never taken as proof, and a value the receiver did not keep is logged (#30 review m4).
  - **One address per pass:** a pass takes the receiver's address once, and uses it for all its requests (#30 review M2).
- **OS4 TLS:**
  - **Certificate checks are off:** the receiver serves a self-signed certificate with no usable name. So the request turns off `ssl_verify_peer` and `ssl_verify_host` (API `35_url/_12-SetOption`) for these requests only.
  - **What crosses the connection:** the driver sends no credentials and no secret. The only data it sends are the fixed codes above, built from tables and not from any text a person typed.
  - **What an impostor could do:** a device that took over the receiver's address on the LAN could feed the driver wrong readings, and see which codes the driver writes. It gains nothing else, because the requests carry nothing else.
  - **Pinning:** pinning the certificate was considered, but the Lua URL interface hands the driver no peer certificate. It is a follow-up if the SDK grows one.

## 2. The rules

- **OS5 Properties** (all new, all optional). Their defaults change nothing, so an update leaves the receiver as it was.

  | Property | Values (default first) |
  |---|---|
  | Volume OSD | Leave as set / Top / Bottom |
  | Volume OSD on `<input>` (one for each of the 13 inputs of `dn.inputs`) | Receiver's / Source's own |
  | Info OSD | Leave as set / On / Off |
  | Now Playing OSD | Leave as set / Always On / Auto Off |
  | ECO Meter OSD | Leave as set / Always On / Auto / Off |
  | Notification Alerts | Leave as set / On / Off |
  | On-Screen Display (read-only) | the last values read, or why they could not be read |

- **OS6 The wanted value of each setting:**
  - **Volume:**
    - When Volume OSD is "Leave as set", the driver does not touch the receiver's volume setting.
    - Otherwise:
      - the main zone's current input set to "Source's own" gives **Off**;
      - any other known input gives the chosen position (Top or Bottom);
      - an unknown input gives nothing, and the setting is left alone.
    - This covers Control4's own volume changes too, the owner's second decision: the receiver's overlay is off on that input, whatever changed the volume.
  - **Info, Now Playing, ECO meter and Alerts:** the property's value. "Leave as set" leaves the setting untouched.
  - **Programming override (OS9):** for Info and Volume, an override that is set wins over the property.
- **OS7 When the driver applies them** (a *pass*):
  - **Triggers:**
    - the connect read is over (`on_probe_done`);
    - the unit powers on;
    - the main zone's input changes;
    - one of the OS5 properties changes;
    - a Programming OSD command runs.
  - **Settle time:** a pass starts 1 s after its last trigger, so a burst makes one pass.
  - **Only while powered on:** a pass runs only while the unit is on. Writes in standby are not proven. A pass that would start in standby is dropped, because power-on triggers one anyway.
  - **Not past the identity gate:** while the identity gate refuses commands (stage 3b), a pass reads nothing and writes nothing.
  - **Checked again before every write:** power and the gate are checked before each write too. A pass that meets standby or a closed gate writes nothing more (#30 review M2).
- **OS8 A pass:**
  - **Reads:** it reads all three menus (video 7, general 3, general 12), so the status and the variables always show the receiver.
  - **Writes:** then it writes each leaf whose wanted value differs from what was read.
  - **Afterwards:** it updates the On-Screen Display property and the variables (OS10) from what it read, changed by what it wrote successfully.
  - **A failed request:** the pass ends. It is retried once 30 s later, and after that only at the next trigger.
  - **A trigger during a pass:** it marks the pass dirty, and a new pass follows when this one ends.
- **OS9 Programming commands:** these are appended to the surface, which is not frozen yet.
  - **The commands:**
    - **Set Info OSD**, with `State` (On, Off, Follow Property).
    - **Set Volume OSD**, with `Mode` (Top, Bottom, Off, Follow Property).
  - **How an override behaves:** On, Off, Top or Bottom sets an override that holds until the unit goes to standby or Follow Property is chosen. Then the properties rule again. An override sent while the unit is in standby takes effect at the next power-on (#30 review M1).
  - **The identity gate:** refused commands are refused here as for every Programming command.
- **OS10 Variables:**
  - **The variables:** `INFO_OSD` (On, Off) and `VOLUME_OSD` (Top, Bottom, Off). They are STRING list variables, each with its "Changed" event and conditional, appended to `dn.surface`.
  - **Where their values come from:** the values come from the receiver, by a read (D3). The pass publishes them into a new `osd` field of the session's state through `State:apply{kind = "osd"}`.
  - **First fill:** the first fill is silent, as for the connect read.

## 3. Compared with the stock Denon driver

- **The stock driver:**
  - It offers one OSD setting, Now Playing (Always or 30 s), sent over telnet as `SSOSDPBS`. That command is in neither published protocol document.
  - It has no Volume, Info, ECO meter or Alerts control, no per-input rule, and no Programming for them.
- **RealAVR:**
  - It uses the Web Setup for all five settings, so telnet keeps only the commands the protocol documents.
  - It never holds the telnet socket for these settings, so it works beside the stock driver too.

## 4. Tests

The spec is `tests/spec/osd_spec.lua`, with a fake HTTP that records URLs and answers from tables. It covers:
- the parsing of the three answers, including a missing leaf and `display="1"`;
- the URL and data encoding of each write;
- the volume rule by input and the effect of "Leave as set";
- the triggers, the coalescing and the standby drop;
- 423, a timeout and a 3xx;
- the retry, which happens only once;
- the identity gate;
- overrides and their end at power-on;
- the silent first fill of the variables.

`tests/spec/websetup_spec.lua` covers the client: the queue, the timeout, the body cap, the host check and the redirect abort.

## 5. Hardware checks (stage 4 list)

- **H-OSD1:** set Volume OSD to Top, mark Media Player "Source's own", and switch inputs. Volume from the Apple TV remote shows no receiver bar; on Blu-ray it shows.
- **H-OSD2:** set Info OSD to Off and power-cycle. No info banner appears at power-on or on a surround change.
- **H-OSD3:** confirm whether a write is accepted in standby. If it is, OS7 may drop its power-on condition later.
