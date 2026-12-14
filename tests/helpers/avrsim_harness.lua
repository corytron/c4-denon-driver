-- RealAVR: the real-Lua harness of the avrsim Monte Carlo (docs/avrsim-model.md). Copyright 2026 Cory Fair. Apache-2.0.
--
-- Runs one scenario (sections 5.1 and 9.4) against the REAL dn.session (and through it the real queue, link,
-- parser and state) and the REAL dn.avproxy (with dn.volume and dn.inputs), wired as driver.lua's start_session
-- wires them (section 9.1), in the world of sections 3 and 9.2, and prints the output block of sections 5.3 and
-- 9.5. One integer-ms scheduler orders every event by (time, sequence). Nothing here touches src/.
--
-- As a script:  cd <repo> && lua5.1 tests/helpers/avrsim_harness.lua [--trace] < scenarios.txt
-- As a module:  require("helpers.avrsim_harness").run(scenario_text, { trace = bool }) -> output text
--
-- Choices where the contract is ambiguous (the engine must match; the coordinator reconciles):
--  C1  Slider sub-step times t1..tk are ABSOLUTE ms; so is a ramp's stop_t.
--  C2  Script events are scheduled up front after the first session is created: the drop, then every act in file
--      order (a slider schedules all its sub-steps, a ramp its START then its STOP), then the A4 window events.
--      Events at one ms run in that order.
--  C3  Events with time <= t_end run; the end-of-trial judges (A4 finalisation, A7, B5) run after the last one.
--  C4  net.connect always draws pm(41); the outcome (unreachable / busy / normal) is decided at the CALL, not at
--      delivery. A busy outcome delivers ONLINE, then schedules OFFLINE 100 ms later (receiver never connected).
--  C5  A connect outcome is not cancelled by net.disconnect (a stale ONLINE can still arrive).
--  C6  Replies are scheduled when the command is received (pm draws in line order: boot_end first, then the
--      first line pm(71), then one pm(26) per further line, then a failing power-on's pm(2001)). A reply is
--      delivered only if the receiver is connected and outside a silent window at DELIVERY time; delivery goes to
--      the current session.
--  C7  Z2ON from standby: unit=on, z2=on, boot_end drawn, main unchanged, answer PWON,Z2ON at boot_end.
--  C8  Window checks are start <= t < start+len. The receiver is booting while t < boot_end.
--  C9  Counters count violations: A1 per offending send (pairs of sends within one session), A3 per push
--      leaving size > 64, A2 per burst, A4 per window, A5 per offending connect, A6 per hook call, A7 and B5 once
--      per trial, A8 per refusal, A9 per connect, B1-B4, B6, B9, B12 per ask, B3, B7, B8, B10, B11, B13 per write.
--  C10 A9: a connect counts while the receiver still holds a connection (R.connected), section 5.2.
--  C11 A2 skips a burst unless the unit is on and not booting and the burst's zone is on at the first set, the
--      link stayed connected from the first set to the judge (no on_connection away from connected, no restart),
--      no silent/busy/drop falls in [first set, judge] and no other action instant (an act time, another slider
--      sub-step or a ramp's STOP) falls in [first set, judge].
--  C12 A5 (PF4, #56): reconnects at least 5 000 ms apart, refused or not, as Denon's driver. Per session.
--  C13 A8: the receiver "echoed" when a line it delivered within [write, write+5000] parsed to the refused path
--      with an expected value; the write is the latest net.send of the path's latest set command.
--  C14 Output carries the counters of the A- and B-tables only; the informational ones appear as trace comments.
--  C15 Replies keep the order of one TCP stream: a line is never delivered before a line scheduled earlier
--      (its time is raised to the last scheduled line's), so a short answer cannot overtake a long one's tail.
--  C16 A4 skips a window with a drop in [start, start+len] or a busy window overlapping it (the drop or the
--      refusal, not the silence, ends the link).
--  C17 A2 also needs the unit on and not booting, and the zone on, at the judge.
--  C18 Room commands carry numbers in their params (OUTPUT, INPUT, LEVEL); the proxy reads them with tonumber.
--  C19 A failing power-on's receiver event runs whatever happens to the link; it acts only if the zone is still on.
--  C20 B7's 15 s and B13's limit are measured when the proxy asks (a hold's release, a ramp tick), not when the
--      queue writes: the queue's own pacing (spacing, the power and input pauses) is stage 1's.
--  C21 A2 waits for the connect read: a judge that falls while the session is silent moves 3 s later, again
--      until the read is done (the proxy holds a zone's commands until the read reports it on).
--  C22 C11's "other action instant" includes a ramp's whole span, from START to its STOP (or START + 30 250 ms
--      when it has none): a ramp of the same room moves the volume while it runs.
--  C23 Round 5 (section 9.6): a timer that releases a zone's hold (the hold existed before it ran and is gone
--      at the ask) is context "hold", a hold released like probe_done, not a ramp tick. A change of max_db or
--      enforce runs proxy:refresh() as driver.lua's OnPropertyChanged does, in context "prop" (B4 does not
--      judge it).

local M = {}

-- stage2-design section 1, in its order (index = source n)
local INPUTS = { "SAT/CBL", "DVD", "BD", "GAME", "MPLAY", "AUX1", "AUX2", "TV", "CD", "PHONO", "TUNER", "NET", "BT" }
local AUDIO_ID = {}
for i, code in ipairs(INPUTS) do
	AUDIO_ID[code] = 3000 + i
end
local MODES = { "STEREO", "DOLBY DIGITAL", "DTS SURROUND", "MCH STEREO", "DIRECT" }
local SPK = { "FL", "FR", "C", "SW", "SL" }
local INPUT_MODE = {
	["SAT/CBL"] = 2, DVD = 2, BD = 3, GAME = 2, MPLAY = 4, AUX1 = 2, AUX2 = 2, TV = 2, CD = 1, PHONO = 1,
	TUNER = 1, NET = 1, BT = 1,
}
local Z2_MAX_HALF = 196
local HOLD_LIMIT_MS = 15000 -- B1, B2, B7
local ENFORCE_GAP_MS = 2000 -- B4
local RAMP_LIMIT_MS = 30250 -- B13: RAMP_MAX_MS + RAMP_MS

M.COUNTERS = {
	"spacing", "slider_lost", "queue_growth", "silence_missed", "silence_early",
	"backoff", "probe_noise", "state_stale", "false_refusal", "double_connect",
	"unasked_on", "reselect", "over_cap", "enforce_rate", "proxy_stale", "ramp_tail", "late_command",
	"standby_other_on", "onoff_sent", "standby_after_on", "z2_half_db", "video_off", "ramp_overrun",
}

-- Answers for the rest of the D16 read (section 3.3, Z2MU? moved to 9.2); each value is the list of answer lines.
local FIXED = {
	["MSQUICK ?"] = { "MSQUICK0" },
	["PSTONE CTRL ?"] = { "PSTONE CTRL OFF" },
	["PSTRE ?"] = { "PSTRE 50" },
	["PSMULTEQ: ?"] = { "PSMULTEQ:AUDYSSEY" },
	["PSREFLEV ?"] = { "PSREFLEV 0" },
	["PSDYNVOL ?"] = { "PSDYNVOL OFF" },
	["PSLOM ?"] = { "PSLOM OFF" },
	["PSCINEMA EQ. ?"] = { "PSCINEMA EQ.OFF" },
	["PSDRC ?"] = { "PSDRC AUTO" },
	["PSRSTR ?"] = { "PSRSTR OFF" },
	["PSGEQ ?"] = { "PSGEQ OFF" },
	["PSHEQ ?"] = { "PSHEQ OFF" },
	["PSDIC ?"] = { "PSDIC 03" },
	["PSLFE ?"] = { "PSLFE 00" },
	["PSSWR ?"] = { "PSSWR ON" },
	["PSSWL ?"] = { "PSSWL 50" },
	["PSDELAY ?"] = { "PSDELAY 000" },
	["PSDEL ?"] = { "PSDEL 000" },
	["SV?"] = { "SVOFF" },
	["SD?"] = { "SDAUTO" },
	["DC?"] = { "DCAUTO" },
	["ECO?"] = { "ECOAUTO" },
	["DIM ?"] = { "DIM BRI" },
	["SLP?"] = { "SLPOFF" },
	["STBY?"] = { "STBY30M" },
	["MNZST?"] = { "MNZST OFF" },
	["Z2SLP?"] = { "Z2SLPOFF" },
	["Z2STBY?"] = { "Z2STBY2H" },
	["Z2CV?"] = { "Z2CVFL 50", "Z2CVFR 50", "Z2CVEND" },
	-- stage 3 (#20)
	["PSCLV ?"] = { "PSCLV 50" },
	["PSNEURAL ?"] = { "PSNEURAL OFF" },
	["PSRSZ ?"] = { "PSRSZ M" },
	["PSSPV ?"] = { "PSSPV OFF" },
	["PSCES ?"] = { "PSCES OFF" },
	["PSFRONT?"] = { "PSFRONT SPA" },
	["BTTX ?"] = { "BTTX OFF" },
	["VSMONI ?"] = { "VSMONIAUTO" },
	["VSAUDIO ?"] = { "VSAUDIO AMP" },
	["VSVPM ?"] = { "VSVPMAUTO" },
	["PV?"] = { "PVOFF" },
	["Z2QUICK ?"] = { "Z2QUICK0" },
	["TMAN?"] = { "TMANAUTO" },
	["TFAN?"] = { "TFAN010570" },
	["TPAN?"] = { "TPANOFF" },
	["VIALL2?"] = { "VIALL2AVR-X2600H" },
}

-- The queries sections 3.2 and 9.2 answer themselves (spec: FIXED plus these equal dn.session.PROBE).
M.MODEL_QUERIES = { "PW?", "ZM?", "Z2?", "SI?", "MV?", "MU?", "MS?", "PSBAS ?", "PSDYNEQ ?", "CV?", "Z2MU?" }
M.FIXED = FIXED

local function index_of(list, v)
	for i, x in ipairs(list) do
		if x == v then
			return i
		end
	end
	return nil
end

-- ---------------------------------------------------------------------
-- scenario parsing (sections 5.1 and 9.4)

local function words(line)
	local t = {}
	for w in line:gmatch("%S+") do
		t[#t + 1] = w
	end
	return t
end

local function num(w, what)
	local n = tonumber(w)
	if n == nil then
		error("bad number for " .. what .. ": " .. tostring(w), 0)
	end
	return n
end

local RECV_TEXT = { unit = true, main = true, z2 = true, input = true, z2input = true }

local function parse_recv(w)
	local r = { cv = {} }
	local i = 2
	while i <= #w do
		local k = w[i]
		if k == "cv" then
			for j = 1, 5 do
				r.cv[j] = num(w[i + j], "cv")
			end
			i = i + 6
		elseif RECV_TEXT[k] then
			r[k] = w[i + 1]
			i = i + 2
		else
			r[k] = num(w[i + 1], k)
			i = i + 2
		end
	end
	return r
end

local function parse_props(w)
	local p = {}
	for i = 2, #w, 2 do
		p[w[i]] = num(w[i + 1], w[i])
	end
	return p
end

local function parse_act(w)
	local a = { t = num(w[2], "act t"), kind = w[3] }
	local k = a.kind
	if k == "slider" then
		a.z = num(w[4], "slider z")
		a.steps = {}
		local n = num(w[5], "slider k")
		for j = 1, n do
			a.steps[j] = { t = num(w[4 + 2 * j], "slider t"), v = num(w[5 + 2 * j], "slider v") }
		end
	elseif k == "connect" or k == "disconnect" or k == "pulse" or k == "ramp" or k == "mute" or k == "input" then
		a.z = num(w[4], k .. " z")
		if k == "disconnect" or k == "mute" then
			a.mode = w[5]
		elseif k == "pulse" then
			a.dir = num(w[5], "pulse dir")
		elseif k == "ramp" then
			a.dir = num(w[5], "ramp dir")
			a.stop_t = num(w[6], "ramp stop")
		elseif k == "input" then
			a.id = num(w[5], "input id")
			a.out = num(w[6], "input out")
		end
	elseif k == "onoff" then
		a.cmd = w[4]
	elseif k == "prop" then
		a.name = w[4]
		a.value = num(w[5], "prop value")
	elseif k == "surround" then
		a.mode = w[4]:gsub("_", " ")
	elseif k == "bass" then
		a.nn = num(w[4], "bass")
	elseif k == "panel" then
		a.what = w[4]
		a.arg = w[5]
		a.arg2 = w[6]
	elseif k == "respace" then
		a.ms = num(w[4], "respace")
	end
	return a
end

local function parse_scenarios(text)
	local list, sc = {}, nil
	for line in (text .. "\n"):gmatch("([^\n]*)\n") do
		local w = words(line)
		local head = w[1]
		if head == nil or head:sub(1, 1) == "#" then
			sc = sc -- blank or comment
		elseif head == "trial" then
			sc = { id = w[2], pm_seed = num(w[6], "pm_seed"), silent = {}, busy = nil, drop = nil, acts = {} }
			list[#list + 1] = sc
		elseif sc == nil then
			error("scenario line before `trial`: " .. line, 0)
		elseif head == "recv" then
			sc.recv = parse_recv(w)
		elseif head == "opts" then
			sc.spacing = num(w[3], "spacing")
			sc.input_pause = num(w[5], "input_pause")
		elseif head == "props" then
			sc.props = parse_props(w)
		elseif head == "silent" then
			sc.silent[#sc.silent + 1] = { s = num(w[2], "silent"), len = num(w[3], "silent") }
		elseif head == "drop" then
			sc.drop = num(w[2], "drop")
		elseif head == "busy" then
			sc.busy = { s = num(w[2], "busy"), len = num(w[3], "busy") }
		elseif head == "act" then
			sc.acts[#sc.acts + 1] = parse_act(w)
		elseif head == "end" then
			sc.t_end = num(w[2], "end")
		else
			error("unknown scenario line: " .. line, 0)
		end
	end
	return list
end

-- ---------------------------------------------------------------------
-- the scheduler: a binary heap on (time, seq)

local function before(a, b)
	return a.t < b.t or (a.t == b.t and a.seq < b.seq)
end

local function heap_push(h, e)
	local i = #h + 1
	h[i] = e
	while i > 1 do
		local p = math.floor(i / 2)
		if before(h[i], h[p]) then
			h[i], h[p] = h[p], h[i]
			i = p
		else
			break
		end
	end
end

local function heap_pop(h)
	local top = h[1]
	local last = table.remove(h)
	local n = #h
	if n > 0 then
		h[1] = last
		local i = 1
		while true do
			local l, r, s = 2 * i, 2 * i + 1, i
			if l <= n and before(h[l], h[s]) then
				s = l
			end
			if r <= n and before(h[r], h[s]) then
				s = r
			end
			if s == i then
				break
			end
			h[i], h[s] = h[s], h[i]
			i = s
		end
	end
	return top
end

local function sched(W, t, fn)
	W.seq = W.seq + 1
	local ev = { t = t, seq = W.seq, fn = fn }
	heap_push(W.heap, ev)
	return ev
end

-- ---------------------------------------------------------------------
-- output helpers

local function emit(W, line)
	W.out[#W.out + 1] = line
end

local function comment(W, text)
	if W.trace then
		W.out[#W.out + 1] = "# " .. text
	end
end

-- One violation (section 5.2 / 9.6), with a trace comment naming it.
local function bump(W, name)
	W.n[name] = W.n[name] + 1
	comment(W, string.format("count %d %s", W.now, name))
end

local function fmt_value(v)
	local ty = type(v)
	if ty == "number" then
		return string.format("%.1f", v)
	elseif ty == "boolean" then
		return v and "true" or "false"
	end
	return tostring(v)
end

local function pm(W, n)
	W.x = W.x * 16807 % 2147483647
	return W.x % n
end

local function in_window(list, t)
	for _, w in ipairs(list) do
		if t >= w.s and t < w.s + w.len then
			return true
		end
	end
	return false
end

local function vol_text(vol)
	if vol % 2 == 0 then
		return string.format("%02d", vol / 2)
	end
	return string.format("%03d", (vol - 1) / 2 * 10 + 5)
end

-- ---------------------------------------------------------------------
-- the receiver (sections 3.2 and 9.2)

local function booting(W)
	return W.R.boot_end ~= nil and W.now < W.R.boot_end
end

-- R37: what this receiver says for a code.
local function rep(W, code)
	if code == "BT" and W.R.bt_net == 1 then
		return "NET"
	end
	return code
end

local function deliver_line(W, text)
	local R = W.R
	if not R.connected or in_window(W.silent, W.now) then
		return
	end
	W.last_rx_t = W.now
	comment(W, string.format("rx %d %s", W.now, text))
	-- what the receiver said, as the driver's own parser reads it (for A8)
	local sm = W.state_mod.new()
	local _, path = sm:apply(W.parser.parse(text))
	if path then
		local list = W.echoes[path]
		if not list then
			list = {}
			W.echoes[path] = list
		end
		list[#list + 1] = { t = W.now, value = sm:get(path) }
	end
	W.cur.obj:data(text .. "\r")
end

-- Schedule the answer lines (section 3.2 "Replies"). first_at: absolute time of the first line, no draw.
-- C15: the receiver's output is one TCP stream: no line is delivered before a line already scheduled.
local function reply(W, lines, first_at)
	local t
	for i, text in ipairs(lines) do
		if i == 1 then
			t = first_at or (W.now + 10 + pm(W, 71))
		else
			t = t + 5 + pm(W, 26)
		end
		if t < W.last_line_at then
			t = W.last_line_at
		end
		W.last_line_at = t
		sched(W, t, function()
			deliver_line(W, text)
		end)
	end
end

local function cv_lines(R)
	local l = {}
	for i, name in ipairs(SPK) do
		l[#l + 1] = string.format("CV%s %d", name, R.cv[i])
	end
	return l
end

local function power_on_boot(W)
	W.R.unit = "on"
	W.R.boot_end = W.now + 500 + pm(W, 501)
end

local ZONE_LINES = { main = { on = "ZMON", off = "ZMOFF" }, z2 = { on = "Z2ON", off = "Z2OFF" } }

-- C19: a failing power-on turns its zone off again at t_f (section 9.2).
local function fail_zone(W, zone)
	local R = W.R
	if R[zone] ~= "on" then
		return
	end
	R[zone] = "off"
	local l = { ZONE_LINES[zone].off }
	if R.main == "off" and R.z2 == "off" then
		R.unit = "standby"
		l[#l + 1] = "PWSTANDBY"
	end
	comment(W, string.format("receiver %d %s failed to stay on", W.now, zone))
	reply(W, l, W.now)
end

local function power_on(W, zone)
	local R = W.R
	local was_off = R[zone] == "off"
	local booted = false
	if R.unit == "standby" then
		power_on_boot(W)
		R[zone] = "on"
		reply(W, { "PWON", ZONE_LINES[zone].on }, R.boot_end)
		booted = true
	else
		R[zone] = "on"
		reply(W, { ZONE_LINES[zone].on })
	end
	if was_off and R.fail_on > 0 then
		R.fail_on = R.fail_on - 1
		local t_f = (booted and R.boot_end or W.now) + 1000 + pm(W, 2001)
		sched(W, t_f, function()
			fail_zone(W, zone)
		end)
	end
end

local function half_of(d)
	if #d == 2 then
		return tonumber(d) * 2
	end
	local n = tonumber(d)
	return math.floor(n / 10) * 2 + (n % 10 >= 5 and 1 or 0)
end

local function zone_off(W, zone)
	local R = W.R
	R[zone] = "off"
	local l = { ZONE_LINES[zone].off }
	local other = zone == "main" and "z2" or "main"
	if R[other] == "off" then
		R.unit = "standby"
		l[#l + 1] = "PWSTANDBY"
	end
	return reply(W, l)
end

-- One line received by the receiver (already split on \r).
local function receive(W, line)
	local R = W.R
	if booting(W) or in_window(W.silent, W.now) then
		return
	end
	local standby = R.unit == "standby"
	-- "standby too" queries
	if line == "PW?" then
		return reply(W, { R.unit == "on" and "PWON" or "PWSTANDBY" })
	elseif line == "ZM?" then
		return reply(W, { R.main == "on" and "ZMON" or "ZMOFF" })
	elseif line == "Z2?" then
		if standby then
			return reply(W, { "Z2OFF" })
		end
		return reply(W, { R.z2 == "on" and "Z2ON" or "Z2OFF", "Z2" .. rep(W, R.z2input), "Z2" .. vol_text(R.z2vol) })
	end
	-- power-on rows
	if line == "ZMON" or line == "PWON" then
		return power_on(W, "main")
	elseif line == "Z2ON" then
		return power_on(W, "z2")
	end
	if standby then
		return
	end
	-- queries
	if line == "SI?" then
		return reply(W, { "SI" .. rep(W, R.input) })
	elseif line == "MV?" then
		return reply(W, { "MV" .. vol_text(R.vol), "MVMAX " .. vol_text(R.mvmax) })
	elseif line == "MU?" then
		return reply(W, { R.mute == 1 and "MUON" or "MUOFF" })
	elseif line == "MS?" then
		return reply(W, { "MS" .. MODES[R.ms] })
	elseif line == "PSBAS ?" then
		return reply(W, { "PSBAS " .. R.bas })
	elseif line == "PSDYNEQ ?" then
		return reply(W, { "PSDYNEQ " .. (R.dyneq == 1 and "ON" or "OFF") })
	elseif line == "CV?" then
		local l = cv_lines(R)
		l[#l + 1] = "CVEND"
		return reply(W, l)
	elseif line == "Z2MU?" then
		return reply(W, { R.z2mute == 1 and "Z2MUON" or "Z2MUOFF" })
	elseif FIXED[line] then
		return reply(W, FIXED[line])
	elseif line:sub(-1) == "?" then
		return
	end
	-- commands
	if line == "ZMOFF" then
		return zone_off(W, "main")
	elseif line == "Z2OFF" then
		return zone_off(W, "z2")
	elseif line == "PWSTANDBY" then
		R.main = "off"
		R.z2 = "off"
		R.unit = "standby"
		return reply(W, { "ZMOFF", "Z2OFF", "PWSTANDBY" })
	elseif line == "MUON" or line == "MUOFF" then
		R.mute = line == "MUON" and 1 or 0
		return reply(W, { line })
	elseif line == "Z2MUON" or line == "Z2MUOFF" then
		R.z2mute = line == "Z2MUON" and 1 or 0
		return reply(W, { line })
	elseif line == "PSDYNEQ ON" or line == "PSDYNEQ OFF" then
		R.dyneq = line == "PSDYNEQ ON" and 1 or 0
		return reply(W, { line })
	end
	local d = line:match("^MV(%d%d%d?)$")
	if d then
		R.vol = math.min(half_of(d), R.mvmax)
		return reply(W, { "MV" .. vol_text(R.vol) })
	end
	d = line:match("^Z2(%d%d%d?)$")
	if d then
		R.z2vol = math.min(half_of(d), Z2_MAX_HALF)
		return reply(W, { "Z2" .. vol_text(R.z2vol) })
	end
	local name = line:match("^SI(.+)$")
	if name and index_of(INPUTS, name) then
		local old_ms = R.ms
		R.input = name
		R.ms = INPUT_MODE[name]
		local l = { "SI" .. rep(W, name) }
		for _, c in ipairs(cv_lines(R)) do
			l[#l + 1] = c
		end
		l[#l + 1] = "MS" .. MODES[old_ms]
		l[#l + 1] = "MS" .. MODES[R.ms]
		return reply(W, l)
	end
	name = line:match("^Z2(.+)$")
	if name and index_of(INPUTS, name) then
		R.z2input = name
		return reply(W, { "Z2" .. rep(W, name) })
	end
	local mode = line:match("^MS(.+)$")
	if mode and index_of(MODES, mode) then
		local old = R.ms
		R.ms = index_of(MODES, mode)
		return reply(W, { "MS" .. MODES[old], "MS" .. MODES[R.ms] })
	end
	local nn = line:match("^PSBAS (%d+)$")
	if nn then
		nn = tonumber(nn)
		if nn >= 44 and nn <= 56 and not R.greyed_bas then
			R.bas = nn
			return reply(W, { "PSBAS " .. nn })
		end
	end
end

local function receiver_gets(W, data)
	for piece in data:gmatch("[^\r]+") do
		receive(W, piece)
	end
end

-- ---------------------------------------------------------------------
-- the proxy's requests (section 9.6): asks, their contexts and the write judges

local function zone_name(z)
	return z == 1 and "zone2" or "main"
end

-- The queue key of a written line (section 9.6), or nil when it is not a proxy command.
local function key_of(line)
	if line == "ZMON" or line == "ZMOFF" then
		return "P0"
	elseif line == "Z2ON" or line == "Z2OFF" then
		return "P1"
	elseif line == "PWSTANDBY" then
		return "PW"
	elseif line == "MUON" or line == "MUOFF" then
		return "M0"
	elseif line == "Z2MUON" or line == "Z2MUOFF" then
		return "M1"
	elseif line:match("^MV%d%d%d?$") then
		return "V0"
	elseif line:match("^Z2%d%d%d?$") then
		return "V1"
	elseif line:sub(-1) == "?" then
		return nil
	elseif line:sub(1, 2) == "SI" and index_of(INPUTS, line:sub(3)) then
		return "SI0"
	elseif line:sub(1, 2) == "Z2" and index_of(INPUTS, line:sub(3)) then
		return "SI1"
	end
	return nil
end

local HOLD_KIND = { SI = "input", V = "volume", M = "mute" }

local function ask(W, rec, cmd, meta)
	local key = meta and meta.key
	local ctx = W.ctx
	local zk = type(key) == "string" and tonumber(key:match("%d$"))
	if ctx == nil and zk and W.hold_before and W.hold_before[zk] and rec.proxy.holds[zk] == nil then
		ctx = { kind = "hold" } -- C23: the hold timer released it
	end
	if ctx and ctx.kind == "room" then
		if ctx.cmd == "ON" or ctx.cmd == "OFF" then
			bump(W, "onoff_sent")
		end
		if ctx.cmd == "DISCONNECT_OUTPUT" and ctx.out and ctx.out >= 2000 and ctx.out < 3000 then
			bump(W, "video_off")
		end
	end
	if type(key) ~= "string" then
		return
	end
	local fam, zs = key:match("^(%a+)(%d)$")
	local z = zs and tonumber(zs)
	local power_path = z and (zone_name(z) .. ".power")
	if fam == "P" and (cmd == "ZMON" or cmd == "Z2ON") then
		if ctx and ctx.kind == "room" and ctx.cmd == "CONNECT_OUTPUT" then
			W.conn_t[z] = W.now
			W.retries[z] = 0
			W.reselects[z] = 0
		elseif ctx and ctx.kind == "change" and ctx.path == power_path then
			W.retries[z] = (W.retries[z] or 0) + 1
			if not (W.retries[z] == 1 and W.conn_t[z] and W.now - W.conn_t[z] < HOLD_LIMIT_MS) then
				bump(W, "unasked_on")
			end
		else
			bump(W, "unasked_on")
		end
	elseif fam == "SI" and ctx and ctx.kind == "change" and ctx.path == zone_name(z) .. ".input" then
		W.reselects[z] = (W.reselects[z] or 0) + 1
		if not (W.reselects[z] == 1 and W.conn_t[z] and W.now - W.conn_t[z] < HOLD_LIMIT_MS) then
			bump(W, "reselect")
		end
	elseif fam == "V" and z == 0 and ctx and ctx.kind == "change" and ctx.path == "main.volume" then
		W.info.enforcements = W.info.enforcements + 1
		if (W.last_enforce and W.now - W.last_enforce < ENFORCE_GAP_MS) or W.props.enforce ~= 1 then
			bump(W, "enforce_rate")
		end
		W.last_enforce = W.now
	elseif fam == "V" and ctx == nil then
		local s0 = W.start_mark[z] or 0
		if (W.stop_mark[z] or 0) > s0 or (W.disc_mark[z] or 0) > s0 or W.loss_mark > s0 then
			bump(W, "ramp_tail")
		end
	end
	local a = { at = W.now, mark = W.mark, sess = rec, z = z, off = fam == "P" and not (cmd == "ZMON" or cmd == "Z2ON") }
	local hk = HOLD_KIND[fam]
	if hk and ctx and ((ctx.kind == "change" and ctx.path == power_path) or ctx.kind == "probe_done"
		or ctx.kind == "hold") then
		W.info.holds = W.info.holds + 1
		a.at = W.room_t[z][hk] or W.now
	end
	if fam == "V" and ctx == nil then
		a.ramp_t = W.start_t[z]
	end
	-- C20: B7's 15 s and B13's limit are measured when the proxy asks, not when the queue writes
	a.late = W.now - a.at > HOLD_LIMIT_MS
	a.overrun = a.ramp_t ~= nil and W.now - a.ramp_t > RAMP_LIMIT_MS
	if key == "PW" and ctx and ctx.kind == "room" and ctx.cmd == "DISCONNECT_OUTPUT" then
		a.disc = ctx.z
	end
	W.asks[key] = a
end

local function cap_prop(W)
	return W.volume.cap_half(W.props.max_db, nil)
end

local function judge_write(W, rec, line)
	local key = key_of(line)
	if key == "V0" or key == "V1" then
		local half = half_of(line:sub(3))
		if half > cap_prop(W) then
			bump(W, "over_cap")
		end
		if key == "V1" and half % 2 == 1 then
			bump(W, "z2_half_db")
		end
	end
	local a = key and W.asks[key]
	if not a or a.used or a.sess ~= rec then
		return
	end
	a.used = true
	if a.late then
		bump(W, "late_command")
	elseif a.z and not a.off and (W.disc_mark[a.z] or 0) > a.mark then
		bump(W, "late_command")
	end
	if key == "PW" and a.disc then
		local other = a.disc == 0 and W.R.z2 or W.R.main
		if other == "on" then
			bump(W, "standby_other_on")
		end
		if W.connect_mark > a.mark then
			bump(W, "standby_after_on")
		end
	end
	if a.overrun then
		bump(W, "ramp_overrun")
	end
end

-- ---------------------------------------------------------------------
-- the network (section 3.1) and the counters it feeds

local function deliver_status(W, online)
	W.cur.obj:status(online)
end

local function net_connect(W, rec)
	local R = W.R
	emit(W, string.format("c %d", W.now))
	W.info.connects = W.info.connects + 1
	if R.connected then
		bump(W, "double_connect")
	end
	local min_gap = 5000 -- PF4: every 5 s, refused or not
	if rec.last_connect and W.now - rec.last_connect < min_gap then
		bump(W, "backoff")
	end
	rec.last_connect = W.now
	local d = 10 + pm(W, 41)
	if R.unit == "standby" and R.nc == 0 then
		return
	end
	local busy = W.busy ~= nil and in_window({ W.busy }, W.now)
	sched(W, W.now + d, function()
		if busy then
			deliver_status(W, true)
			sched(W, W.now + 100, function()
				deliver_status(W, false)
			end)
		else
			R.connected = true
			deliver_status(W, true)
		end
	end)
end

local function net_disconnect(W)
	emit(W, string.format("x %d", W.now))
	W.R.connected = false
	sched(W, W.now + 1, function()
		deliver_status(W, false)
	end)
end

local POWER_ON = { ZMON = true, PWON = true, Z2ON = true }

local function net_send(W, rec, data)
	local R = W.R
	local line = data:gsub("\r$", "")
	local delivered = R.connected and 1 or 0
	emit(W, string.format("w %d %s %d", W.now, line, delivered))
	W.info.writes = W.info.writes + 1
	if delivered == 0 then
		W.info.writes_lost = W.info.writes_lost + 1
	end
	local prev = rec.prev_send -- A1 is judged within one session
	if prev then
		local dt = W.now - prev.t
		if dt < prev.spacing or (prev.power_on and dt < 1000) then
			bump(W, "spacing")
		end
	end
	rec.prev_send = { t = W.now, spacing = rec.spacing, power_on = POWER_ON[line] == true }
	W.last_write[line] = W.now
	judge_write(W, rec, line)
	if delivered == 1 then
		receiver_gets(W, data)
	end
end

-- ---------------------------------------------------------------------
-- sessions and proxies (what driver.lua's start_session does, section 9.1)

local function matches_expected(expected, value)
	if type(expected) == "table" then
		for _, v in ipairs(expected) do
			if v == value then
				return true
			end
		end
		return false
	end
	return value == expected
end

local function judge_refusal(W, path, expected)
	local cmd = W.last_set[path]
	local wt = cmd and W.last_write[cmd]
	if not wt then
		return
	end
	for _, e in ipairs(W.echoes[path] or {}) do
		if e.t >= wt and e.t <= wt + 5000 and e.t <= W.now and matches_expected(expected, e.value) then
			bump(W, "false_refusal")
			return
		end
	end
end

local function on_lost(W)
	for _, w in ipairs(W.sw) do
		if w.qual and not w.lost_seen and W.now > w.s and W.now <= w.s + w.len then
			w.lost_seen = true
			if W.now - W.last_rx_t < 24000 then -- PF2: lost at the 6th unanswered 5 s heartbeat, never sooner than ~25 s
				w.early = true
			end
		end
	end
end

-- Run fn with W.ctx set (section 9.6 "context"), restoring the previous one.
local function in_ctx(W, ctx, fn)
	local saved = W.ctx
	W.ctx = ctx
	local r = fn()
	W.ctx = saved
	return r
end

local function notify(W, binding, command, params)
	local keys = {}
	for k in pairs(params) do
		keys[#keys + 1] = k
	end
	table.sort(keys)
	local parts = { string.format("p %d %s", W.now, command) }
	for _, k in ipairs(keys) do
		local v = params[k]
		parts[#parts + 1] = k .. "=" .. (type(v) == "number" and string.format("%d", v) or tostring(v))
	end
	emit(W, table.concat(parts, " "))
	W.info.notifications = W.info.notifications + 1
	if tonumber(binding) ~= 5001 then
		return
	end
	local out = params.OUTPUT
	if command == "VOLUME_LEVEL_CHANGED" then
		W.pvol[out] = params.LEVEL
	elseif command == "MUTE_CHANGED" then
		W.pmute[out] = params.MUTE
	elseif command == "INPUT_OUTPUT_CHANGED" then
		W.pin[out] = params.INPUT
	end
end

local function props_of(W)
	local p = W.props
	return {
		max_db = p.max_db,
		enforce_max = p.enforce == 1,
		step_main = p.step_main,
		step_z2 = p.step_z2,
		standby_all_off = p.standby_all_off == 1,
	}
end

local function mark(W)
	W.mark = W.mark + 1
	return W.mark
end

local function start_session(W)
	local rec = { spacing = W.spacing, prev = nil, cur = nil, last_connect = nil }
	W.nsess = W.nsess + 1
	local hooks = {}
	hooks.on_connection = function(_, state)
		rec.prev = rec.cur
		rec.cur = state
		emit(W, string.format("s %d %s", W.now, state))
		if state ~= "connected" then
			W.link_breaks = W.link_breaks + 1
			W.last_break_t = W.now
			W.loss_mark = mark(W)
		end
		if state == "lost" then
			W.info.lost_reports = W.info.lost_reports + 1
			on_lost(W)
		elseif state == "refused" then
			W.info.refused_reports = W.info.refused_reports + 1
		end
		in_ctx(W, { kind = "connection" }, function()
			rec.proxy:on_connection(state)
		end)
	end
	hooks.on_change = function(path, value)
		emit(W, string.format("ch %d %s %s", W.now, path, fmt_value(value)))
		if rec.obj:silent() then
			bump(W, "probe_noise")
		end
		in_ctx(W, { kind = "change", path = path }, function()
			rec.proxy:on_change(path, value)
		end)
	end
	hooks.on_refused = function(name, path, expected)
		emit(W, string.format("rf %d %s", W.now, name))
		judge_refusal(W, path, expected)
	end
	hooks.on_probe_done = function()
		in_ctx(W, { kind = "probe_done" }, function()
			rec.proxy:on_probe_done()
		end)
	end
	local net = {
		connect = function()
			net_connect(W, rec)
		end,
		disconnect = function()
			net_disconnect(W)
		end,
		send = function(data)
			net_send(W, rec, data)
		end,
	}
	rec.obj = W.session_mod.new(W.deps, net, hooks, { spacing_ms = W.spacing, input_pause_ms = W.input_pause })
	-- the proxy's view of the session: the same calls, watched (section 9.1)
	local view = {
		set = function(_, cmd, meta, path, expected)
			ask(W, rec, cmd, meta)
			W.last_set[path] = cmd
			return rec.obj:set(cmd, meta, path, expected)
		end,
		send = function(_, cmd, meta)
			ask(W, rec, cmd, meta)
			return rec.obj:send(cmd, meta)
		end,
		drop = function(_, key)
			return rec.obj:drop(key)
		end,
		queued = function(_, key)
			return rec.obj:queued(key)
		end,
		state = function()
			return rec.obj:state()
		end,
		link_state = function()
			return rec.obj:link_state()
		end,
	}
	rec.proxy = W.avproxy_mod.new(W.deps, view, function(binding, command, params)
		notify(W, binding, command, params)
	end, function()
		return props_of(W)
	end)
	W.cur = rec
	rec.obj:start()
end

local function restart(W)
	W.restarts = W.restarts + 1
	W.cur.proxy:stop()
	W.cur.obj:stop()
	start_session(W)
end

-- ---------------------------------------------------------------------
-- actions (sections 3.4 and 9.4)

local function do_set(W, cmd, meta, path, expected)
	W.last_set[path] = cmd
	W.cur.obj:set(cmd, meta, path, expected)
end

local function link_up(W)
	return W.cur.obj:link_state() == "connected"
end

local function zone_of_out(out)
	if out and out % 1000 == 1 then
		return 1
	end
	return 0
end

-- A room command to the current proxy (section 9.4), with its room mark (section 9.6).
local function room(W, cmd, params)
	local m = mark(W)
	local out = params.OUTPUT
	local z = zone_of_out(out)
	local video = out ~= nil and out >= 2000 and out < 3000
	if cmd == "CONNECT_OUTPUT" then
		W.connect_mark = m
	elseif cmd == "DISCONNECT_OUTPUT" and not video then
		W.disc_mark[z] = m
	elseif cmd == "START_VOL_UP" or cmd == "START_VOL_DOWN" then
		W.start_mark[z] = m
		W.start_t[z] = W.now
	elseif cmd == "STOP_VOL_UP" or cmd == "STOP_VOL_DOWN" then
		W.stop_mark[z] = m
	elseif cmd == "SET_INPUT" then
		W.room_t[z].input = W.now
	elseif cmd == "SET_VOLUME_LEVEL" or cmd == "PULSE_VOL_UP" or cmd == "PULSE_VOL_DOWN" then
		W.room_t[z].volume = W.now -- a tap asks for a level too (FU5: a re-sent tap level is measured from it)
	elseif cmd == "MUTE_ON" or cmd == "MUTE_OFF" then
		W.room_t[z].mute = W.now
	end
	local rec = W.cur
	local result = in_ctx(W, { kind = "room", cmd = cmd, z = z, out = out }, function()
		return rec.proxy:command(5001, cmd, params)
	end)
	comment(W, string.format("room %d %s %s", W.now, cmd, tostring(result)))
end

local function zone_on(W, z)
	return W.R.unit == "on" and (z == 1 and W.R.z2 or W.R.main) == "on"
end

local function slider_judge(W, b)
	if W.cur.obj:silent() then -- C21: the connect read is running (holds wait for it): judge 3 s after it
		sched(W, W.now + 3000, function()
			slider_judge(W, b)
		end)
		return
	end
	local ok = W.link_breaks == b.breaks0 and W.restarts == b.restarts0 and link_up(W) and b.start_ok
	local lo, hi = b.first_t, W.now
	local function overlaps(s, e)
		return s <= hi and e >= lo
	end
	if ok then
		for _, w in ipairs(W.silent) do
			if overlaps(w.s, w.s + w.len) then
				ok = false
			end
		end
		if W.busy and overlaps(W.busy.s, W.busy.s + W.busy.len) then
			ok = false
		end
		if W.drop and overlaps(W.drop, W.drop) then
			ok = false
		end
		for _, inst in ipairs(W.instants) do
			if inst.owner ~= b.owner and inst.t <= hi and (inst.e or inst.t) >= lo then
				ok = false
			end
		end
	end
	ok = ok and zone_on(W, b.z) and not booting(W)
	local cap = W.volume.cap_half(W.props.max_db, b.z == 0 and W.R.mvmax / 2 or nil)
	local want = W.volume.level_to_half(b.last_v, cap)
	if b.z == 1 then -- Zone 2 takes whole dB (section 9.6, A2)
		want = 2 * math.floor(want / 2 + 0.5)
		if want > cap then
			want = cap - cap % 2
		end
	end
	local have = b.z == 1 and W.R.z2vol or W.R.vol
	if ok and have ~= want then
		bump(W, "slider_lost")
	end
	comment(W, string.format("judge slider %d z %d ok %s have %d want %d", lo, b.z, tostring(ok), have, want))
end

local function run_slider_step(W, a, idx)
	local step = a.steps[idx]
	local b = a.burst
	if idx == 1 then
		b = {
			owner = a, z = a.z, first_t = W.now, breaks0 = W.link_breaks, restarts0 = W.restarts,
			start_ok = link_up(W) and zone_on(W, a.z) and not booting(W),
		}
		a.burst = b
	end
	b.last_v = step.v
	room(W, "SET_VOLUME_LEVEL", { LEVEL = step.v, OUTPUT = 4000 + a.z })
	if idx == #a.steps then
		sched(W, W.now + 3000, function()
			slider_judge(W, b)
		end)
	end
end

local function panel_change(W, a)
	local R = W.R
	if R.unit ~= "on" or booting(W) or in_window(W.silent, W.now) then
		return
	end
	local w = a.what
	if w == "volume" then
		receive(W, "MV" .. vol_text(tonumber(a.arg)))
	elseif w == "input" then
		receive(W, "SI" .. a.arg)
	elseif w == "mute" then
		receive(W, a.arg == "1" and "MUON" or "MUOFF")
	elseif w == "surround" then
		receive(W, "MS" .. a.arg:gsub("_", " "))
	elseif w == "z2volume" then
		receive(W, "Z2" .. vol_text(tonumber(a.arg)))
	elseif w == "z2input" then
		receive(W, "Z2" .. a.arg)
	elseif w == "quick" then
		receive(W, "SI" .. a.arg)
		receive(W, "MV" .. vol_text(tonumber(a.arg2)))
	elseif w == "off" then
		receive(W, a.arg == "1" and "Z2OFF" or "ZMOFF")
	else
		error("unknown panel change: " .. tostring(w), 0)
	end
end

local MUTE_CMD = { on = "MUTE_ON", off = "MUTE_OFF", toggle = "MUTE_TOGGLE" }

local function run_act(W, a)
	local k = a.kind
	local out = a.z and 4000 + a.z
	if k == "connect" then
		room(W, "CONNECT_OUTPUT", { OUTPUT = out })
	elseif k == "disconnect" then
		if a.mode == "both" or a.mode == "video" then
			room(W, "DISCONNECT_OUTPUT", { OUTPUT = 2000 })
		end
		if a.mode == "both" or a.mode == "audio" then
			room(W, "DISCONNECT_OUTPUT", { OUTPUT = out })
		end
	elseif k == "input" then
		room(W, "SET_INPUT", { INPUT = a.id, OUTPUT = a.out })
	elseif k == "pulse" then
		room(W, a.dir > 0 and "PULSE_VOL_UP" or "PULSE_VOL_DOWN", { OUTPUT = out })
	elseif k == "ramp" then
		room(W, a.dir > 0 and "START_VOL_UP" or "START_VOL_DOWN", { OUTPUT = out })
	elseif k == "mute" then
		room(W, MUTE_CMD[a.mode], { OUTPUT = out })
	elseif k == "onoff" then
		room(W, a.cmd, {})
	elseif k == "standby" then
		W.asks.PW = { at = W.now, mark = W.mark, sess = W.cur, action = true }
		W.cur.obj:send("PWSTANDBY", { kind = "power", key = "PW" })
	elseif k == "prop" then
		W.props[a.name] = a.value
		if a.name == "max_db" or a.name == "enforce" then
			in_ctx(W, { kind = "prop" }, function() -- C23
				W.cur.proxy:refresh()
			end)
		end
	elseif k == "surround" then
		do_set(W, "MS" .. a.mode, { kind = "set", key = "MS", name = "Surround" }, "main.surround", a.mode)
	elseif k == "bass" then
		do_set(W, "PSBAS " .. a.nn, { kind = "set", key = "PSBAS", name = "Bass" }, "settings.BAS", a.nn - 50)
	elseif k == "panel" then
		panel_change(W, a)
	elseif k == "restart" then
		restart(W)
	elseif k == "respace" then
		W.spacing = a.ms
		restart(W)
	elseif k == "idle" then
		return
	else
		error("unknown act kind: " .. tostring(k), 0)
	end
end

local function run_ramp_stop(W, a)
	room(W, a.dir > 0 and "STOP_VOL_UP" or "STOP_VOL_DOWN", { OUTPUT = 4000 + a.z })
end

-- ---------------------------------------------------------------------
-- the A4 windows and the end-of-trial judges

local function finalize_window(W, w)
	if not w.qual or w.final then
		return
	end
	w.final = true
	local e = w.s + w.len
	if W.restarts ~= w.rc0 or (W.drop and W.drop >= w.s and W.drop <= e)
		or (W.busy and W.busy.s <= e and W.busy.s + W.busy.len >= w.s) then
		return
	end
	if w.missed then
		bump(W, "silence_missed")
	end
	if w.early then
		bump(W, "silence_early")
	end
end

local function schedule_windows(W)
	for _, w in ipairs(W.sw) do
		sched(W, w.s, function()
			w.qual = link_up(W)
			w.rc0 = W.restarts
			w.breaks0 = W.link_breaks
		end)
		sched(W, w.s + 100000, function()
			if w.qual then
				w.missed = link_up(W) and W.link_breaks == w.breaks0
			end
		end)
		sched(W, w.s + w.len, function()
			finalize_window(W, w)
		end)
	end
end

-- A7's and B5's conditions: settled at the trial end.
local function settled(W)
	local R, t_end = W.R, W.t_end
	if R.unit ~= "on" or t_end < (R.boot_end or 0) then
		return false
	end
	if not link_up(W) or t_end - W.last_break_t < 30000 then
		return false
	end
	local lo = t_end - 30000
	for _, w in ipairs(W.silent) do
		if w.s <= t_end and w.s + w.len >= lo then
			return false
		end
	end
	if W.busy and W.busy.s <= t_end and W.busy.s + W.busy.len >= lo then
		return false
	end
	if W.drop and W.drop >= lo and W.drop <= t_end then
		return false
	end
	return true
end

local function judge_state_stale(W)
	local R = W.R
	local st = W.cur.obj:state()
	local want = {
		{ "main.power", R.main },
		{ "main.volume", R.vol / 2 },
		{ "main.mute", R.mute == 1 },
		{ "main.input", rep(W, R.input) },
		{ "main.surround", MODES[R.ms] },
		{ "settings.BAS", R.bas - 50 },
	}
	for _, pv in ipairs(want) do
		local path, v = pv[1], pv[2]
		if st:get(path) ~= v then
			comment(W, string.format("stale %s state=%s receiver=%s", path, tostring(st:get(path)), tostring(v)))
			W.n.state_stale = 1
		end
	end
end

local function judge_proxy_stale(W)
	local R = W.R
	local V = W.volume
	for z = 0, 1 do
		local out = 4000 + z
		local cap = V.cap_half(W.props.max_db, z == 0 and R.mvmax / 2 or nil)
		local level = V.half_to_level(z == 1 and R.z2vol or R.vol, cap)
		local mute = ((z == 1 and R.z2mute or R.mute) == 1) and "True" or "False"
		local code = z == 1 and R.z2input or R.input
		local checks = { { "volume", W.pvol[out], level }, { "mute", W.pmute[out], mute } }
		if rep(W, code) ~= "NET" then
			checks[#checks + 1] = { "input", W.pin[out], AUDIO_ID[code] }
		end
		for _, c in ipairs(checks) do
			if c[2] ~= c[3] then
				comment(W, string.format("proxy stale %d %s proxy=%s receiver=%s", out, c[1], tostring(c[2]), tostring(c[3])))
				W.n.proxy_stale = 1
			end
		end
	end
end

-- ---------------------------------------------------------------------
-- one trial

local function make_world(sc, trace)
	local r = sc.recv
	local W = {
		trace = trace, out = {}, now = 0, seq = 0, heap = {}, x = sc.pm_seed,
		R = {
			unit = r.unit, main = r.main, z2 = r.z2, nc = r.nc, input = r.input, vol = r.vol, mute = r.mute,
			ms = r.ms, bas = r.bas, dyneq = r.dyneq, cv = r.cv, greyed_bas = r.greyed_bas == 1,
			z2input = r.z2input, z2vol = r.z2vol, z2mute = r.z2mute, mvmax = r.mvmax, bt_net = r.bt_net,
			fail_on = r.fail_on, connected = false, boot_end = nil,
		},
		silent = sc.silent, busy = sc.busy, drop = sc.drop, t_end = sc.t_end,
		spacing = sc.spacing, input_pause = sc.input_pause, props = sc.props,
		n = {}, info = {
			connects = 0, writes = 0, writes_lost = 0, refused_reports = 0, lost_reports = 0, notifications = 0,
			holds = 0, enforcements = 0,
		},
		echoes = {}, last_set = {}, last_write = {}, last_rx_t = -1e9, last_line_at = 0, last_break_t = 0,
		link_breaks = 0, restarts = 0, nsess = 0, sw = {}, instants = {},
		-- section 9.6
		ctx = nil, mark = 0, loss_mark = 0, connect_mark = 0, asks = {}, conn_t = {}, retries = {}, reselects = {},
		start_mark = {}, stop_mark = {}, disc_mark = {}, start_t = {}, room_t = { [0] = {}, [1] = {} },
		last_enforce = nil, pvol = {}, pmute = {}, pin = {},
	}
	for _, name in ipairs(M.COUNTERS) do
		W.n[name] = 0
	end
	return W
end

local function make_deps(W)
	local log = {}
	function log.info(msg)
		comment(W, string.format("log %d %s", W.now, tostring(msg)))
	end
	log.debug = log.info
	return {
		now = function()
			return W.now
		end,
		after = function(ms, fn)
			local ev = sched(W, W.now + ms, function()
				local p = W.cur and W.cur.proxy
				W.hold_before = p and { [0] = p.holds[0] ~= nil, [1] = p.holds[1] ~= nil }
				fn()
				W.hold_before = nil
			end)
			return {
				cancel = function()
					ev.dead = true
				end,
			}
		end,
		log = log,
	}
end

-- A3: count pushes that leave a queue above 64 entries, without touching src/ (wrap queue.new).
local function patch_queue(W)
	local qmod = require("dn.queue")
	local real_new = qmod.new
	qmod.new = function(deps, opts)
		local q = real_new(deps, opts)
		local real_push = q.push
		q.push = function(self, cmd, meta)
			real_push(self, cmd, meta)
			if self:size() > 64 then
				bump(W, "queue_growth")
			end
		end
		return q
	end
end

local function schedule_script(W, sc)
	if sc.drop then
		sched(W, sc.drop, function()
			if W.R.connected then
				W.R.connected = false
				sched(W, W.now + 1, function()
					deliver_status(W, false)
				end)
			end
		end)
	end
	for _, a in ipairs(sc.acts) do
		W.instants[#W.instants + 1] = { t = a.t, owner = a }
		if a.kind == "slider" then
			for i, step in ipairs(a.steps) do
				W.instants[#W.instants + 1] = { t = step.t, owner = a }
				sched(W, step.t, function()
					run_slider_step(W, a, i)
				end)
			end
		else
			sched(W, a.t, function()
				run_act(W, a)
			end)
			if a.kind == "ramp" then -- C22: a ramp counts for its whole span
				local e = a.stop_t >= 0 and a.stop_t or a.t + RAMP_LIMIT_MS
				W.instants[#W.instants + 1] = { t = a.t, e = e, owner = a }
			end
			if a.kind == "ramp" and a.stop_t >= 0 then
				sched(W, a.stop_t, function()
					run_ramp_stop(W, a)
				end)
			end
		end
	end
	for _, s in ipairs(sc.silent) do
		if s.len > 100000 then
			W.sw[#W.sw + 1] = s
		end
	end
	schedule_windows(W)
end

local function run_trial(sc, trace)
	local W = make_world(sc, trace)
	local saved = {}
	for k, v in pairs(package.loaded) do
		if k:match("^dn%.") then
			saved[k] = v
		end
	end
	for k in pairs(saved) do
		package.loaded[k] = nil
	end
	local ok, err = pcall(function()
		patch_queue(W)
		W.session_mod = require("dn.session")
		W.avproxy_mod = require("dn.avproxy")
		W.volume = require("dn.volume")
		W.parser = require("dn.parser")
		W.state_mod = require("dn.state")
		W.deps = make_deps(W)
		emit(W, "trial " .. sc.id)
		start_session(W)
		schedule_script(W, sc)
		while W.heap[1] and W.heap[1].t <= W.t_end do
			local ev = heap_pop(W.heap)
			if not ev.dead then
				W.now = ev.t
				ev.fn()
			end
		end
		W.now = W.t_end
		for _, w in ipairs(W.sw) do
			finalize_window(W, w)
		end
		if settled(W) then
			judge_state_stale(W)
			judge_proxy_stale(W)
		end
	end)
	for k in pairs(package.loaded) do
		if k:match("^dn%.") then
			package.loaded[k] = nil
		end
	end
	for k, v in pairs(saved) do
		package.loaded[k] = v
	end
	if not ok then
		error(err, 0)
	end
	for _, name in ipairs(M.COUNTERS) do
		emit(W, string.format("n %s %d", name, W.n[name]))
	end
	for _, k in ipairs({ "connects", "refused_reports", "lost_reports", "writes", "writes_lost", "notifications",
		"holds", "enforcements" }) do
		comment(W, string.format("info %s %d", k, W.info[k]))
	end
	emit(W, "end")
	return table.concat(W.out, "\n") .. "\n"
end

function M.run(text, opts)
	opts = opts or {}
	local out = {}
	for _, sc in ipairs(parse_scenarios(text)) do
		out[#out + 1] = run_trial(sc, opts.trace)
	end
	return table.concat(out)
end

-- script mode
if type(arg) == "table" and type(arg[0]) == "string" and arg[0]:match("avrsim_harness%.lua$") then
	package.path = "src/realavr_x2600h/?.lua;tests/?.lua;" .. package.path
	local trace = false
	for _, a in ipairs(arg) do
		if a == "--trace" then
			trace = true
		end
	end
	io.write(M.run(io.read("*a"), { trace = trace }))
end

return M
