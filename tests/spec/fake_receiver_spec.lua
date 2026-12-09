-- RealAVR: specs for the fake AVR-X2600H. Copyright 2026 Cory Fair.
-- Apache-2.0. Written for this project.

local fake_c4 = require("helpers.fake_c4")
local fake_receiver = require("helpers.fake_receiver")

-- A receiver on a virtual clock with a hand-made peer that collects lines.
local function rig(opts, not_open)
	local clock = fake_c4.new_clock()
	local rcv = fake_receiver.new(clock, opts)
	local r = { clock = clock, rcv = rcv, out = {}, chunks = {}, offline_count = 0 }
	rcv:set_peer({
		online = function() end,
		offline = function()
			r.offline_count = r.offline_count + 1
		end,
		data = function(chunk)
			r.chunks[#r.chunks + 1] = chunk
			for line in chunk:gmatch("([^\r]*)\r") do
				r.out[#r.out + 1] = line
			end
		end,
	})
	if not not_open then
		rcv:open()
	end
	function r.send(cmd)
		rcv:receive(cmd .. "\r")
	end
	-- send, let the clock run, return what came back
	function r.ask(cmd, ms)
		r.out = {}
		r.send(cmd)
		clock:advance(ms or 100)
		local got = r.out
		r.out = {}
		return got
	end
	function r.wait(ms)
		r.out = {}
		clock:advance(ms)
		local got = r.out
		r.out = {}
		return got
	end
	return r
end

local function last_rx(r)
	local log = r.rcv:log()
	for i = #log, 1, -1 do
		if log[i].dir == "rx" then
			return log[i]
		end
	end
end

describe("fake_receiver queries", function()
	local r

	before_each(function()
		r = rig()
	end)

	local cases = {
		{ "PW?", { "PWON" } },
		{ "ZM?", { "ZMON" } },
		{ "Z2?", { "Z2OFF", "Z2SOURCE", "Z240", "Z2MUOFF" } },
		{ "Z2MU?", { "Z2MUOFF" } },
		{ "SI?", { "SISAT/CBL" } },
		{ "MV?", { "MV40", "MVMAX 98" } },
		{ "MU?", { "MUOFF" } },
		{ "MS?", { "MSSTEREO" } },
		{ "MSQUICK ?", { "MSQUICK0" } },
		{ "Z2QUICK ?", { "Z2QUICK0" } },
		{ "CV?", { "CVFL 50", "CVFR 50", "CVC 50", "CVSW 50", "CVSL 50", "CVSR 50",
			"CVFHL 50", "CVFHR 50", "CVEND" } },
		{ "Z2CV?", { "Z2CVFL 50", "Z2CVFR 50" } },
		{ "TFAN?", { "TFAN087500" } },
		{ "TPAN?", { "TPANOFF" } },
		{ "TMAN?", { "TMANFM", "TMANAUTO" } },
		{ "PSBAS ?", { "PSBAS 50" } },
		{ "PSTRE ?", { "PSTRE 50" } },
		{ "PSSWL ?", { "PSSWL 50" } },
		{ "PSCLV ?", { "PSCLV 50" } },
		{ "PSLFE ?", { "PSLFE 00" } },
		{ "PSDIC ?", { "PSDIC 03" } },
		{ "PSDELAY ?", { "PSDELAY 000" } },
		{ "PSDEL ?", { "PSDEL 000" } },
		{ "PSREFLEV ?", { "PSREFLEV 0" } },
		{ "PSTONE CTRL ?", { "PSTONE CTRL OFF" } },
		{ "PSDYNEQ ?", { "PSDYNEQ OFF" } },
		{ "PSMULTEQ: ?", { "PSMULTEQ:AUDYSSEY" } },
		{ "PSDYNVOL ?", { "PSDYNVOL OFF" } },
		{ "PSLOM ?", { "PSLOM OFF" } },
		{ "PSCINEMA EQ. ?", { "PSCINEMA EQ.OFF" } },
		{ "PSDRC ?", { "PSDRC OFF" } },
		{ "PSRSTR ?", { "PSRSTR OFF" } },
		{ "PSNEURAL ?", { "PSNEURAL OFF" } },
		{ "PSGEQ ?", { "PSGEQ OFF" } },
		{ "PSHEQ ?", { "PSHEQ OFF" } },
		{ "PSRSZ ?", { "PSRSZ M" } },
		{ "PSSPV ?", { "PSSPV OFF" } },
		{ "PSCES ?", { "PSCES OFF" } },
		{ "PSFRONT?", { "PSFRONT SPA" } },
		{ "PSSWR ?", { "PSSWR ON" } },
		{ "SV?", { "SVSOURCE" } },
		{ "SD?", { "SDAUTO" } },
		{ "DC?", { "DCAUTO" } },
		{ "VSMONI ?", { "VSMONIAUTO" } },
		{ "VSAUDIO ?", { "VSAUDIO AMP" } },
		{ "VSVPM ?", { "VSVPMAUTO" } },
		{ "VSASP ?", { "VSASPNRM" } },
		{ "VSSC ?", { "VSSCAUTO" } },
		{ "PV?", { "PVOFF" } },
		{ "DIM ?", { "DIM BRI" } },
		{ "ECO?", { "ECOOFF" } },
		{ "STBY?", { "STBYOFF" } },
		{ "SLP?", { "SLPOFF" } },
		{ "Z2SLP?", { "Z2SLPOFF" } },
		{ "Z2STBY?", { "Z2STBYOFF" } },
		{ "MNZST?", { "MNZST OFF" } },
		{ "BTTX ?", { "BTTX OFF" } },
		{ "MNMEN?", { "MNMEN OFF" } },
	}
	for _, case in ipairs(cases) do
		it("answers " .. case[1] .. " in the documented format", function()
			assert.are.same(case[2], r.ask(case[1]))
		end)
	end

	it("answers a query with a space before the question mark the same way", function()
		assert.are.same({ "PWON" }, r.ask("PW ?"))
		assert.are.same({ "MV40", "MVMAX 98" }, r.ask("MV ?"))
	end)

	it("lists only the configured speakers in CV? then CVEND", function()
		r = rig({ speakers = { "FL", "FR", "SW" } })
		assert.are.same({ "CVFL 50", "CVFR 50", "CVSW 50", "CVEND" }, r.ask("CV?"))
	end)

	it("answers every line of a multi-line answer, in order, at the same time", function()
		r.rcv:receive("Z2?\r")
		r.clock:advance(29)
		assert.are.same({}, r.out)
		r.clock:advance(1)
		assert.are.equal(4, #r.out)
	end)

	it("formats half steps with three digits and the volume limit as MVMAX", function()
		r = rig({ volume = 45.5, max_volume = 75.5 })
		assert.are.same({ "MV455", "MVMAX 755" }, r.ask("MV?"))
	end)

	it("never answers a line it does not know, and says so in the log", function()
		assert.are.same({}, r.ask("XXFOO"))
		assert.are.equal("unknown or invalid", last_rx(r).ignored)
		assert.are.same({}, r.ask("ZZ?"))
	end)

	it("skips empty lines and joins a command cut over several chunks", function()
		r.rcv:receive("\r\rP")
		r.rcv:receive("W")
		r.rcv:receive("?\rZM?")
		r.rcv:receive("\r")
		r.clock:advance(100)
		assert.are.same({ "PWON", "ZMON" }, r.out)
	end)
end)

describe("fake_receiver sets and echoes", function()
	local r

	before_each(function()
		r = rig()
	end)

	-- { set, query, echo }: the set is echoed and the query then agrees
	local settings = {
		{ "PSBAS 52", "PSBAS ?" },
		{ "PSBAS 525", "PSBAS ?" },
		{ "PSTRE 47", "PSTRE ?" },
		{ "PSSWL 55", "PSSWL ?" },
		{ "PSSWL 00", "PSSWL ?" },
		{ "PSCLV 505", "PSCLV ?" },
		{ "PSLFE 05", "PSLFE ?" },
		{ "PSDIC 04", "PSDIC ?" },
		{ "PSDELAY 120", "PSDELAY ?" },
		{ "PSDEL 030", "PSDEL ?" },
		{ "PSREFLEV 5", "PSREFLEV ?" },
		{ "PSTONE CTRL ON", "PSTONE CTRL ?" },
		{ "PSDYNEQ ON", "PSDYNEQ ?" },
		{ "PSMULTEQ:FLAT", "PSMULTEQ: ?" },
		{ "PSMULTEQ:BYP.LR", "PSMULTEQ: ?" },
		{ "PSDYNVOL MED", "PSDYNVOL ?" },
		{ "PSLOM ON", "PSLOM ?" },
		{ "PSCINEMA EQ.ON", "PSCINEMA EQ. ?" },
		{ "PSDRC AUTO", "PSDRC ?" },
		{ "PSRSTR LOW", "PSRSTR ?" },
		{ "PSNEURAL ON", "PSNEURAL ?" },
		{ "PSGEQ ON", "PSGEQ ?" },
		{ "PSHEQ ON", "PSHEQ ?" },
		{ "PSRSZ L", "PSRSZ ?" },
		{ "PSSPV ON", "PSSPV ?" },
		{ "PSCES ON", "PSCES ?" },
		{ "PSFRONT A+B", "PSFRONT?" },
		{ "PSSWR OFF", "PSSWR ?" },
		{ "SVGAME", "SV?" },
		{ "SVON", "SV?" },
		{ "SDHDMI", "SD?" },
		{ "SDNO", "SD?" },
		{ "DCPCM", "DC?" },
		{ "VSMONI1", "VSMONI ?" },
		{ "VSAUDIO TV", "VSAUDIO ?" },
		{ "VSVPMGAME", "VSVPM ?" },
		{ "VSASPFUL", "VSASP ?" },
		{ "VSSC4K", "VSSC ?" },
		{ "VSSC10P24", "VSSC ?" },
		{ "PVMOV", "PV?" },
		{ "DIM DAR", "DIM ?" },
		{ "ECOAUTO", "ECO?" },
		{ "STBY30M", "STBY?" },
		{ "SLP060", "SLP?" },
		{ "SLPOFF", "SLP?" },
		{ "Z2SLP030", "Z2SLP?" },
		{ "Z2STBY2H", "Z2STBY?" },
		{ "MNZST ON", "MNZST?" },
		{ "BTTX SP", "BTTX ?" },
		{ "MNMEN ON", "MNMEN?" },
	}
	for _, case in ipairs(settings) do
		it("echoes " .. case[1] .. " and then reports it", function()
			assert.are.same({ case[1] }, r.ask(case[1]))
			assert.are.same({ case[1] }, r.ask(case[2]))
		end)
	end

	it("does not confuse PSDEL with PSDELAY", function()
		assert.are.same({ "PSDELAY 120" }, r.ask("PSDELAY 120"))
		assert.are.same({ "PSDEL 030" }, r.ask("PSDEL 030"))
		assert.are.same({ "PSDELAY 120" }, r.ask("PSDELAY ?"))
		assert.are.same({ "PSDEL 030" }, r.ask("PSDEL ?"))
	end)

	local invalid = {
		"PSBAS 43", "PSBAS 57", "PSBAS 5", "PSBAS ABC", "PSSWL 20", "PSLFE 11", "PSDIC 07",
		"PSDELAY 501", "PSDEL 301", "PSREFLEV 7", "PSTONE CTRL MAYBE", "PSRSZ XL",
		"PSDRC HIGH", "PSFRONT SPC", "SVNOPE", "SDARC", "VSSC1080", "PVCN 50", "DIM XXX",
		"STBY45M", "SLP121", "SLP000", "SLP12", "Z2STBY30M", "BTTX MAYBE", "MNMEN MAYBE",
	}
	for _, line in ipairs(invalid) do
		it("ignores the invalid set " .. line .. " with no answer and no change", function()
			local before = r.rcv.state.settings
			local snapshot = {}
			for k, v in pairs(before) do
				snapshot[k] = v
			end
			assert.are.same({}, r.ask(line))
			assert.are.same(snapshot, r.rcv.state.settings)
			assert.is_truthy(last_rx(r).ignored)
		end)
	end

	it("moves numeric settings with UP and DOWN and stops at the ends", function()
		assert.are.same({ "PSBAS 505" }, r.ask("PSBAS UP"))
		assert.are.same({ "PSBAS 50" }, r.ask("PSBAS DOWN"))
		r.rcv.state.settings.BAS = 56
		assert.are.same({ "PSBAS 56" }, r.ask("PSBAS UP"))
		assert.are.same({ "PSDIC 04" }, r.ask("PSDIC UP"))
	end)

	it("echoes a set even when the value does not change", function()
		assert.are.same({ "PSBAS 50" }, r.ask("PSBAS 50"))
	end)

	it("applies the state given in opts.settings", function()
		r = rig({ settings = { SD = "ARC", DIM = "DAR" } })
		assert.are.same({ "SDARC" }, r.ask("SD?"))
		assert.are.same({ "DIM DAR" }, r.ask("DIM ?"))
	end)

	it("ignores Zone 2 settings when Zone 2 is not available", function()
		r = rig({ zone2_available = false })
		assert.are.same({}, r.ask("Z2SLP030"))
		assert.are.same({}, r.ask("Z2STBY?"))
	end)
end)

describe("fake_receiver volume, mute and Zone 2", function()
	local r

	before_each(function()
		r = rig()
	end)

	it("echoes whole and half volume steps", function()
		assert.are.same({ "MV45" }, r.ask("MV45"))
		assert.are.same({ "MV455" }, r.ask("MV455"))
		assert.are.equal(45.5, r.rcv.state.main.volume)
		assert.are.same({ "MV00" }, r.ask("MV00"))
		assert.are.same({ "MV98" }, r.ask("MV98"))
	end)

	it("steps with MVUP and MVDOWN by half a dB", function()
		assert.are.same({ "MV405" }, r.ask("MVUP"))
		assert.are.same({ "MV40" }, r.ask("MVDOWN"))
	end)

	it("clamps the volume to the limit and echoes the value it kept", function()
		r = rig({ max_volume = 60 })
		assert.are.same({ "MV60" }, r.ask("MV75"))
		assert.are.same({ "MV60" }, r.ask("MVUP"))
	end)

	it("ignores a volume it cannot read and a set of MVMAX", function()
		assert.are.same({}, r.ask("MV4"))
		assert.are.same({}, r.ask("MV456"))
		assert.are.same({}, r.ask("MVMAX 50"))
		assert.are.equal(40, r.rcv.state.main.volume)
	end)

	it("changes the limit with set_max_volume without pushing it", function()
		r.rcv:set_max_volume(70)
		assert.are.same({}, r.wait(1000))
		assert.are.same({ "MV40", "MVMAX 70" }, r.ask("MV?"))
	end)

	it("sets and reports mute for both zones", function()
		assert.are.same({ "MUON" }, r.ask("MUON"))
		assert.are.same({ "MUON" }, r.ask("MU?"))
		assert.are.same({ "MUOFF" }, r.ask("MUOFF"))
		assert.are.same({ "Z2MUON" }, r.ask("Z2MUON"))
		assert.are.same({ "Z2MUON" }, r.ask("Z2MU?"))
	end)

	it("runs Zone 2 power, input, volume and channel levels", function()
		assert.are.same({ "Z2ON" }, r.ask("Z2ON"))
		assert.are.same({ "Z2GAME" }, r.ask("Z2GAME"))
		assert.are.same({ "Z2SOURCE" }, r.ask("Z2SOURCE"))
		assert.are.same({ "Z245" }, r.ask("Z245"))
		assert.are.same({ "Z2455" }, r.ask("Z2455"))
		assert.are.same({ "Z246" }, r.ask("Z2UP"))
		assert.are.same({ "Z2CVFL 52" }, r.ask("Z2CVFL 52"))
		assert.are.same({ "Z2CVFL 52", "Z2CVFR 50" }, r.ask("Z2CV?"))
		assert.are.same({ "Z2ON", "Z2SOURCE", "Z246", "Z2MUOFF" }, r.ask("Z2?"))
		assert.are.same({ "Z2OFF" }, r.ask("Z2OFF"))
	end)

	it("keeps Zone 2 and main power apart (ZMOFF does not put the unit in standby)", function()
		r.ask("Z2ON")
		assert.are.same({ "ZMOFF" }, r.ask("ZMOFF"))
		assert.are.same({ "PWON" }, r.ask("PW?"))
		assert.are.same({ "ZMOFF" }, r.ask("ZM?"))
		assert.are.same({ "Z2ON", "Z2SOURCE", "Z240", "Z2MUOFF" }, r.ask("Z2?"))
	end)

	it("ignores a Zone 2 input the receiver does not offer", function()
		r = rig({ zone2_inputs = { "SOURCE", "CD", "TUNER" } })
		assert.are.same({}, r.ask("Z2GAME"))
		assert.are.same({ "Z2CD" }, r.ask("Z2CD"))
		assert.are.equal("CD", r.rcv.state.zone2.input)
	end)

	it("ignores every Zone 2 command and does not answer Z2? when Zone 2 is not available", function()
		r = rig({ zone2_available = false })
		for _, cmd in ipairs({ "Z2?", "Z2ON", "Z245", "Z2MUON", "Z2GAME", "Z2QUICK1", "Z2CV?" }) do
			assert.are.same({}, r.ask(cmd))
		end
		assert.are.same({ "PWON" }, r.ask("PW?"))
	end)
end)

describe("fake_receiver channel levels", function()
	local r

	before_each(function()
		r = rig()
	end)

	it("sets a channel level in whole and half dB", function()
		assert.are.same({ "CVFL 55" }, r.ask("CVFL 55"))
		assert.are.same({ "CVFL 555" }, r.ask("CVFL 555"))
		assert.are.same({ "CVFL 38" }, r.ask("CVFL 38"))
		assert.are.same({ "CVFL 62" }, r.ask("CVFL 62"))
		assert.are.equal(62, r.rcv.state.channels.FL)
	end)

	it("moves a channel level with UP and DOWN and stops at 62 and 38", function()
		assert.are.same({ "CVC 505" }, r.ask("CVC UP"))
		assert.are.same({ "CVC 50" }, r.ask("CVC DOWN"))
		r.ask("CVFR 62")
		assert.are.same({ "CVFR 62" }, r.ask("CVFR UP"))
	end)

	it("takes 00 (off) for the subwoofer only", function()
		assert.are.same({ "CVSW 00" }, r.ask("CVSW 00"))
		assert.are.equal(0, r.rcv.state.channels.SW)
		assert.are.equal("CVSW 00", r.ask("CV?")[4])
		assert.are.same({}, r.ask("CVFL 00"))
		assert.are.equal(50, r.rcv.state.channels.FL)
	end)

	it("ignores out-of-range values and speakers that are not configured", function()
		assert.are.same({}, r.ask("CVFL 37"))
		assert.are.same({}, r.ask("CVFL 63"))
		assert.are.same({}, r.ask("CVFL 5"))
		assert.are.same({}, r.ask("CVSBL 50"))
		assert.are.same({}, r.ask("CVTFL 50"))
	end)

	it("resets every level with CVZRL and lists them", function()
		r = rig({ speakers = { "FL", "SW" } })
		r.ask("CVFL 55")
		assert.are.same({ "CVFL 50", "CVSW 50", "CVEND" }, r.ask("CVZRL"))
	end)

	it("keeps levels per input and reports the ones that differ when the input changes", function()
		r = rig({ input_levels = { GAME = { FL = 52, SW = 47.5 } } })
		assert.are.same({
			"SIGAME", "CVFL 52", "CVSW 475", "MSSTEREO", "MSSTEREO",
		}, r.ask("SIGAME"))
		r.ask("CVFL 55")
		assert.are.same({
			"SISAT/CBL", "CVFL 50", "CVSW 50", "MSSTEREO", "MSSTEREO",
		}, r.ask("SISAT/CBL"))
		assert.are.same({
			"SIGAME", "CVFL 55", "CVSW 475", "MSSTEREO", "MSSTEREO",
		}, r.ask("SIGAME"))
	end)
end)

describe("fake_receiver input and surround", function()
	local r

	before_each(function()
		r = rig({
			input_levels = { GAME = { FL = 52 } },
			input_modes = { GAME = "GAME" },
		})
	end)

	it("answers an input change with SI, the CV burst and a double MS (old, then new)", function()
		assert.are.same({ "SIGAME", "CVFL 52", "MSSTEREO", "MSGAME" }, r.ask("SIGAME"))
		assert.are.equal("GAME", r.rcv.state.main.input)
		assert.are.equal("GAME", r.rcv.state.main.surround)
	end)

	it("sends no CV for levels that did not change, but still the double MS", function()
		r.ask("SIGAME")
		assert.are.same({ "SIGAME", "MSGAME", "MSGAME" }, r.ask("SIGAME"))
	end)

	it("spaces the burst by burst_gap_ms", function()
		r = rig({ burst_gap_ms = 100, input_levels = { GAME = { FL = 52 } } })
		r.send("SIGAME")
		r.clock:advance(30)
		assert.are.equal(1, #r.out)
		r.clock:advance(100)
		assert.are.equal(2, #r.out)
		r.clock:advance(200)
		assert.are.equal(4, #r.out)
		local tx = {}
		for _, e in ipairs(r.rcv:log()) do
			if e.dir == "tx" then
				tx[#tx + 1] = e.at
			end
		end
		assert.are.same({ 30, 130, 230, 330 }, tx)
	end)

	it("ignores an input the receiver does not offer (hidden, R18)", function()
		r = rig({ inputs = { "CD", "GAME" } })
		assert.are.same({}, r.ask("SIBD"))
		assert.are.equal("SAT/CBL", r.rcv.state.main.input)
		assert.are.same({ "SICD", "MSSTEREO", "MSSTEREO" }, r.ask("SICD"))
	end)

	it("sets a surround mode and reports the old one first", function()
		assert.are.same({ "MSSTEREO", "MSMOVIE" }, r.ask("MSMOVIE"))
		assert.are.same({ "MSMOVIE", "MSDOLBY DIGITAL" }, r.ask("MSDOLBY DIGITAL"))
		assert.are.same({ "MSDOLBY DIGITAL" }, r.ask("MS?"))
	end)

	it("reports the same mode twice when it is set again, with no CV lines", function()
		r.ask("MSMOVIE")
		assert.are.same({ "MSMOVIE", "MSMOVIE" }, r.ask("MSMOVIE"))
	end)

	it("steps to the previous and the next mode with MSLEFT and MSRIGHT", function()
		r.ask("MSMOVIE")
		assert.are.same({ "MSMOVIE", "MSMUSIC" }, r.ask("MSRIGHT"))
		assert.are.same({ "MSMUSIC", "MSMOVIE" }, r.ask("MSLEFT"))
	end)

	it("ignores a mode it does not know", function()
		assert.are.same({}, r.ask("MSNOPE"))
		assert.are.equal("STEREO", r.rcv.state.main.surround)
	end)
end)

describe("fake_receiver Quick Select", function()
	local r

	before_each(function()
		r = rig({
			quick_presets = { [2] = { input = "GAME", volume = 35, surround = "MOVIE" } },
			zone2_quick_presets = { [1] = { input = "CD", volume = 30 } },
		})
	end)

	it("offers 4 per zone (the probe) and ignores a fifth", function()
		assert.are.same({}, r.ask("MSQUICK5"))
		assert.are.same({}, r.ask("Z2QUICK5"))
		assert.are.same({ "MSQUICK4" }, r.ask("MSQUICK4"))
	end)

	it("recalls a stored preset: input, levels, surround and volume follow", function()
		assert.are.same({
			"MSQUICK2", "SIGAME", "MSSTEREO", "MSMOVIE", "MV35",
		}, r.ask("MSQUICK2"))
		assert.are.same({ "MSQUICK2" }, r.ask("MSQUICK ?"))
		assert.are.equal(35, r.rcv.state.main.volume)
	end)

	it("recalls an empty preset as a bare MSQUICKn", function()
		assert.are.same({ "MSQUICK1" }, r.ask("MSQUICK1"))
	end)

	it("stores the current state with MEMORY and recalls it later", function()
		r.ask("SIBD")
		r.ask("MV50")
		r.ask("MSMUSIC")
		assert.are.same({ "MSQUICK3" }, r.ask("MSQUICK3 MEMORY"))
		r.ask("SICD")
		r.ask("MV20")
		local got = r.ask("MSQUICK3")
		assert.are.equal("MSQUICK3", got[1])
		assert.are.equal("SIBD", got[2])
		assert.are.equal("MV50", got[#got])
		assert.are.equal("MUSIC", r.rcv.state.main.surround)
	end)

	it("runs Quick Select for Zone 2", function()
		assert.are.same({ "Z2QUICK1", "Z2CD", "Z230" }, r.ask("Z2QUICK1"))
		assert.are.same({ "Z2QUICK1" }, r.ask("Z2QUICK ?"))
		assert.are.same({ "Z2QUICK2" }, r.ask("Z2QUICK2 MEMORY"))
	end)

	it("honours quick_count", function()
		r = rig({ quick_count = 5 })
		assert.are.same({ "MSQUICK5" }, r.ask("MSQUICK5"))
	end)
end)

describe("fake_receiver tuner", function()
	local r

	before_each(function()
		r = rig()
	end)

	it("sets a frequency and drops the preset when tuned by hand", function()
		assert.are.same({ "TFAN105000" }, r.ask("TFAN105000"))
		assert.are.same({ "TPAN05" }, r.ask("TPAN05"))
		assert.are.same({ "TFAN098100", "TPANOFF" }, r.ask("TFAN098100"))
		assert.are.same({ "TPANOFF" }, r.ask("TPAN?"))
	end)

	it("steps the frequency", function()
		assert.are.same({ "TFAN087700" }, r.ask("TFANUP"))
		assert.are.same({ "TFAN087500" }, r.ask("TFANDOWN"))
	end)

	it("stores and recalls presets", function()
		r.ask("TFAN105000")
		assert.are.same({ "TPAN07" }, r.ask("TPANMEM07"))
		r.ask("TFAN098100")
		assert.are.same({ "TFAN105000", "TPAN07" }, r.ask("TPAN07"))
		assert.are.same({ "TPAN08" }, r.ask("TPANUP"))
		assert.are.same({ "TPAN07" }, r.ask("TPANDOWN"))
	end)

	it("takes presets given at construction", function()
		r = rig({ tuner_presets = { [3] = "091500" } })
		assert.are.same({ "TFAN091500", "TPAN03" }, r.ask("TPAN03"))
	end)

	it("switches band and mode, keeping each band's last frequency", function()
		assert.are.same({ "TMANAM", "TFAN000530" }, r.ask("TMANAM"))
		assert.are.same({ "TMANFM", "TFAN087500" }, r.ask("TMANFM"))
		assert.are.same({ "TMANMANUAL" }, r.ask("TMANMANUAL"))
		assert.are.same({ "TMANFM", "TMANMANUAL" }, r.ask("TMAN?"))
	end)

	it("ignores a bad frequency or preset", function()
		assert.are.same({}, r.ask("TFAN1050"))
		assert.are.same({}, r.ask("TPAN57"))
		assert.are.same({}, r.ask("TPAN00"))
		assert.are.same({}, r.ask("TMANDAB"))
	end)
end)

describe("fake_receiver power, standby and network control", function()
	it("starts in standby with power = standby and answers PW?", function()
		local r = rig({ power = "standby" })
		assert.are.same({ "PWSTANDBY" }, r.ask("PW?"))
		assert.are.same({ "ZMOFF" }, r.ask("ZM?"))
	end)

	it("echoes PWON and ZMON when the unit is already on", function()
		local r = rig()
		assert.are.same({ "PWON", "ZMON" }, r.ask("PWON"))
		r.ask("ZMOFF")
		assert.are.same({ "ZMON" }, r.ask("ZMON"))
	end)

	it("goes to standby with PWSTANDBY, ZMOFF and Z2OFF when Zone 2 was on", function()
		local r = rig()
		assert.are.same({ "PWSTANDBY", "ZMOFF" }, r.ask("PWSTANDBY"))
		r = rig()
		r.ask("Z2ON")
		assert.are.same({ "PWSTANDBY", "ZMOFF", "Z2OFF" }, r.ask("PWSTANDBY"))
		assert.are.equal("off", r.rcv.state.zone2.power)
		assert.are.same({ "PWSTANDBY" }, r.ask("PW?"))
	end)

	it("with network control on, answers queries in standby and ignores other sets", function()
		local r = rig({ power = "standby" })
		assert.are.same({}, r.ask("MV50"))
		assert.are.same({}, r.ask("SIGAME"))
		assert.are.same({}, r.ask("MUON"))
		assert.are.equal(40, r.rcv.state.main.volume)
		assert.are.equal("standby", last_rx(r).ignored)
		assert.are.same({ "MV40", "MVMAX 98" }, r.ask("MV?"))
	end)

	it("with network control on, PWON takes boot_ms before anything is answered", function()
		local r = rig({ power = "standby", boot_ms = 1500 })
		r.send("PWON")
		assert.are.same({}, r.wait(1499))
		assert.are.same({ "PWON", "ZMON" }, r.wait(1))
		assert.are.equal("on", r.rcv.state.unit)
		assert.are.same({ "MV40", "MVMAX 98" }, r.ask("MV?"))
	end)

	it("takes boot_ms from the option (default 1500)", function()
		local r = rig({ power = "standby", boot_ms = 400 })
		r.send("PWON")
		assert.are.same({ "PWON", "ZMON" }, r.wait(400))
		r = rig({ power = "standby" })
		r.send("ZMON")
		assert.are.same({}, r.wait(1499))
		assert.are.same({ "PWON", "ZMON" }, r.wait(1))
	end)

	it("drops everything it receives while it boots", function()
		local r = rig({ power = "standby" })
		r.send("PWON")
		r.clock:advance(500)
		r.send("PW?")
		r.send("MV50")
		r.send("PWON")
		assert.are.same({}, r.wait(500))
		assert.are.equal("booting", last_rx(r).ignored)
		assert.are.same({ "PWON", "ZMON" }, r.wait(500))
		assert.are.equal(40, r.rcv.state.main.volume)
	end)

	it("wakes the unit for Zone 2 only with Z2ON, leaving the main zone off", function()
		local r = rig({ power = "standby" })
		r.send("Z2ON")
		assert.are.same({ "PWON", "Z2ON" }, r.wait(1500))
		assert.are.same({ "ZMOFF" }, r.ask("ZM?"))
		assert.are.same({ "PWON" }, r.ask("PW?"))
	end)

	it("with network control off, ignores everything in standby, even queries", function()
		local r = rig({ power = "standby", network_control = false })
		assert.are.same({}, r.ask("PW?"))
		assert.are.same({}, r.ask("PWON"))
		assert.are.same({}, r.wait(10000))
		assert.are.equal("standby", r.rcv.state.unit)
		assert.are.equal("standby, network control off", last_rx(r).ignored)
		-- the front panel still wakes it
		r.rcv:front_panel("PWON")
		assert.are.same({ "PWON", "ZMON" }, r.wait(1500))
	end)

	it("with network control off but the unit on, behaves normally", function()
		local r = rig({ network_control = false })
		assert.are.same({ "PWON" }, r.ask("PW?"))
		assert.are.same({ "PWSTANDBY", "ZMOFF" }, r.ask("PWSTANDBY"))
		assert.are.same({}, r.ask("PW?"))
	end)
end)

describe("fake_receiver answer timing", function()
	it("answers after answer_delay_ms (default 30)", function()
		local r = rig()
		r.send("PW?")
		r.clock:advance(29)
		assert.are.same({}, r.out)
		r.clock:advance(1)
		assert.are.same({ "PWON" }, r.out)
	end)

	it("takes the delay from the option, 0 meaning the next clock tick", function()
		local r = rig({ answer_delay_ms = 180 })
		r.send("MUON")
		r.clock:advance(179)
		assert.are.same({}, r.out)
		r.clock:advance(1)
		assert.are.same({ "MUON" }, r.out)
		r = rig({ answer_delay_ms = 0 })
		r.send("MUON")
		assert.are.same({}, r.out)
		r.clock:advance(0)
		assert.are.same({ "MUON" }, r.out)
	end)

	it("keeps the order of answers to commands sent back to back", function()
		local r = rig()
		r.send("MV45")
		r.send("MUON")
		r.send("SI?")
		r.clock:advance(30)
		assert.are.same({ "MV45", "MUON", "SISAT/CBL" }, r.out)
	end)

	it("sends a multi-line answer as one chunk when coalesce is on", function()
		local r = rig({ coalesce = true })
		r.send("Z2?")
		r.clock:advance(30)
		assert.are.equal(1, #r.chunks)
		assert.are.equal("Z2OFF\rZ2SOURCE\rZ240\rZ2MUOFF\r", r.chunks[1])
		local r2 = rig()
		r2.send("Z2?")
		r2.clock:advance(30)
		assert.are.equal(4, #r2.chunks)
	end)
end)

describe("fake_receiver greyed settings", function()
	it("ignores a greyed set silently, but still answers its query", function()
		local r = rig({ greyed = { "BAS" } })
		assert.are.same({}, r.ask("PSBAS 52"))
		assert.are.equal("greyed", last_rx(r).ignored)
		assert.are.same({ "PSBAS 50" }, r.ask("PSBAS ?"))
		assert.are.same({ "PSTRE 52" }, r.ask("PSTRE 52"))
	end)

	it("greys and un-greys at run time with set_greyed", function()
		local r = rig()
		r.rcv:set_greyed("DYNEQ")
		assert.are.same({}, r.ask("PSDYNEQ ON"))
		r.rcv:set_greyed("DYNEQ", false)
		assert.are.same({ "PSDYNEQ ON" }, r.ask("PSDYNEQ ON"))
	end)

	it("greys a channel level by its CV name, and the input and surround by SI and MS", function()
		local r = rig({ greyed = { "CVFL", "SI", "MS" } })
		assert.are.same({}, r.ask("CVFL 55"))
		assert.are.same({ "CVFR 55" }, r.ask("CVFR 55"))
		assert.are.same({}, r.ask("SIGAME"))
		assert.are.same({}, r.ask("MSMOVIE"))
	end)
end)

describe("fake_receiver front panel", function()
	local r

	before_each(function()
		r = rig()
	end)

	it("applies a change and announces it as an event with no command", function()
		r.rcv:front_panel("MV50")
		assert.are.equal(50, r.rcv.state.main.volume)
		assert.are.same({}, r.out)
		assert.are.same({ "MV50" }, r.wait(30))
		local sent = 0
		for _, e in ipairs(r.rcv:log()) do
			if e.dir == "rx" then
				sent = sent + 1
			end
		end
		assert.are.equal(0, sent)
	end)

	it("announces an input change with the whole burst", function()
		r = rig({ input_levels = { BD = { FL = 51 } } })
		r.rcv:front_panel("SIBD")
		assert.are.same({ "SIBD", "CVFL 51", "MSSTEREO", "MSSTEREO" }, r.wait(30))
	end)

	it("applies power changes to the state and pushes PWSTANDBY", function()
		r.rcv:front_panel("PWSTANDBY")
		assert.are.same({ "PWSTANDBY", "ZMOFF" }, r.wait(30))
		assert.are.equal("standby", r.rcv.state.unit)
	end)

	it("boots from standby with the panel too, whatever network control says", function()
		r = rig({ power = "standby", network_control = false })
		r.rcv:front_panel("PWON")
		assert.are.same({}, r.wait(1000))
		assert.are.same({ "PWON", "ZMON" }, r.wait(500))
	end)

	it("changes state but pushes nothing while the receiver is silent", function()
		r.rcv:go_silent()
		r.rcv:front_panel("MUON")
		assert.are.same({}, r.wait(1000))
		assert.is_true(r.rcv.state.main.mute)
	end)

	it("pushes nothing when the link is down, and the state still changes", function()
		r.rcv:drop()
		r.rcv:front_panel("MUON")
		assert.are.same({}, r.wait(1000))
		assert.is_true(r.rcv.state.main.mute)
	end)

	it("logs the change as a panel line, then the event as sent", function()
		r.rcv:front_panel("MUON")
		r.clock:advance(30)
		local log = r.rcv:log()
		assert.are.equal("panel", log[1].dir)
		assert.are.equal("MUON", log[1].line)
		assert.are.equal("tx", log[2].dir)
	end)

	it("never answers a query from the panel", function()
		r.rcv:front_panel("PW?")
		assert.are.same({}, r.wait(1000))
	end)
end)

describe("fake_receiver fault hooks", function()
	local r

	before_each(function()
		r = rig()
	end)

	it("drop() closes the link: OFFLINE to the peer, nothing more is read or sent", function()
		r.send("MV45")
		r.rcv:drop()
		assert.are.equal(1, r.offline_count)
		assert.is_false(r.rcv.connected)
		assert.are.same({}, r.wait(1000))
		r.send("MV50")
		assert.are.equal(45, r.rcv.state.main.volume)
		r.rcv:drop()
		assert.are.equal(1, r.offline_count)
	end)

	it("keeps its state across a reconnect and drops the echoes of the old link", function()
		r.send("MV45")
		r.rcv:drop()
		assert.is_true(r.rcv:open())
		assert.are.same({}, r.wait(1000))
		assert.are.same({ "MV45", "MVMAX 98" }, r.ask("MV?"))
	end)

	it("go_silent() answers nothing and pushes nothing, then resume() answers again", function()
		r.rcv:go_silent()
		assert.are.same({}, r.ask("PW?"))
		assert.are.equal("silent", last_rx(r).ignored)
		r.ask("MV50")
		assert.are.equal(40, r.rcv.state.main.volume)
		r.rcv:resume()
		assert.are.same({ "PWON" }, r.ask("PW?"))
	end)

	it("go_silent() mutes a reply already scheduled", function()
		r.send("PW?")
		r.rcv:go_silent()
		assert.are.same({}, r.wait(100))
	end)

	it("refuse_next(n) accepts n connections and closes each after refuse_delay_ms with no data", function()
		r = rig({ refuse_delay_ms = 250 }, true)
		r.rcv:refuse_next(2)
		assert.is_true(r.rcv:open())
		r.send("PW?")
		assert.are.same({}, r.wait(249))
		assert.are.equal(0, r.offline_count)
		r.clock:advance(1)
		assert.are.equal(1, r.offline_count)
		assert.is_true(r.rcv:open())
		r.clock:advance(250)
		assert.are.equal(2, r.offline_count)
		assert.is_true(r.rcv:open())
		assert.are.same({ "PWON" }, r.ask("PW?"))
		r.clock:advance(10000)
		assert.are.equal(2, r.offline_count)
	end)

	it("unreachable() makes open() fail, and unreachable(false) undoes it", function()
		r = rig(nil, true)
		r.rcv:unreachable(true)
		assert.is_false(r.rcv:open())
		r.rcv:unreachable(false)
		assert.is_true(r.rcv:open())
	end)

	it("emit() sends a line (CR added) or raw bytes, with no state change", function()
		r.rcv:emit("MV70")
		r.rcv:emit("MV7", true)
		assert.are.same({ "MV70\r", "MV7" }, r.chunks)
		assert.are.equal(40, r.rcv.state.main.volume)
	end)

	it("emit() is a no-op while the link is down", function()
		r.rcv:drop()
		r.rcv:emit("MV70")
		assert.are.same({}, r.chunks)
	end)
end)

describe("fake_receiver log", function()
	it("records every line received and sent with the virtual time", function()
		local r = rig()
		r.clock:advance(1000)
		r.send("MV45")
		r.clock:advance(30)
		r.send("PW?")
		r.clock:advance(30)
		local log = r.rcv:log()
		assert.are.same({ at = 1000, dir = "rx", line = "MV45" }, log[1])
		assert.are.same({ at = 1030, dir = "tx", line = "MV45" }, log[2])
		assert.are.equal("rx", log[3].dir)
		assert.are.equal(1030, log[3].at)
		assert.are.same({ at = 1060, dir = "tx", line = "PWON" }, log[4])
		assert.are.equal(4, #log)
	end)

	it("notes why a received line did nothing", function()
		local r = rig({ power = "standby" })
		r.send("MV45")
		r.send("XXXX")
		assert.are.equal("standby", r.rcv:log()[1].ignored)
		r = rig()
		r.send("XXXX")
		assert.are.equal("unknown or invalid", r.rcv:log()[1].ignored)
	end)

	it("lets a spec read command spacing from the received timestamps", function()
		local r = rig()
		r.send("PW?")
		r.clock:advance(100)
		r.send("MV?")
		r.clock:advance(50)
		r.send("MU?")
		local rx = {}
		for _, e in ipairs(r.rcv:log()) do
			if e.dir == "rx" then
				rx[#rx + 1] = e.at
			end
		end
		assert.are.same({ 0, 100, 150 }, rx)
	end)
end)

describe("fake_receiver on the fake runtime", function()
	local fake, rcv

	before_each(function()
		fake = fake_c4.install({ split_seed = 5 })
		rcv = fake_receiver.new(fake.clock, { power = "standby" })
		fake:attach_receiver(rcv)
	end)

	after_each(function()
		_G.OnConnectionStatusChanged = nil
		_G.ReceivedFromNetwork = nil
		fake_c4.uninstall(fake)
	end)

	it("lets a driver reassemble split answers over the whole chain", function()
		local buffer, lines, online = "", {}, false
		_G.OnConnectionStatusChanged = function(_, _, status)
			online = status == "ONLINE"
		end
		_G.ReceivedFromNetwork = function(_, _, chunk)
			buffer = buffer .. chunk
			for line in buffer:gmatch("([^\r]*)\r") do
				lines[#lines + 1] = line
			end
			buffer = buffer:match("[^\r]*$")
		end
		C4:NetConnect(6001, 23)
		fake.clock:advance(100)
		assert.is_true(online)
		C4:SendToNetwork(6001, 23, "PW?\r")
		C4:SendToNetwork(6001, 23, "PWON\r")
		fake.clock:advance(1499)
		assert.are.same({ "PWSTANDBY" }, lines)
		fake.clock:advance(100)
		assert.are.same({ "PWSTANDBY", "PWON", "ZMON" }, lines)
		assert.is_true(#fake.received > 3)
	end)
end)
