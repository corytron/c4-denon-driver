-- RealAVR: the real-Lua harness of the avrsim Monte Carlo (docs/avrsim-model.md). Copyright 2026 Cory Fair. Apache-2.0.
--
-- Runs one scenario (section 5.1) against the REAL dn.session (and through it the real queue, link, parser and
-- state), in the world of section 3, and prints the output block of section 5.3. One integer-ms scheduler orders
-- every event by (time, sequence). Nothing here touches src/.
--
-- As a script:  cd <repo> && lua5.1 tests/helpers/avrsim_harness.lua [--trace] < scenarios.txt
-- As a module:  require("helpers.avrsim_harness").run(scenario_text, { trace = bool }) -> output text
--
-- Choices where the contract is ambiguous (the engine must match; the coordinator reconciles):
--  C1  Slider sub-step times t1..tk are ABSOLUTE ms.
--  C2  Script events are scheduled up front after the first session is created: the drop, then every act in file
--      order (a slider schedules all its sub-steps), then the A4 window events. Events at one ms run in that order.
--  C3  Events with time <= t_end run; the end-of-trial judges (A4 finalisation, A7) run after the last one.
--  C4  net.connect always draws pm(41); the outcome (unreachable / busy / normal) is decided at the CALL, not at
--      delivery. A busy outcome delivers ONLINE, then schedules OFFLINE 100 ms later (receiver never connected).
--  C5  A connect outcome is not cancelled by net.disconnect (a stale ONLINE can still arrive).
--  C6  Replies are scheduled when the command is received (pm draws in line order: boot_end first, then the
--      first line pm(71), then one pm(26) per further line). A reply is delivered only if the receiver is connected
--      and outside a silent window at DELIVERY time; delivery goes to the current session.
--  C7  Z2ON from standby: unit=on, z2=on, boot_end drawn, main unchanged, answer PWON,Z2ON at boot_end.
--  C8  Window checks are start <= t < start+len. The receiver is booting while t < boot_end.
--  C9  Counters count violations: A1 per offending send (pairs of sends within one session), A3 per push
--      leaving size > 64, A2 per burst, A4 per window, A5 per offending connect, A6 per hook call, A7 once per
--      trial, A8 per refusal, A9 per connect.
--  C10 A9: a connect counts while the receiver still holds a connection (R.connected), section 5.2.
--  C11 A2 skips a burst unless the unit is on and not booting at the first set, the link stayed connected from
--      the first set to the judge (no on_connection away from connected, no restart), no silent/busy/drop falls
--      in [first set, judge] and no other action instant (an act time or another slider sub-step) falls in
--      [first set, judge].
--  C12 A5 "while refused": the state before `connecting` was `refused` -> 60 000 ms, else 5 000 ms. Per session.
--  C13 A8: the receiver "echoed" when a line it delivered within [write, write+5000] parsed to the refused path
--      with the expected value; the write is the latest net.send of the path's latest set command.
--  C14 Output carries the ten counters of the A-table only; the informational ones appear as trace comments.
--  C15 Replies keep the order of one TCP stream: a line is never delivered before a line scheduled earlier
--      (its time is raised to the last scheduled line's), so a short answer cannot overtake a long one's tail.
--  C16 A4 skips a window with a drop in [start, start+len] or a busy window overlapping it (the drop or the
--      refusal, not the silence, ends the link).
--  C17 A2 also needs the unit on and not booting at the judge (an earlier queued power-off can land in the burst).

local M = {}

local INPUTS = { "CD", "DVD", "BD", "TV", "SAT/CBL", "MPLAY", "GAME", "NET" }
local MODES = { "STEREO", "DOLBY DIGITAL", "DTS SURROUND", "MCH STEREO", "DIRECT" }
local SPK = { "FL", "FR", "C", "SW", "SL" }
local INPUT_MODE = { CD = 1, DVD = 2, BD = 3, TV = 2, ["SAT/CBL"] = 2, MPLAY = 4, GAME = 2, NET = 1 }
local MAX_HALF = 196

M.COUNTERS = {
	"spacing", "slider_lost", "queue_growth", "silence_missed", "silence_early",
	"backoff", "probe_noise", "state_stale", "false_refusal", "double_connect",
}

-- Answers for the rest of the D16 read (section 3.3); each value is the list of answer lines.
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
	["Z2MU?"] = { "Z2MUOFF" },
	["Z2SLP?"] = { "Z2SLPOFF" },
	["Z2STBY?"] = { "Z2STBY2H" },
	["Z2CV?"] = { "Z2CVFL 50", "Z2CVFR 50", "Z2CVEND" },
}

