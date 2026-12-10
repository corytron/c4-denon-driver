# On-screen displays review (#28)

One reviewer (Opus), 2026-12-09, diff `main...feature/osd-28`, against `docs/osd-design.md`. Focus: correctness and security. `busted tests`: 1165 successes, 0 failures. `luacheck src tests`: 0 warnings, 0 errors.

**Counts:** 0 blocker, 2 major, 6 minor, 3 nit.

**Verdict on the TLS mitigations:** sound. Every URL part comes from a fixed table or a checked number:
- the menu comes from `MENUS`, and the verb from `VERBS`;
- the type must be a whole number;
- the parent and the leaf must match `^%a%w*$`, and the value must match `^%-?%d+$`;
- the data is percent-encoded;
- the host must match `^[%w%.%-]+$`, so an empty or unbound address is refused.

Neither Properties nor Programming parameters reach a URL. They are only keys into the `codes` tables (`osd.lua:66-83`, `:156-171`). The receiver's answers reach the property and the variables only as numbers, mapped through `labels` (`status_of`, `done`). No header, cookie or credential is sent. One limit applies: the transport's error text (`err_msg`) goes into the On-Screen Display property and the log. That is libcurl text, and at worst it holds the receiver's address in the owner's own Composer. That is acceptable.

## Major

### M1 An override sent with power-on is wiped by the power-on echo
- **Where:** `src/realavr_x2600h/dn/osd.lua:139-141`, with `:208-209`.
- **Scenario:**
  1. A "Watch Apple TV" macro runs Power On, then Set Volume OSD Off (or Set Info OSD Off).
  2. The command runs at once. The override is stored, and the pass a second later is dropped, because `unit.power` is still `standby` until the PWON echo arrives.
  3. The echo arrives through `on_change("unit.power", "on")`, which clears `self.overrides`.
- **Result:** the command answered "sent" and never takes effect. The same happens to any override sent while the unit is in standby, so a macro that sets OSDs before powering on always loses them. OS9 says that an override "holds until the unit next powers on"; it does not say that an override set in standby is discarded.
- **Fix:** clear the overrides when power leaves `on`, so an override lasts until standby. Or, at power-on, clear only the overrides set while the unit was on (stamp each one with the power state when it was set). Add a spec: a command in standby, then power-on, then the pass writes the override.

### M2 A pass checks power, the identity gate and the address only at its start; its writes can reach a unit in standby or an unverified receiver
- **Where:** `src/realavr_x2600h/dn/osd.lua:204-211` (checked once), `:248-265` (the writes), and `src/realavr_x2600h/dn/websetup.lua:118` (`transport.host()` is read again for every request).
- **Scenario:** a pass takes up to 8 requests, each up to 10 s (15 s guard).
  - **Session replaced during a pass:** the SDDP address moves to another device, or the dealer re-binds it. `identity:on_link` sets `verified = false`, so `blocked()` is now true, but the running pass is not gated. Its next `web:set` calls `GetBindingAddress` again and writes to the new, unverified address. That breaks OS7, "not past the identity gate".
  - **Standby during a pass:** the remaining writes go out in standby, which OS7 forbids ("writes in standby are not proven"; H-OSD3 is still open). A Standby or input change only marks the pass `dirty`. Nothing stops it.
- **Fix:**
  - Read the host once per pass and pass it into each request, or have `websetup` refuse a host that differs from the pass's host.
  - Before each write, re-check `ctx.blocked()` and `unit.power == "on"`, and end the pass without a retry if either fails.
  - Optionally, bump `gen` from `on_change("unit.power", standby)` and from a link change, so the pass's callbacks are dropped.
  - Add specs: power goes to standby between the reads and the first write; the gate closes during a pass.

## Minor

### m1 Using `SetOptions` for options documented only under `SetOption`
- **Where:** `src/realavr_x2600h/dn/runtime.lua:95-101`.
- **The documentation:** `35_url/_12-SetOption.md` documents `timeout`, `connect_timeout`, `fail_on_error`, `ssl_verify_peer` and `ssl_verify_host`. `35_url/_13-SetOptions.md` says only that it is "similar". Its own list holds only `response_headers_duplicates` and the `cookies_*` options.
- **If `SetOptions` ignores the SetOption names:**
  - TLS fails closed, because verification stays on. That is safe, but the feature is dead.
  - `timeout` falls back to 300 s (`_12-SetOption.md`). The 15 s guard in `websetup.lua:148` then frees the queue while the old transfer is still open, so requests overlap. That breaks OS3, one request at a time.
- **Fix:** call `transfer:SetOption(name, value)` once per option. That form is documented for each of these names. Or confirm `SetOptions` on the controller during H-OSD1.

### m2 The 16 KB cap is checked after the whole body is buffered
- **Where:** `src/realavr_x2600h/dn/websetup.lua:103`.
- **The problem:** `C4:url` gathers the whole body before `OnDone`. The only bound in the SDK is `Get`'s 4,194,304 bytes (`35_url/_5-Get.md`). A device impersonating the receiver (OS4) can make every pass buffer up to 4 MB in the driver's Lua state.
- **Fix:** add `OnBodyChunk` (`35_url/_7-OnBodyChunk.md`). Count the bytes and return true past `MAX_BODY` to abort. With that callback set, the `body` key is absent (`_7-OnBodyChunk.md`, `_6-OnBody.md`), so gather the chunks yourself.

