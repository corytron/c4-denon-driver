-- RealAVR: source functions, SI codes and proxy bindings. Copyright 2026 Cory Fair. Apache-2.0.
-- The table of stage2-design 1; pure data and lookups, no deps.

local M = {}

local function src(n, name, code, video, audio)
	return { n = n, name = name, code = code, video = video, audio = audio }
end

M.SOURCES = {
	src(1, "CBL/SAT", "SAT/CBL", 1001, 3001),
	src(2, "DVD", "DVD", 1002, 3002),
	src(3, "Blu-ray", "BD", 1003, 3003),
	src(4, "Game", "GAME", 1004, 3004),
	src(5, "Media Player", "MPLAY", 1005, 3005),
	src(6, "AUX1", "AUX1", 1006, 3006),
	src(7, "AUX2", "AUX2", 1007, 3007),
	src(8, "TV Audio", "TV", 1008, 3008),
	src(9, "CD", "CD", 1009, 3009),
	src(10, "Phono", "PHONO", nil, 3010),
	src(11, "Tuner", "TUNER", nil, 3011),
	src(12, "HEOS Music", "NET", nil, 3012),
	src(13, "Bluetooth", "BT", nil, 3013),
}

local by_id = {}
local by_code_map = {}
for _, s in ipairs(M.SOURCES) do
	by_code_map[s.code] = s
	by_id[s.audio] = s
	if s.video then
		by_id[s.video] = s
	end
end

local HEOS = by_code_map.NET
local BLUETOOTH = by_code_map.BT

local function is_zone2(zone)
	return zone == "zone2" or zone == 1
end

function M.by_binding(id)
	return by_id[tonumber(id)]
end

function M.by_code(code)
	return by_code_map[code]
end

function M.command(zone, source)
	return (is_zone2(zone) and "Z2" or "SI") .. source.code
end

-- What a reported code means; `last` is the source the driver itself last selected in that zone.
function M.resolve(code, last)
	if code == "NET" then
		if last == HEOS or last == BLUETOOTH then
			return last
		end
		return nil
	elseif code == "BT" then
		return BLUETOOTH
	end
	return by_code_map[code]
end

-- INPUT_OUTPUT_CHANGED parameter sets, in the order to send them.
function M.notifications(zone, source)
	if is_zone2(zone) then
		return { { INPUT = source.audio, OUTPUT = 4001 } }
	end
	local list = { { INPUT = source.audio, OUTPUT = 4000 } }
	if source.video then
		list[#list + 1] = { INPUT = source.video, OUTPUT = 2000 }
	end
	return list
end

return M