-- The queries section 3.2 answers itself (spec: FIXED plus these equal dn.session.PROBE).
M.MODEL_QUERIES = { "PW?", "ZM?", "Z2?", "SI?", "MV?", "MU?", "MS?", "PSBAS ?", "PSDYNEQ ?", "CV?" }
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
-- scenario parsing (section 5.1)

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
		elseif k == "unit" or k == "main" or k == "z2" or k == "input" then
			r[k] = w[i + 1]
			i = i + 2
		else
			r[k] = num(w[i + 1], k)
			i = i + 2
		end
	end
	return r
end

local function parse_act(w)
	local a = { t = num(w[2], "act t"), kind = w[3] }
	local k = a.kind
	if k == "slider" then
		a.steps = {}
		local n = num(w[4], "slider k")
		for j = 1, n do
			a.steps[j] = { t = num(w[3 + 2 * j], "slider t"), v = num(w[4 + 2 * j], "slider v") }
		end
	elseif k == "input" then
		a.name = w[4]
	elseif k == "surround" then
		a.mode = w[4]:gsub("_", " ")
	elseif k == "bass" then
		a.nn = num(w[4], "bass")
	elseif k == "mute" then
		a.m = w[4] == "1"
	elseif k == "panel" then
		a.what = w[4]
		a.arg = w[5]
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
-- the receiver (section 3.2)

