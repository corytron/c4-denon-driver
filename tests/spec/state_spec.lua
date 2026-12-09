-- RealAVR: state spec. Copyright 2026 Cory Fair. Apache-2.0.

local parser = require("dn.parser")
local state = require("dn.state")

local function apply(s, line)
	return s:apply(parser.parse(line))
end

describe("dn.state", function()
	local s
	before_each(function()
		s = state.new()
	end)

	local rows = {
		{ "PWON", "unit.power", "on" },
		{ "PWSTANDBY", "unit.power", "standby" },
		{ "ZMON", "main.power", "on" },
		{ "Z2OFF", "zone2.power", "off" },
		{ "SIGAME", "main.input", "GAME" },
		{ "Z2NET", "zone2.input", "NET" },
		{ "MV455", "main.volume", 45.5 },
		{ "MV00", "main.volume", 0 },
		{ "MVMAX 98", "main.volume_max", 98 },
		{ "Z245", "zone2.volume", 45 },
		{ "MUON", "main.mute", true },
		{ "Z2MUOFF", "zone2.mute", false },
		{ "MSDOLBY DIGITAL", "main.surround", "DOLBY DIGITAL" },
		{ "MSQUICK2", "main.quick", 2 },
		{ "Z2QUICK1", "zone2.quick", 1 },
		{ "CVFL 505", "channels.main.FL", 0.5 },
		{ "CVSW 00", "channels.main.SW", "off" },
		{ "Z2CVFL 50", "channels.zone2.FL", 0 },
		{ "PSBAS 52", "settings.BAS", 2 },
		{ "PSTONE CTRL ON", "settings.TONE CTRL", "ON" },
		{ "PSMULTEQ:AUDYSSEY", "settings.MULTEQ", "AUDYSSEY" },
		{ "VSMONI1", "settings.VSMONI", "1" },
		{ "SLP060", "settings.SLP", 60 },
		{ "Z2SLP030", "settings.Z2SLP", 30 },
		{ "Z2STBY2H", "settings.Z2STBY", "2H" },
		{ "STBY30M", "settings.STBY", "30M" },
		{ "TFAN010570", "tuner.freq", 10570 },
		{ "TFAN101000", "tuner.freq", 1010 },
		{ "TPAN05", "tuner.preset", 5 },
		{ "TMANFM", "tuner.band", "FM" },
	}
	for _, row in ipairs(rows) do
		it("stores " .. row[1] .. " at " .. row[2], function()
			local changed, path = apply(s, row[1])
			assert.is_true(changed)
			assert.are.equal(row[2], path)
			assert.are.same(row[3], s:get(row[2]))
		end)
	end

	it("sets the tuner band from one frequency event and reports a band-only change", function()
		apply(s, "TFAN010570")
		assert.are.equal("FM", s:get("tuner.band"))
		local changed, path = apply(s, "TFAN101000")
		assert.is_true(changed)
		assert.are.equal("tuner.freq", path)
		assert.are.equal("AM", s:get("tuner.band"))
		assert.are.equal(1010, s:get("tuner.freq"))
		changed = apply(s, "TFAN101000")
		assert.is_false(changed)
	end)

	it("keeps the contract's nested layout", function()
		apply(s, "MV455")
		apply(s, "Z2GAME")
		apply(s, "CVFL 50")
		apply(s, "PSBAS 50")
		assert.are.equal(45.5, s.main.volume)
		assert.are.equal("GAME", s.zone2.input)
		assert.are.equal(0, s.channels.main.FL)
		assert.are.equal(0, s.settings.BAS)
		assert.are.same({}, s.tuner)
		assert.are.same({}, s.unit)
	end)

	it("keeps zone 2 and main settings apart", function()
		apply(s, "SLP030")
		apply(s, "Z2SLP060")
		assert.are.equal(30, s:get("settings.SLP"))
		assert.are.equal(60, s:get("settings.Z2SLP"))
	end)

	describe("repeated equal values", function()
		for _, line in ipairs({ "PWON", "MV455", "MUON", "SIGAME", "CVFL 50", "PSBAS 50", "TFAN105000", "Z2SLP030" }) do
			it("are not changes: " .. line, function()
				assert.is_true((apply(s, line)))
				local changed, path = apply(s, line)
				assert.is_false(changed)
				assert.is_string(path)
			end)
		end

		it("a different value after an equal one is a change again", function()
			apply(s, "MV45")
			assert.is_false((apply(s, "MV45")))
			assert.is_true((apply(s, "MV455")))
			assert.is_true((apply(s, "MV45")))
		end)

		it("half a dB is a different volume", function()
			apply(s, "MV45")
			local changed = apply(s, "MV455")
			assert.is_true(changed)
			assert.are.equal(45.5, s:get("main.volume"))
		end)
	end)

	describe("the double surround report", function()
		it("old mode then new mode: only the new one is a change", function()
			apply(s, "MSSTEREO")
			local c1 = apply(s, "MSSTEREO") -- the old mode again
			local c2, path = apply(s, "MSDOLBY DIGITAL") -- the new mode
			assert.is_false(c1)
			assert.is_true(c2)
			assert.are.equal("main.surround", path)
			assert.are.equal("DOLBY DIGITAL", s:get("main.surround"))
		end)

		it("records every report", function()
			apply(s, "MSSTEREO")
			apply(s, "MSSTEREO")
			apply(s, "MSDOLBY DIGITAL")
			assert.are.equal(3, s:get("main.surround_reports"))
		end)

		it("setting the same mode again is no change", function()
			apply(s, "MSDIRECT")
			assert.is_false((apply(s, "MSDIRECT")))
			assert.is_false((apply(s, "MSDIRECT")))
		end)

		it("a full input change burst ends on the new mode", function()
			apply(s, "MSSTEREO")
			local changes = 0
			for _, l in ipairs({ "SIGAME", "CVFL 52", "MSSTEREO", "MSDOLBY DIGITAL" }) do
				if apply(s, l) then
					changes = changes + 1
				end
			end
			assert.are.equal(3, changes) -- input, channel, new mode
			assert.are.equal("DOLBY DIGITAL", s:get("main.surround"))
		end)
	end)

	describe("events that never touch state", function()
		for _, line in ipairs({ "SSINFO 1", "VIHDMI1", "MNMEN ON", "MNMEN OFF", "CVEND", "garbage", "" }) do
			it("'" .. line .. "' changes nothing", function()
				local before = s:snapshot()
				local changed, path = apply(s, line)
				assert.is_false(changed)
				assert.is_nil(path)
				assert.are.same(before, s:snapshot())
			end)
		end

		it("an unknown event never errors", function()
			assert.is_false((s:apply({ kind = "nonsense" })))
			assert.is_false((s:apply({ kind = "volume", zone = "zone9", value = 1 })))
		end)
	end)

	describe("get and snapshot", function()
		it("get returns nil for unknown paths", function()
			assert.is_nil(s:get("main.volume"))
			assert.is_nil(s:get("nope.x"))
			assert.is_nil(s:get("apply"))
			assert.is_nil(s:get("main.volume.x"))
			assert.is_nil(s:get(""))
		end)

		it("get returns whole subtables", function()
			apply(s, "CVFL 50")
			apply(s, "CVFR 51")
			assert.are.same({ FL = 0, FR = 1 }, s:get("channels.main"))
		end)

		it("snapshot is a deep copy", function()
			apply(s, "CVFL 50")
			apply(s, "MV45")
			local snap = s:snapshot()
			assert.are.same({ FL = 0 }, snap.channels.main)
			snap.channels.main.FL = 99
			snap.main.volume = 1
			assert.are.equal(0, s:get("channels.main.FL"))
			assert.are.equal(45, s:get("main.volume"))
			apply(s, "MV50")
			assert.are.equal(1, snap.main.volume)
		end)

		it("snapshot of a new state has every section", function()
			local snap = state.new():snapshot()
			for _, k in ipairs({ "unit", "main", "zone2", "settings", "channels", "tuner" }) do
				assert.are.same({}, snap[k])
			end
		end)
	end)
end)
