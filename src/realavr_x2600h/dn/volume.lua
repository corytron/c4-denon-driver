-- RealAVR: volume arithmetic in half-steps (cap, level, text, step). Copyright 2026 Cory Fair. Apache-2.0.
-- Pure functions, no deps (stage2-design 2). A half-step is 0.5 dB; 0 = -80 dB, 196 = +18 dB.

local M = {}

local MAX_HALF = 196

local function round(x)
	return math.floor(x + 0.5)
end

local function clamp(x, lo, hi)
	if x < lo then
		return lo
	elseif x > hi then
		return hi
	end
	return x
end

-- Effective maximum in half-steps: the property (max_db, default 0) and, when known, the receiver's own limit.
function M.cap_half(max_db, mvmax)
	local cap = round(((max_db or 0) + 80) * 2)
	if mvmax then
		cap = math.min(cap, round(mvmax * 2))
	end
	return clamp(cap, 0, MAX_HALF)
end

-- The stock driver's scale (#18): level N is MV N, so 80 = 0 dB and 98 = +18 dB. A level above 98 sends 98;
-- the cap (Max Volume, MVMAX) still bounds what is sent.
function M.level_to_half(level, cap)
	return math.min(round(clamp(level, 0, 98)) * 2, cap)
end

-- The reported level is the whole-dB MV number (a half-dB is truncated); +18 dB (98) reports as 100, as the
-- stock driver does. The cap does not scale the report.
function M.half_to_level(half, _cap)
	local level = math.floor(clamp(half, 0, MAX_HALF) / 2)
	if level >= 98 then
		return 100
	end
	return level
end

-- Receiver units (45.5) to half-steps (91) and back.
function M.to_half(mv)
	return round(mv * 2)
end

function M.from_half(half)
	return half / 2
end

-- The MV argument: "45" for 90, "455" for 91.
function M.text(half)
	if half % 2 == 0 then
		return string.format("%02d", half / 2)
	end
	return string.format("%03d", (half - 1) / 2 * 10 + 5)
end

function M.step(half, step_db, dir, cap)
	return clamp(half + dir * round(step_db * 2), 0, cap)
end

return M