local function booting(W)
	return W.R.boot_end ~= nil and W.now < W.R.boot_end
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
		return reply(W, { R.z2 == "on" and "Z2ON" or "Z2OFF" })
	end
	-- power-on rows
	if line == "ZMON" or line == "PWON" then
		if standby then
			power_on_boot(W)
			R.main = "on"
			return reply(W, { "PWON", "ZMON" }, R.boot_end)
		end
		R.main = "on"
		return reply(W, { "ZMON" })
	elseif line == "Z2ON" then
		if standby then
			power_on_boot(W)
			R.z2 = "on"
			return reply(W, { "PWON", "Z2ON" }, R.boot_end)
		end
		R.z2 = "on"
		return reply(W, { "Z2ON" })
	end
	if standby then
		return
	end
	-- queries
	if line == "SI?" then
		return reply(W, { "SI" .. R.input })
	elseif line == "MV?" then
		return reply(W, { "MV" .. vol_text(R.vol), "MVMAX 98" })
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
	elseif FIXED[line] then
		return reply(W, FIXED[line])
	elseif line:sub(-1) == "?" then
		return
	end
	-- commands
	if line == "ZMOFF" then
		R.main = "off"
		local l = { "ZMOFF" }
		if R.z2 == "off" then
			R.unit = "standby"
			l[#l + 1] = "PWSTANDBY"
		end
		return reply(W, l)
	elseif line == "Z2OFF" then
		R.z2 = "off"
		local l = { "Z2OFF" }
		if R.main == "off" then
			R.unit = "standby"
			l[#l + 1] = "PWSTANDBY"
		end
		return reply(W, l)
	elseif line == "MUON" or line == "MUOFF" then
		R.mute = line == "MUON" and 1 or 0
		return reply(W, { line })
	elseif line == "PSDYNEQ ON" or line == "PSDYNEQ OFF" then
		R.dyneq = line == "PSDYNEQ ON" and 1 or 0
		return reply(W, { line })
	end
	local d = line:match("^MV(%d%d%d?)$")
	if d then
		local half
		if #d == 2 then
			half = tonumber(d) * 2
		else
			local n = tonumber(d)
			half = math.floor(n / 10) * 2 + (n % 10 >= 5 and 1 or 0)
		end
		R.vol = math.min(half, MAX_HALF)
		return reply(W, { "MV" .. vol_text(R.vol) })
	end
	local name = line:match("^SI(.+)$")
	if name and index_of(INPUTS, name) then
		local old_ms = R.ms
		R.input = name
		R.ms = INPUT_MODE[name]
		local l = { "SI" .. name }
		for _, c in ipairs(cv_lines(R)) do
			l[#l + 1] = c
		end
		l[#l + 1] = "MS" .. MODES[old_ms]
		l[#l + 1] = "MS" .. MODES[R.ms]
		return reply(W, l)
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
-- the network (section 3.1) and the counters it feeds

local function deliver_status(W, online)
	W.cur.obj:status(online)
end

local function net_connect(W, rec)
	local R = W.R
	emit(W, string.format("c %d", W.now))
	W.info.connects = W.info.connects + 1
	if R.connected then
		W.n.double_connect = W.n.double_connect + 1
	end
	local min_gap = rec.prev == "refused" and 60000 or 5000
	if rec.last_connect and W.now - rec.last_connect < min_gap then
		W.n.backoff = W.n.backoff + 1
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
			W.n.spacing = W.n.spacing + 1
		end
	end
	rec.prev_send = { t = W.now, spacing = rec.spacing, power_on = POWER_ON[line] == true }
	W.last_write[line] = W.now
	if delivered == 1 then
		receiver_gets(W, data)
	end
end

-- ---------------------------------------------------------------------
-- sessions (what driver.lua's start_session does)

local function judge_refusal(W, path, expected)
	local cmd = W.last_set[path]
	local wt = cmd and W.last_write[cmd]
	if not wt then
		return
	end
	for _, e in ipairs(W.echoes[path] or {}) do
		if e.t >= wt and e.t <= wt + 5000 and e.t <= W.now and e.value == expected then
			W.n.false_refusal = W.n.false_refusal + 1
			return
		end
	end
end

local function on_lost(W)
	for _, w in ipairs(W.sw) do
		if w.qual and not w.lost_seen and W.now > w.s and W.now <= w.s + w.len then
			w.lost_seen = true
			if W.now - W.last_rx_t < 60000 then
				w.early = true
			end
		end
	end
end

local function start_session(W)
	local rec = { spacing = W.spacing, prev = nil, cur = nil, last_connect = nil }
	W.nsess = W.nsess + 1
	local hooks = {
		on_connection = function(_, state)
			rec.prev = rec.cur
			rec.cur = state
			emit(W, string.format("s %d %s", W.now, state))
			if state ~= "connected" then
				W.link_breaks = W.link_breaks + 1
				W.last_break_t = W.now
			end
			if state == "lost" then
				W.info.lost_reports = W.info.lost_reports + 1
				on_lost(W)
			elseif state == "refused" then
				W.info.refused_reports = W.info.refused_reports + 1
			end
		end,
		on_change = function(path, value)
			emit(W, string.format("ch %d %s %s", W.now, path, fmt_value(value)))
			if rec.obj:silent() then
				W.n.probe_noise = W.n.probe_noise + 1
			end
		end,
		on_refused = function(name, path, expected)
			emit(W, string.format("rf %d %s", W.now, name))
			judge_refusal(W, path, expected)
		end,
	}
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
	W.cur = rec
	rec.obj:start()
end

local function restart(W)
	W.restarts = W.restarts + 1
	W.cur.obj:stop()
	start_session(W)
end

-- ---------------------------------------------------------------------
-- actions (section 3.4)

local function do_set(W, cmd, meta, path, expected)
	W.last_set[path] = cmd
	W.cur.obj:set(cmd, meta, path, expected)
end

local function link_up(W)
	return W.cur.obj:link_state() == "connected"
end

local function slider_judge(W, b)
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
			if inst.owner ~= b.owner and inst.t >= lo and inst.t <= hi then
				ok = false
			end
		end
	end
	ok = ok and W.R.unit == "on" and not booting(W)
	if ok and W.R.vol ~= math.min(b.last_v, MAX_HALF) then
		W.n.slider_lost = W.n.slider_lost + 1
	end
end

local function run_slider_step(W, a, idx)
	local step = a.steps[idx]
	local b = a.burst
	if idx == 1 then
		b = {
			owner = a, first_t = W.now, breaks0 = W.link_breaks, restarts0 = W.restarts,
			start_ok = link_up(W) and W.R.unit == "on" and not booting(W),
		}
		a.burst = b
	end
	b.last_v = step.v
	do_set(W, "MV" .. vol_text(step.v), { kind = "volume", key = "MV", name = "Volume" }, "main.volume", step.v / 2)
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
	local line
	if a.what == "volume" then
		line = "MV" .. vol_text(tonumber(a.arg))
	elseif a.what == "input" then
		line = "SI" .. a.arg
	elseif a.what == "mute" then
		line = a.arg == "1" and "MUON" or "MUOFF"
	elseif a.what == "surround" then
		line = "MS" .. a.arg:gsub("_", " ")
	else
		error("unknown panel change: " .. tostring(a.what), 0)
	end
	receive(W, line)
end

local SIMPLE_SETS = {
	main_on = { "ZMON", { kind = "power", key = "ZM", name = "Main Power" }, "main.power", "on" },
	z2_on = { "Z2ON", { kind = "power", key = "Z2P", name = "Zone 2 Power" }, "zone2.power", "on" },
	main_off = { "ZMOFF", { kind = "power", key = "ZM", name = "Main Power" }, "main.power", "off" },
	z2_off = { "Z2OFF", { kind = "power", key = "Z2P", name = "Zone 2 Power" }, "zone2.power", "off" },
}

local function run_act(W, a)
	local k = a.kind
	local simple = SIMPLE_SETS[k]
	if simple then
		do_set(W, simple[1], { kind = simple[2].kind, key = simple[2].key, name = simple[2].name }, simple[3], simple[4])
	elseif k == "input" then
		do_set(W, "SI" .. a.name, { kind = "input", key = "SI", name = "Input" }, "main.input", a.name)
	elseif k == "surround" then
		do_set(W, "MS" .. a.mode, { kind = "set", key = "MS", name = "Surround" }, "main.surround", a.mode)
	elseif k == "bass" then
		do_set(W, "PSBAS " .. a.nn, { kind = "set", key = "PSBAS", name = "Bass" }, "settings.BAS", a.nn - 50)
	elseif k == "mute" then
		do_set(W, a.m and "MUON" or "MUOFF", { kind = "set", key = "MU", name = "Mute" }, "main.mute", a.m)
	elseif k == "panel" then
		panel_change(W, a)
	elseif k == "restart" then
		restart(W)
	elseif k == "respace" then
		W.spacing = a.ms
		restart(W)
	elseif k == "idle" then
		return
	elseif k ~= "slider" then
		error("unknown act kind: " .. tostring(k), 0)
	end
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
		W.n.silence_missed = W.n.silence_missed + 1
	end
	if w.early then
		W.n.silence_early = W.n.silence_early + 1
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

local function judge_state_stale(W)
	local R, t_end = W.R, W.t_end
	if R.unit ~= "on" or t_end < (R.boot_end or 0) then
		return
	end
	if not link_up(W) or t_end - W.last_break_t < 30000 then
		return
	end
	local lo = t_end - 30000
	for _, w in ipairs(W.silent) do
		if w.s <= t_end and w.s + w.len >= lo then
			return
		end
	end
	if W.busy and W.busy.s <= t_end and W.busy.s + W.busy.len >= lo then
		return
	end
	if W.drop and W.drop >= lo and W.drop <= t_end then
		return
	end
	local st = W.cur.obj:state()
	local want = {
		["main.power"] = R.main,
		["main.volume"] = R.vol / 2,
		["main.mute"] = R.mute == 1,
		["main.input"] = R.input,
		["main.surround"] = MODES[R.ms],
		["settings.BAS"] = R.bas - 50,
	}
	for path, v in pairs(want) do
		if st:get(path) ~= v then
			comment(W, string.format("stale %s state=%s receiver=%s", path, tostring(st:get(path)), tostring(v)))
			W.n.state_stale = 1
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
			connected = false, boot_end = nil,
		},
		silent = sc.silent, busy = sc.busy, drop = sc.drop, t_end = sc.t_end,
		spacing = sc.spacing, input_pause = sc.input_pause,
		n = {}, info = { connects = 0, writes = 0, writes_lost = 0, refused_reports = 0, lost_reports = 0 },
		echoes = {}, last_set = {}, last_write = {}, last_rx_t = -1e9, last_line_at = 0, last_break_t = 0,
		link_breaks = 0, restarts = 0, nsess = 0, sw = {}, instants = {},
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
			local ev = sched(W, W.now + ms, fn)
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
				W.n.queue_growth = W.n.queue_growth + 1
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
		judge_state_stale(W)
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
	for _, k in ipairs({ "connects", "refused_reports", "lost_reports", "writes", "writes_lost" }) do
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