### m3 The `gray` attribute is ignored when deciding whether a leaf may be written
- **Where:** `src/realavr_x2600h/dn/websetup.lua:55-56`.
- **The problem:** the spec's sample answer (`tests/spec/websetup_spec.lua:17`) carries `display="3" gray="0"`, but `leaf()` looks only at `display`. If the receiver marks a greyed-out item as `display="3" gray="1"`, the driver writes it. One possible case is the ECO meter OSD while ECO Mode is Off. The inventory documents only `display="2"` as greyed, but it never explains `gray`.
- **Fix:** check the raw answers in `local/websetup-2026-12-09/` (which the coordinator can read). If `gray="1"` appears, treat it as not writable, and add a spec.

### m4 A written value is published as the receiver's state without a read-back
- **Where:** `src/realavr_x2600h/dn/osd.lua:263` and `:232-239`.
- **The problem:** after a 200 answer to a set, `values[key].value = code` feeds the property and the `INFO_OSD` / `VOLUME_OSD` variables and their Changed events. Three rules say otherwise:
  - OS3: "a write alone is never taken as proof";
  - D3: a variable changes only because the receiver said so;
  - OS10: the values "come from the receiver, by a read".

  No later pass is scheduled to read it back. OS8 says "changed by what it wrote successfully", so the contract contradicts itself.
- **Fix:** after any write, re-read the written menu, or mark the pass dirty so a pass follows that reads it. Publish only what was read. Then fix OS8's wording.

### m5 A failed write is reported as "Not read", and the writes that worked are thrown away
- **Where:** `src/realavr_x2600h/dn/osd.lua:223-225`.
- **The problem:** when the second write fails (a 423, or a timeout), the property shows "Not read: …", although all three reads worked. The first write has landed, but no variable is published. Status and variables stay stale until the next trigger.
- **Fix:** tell a failed read from a failed write ("Not written: …"), and still publish the values read.

### m6 "Source's own" does nothing while Volume OSD is "Leave as set", and nothing says so
- **Where:** `src/realavr_x2600h/dn/osd.lua:91`. The contract (OS6) asks for this behaviour.
- **Scenario 1:** a dealer marks Media Player "Source's own" and leaves Volume OSD at its default. The receiver's volume bar still shows on the Apple TV. Nothing in the property or the log says why.
- **Scenario 2:** an owner had Volume OSD at Top, so the "Source's own" input was written Off. Moving Volume OSD back to "Leave as set" leaves the receiver at Off on every input.
- **Fix:** documentation and log only:
  - say it in the property's help text;
  - log once per pass when an input is marked "Source's own" and Volume OSD is "Leave as set".

## Nit

- **n1 The driver never stops the client.** `osd:stop()` (`osd.lua:173-183`) does not call `self.ctx.web:stop()`, and `OnDriverDestroyed` (`driver.lua:265`) does not stop the client either. A queued request can still go out after destruction. Its callback is dropped by `gen`. Call `ctx.web:stop()` in `Osd:stop`.
- **n2 The timeout guard does not cancel its transfer.** When it fires (`websetup.lua:148-150`), the C4 transfer keeps running. `runtime.web().get` could return the transfer, and the guard could then call `transfer:Cancel()` (`35_url/_2-Cancel.md`).
- **n3 Leaf matching has two edge cases.**
  - `leaf()` (`websetup.lua:47-51`) falls back to the attribute-less pattern when the attributed leaf holds no number. It may then match a later leaf of the same name, and report it writable. Match the first `<leaf` occurrence only.
  - Cookies keep their defaults (`cookies_save_to_jar` true, `_13-SetOptions.md`). Since a spoofer could fill the jar, set `cookies_use_jar = false` and `cookies_save_to_jar = false`.

## Checked and fine

- **The redirect refusal.** It runs in `OnHeaders` (API from 3.0.0; `minimum_os_version` is 3.3.0). `OnHeaders` is called for each response of a redirect chain, and returning true aborts (`_9-OnHeaders.md`). The abort then reaches `OnDone` with errCode -1 (`_8-OnDone.md`), which the code reports as "redirect refused" before it looks at the errCode.
- **423 handling.** With `fail_on_error = false`, a 423 arrives with errCode 0, so the last response's code decides (`_12-SetOption.md`, `_8-OnDone.md`). A 423 gets no retry.
- **The address lookup.** `GetBindingAddress` is called only when a request is made, never in `OnDriverInit` (`_2-GetBindingAddress.md`). It may return a hostname, and the host pattern allows one.
- **The pass state machine.**
  - `gen` only changes in `_pass` (never while one runs) and in `stop()`, so stale callbacks after `stop()` are dropped.
  - `dirty` re-triggers through the settle timer.
  - A trigger-driven pass cancels a pending retry, and a retry pass schedules no further retry.
  - `stop()` cancels both timers.
- **The connect read.** It is silent (`session.lua:130`), so a reconnect while the unit is on does not clear the overrides. A pass that spans a reconnect publishes into the new session's fresh state through `on_local`, which is silent on first fill, and the new session's `on_probe_done` marks the pass dirty. Apart from M2, that is correct.
- **What is never written.** "Leave as set" makes no write. A leaf that is missing or not writable is never written. The identity gate refuses the Programming commands in `ExecuteCommand` (`driver.lua`) before `programming:execute`.
