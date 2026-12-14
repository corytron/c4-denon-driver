-- RealAVR: the receiver session (link, queue, state, connect read, echo tracking).
-- Copyright 2026 Cory Fair. Apache-2.0.
--
-- Contract: docs/session-design.md section 7; docs/design.md D5, D6, D16, D17.

local M = {}

-- D16: the connect-time read, in order. CV? goes last so that CVEND closes it.
M.PROBE = {
	-- stage 3b (#21): model, serial, firmware first, so the identity gate opens within one spacing
	"VIALL2?",
	"PW?", "ZM?", "Z2?", "SI?", "MV?", "MU?", "MS?", "MSQUICK ?",
	"PSTONE CTRL ?", "PSBAS ?", "PSTRE ?", "PSMULTEQ: ?", "PSDYNEQ ?", "PSREFLEV ?",
	"PSDYNVOL ?", "PSLOM ?", "PSCINEMA EQ. ?", "PSDRC ?", "PSRSTR ?", "PSGEQ ?",
	"PSHEQ ?", "PSDIC ?", "PSLFE ?", "PSSWR ?", "PSSWL ?", "PSDELAY ?", "PSDEL ?",
	"SV?", "SD?", "DC?", "ECO?", "DIM ?", "SLP?", "STBY?", "MNZST?",
	"Z2MU?", "Z2SLP?", "Z2STBY?", "Z2CV?",
	-- stage 3 (#20, stage3-design 1)
	"PSCLV ?", "PSNEURAL ?", "PSRSZ ?", "PSSPV ?", "PSCES ?", "PSFRONT?", "BTTX ?",
	"VSMONI ?", "VSAUDIO ?", "VSVPM ?", "PV?", "Z2QUICK ?", "TMAN?", "TFAN?", "TPAN?",
	"CV?",
}

M.PROBE_TIMEOUT_MS = 5000
M.ECHO_TIMEOUT_MS = 5000

M.LABELS = {
	idle = "Not connected",
	connecting = "Connecting",
	connected = "Connected",
	lost = "Lost",
	refused = "Refused: another client may hold the receiver",
	stopped = "Stopped",
}

-- hooks: on_change(path, value, ev), on_connection(label, state),
--        on_refused(name, path, expected), on_probe_done()
-- opts: spacing_ms, power_pause_ms, input_pause_ms (dn.queue options)
function M.new(deps, net, hooks, opts)
	local parser = require("dn.parser")
	local state_mod = require("dn.state")
	local queue_mod = require("dn.queue")
	local link_mod = require("dn.link")

	hooks = hooks or {}
	opts = opts or {}
	local self = {}
	local state = state_mod.new()
	local link, queue
	local silent = false
	local probe_timer
	local saw_cvend = false
	local reread_after_timeout = false
	local pending = {} -- path -> {expected, name, timer}

	local function end_probe()
		if not silent then
			return
		end
		silent = false
		if probe_timer then
			probe_timer:cancel()
			probe_timer = nil
		end
		deps.log.debug("connect read done")
		if hooks.on_probe_done then
			hooks.on_probe_done()
		end
	end

	local function clear_pending()
		for path, p in pairs(pending) do
			if p.timer then
				p.timer:cancel()
			end
			pending[path] = nil
		end
	end

	local function arm_echo(path, entry)
		entry.timer = deps.after(M.ECHO_TIMEOUT_MS, function()
			if pending[path] == entry then
				pending[path] = nil
				deps.log.debug("no echo for " .. entry.name)
				if hooks.on_refused then
					hooks.on_refused(entry.name, path, entry.expected)
				end
			end
		end)
	end

	-- Queue the whole read again as background reads (a waiting one coalesces).
	local function reread()
		for _, q in ipairs(M.PROBE) do
			queue:push(q, { key = "probe:" .. q, kind = "query", low = true })
		end
	end

	-- `expected` is one value, a list of allowed values (R37: Bluetooth may echo NET), or a function that
	-- says whether a value is the echo (#57 review M2: an upmixer reports with the stream's decoder in front).
	local function echoes(expected, value)
		if type(expected) == "function" then
			return expected(value) == true
		end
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

	-- PF3 review M1: a zone's input state is current only once the receiver reported it after the zone's or the
	-- unit's last power change; until then a "repeat" of it may be a real switch and keeps the input pause.
	local input_fresh = {}

	local function track_fresh(changed, path)
		if not path then
			return
		end
		local zone, leaf = path:match("^(%w+)%.(%w+)$")
		if leaf == "input" then
			input_fresh[zone] = true
		elseif changed and leaf == "power" then
			if zone == "unit" then
				input_fresh = {}
			else
				input_fresh[zone] = nil
			end
		end
	end

	local function on_line(line)
		local ev = parser.parse(line)
		local changed, path = state:apply(ev)
		track_fresh(changed, path)
		if path and pending[path] then
			local p = pending[path]
			if echoes(p.expected, state:get(path)) then
				if p.timer then
					p.timer:cancel()
				end
				pending[path] = nil
			end
		end
		-- Stage 3b: identity lines go to their own hook, silent read or not, and never to on_change
		-- (whose debug log would carry the serial).
		if ev.kind == "info" then
			if hooks.on_identity then
				hooks.on_identity(path, state:get(path))
			end
		elseif changed and not silent and hooks.on_change then
			hooks.on_change(path, state:get(path), ev)
		end
		-- The receiver came out of standby, during the connect read or after it: read
		-- again what a standby receiver does not answer (#12, avrsim A7).
		if changed and path == "unit.power" and state:get(path) == "on" then
			reread()
		end
		if ev.kind == "channel_end" and ev.zone ~= "zone2" then
			saw_cvend = true
		end
		if silent and saw_cvend and queue:size() == 0 then
			end_probe()
		end
	end

	local function on_state(st, detail)
		if st ~= "connected" then
			queue:clear()
			clear_pending()
			silent = false
			if probe_timer then
				probe_timer:cancel()
				probe_timer = nil
			end
		end
		if hooks.on_connection then
			hooks.on_connection(M.LABELS[st] or st, st, detail)
		end
	end

	local function on_connected()
		state.info = {} -- this connection's identity only (stage3b-design 2)
		silent = true
		saw_cvend = false
		reread_after_timeout = false
		-- The 5 s guard starts when the last query goes out (see the send path), so a
		-- slow Command Spacing never ends the silent read early.
		for _, q in ipairs(M.PROBE) do
			queue:push(q, { key = "probe:" .. q, kind = "query", low = true })
		end
	end

	link = link_mod.new(deps, net, {
		on_state = on_state,
		on_line = on_line,
		on_connected = on_connected,
		heartbeat = function(cmd)
			queue:push(cmd, { key = "heartbeat", kind = "query" })
		end,
	})
	queue = queue_mod.new(deps, {
		send = function(data)
			link:send(data)
			local line = data:gsub("\r$", "")
			deps.log.debug("tx " .. line) -- #35: every line to the receiver, for hardware traces
			if silent and not probe_timer and line == M.PROBE[#M.PROBE] then
				probe_timer = deps.after(M.PROBE_TIMEOUT_MS, function()
					probe_timer = nil
					deps.log.debug("connect read timed out")
					end_probe()
					-- Answers were lost while the unit is on: read once more, now reporting
					-- changes (a standby receiver is read again when it powers on).
					if not reread_after_timeout and state:get("unit.power") == "on" then
						reread_after_timeout = true
						reread()
					end
				end)
			end
			-- D17: the echo deadline runs from the moment the set is written.
			for path, p in pairs(pending) do
				if p.cmd == line and not p.timer then
					arm_echo(path, p)
				end
			end
		end,
		can_send = function()
			return link:state() == "connected"
		end,
		spacing_ms = opts.spacing_ms,
		power_pause_ms = opts.power_pause_ms,
		input_pause_ms = opts.input_pause_ms,
	})

	-- A command with no expected echo (a query, a step, a toggle).
	-- Withdraw a command still waiting in the queue (by its meta.key).
	function self.drop(_, key)
		return queue:drop(key)
	end

	function self.send(_, cmd, meta)
		queue:push(cmd, meta or { kind = "set" })
	end

	-- D17: a set that counts only when the receiver echoes `expected` at `path`. `expected`
	-- is one value or a table of allowed values; an echo of any of them clears the set.
	function self.set(_, cmd, meta, path, expected)
		meta = meta or { kind = "set" }
		local old = pending[path]
		if old and old.timer then
			old.timer:cancel()
		end
		-- PF3 (#39): an input that repeats the zone's pending or current input goes without the input pause.
		if meta.kind == "input" then
			local repeated
			if old then
				repeated = old.cmd == cmd and old.timer ~= nil -- already written, echo awaited
			else
				local zone = path:match("^(%w+)%.input$")
				repeated = zone ~= nil and input_fresh[zone] == true and echoes(expected, state:get(path))
			end
			if repeated then
				local copy = {}
				for k, v in pairs(meta) do
					copy[k] = v
				end
				copy.repeat_input = true
				meta = copy
			end
		end
		pending[path] = { expected = expected, name = meta.name or cmd, cmd = cmd }
		queue:push(cmd, meta)
	end

	-- PF2 (#50): new queue timing at once, with no reconnect and no re-read. Any of spacing_ms,
	-- power_pause_ms, input_pause_ms; a field left out keeps its value.
	function self.set_timing(_, t)
		queue:set_timing(t)
	end

	function self.start()
		link:start()
	end

	-- Stage 3b (#21): connect now instead of waiting out the backoff (the receiver is back on SDDP).
	function self.retry_now()
		return link:retry_now()
	end

	-- The Refresh State action: read the receiver again, behind any command.
	function self.refresh()
		if link:state() ~= "connected" then
			return false
		end
		reread()
		return true
	end

	function self.stop()
		end_probe()
		clear_pending()
		queue:clear()
		link:stop()
	end

	-- From the driver's entry points.
	function self.status(_, online)
		link:status(online)
	end

	function self.data(_, chunk)
		link:data(chunk)
	end

	function self.state()
		return state
	end

	function self.link_state()
		return link:state()
	end

	function self.silent()
		return silent
	end

	return self
end

return M
