-- RealAVR: what the receiver last said. Copyright 2026 Cory Fair. Apache-2.0.
-- Contract: docs/session-design.md section 4. Holds the last reported values; `apply` says what changed.

local M = {}

local State = {}
State.__index = State

local FIELDS = { "unit", "main", "zone2", "settings", "channels", "tuner", "info", "osd" }

local IS_FIELD = {}
for _, f in ipairs(FIELDS) do
	IS_FIELD[f] = true
end

function M.new()
	local s = setmetatable({}, State)
	for _, f in ipairs(FIELDS) do
		s[f] = {}
	end
	return s
end

-- Store v at tbl[k]; true when it differs from what was there.
local function put(tbl, k, v)
	if tbl[k] == v then
		return false
	end
	tbl[k] = v
	return true
end

local ZONE_FIELD = {
	power = "power",
	input = "input",
	volume = "volume",
	volume_max = "volume_max",
	mute = "mute",
	surround = "surround",
	quick = "quick",
}

-- apply(ev) -> changed, path
-- `path` is the dotted path the event maps to ("main.volume", "settings.BAS", "channels.main.FL",
-- "settings.Z2SLP" for zone 2 settings), returned whether or not the value changed; nil for events that
-- never touch state (other, menu, channel_end).
function State:apply(e)
	local kind = e.kind
	local zone = e.zone or "main"
	if kind == "power" and e.zone == nil then
		return put(self.unit, "power", e.value), "unit.power"
	elseif ZONE_FIELD[kind] then
		local tbl = self[zone]
		if tbl == nil then
			return false, nil
		end
		local field = ZONE_FIELD[kind]
		if kind == "surround" then
			-- the receiver reports the old mode, then the new one: every report is recorded,
			-- but only a different value is a change
			tbl.surround_reports = (tbl.surround_reports or 0) + 1
		end
		return put(tbl, field, e.value), zone .. "." .. field
	elseif kind == "channel" then
		local chs = self.channels[zone]
		if chs == nil then
			chs = {}
			self.channels[zone] = chs
		end
		return put(chs, e.key, e.value), "channels." .. zone .. "." .. e.key
	elseif kind == "setting" then
		local key = e.zone == "zone2" and ("Z2" .. e.key) or e.key
		return put(self.settings, key, e.value), "settings." .. key
	elseif kind == "tuner" then
		if e.key == "freq" and e.band then
			-- one event sets the frequency and its band (stage3-design 3.1)
			local f = put(self.tuner, "freq", e.value)
			local b = put(self.tuner, "band", e.band)
			return f or b, "tuner.freq"
		end
		return put(self.tuner, e.key, e.value), "tuner." .. e.key
	elseif kind == "info" then
		-- model, serial, fw_<NAME> (stage3b-design 2)
		return put(self.info, e.key, e.value), "info." .. e.key
	elseif kind == "osd" then
		-- what the Web Setup last read (docs/osd-design.md OS10)
		return put(self.osd, e.key, e.value), "osd." .. e.key
	end
	return false, nil
end

-- get("main.volume"), get("settings.BAS"), get("channels.main.FL"); nil when unknown.
function State:get(path)
	local node = self
	local first = true
	local seen = false
	for part in tostring(path):gmatch("[^.]+") do
		if type(node) ~= "table" or (first and not IS_FIELD[part]) then
			return nil
		end
		first = false
		seen = true
		node = node[part]
	end
	if not seen then
		return nil
	end
	return node
end

local function copy(v)
	if type(v) ~= "table" then
		return v
	end
	local out = {}
	for k, x in pairs(v) do
		out[k] = copy(x)
	end
	return out
end

function State:snapshot()
	local out = {}
	for _, f in ipairs(FIELDS) do
		out[f] = copy(self[f])
	end
	return out
end

return M
