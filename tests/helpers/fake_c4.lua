-- RealAVR: a fake of the DriverWorks runtime (virtual clock, timers, network,
-- recorded calls) for busted specs. Copyright 2026 Cory Fair. Apache-2.0.
-- Written for this project; it grows with the calls the driver makes (each
-- one checked in ~/c4-tools/reference/docs-driverworks-api).
--
-- No real time is used anywhere: timers run when fake.clock:advance(ms) is
-- called. Contract: docs/session-design.md section 6.

local M = {}

local BINDING, PORT = 6001, 23

-- ---------------------------------------------------------------------
-- virtual clock

-- new_clock(start_ms): { now(), after(ms, fn), every(ms, fn), advance(ms),
-- pending() }. Timers fire in due-time order; equal times fire in the order
-- they were armed. Timers armed by callbacks fire in the same advance() when
-- they fall due inside it. A handle has :Cancel() (the C4LuaTimer name) and
-- :cancel() (the deps name).
function M.new_clock(start_ms)
	local clock = { t = start_ms or 0, timers = {}, seq = 0 }

	function clock:now()
		return self.t
	end

	local function arm(self, ms, fn, interval)
		if type(ms) ~= "number" or ms < 0 then
			error("timer delay must be a number >= 0", 3)
		end
		self.seq = self.seq + 1
		local timer = { due = self.t + ms, seq = self.seq, fn = fn, interval = interval }
		function timer.Cancel()
			timer.cancelled = true
		end
		timer.cancel = timer.Cancel
		self.timers[#self.timers + 1] = timer
		return timer
	end

	-- one-shot, ms >= 0 (0 fires at the next advance)
	function clock:after(ms, fn)
		return arm(self, ms, fn, nil)
	end

	-- repeating, ms > 0
	function clock:every(ms, fn)
		if ms <= 0 then
			error("repeating timer delay must be greater than 0", 2)
		end
		return arm(self, ms, fn, ms)
	end

	function clock:pending()
		local n = 0
		for _, timer in ipairs(self.timers) do
			if not timer.cancelled then
				n = n + 1
			end
		end
		return n
	end

	function clock:advance(ms)
		local target = self.t + ms
		local fired = 0
		while true do
			local best
			for _, timer in ipairs(self.timers) do
				if not timer.cancelled and timer.due <= target
					and (not best or timer.due < best.due
						or (timer.due == best.due and timer.seq < best.seq)) then
					best = timer
				end
			end
			if not best then
				break
			end
			fired = fired + 1
			if fired > 1000000 then
				error("fake clock: more than a million timers fired in one advance")
			end
			if best.due > self.t then
				self.t = best.due
			end
			if best.interval then
				self.seq = self.seq + 1
				best.seq = self.seq
				best.due = best.due + best.interval
				best.fn(best, 0)
			else
				best.cancelled = true
				best.fn(best)
			end
		end
		self.t = target
		local live = {}
		for _, timer in ipairs(self.timers) do
			if not timer.cancelled then
				live[#live + 1] = timer
			end
		end
		self.timers = live
	end

	return clock
end

-- ---------------------------------------------------------------------
-- chunk splitting (seeded, Park-Miller, so runs repeat exactly)

local function new_rng(seed)
	local s = (seed % 2147483646) + 1
	return function()
		s = (s * 16807) % 2147483647
		return s / 2147483647
	end
end

local function split_chunk(rng, data)
	local pieces = {}
	local from = 1
	for i = 1, #data - 1 do
		if rng() < 0.35 then
			pieces[#pieces + 1] = data:sub(from, i)
			from = i + 1
		end
	end
	pieces[#pieces + 1] = data:sub(from)
	return pieces
end

-- units for GetTime (API 34_timer/_2-GetTime.md): milliseconds per unit
local UNIT_MS = {
	us = 1 / 1000, ns = 1 / 1000000, s = 1000, min = 60000, h = 3600000,
	d = 86400000, w = 604800000, y = 31536000000,
}

-- ---------------------------------------------------------------------

-- install(opts): opts.version, opts.properties, opts.start_ms (virtual clock
-- start), opts.epoch_ms (what C4:GetTime() returns at clock 0),
-- opts.connect_delay_ms (default 20), opts.split_seed (cut every chunk from
-- the receiver at seeded random points), opts.receiver (attach one).
function M.install(opts)
	opts = opts or {}
	local clock = M.new_clock(opts.start_ms or 0)
	local fake = {
		properties = {},
		config = { version = opts.version or "7" },
		printed = {},
		clock = clock,
		epoch_ms = opts.epoch_ms or 1765152000000,
		connect_delay_ms = opts.connect_delay_ms or 20,
		-- recorded calls (each entry also has `at`, the virtual time)
		sent = {}, -- C4:SendToNetwork: { binding, port, data, delivered }
		net = {}, -- CreateNetworkConnection, NetConnect, NetDisconnect: { call, binding, port }
		updates = {}, -- C4:UpdateProperty: { name, value }
		proxy = {}, -- C4:SendToProxy: { binding, command, params, message }
		fired = {}, -- C4:FireEvent: { name }
		fired_ids = {}, -- C4:FireEventByID: { id }
		variable_adds = {}, -- C4:AddVariable: { name, value, type, read_only, hidden }
		variable_sets = {}, -- C4:SetVariable: { name, value }
		variables = {}, -- name -> current value
		received = {}, -- chunks handed to ReceivedFromNetwork
		logs = {}, -- deps().log lines: { level, msg }
		connected = false,
		persist = opts.persist or {}, -- C4:PersistSetValue: name -> value
		system_events = {}, -- C4:RegisterSystemEvent: { id, device }
		device_id = opts.device_id or 1001,
		bound = opts.bound or {}, -- "consumer:binding" -> provider device (GetBoundProviderDevice)
		binds = {}, -- C4:Bind / C4:Unbind
		address = opts.address or "10.0.2.170", -- C4:GetBindingAddress
		-- C4:url (#28): web(url) -> code, body | nil, nil, err. The default answers nothing.
		web = opts.web or function()
			return nil, nil, "no fake web"
		end,
		urls = {}, -- C4:url Get: { url, options }
	}

	if opts.split_seed then
		fake.rng = new_rng(opts.split_seed)
	end

	local function record(list, entry)
		entry.at = clock:now()
		list[#list + 1] = entry
		return entry
	end

	-- the fake socket: what a receiver calls ---------------------------
	local peer = {}

	function peer.online()
		fake.connected = true
		if _G.OnConnectionStatusChanged then
			_G.OnConnectionStatusChanged(BINDING, PORT, "ONLINE")
		end
	end

	function peer.offline()
		if fake.connected then
			fake.connected = false
			if _G.OnConnectionStatusChanged then
				_G.OnConnectionStatusChanged(BINDING, PORT, "OFFLINE")
			end
		end
	end

	function peer.data(chunk)
		if not fake.connected then
			return
		end
		local pieces = { chunk }
		if fake.rng then
			pieces = split_chunk(fake.rng, chunk)
		end
		for _, piece in ipairs(pieces) do
			fake.received[#fake.received + 1] = piece
			if _G.ReceivedFromNetwork then
				_G.ReceivedFromNetwork(BINDING, PORT, piece)
			end
		end
	end

	-- Attach a fake receiver as the peer of binding 6001, port 23.
	function fake:attach_receiver(receiver)
		self.receiver = receiver
		receiver:set_peer(peer)
	end

	-- Cut chunks from the receiver at seeded random points (nil: whole).
	function fake:set_split(seed)
		self.rng = seed and new_rng(seed) or nil
	end

	-- deps for the session modules (contract section 1), on the virtual clock.
	function fake.deps()
		local function log(level)
			return function(msg)
				fake.logs[#fake.logs + 1] = { level = level, msg = tostring(msg), at = clock:now() }
			end
		end
		return {
			now = function()
				return clock:now()
			end,
			after = function(ms, fn)
				return clock:after(ms, fn)
			end,
			log = { info = log("info"), debug = log("debug") },
		}
	end

	-- the C4 global --------------------------------------------------------
	local connect_timer

	_G.Properties = opts.properties or { ["Debug Mode"] = "Off" }
	_G.C4 = {
		GetDriverConfigInfo = function(_, key)
			return fake.config[key]
		end,

		-- API 26.5_persistence: PersistGetValue / PersistSetValue (stage 3b).
		PersistGetValue = function(_, name)
			return fake.persist[name]
		end,
		PersistSetValue = function(_, name, value)
			fake.persist[name] = value
		end,

		-- API 7_event/_5.5-RegisterSystemEvent.md and 22_miscellaneous/_11-GetDeviceID.md
		RegisterSystemEvent = function(_, event_id, device_id)
			record(fake.system_events, { id = event_id, device = device_id })
		end,
		GetDeviceID = function()
			return fake.device_id
		end,

		-- #25: the ambient input. API 32_serial_network_device/_4, 9_helper/_1-bind.md, _19-unbind.md
		GetBoundProviderDevice = function(_, device, binding)
			return fake.bound[tostring(device) .. ":" .. tostring(binding)]
		end,
		Bind = function(_, provider, provider_binding, consumer, consumer_binding, class)
			record(fake.binds, { call = "bind", provider = provider, provider_binding = provider_binding,
				consumer = consumer, consumer_binding = consumer_binding, class = class })
			fake.bound[tostring(consumer) .. ":" .. tostring(consumer_binding)] = provider
		end,
		Unbind = function(_, consumer, consumer_binding)
			record(fake.binds, { call = "unbind", consumer = consumer, consumer_binding = consumer_binding })
			fake.bound[tostring(consumer) .. ":" .. tostring(consumer_binding)] = nil
		end,

		-- #28: API 32_serial_network_device/_2-GetBindingAddress.md; 35_url (Get, OnHeaders, OnDone,
		-- SetOptions). OnDone runs 1 ms later on the virtual clock with one response {code, body}.
		GetBindingAddress = function()
			return fake.address
		end,
		url = function()
			local t = {}
			function t:SetOptions(o)
				self.options = o
				return self
			end
			function t:OnHeaders(fn)
				self.on_headers = fn
				return self
			end
			-- API 35_url/_7-OnBodyChunk.md: func(transfer, response, chunk); true aborts; the body is then not in the
			-- response table. The fake hands the body over in pieces of fake.chunk_size bytes (default 1024) and counts
			-- the bytes delivered in fake.chunk_bytes.
			function t:OnBodyChunk(fn)
				self.on_body_chunk = fn
				return self
			end
			function t:OnDone(fn)
				self.on_done = fn
				return self
			end
			function t:Get(url)
				record(fake.urls, { url = url, options = self.options })
				local code, body, err = fake.web(url)
				_G.C4:SetTimer(1, function()
					if err then
						return self.on_done(self, {}, 7, err)
					end
					if self.on_headers and self.on_headers(self, { code = code, headers = {} }) then
						return self.on_done(self, {}, -1, "aborted")
					end
					if self.on_body_chunk then
						local size = fake.chunk_size or 1024
						local response = { code = code, headers = {} }
						for at = 1, #(body or ""), size do
							local chunk = body:sub(at, at + size - 1)
							fake.chunk_bytes = (fake.chunk_bytes or 0) + #chunk
							if self.on_body_chunk(self, response, chunk) then
								return self.on_done(self, {}, -1, "aborted")
							end
						end
						return self.on_done(self, { response }, 0, nil)
					end
					self.on_done(self, { { code = code, body = body, headers = {} } }, 0, nil)
				end)
				return self
			end
			return t
		end,

		UpdateProperty = function(_, name, value)
			fake.properties[name] = value
			_G.Properties[name] = value
			record(fake.updates, { name = name, value = value })
		end,

		-- API 34_timer/_1-SetTimer.md: C4:SetTimer(nDelay, fCallback, bRepeat),
		-- the delay must be greater than 0; the callback gets (timer) or, for
		-- a repeating timer, (timer, skips); the handle has :Cancel().
		SetTimer = function(_, delay, callback, repeating)
			if type(delay) ~= "number" or delay <= 0 then
				error("C4:SetTimer: the delay must be a number greater than 0", 2)
			end
			if repeating then
				return clock:every(delay, callback)
			end
			return clock:after(delay, callback)
		end,

		-- API 34_timer/_2-GetTime.md: milliseconds since the epoch; the
		-- optional units string and the fractional flag are honoured.
		GetTime = function(_, units, fractional)
			local ms = fake.epoch_ms + clock:now()
			local factor = UNIT_MS[units]
			if not factor then
				return ms
			end
			local value = ms / factor
			if fractional then
				return value
			end
			return math.floor(value)
		end,

		-- API 32_serial_network_device/_1-CreateNetworkConnection.md
		CreateNetworkConnection = function(_, binding, address, kind)
			record(fake.net, { call = "create", binding = binding, address = address, type = kind })
		end,

		-- API _23-NetConnect.md: C4:NetConnect(idBinding, nPort, strIPType, bool).
		-- The status arrives later through OnConnectionStatusChanged (_27).
		NetConnect = function(_, binding, port, kind)
			record(fake.net, { call = "connect", binding = binding, port = port, type = kind })
			if binding ~= BINDING or port ~= PORT or not fake.receiver then
				return
			end
			if connect_timer then
				connect_timer:Cancel()
			end
			connect_timer = clock:after(fake.connect_delay_ms, function()
				connect_timer = nil
				if fake.receiver:open() then
					peer.online()
				end
			end)
		end,

		-- API _24-NetDisconnect.md: C4:NetDisconnect(idBinding, nPort).
		-- ASSUMED: Director then reports OFFLINE (one ms later).
		NetDisconnect = function(_, binding, port)
			record(fake.net, { call = "disconnect", binding = binding, port = port })
			if binding ~= BINDING or port ~= PORT or not fake.receiver then
				return
			end
			if connect_timer then
				connect_timer:Cancel()
				connect_timer = nil
			end
			if fake.connected then
				fake.receiver:close()
				fake.connected = false
				clock:after(1, function()
					if _G.OnConnectionStatusChanged then
						_G.OnConnectionStatusChanged(BINDING, PORT, "OFFLINE")
					end
				end)
			end
		end,

		-- API _20-SendToNetwork.md: C4:SendToNetwork(idBinding, nPort, strData).
		-- Data reaches the receiver only while the connection is up.
		SendToNetwork = function(_, binding, port, data)
			local entry = record(fake.sent, { binding = binding, port = port, data = data })
			if binding == BINDING and port == PORT and fake.connected and fake.receiver then
				entry.delivered = true
				fake.receiver:receive(data)
			end
		end,

		SendToProxy = function(_, binding, command, params, message)
			record(fake.proxy, { binding = binding, command = command, params = params, message = message })
		end,

		FireEvent = function(_, name)
			record(fake.fired, { name = name })
		end,

		-- API 7_event/_4-FireEventByID.md: C4:FireEventByID(num), the id of an event declared in driver.xml.
		FireEventByID = function(_, id)
			record(fake.fired_ids, { id = id })
		end,

		AddVariable = function(_, name, value, kind, read_only, hidden)
			record(fake.variable_adds, {
				name = name, value = value, type = kind, read_only = read_only, hidden = hidden,
			})
			fake.variables[name] = value
		end,

		SetVariable = function(_, name, value)
			record(fake.variable_sets, { name = name, value = value })
			fake.variables[name] = value
		end,

		GetVariable = function(_, name)
			return fake.variables[name]
		end,
	}

	fake.restore_print = _G.print
	_G.print = function(s)
		table.insert(fake.printed, s)
	end

	if opts.receiver then
		fake:attach_receiver(opts.receiver)
	end
	return fake
end

function M.uninstall(fake)
	_G.print = fake.restore_print
	_G.C4 = nil
	_G.Properties = nil
	fake.clock.timers = {}
end

return M
