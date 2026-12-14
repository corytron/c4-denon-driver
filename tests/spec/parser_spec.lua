-- RealAVR: parser spec. Copyright 2026 Cory Fair. Apache-2.0.
-- Table-driven from docs/session-design.md section 3.

local parser = require("dn.parser")

local function check(line, want)
	local e = parser.parse(line)
	assert.are.equal(line, e.raw)
	for k, v in pairs(want) do
		assert.are.same(v, e[k], line .. " field " .. k)
	end
	if want.zone == nil then
		assert.is_nil(e.zone, line .. " zone")
	end
end

describe("dn.parser.parse", function()
	-- { line, expected fields }; a missing zone means nil
	local rows = {
		{ "PWON", { kind = "power", key = "unit", value = "on" } },
		{ "PWSTANDBY", { kind = "power", key = "unit", value = "standby" } },
		{ "ZMON", { kind = "power", zone = "main", value = "on" } },
		{ "ZMOFF", { kind = "power", zone = "main", value = "off" } },
		{ "Z2ON", { kind = "power", zone = "zone2", value = "on" } },
		{ "Z2OFF", { kind = "power", zone = "zone2", value = "off" } },
		{ "SIGAME", { kind = "input", zone = "main", value = "GAME" } },
		{ "SINET", { kind = "input", zone = "main", value = "NET" } },
		{ "SISAT/CBL", { kind = "input", zone = "main", value = "SAT/CBL" } },
		{ "Z2GAME", { kind = "input", zone = "zone2", value = "GAME" } },
		{ "Z2SOURCE", { kind = "input", zone = "zone2", value = "SOURCE" } },
		{ "Z2NET", { kind = "input", zone = "zone2", value = "NET" } },
		{ "Z2SAT/CBL", { kind = "input", zone = "zone2", value = "SAT/CBL" } },
		{ "MV45", { kind = "volume", zone = "main", value = 45 } },
		{ "MV455", { kind = "volume", zone = "main", value = 45.5 } },
		{ "MV805", { kind = "volume", zone = "main", value = 80.5 } },
		{ "MV00", { kind = "volume", zone = "main", value = 0 } },
		{ "MV98", { kind = "volume", zone = "main", value = 98 } },
		{ "MVMAX 98", { kind = "volume_max", zone = "main", value = 98 } },
		{ "MVMAX 755", { kind = "volume_max", zone = "main", value = 75.5 } },
		{ "Z245", { kind = "volume", zone = "zone2", value = 45 } },
		{ "Z2455", { kind = "volume", zone = "zone2", value = 45.5 } },
		{ "Z200", { kind = "volume", zone = "zone2", value = 0 } },
		{ "MUON", { kind = "mute", zone = "main", value = true } },
		{ "MUOFF", { kind = "mute", zone = "main", value = false } },
		{ "Z2MUON", { kind = "mute", zone = "zone2", value = true } },
		{ "Z2MUOFF", { kind = "mute", zone = "zone2", value = false } },
		{ "MSDOLBY DIGITAL", { kind = "surround", zone = "main", value = "DOLBY DIGITAL" } },
		{ "MSDTS:X", { kind = "surround", zone = "main", value = "DTS:X" } },
		{ "MSMCH STEREO", { kind = "surround", zone = "main", value = "MCH STEREO" } },
		{ "MSQUICK2", { kind = "quick", zone = "main", value = 2 } },
		{ "MSQUICK0", { kind = "quick", zone = "main", value = 0 } },
		{ "Z2QUICK1", { kind = "quick", zone = "zone2", value = 1 } },
		{ "CVFL 50", { kind = "channel", key = "FL", value = 0 } },
		{ "CVFL 505", { kind = "channel", key = "FL", value = 0.5 } },
		{ "CVC 44", { kind = "channel", key = "C", value = -6 } },
		{ "CVSL 62", { kind = "channel", key = "SL", value = 12 } },
		{ "CVSW 00", { kind = "channel", key = "SW", value = "off" } },
		{ "CVEND", { kind = "channel_end" } },
		{ "Z2CVFL 50", { kind = "channel", zone = "zone2", key = "FL", value = 0 } },
		{ "Z2CVFR 475", { kind = "channel", zone = "zone2", key = "FR", value = -2.5 } },
		{ "PSBAS 50", { kind = "setting", key = "BAS", value = 0 } },
		{ "PSBAS 44", { kind = "setting", key = "BAS", value = -6 } },
		{ "PSTRE 52", { kind = "setting", key = "TRE", value = 2 } },
		{ "PSSWL 50", { kind = "setting", key = "SWL", value = 0 } },
		{ "PSSWL 00", { kind = "setting", key = "SWL", value = "off" } },
		{ "PSCLV 525", { kind = "setting", key = "CLV", value = 2.5 } },
		{ "PSCLV 38", { kind = "setting", key = "CLV", value = -12 } },
		{ "PSDIC 03", { kind = "setting", key = "DIC", value = 3 } },
		{ "PSLFE 05", { kind = "setting", key = "LFE", value = 5 } },
		{ "PSDELAY 120", { kind = "setting", key = "DELAY", value = 120 } },
		{ "PSDEL 030", { kind = "setting", key = "DEL", value = 30 } },
		{ "PSREFLEV 5", { kind = "setting", key = "REFLEV", value = 5 } },
		{ "PSTONE CTRL ON", { kind = "setting", key = "TONE CTRL", value = "ON" } },
		{ "PSDYNEQ OFF", { kind = "setting", key = "DYNEQ", value = "OFF" } },
		{ "PSMULTEQ:AUDYSSEY", { kind = "setting", key = "MULTEQ", value = "AUDYSSEY" } },
		{ "PSMULTEQ:BYP.LR", { kind = "setting", key = "MULTEQ", value = "BYP.LR" } },
		{ "PSDYNVOL MED", { kind = "setting", key = "DYNVOL", value = "MED" } },
		{ "PSLOM ON", { kind = "setting", key = "LOM", value = "ON" } },
		{ "PSCINEMA EQ.ON", { kind = "setting", key = "CINEMA EQ", value = "ON" } },
		{ "PSDRC AUTO", { kind = "setting", key = "DRC", value = "AUTO" } },
		{ "PSRSTR LOW", { kind = "setting", key = "RSTR", value = "LOW" } },
		{ "PSNEURAL ON", { kind = "setting", key = "NEURAL", value = "ON" } },
		{ "PSGEQ ON", { kind = "setting", key = "GEQ", value = "ON" } },
		{ "PSHEQ OFF", { kind = "setting", key = "HEQ", value = "OFF" } },
		{ "PSRSZ M", { kind = "setting", key = "RSZ", value = "M" } },
		{ "PSSPV ON", { kind = "setting", key = "SPV", value = "ON" } },
		{ "PSCES ON", { kind = "setting", key = "CES", value = "ON" } },
		{ "PSFRONT SPA", { kind = "setting", key = "FRONT", value = "SPA" } },
		{ "PSSWR ON", { kind = "setting", key = "SWR", value = "ON" } },
		{ "SVGAME", { kind = "setting", key = "SV", value = "GAME" } },
		{ "SDHDMI", { kind = "setting", key = "SD", value = "HDMI" } },
		{ "SDDIGITAL", { kind = "setting", key = "SD", value = "DIGITAL" } },
		{ "SD7.1IN", { kind = "setting", key = "SD", value = "7.1IN" } },
		{ "DCAUTO", { kind = "setting", key = "DC", value = "AUTO" } },
		{ "VSMONI1", { kind = "setting", key = "VSMONI", value = "1" } },
		{ "VSAUDIO AMP", { kind = "setting", key = "VSAUDIO", value = "AMP" } },
		{ "VSVPMGAME", { kind = "setting", key = "VSVPM", value = "GAME" } },
		{ "VSASPFUL", { kind = "setting", key = "VSASP", value = "FUL" } },
		{ "VSSC4K", { kind = "setting", key = "VSSC", value = "4K" } },
		{ "PVMOV", { kind = "setting", key = "PV", value = "MOV" } },
		{ "DIM BRI", { kind = "setting", key = "DIM", value = "BRI" } },
		{ "ECOAUTO", { kind = "setting", key = "ECO", value = "AUTO" } },
		{ "STBY30M", { kind = "setting", key = "STBY", value = "30M" } },
		{ "STBYOFF", { kind = "setting", key = "STBY", value = "OFF" } },
		{ "SLPOFF", { kind = "setting", key = "SLP", value = "OFF" } },
		{ "SLP060", { kind = "setting", key = "SLP", value = 60 } },
		{ "Z2SLP030", { kind = "setting", zone = "zone2", key = "SLP", value = 30 } },
		{ "Z2SLPOFF", { kind = "setting", zone = "zone2", key = "SLP", value = "OFF" } },
		{ "Z2STBY2H", { kind = "setting", zone = "zone2", key = "STBY", value = "2H" } },
		{ "MNZST ON", { kind = "setting", key = "MNZST", value = "ON" } },
		{ "BTTX ON", { kind = "setting", key = "BTTX", value = "ON" } },
		{ "TFAN010570", { kind = "tuner", key = "freq", band = "FM", value = 10570 } },
		{ "TFAN008750", { kind = "tuner", key = "freq", band = "FM", value = 8750 } },
		{ "TFAN010790", { kind = "tuner", key = "freq", band = "FM", value = 10790 } },
		{ "TFAN101000", { kind = "tuner", key = "freq", band = "AM", value = 1010 } },
		{ "TFAN053000", { kind = "tuner", key = "freq", band = "AM", value = 530 } },
		{ "TPAN05", { kind = "tuner", key = "preset", value = 5 } },
		{ "TPANOFF", { kind = "tuner", key = "preset", value = "off" } },
		{ "TMANFM", { kind = "tuner", key = "band", value = "FM" } },
		{ "TMANAM", { kind = "tuner", key = "band", value = "AM" } },
		{ "TMANAUTO", { kind = "tuner", key = "mode", value = "AUTO" } },
		{ "MNMEN ON", { kind = "menu", value = true } },
		{ "MNMEN OFF", { kind = "menu", value = false } },
		-- stage 3b (#21): VIALL2? identity lines
		{ "VIALL2AVR-X2600H", { kind = "info", key = "model", value = "AVR-X2600H" } },
		{ "VIALL2S/N.DNTEST0000001", { kind = "info", key = "serial", value = "DNTEST0000001" } },
		{ "VIALL2MAIN:1000-0000-0000-0000", { kind = "info", key = "fw_MAIN", value = "1000-0000-0000-0000" } },
		{ "VIALL2MAINFBL:00.51", { kind = "info", key = "fw_MAINFBL", value = "00.51" } },
		{ "VIALL2", { kind = "other" } },
		{ "VIALL2S/N.", { kind = "other" } },
		{ "VIALL2A-B:1", { kind = "other" } },
		{ "VIPOS", { kind = "other" } },
	}

	for _, row in ipairs(rows) do
		it("parses " .. row[1], function()
			check(row[1], row[2])
		end)
	end

	local others = {
		-- FU10: PV and SD lines that are not a mode never become Picture Mode or Audio Input Mode
		{ "PVCN 050", "PV" },
		{ "PVBR 050", "PV" },
		{ "PVENH 06", "PV" },
		{ "PVDNR OFF", "PV" },
		{ "PV", "PV" },
		{ "SDARC", "SD" },
		{ "SDEARC", "SD" },
		{ "SD", "SD" },
		{ "SSINFO 1 2 3", "SS" },
		{ "SSVCTZMALIM 98", "SS" },
		{ "VIHDMI1", "VI" },
		{ "OPTPSTONE", "OP" },
		{ "NSE0Hello", "NS" },
		{ "R1234", "R1" },
		{ "XYZ", "XY" },
		{ "", "" },
		{ "P", "P" },
		{ "MV", "MV" },
		{ "MVUP", "MV" },
		{ "MV1", "MV" },
		{ "MV1234", "MV" },
		{ "MU?", "MU" },
		{ "PW?", "PW" },
		{ "PWXYZ", "PW" },
		{ "CVFL", "CV" },
		{ "CVFL ON", "CV" },
		{ "PSBAS", "PS" },
		{ "PSBAS UP", "PS" },
		{ "PSUNKNOWN 1", "PS" },
		{ "Z2PSBAS 50", "Z2" },
		{ "Z2UP", "Z2" },
		{ "Z2", "Z2" },
		{ "TFAN12", "TF" },
		{ "TFANNAME", "TF" },
		{ "MNCUP", "MN" },
		{ "MSQUICK1 MEMORY", "MS" },
		{ "Z3ON", "Z3" },
		{ "ECO", "EC" },
		{ "SLPABC", "SL" },
	}
	for _, row in ipairs(others) do
		it("turns '" .. row[1] .. "' into kind other", function()
			local e = parser.parse(row[1])
			assert.are.equal("other", e.kind)
			assert.are.equal(row[2], e.key)
			assert.are.equal(row[1], e.raw)
		end)
	end

	it("never raises on non-string input", function()
		assert.are.equal("other", parser.parse(nil).kind)
		assert.are.equal("other", parser.parse(42).kind)
		assert.are.equal("other", parser.parse({}).kind)
	end)

	it("fuzz: a few hundred random printable strings never throw", function()
		math.randomseed(20261208)
		local prefixes = { "", "MV", "Z2", "CV", "PS", "MS", "TF", "VS", "SL", "ST", "MN", "Z2CV", "PWON" }
		for _ = 1, 600 do
			local n = math.random(0, 40)
			local t = {}
			for i = 1, n do
				t[i] = string.char(math.random(32, 126))
			end
			local line = prefixes[math.random(#prefixes)] .. table.concat(t)
			local ok, e = pcall(parser.parse, line)
			assert.is_true(ok, line)
			assert.is_table(e)
			assert.is_string(e.kind)
			assert.are.equal(line, e.raw)
		end
	end)
end)

describe("dn.parser feed", function()
	local clock, p
	before_each(function()
		clock = { t = 1000 }
		p = parser.new({
			now = function()
				return clock.t
			end,
		})
	end)

	it("returns one complete line without the CR", function()
		assert.are.same({ "PWON" }, p:feed("PWON\r"))
	end)

	it("returns several lines in one chunk", function()
		assert.are.same({ "PWON", "MV45", "MUOFF" }, p:feed("PWON\rMV45\rMUOFF\r"))
	end)

	it("holds a partial line until its CR arrives", function()
		assert.are.same({}, p:feed("MV4"))
		assert.are.same({ "MV455" }, p:feed("55\r"))
	end)

	it("splits a line mid-way and keeps the rest of the next chunk", function()
		assert.are.same({ "PWON" }, p:feed("PWON\rMV"))
		clock.t = clock.t + 500
		assert.are.same({ "MV45", "SIGAME" }, p:feed("45\rSIGAME\r"))
	end)

	it("handles one byte at a time", function()
		local got = {}
		for c in ("PWON\rMV455\r"):gmatch(".") do
			for _, l in ipairs(p:feed(c)) do
				got[#got + 1] = l
			end
		end
		assert.are.same({ "PWON", "MV455" }, got)
	end)

	it("skips empty lines and stray LF", function()
		assert.are.same({ "PWON", "ZMON" }, p:feed("\r\rPWON\r\n\rZMON\r\r"))
		assert.are.equal(0, p:dropped())
	end)

	it("accepts a line of exactly 135 bytes", function()
		local line = string.rep("X", 135)
		assert.are.same({ line }, p:feed(line .. "\r"))
		assert.are.equal(0, p:dropped())
	end)

	it("drops an over-long line that arrives whole and keeps the next one", function()
		local got = p:feed(string.rep("X", 136) .. "\rPWON\r")
		assert.are.same({ "PWON" }, got)
		assert.are.equal(1, p:dropped())
	end)

	it("drops an over-long line that arrives in pieces, counting it once", function()
		assert.are.same({}, p:feed(string.rep("X", 100)))
		assert.are.same({}, p:feed(string.rep("X", 100)))
		assert.are.equal(1, p:dropped())
		assert.are.same({}, p:feed(string.rep("X", 100)))
		assert.are.same({ "PWON" }, p:feed("tail\rPWON\r"))
		assert.are.equal(1, p:dropped())
	end)

	it("drops a stale partial line at the next feed", function()
		assert.are.same({}, p:feed("PWO"))
		clock.t = clock.t + 2001
		assert.are.same({ "MV45" }, p:feed("MV45\r"))
		assert.are.equal(1, p:dropped())
	end)

	it("keeps a partial line that is exactly 2 s old", function()
		p:feed("PWO")
		clock.t = clock.t + 2000
		assert.are.same({ "PWON" }, p:feed("N\r"))
		assert.are.equal(0, p:dropped())
	end)

	it("measures the age from the first byte of the partial, not the last chunk", function()
		p:feed("P")
		clock.t = clock.t + 1500
		p:feed("W")
		clock.t = clock.t + 1500
		assert.are.same({ "ON" }, p:feed("ON\r"))
		assert.are.equal(1, p:dropped())
	end)

	it("starts a new age after a complete line", function()
		p:feed("PWON\rMV")
		clock.t = clock.t + 1900
		assert.are.same({ "MV45" }, p:feed("45\r"))
		assert.are.equal(0, p:dropped())
	end)

	it("feeding an empty chunk is harmless", function()
		assert.are.same({}, p:feed(""))
		assert.are.equal(0, p:dropped())
	end)
end)
