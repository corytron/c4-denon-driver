-- RealAVR: specs for dn.speakers, the speaker layout read from the Web Setup and the gate on surround modes
-- (docs/surround-design.md SM5 and SM6). Copyright 2026 Cory Fair. Apache-2.0.
-- The answers are tests/fixtures/speakers_*.xml, built from the settings' names (see the header of
-- dn/speakers.lua for what is assumed); no address or serial is in them.

local fake_c4 = require("helpers.fake_c4")
local speakers = require("dn.speakers")
local surround = require("dn.surround")

local function fixture(name)
	local f = assert(io.open("tests/fixtures/" .. name .. ".xml", "rb"))
	local body = f:read("*a")
	f:close()
	return body
end

local function mode(wire)
	return surround.find(wire)
end

describe("dn.speakers", function()
	describe("parse and describe", function()
		it("reads the house layout: a 5 channel bed with 2 front height speakers and no subwoofer", function()
			local l = speakers.parse(fixture("speakers_5_x_2"))
			assert.are.same({ front = "large", center = "large", surround = "small", surround_back = "unknown",
				height = "small", sub = "no" }, l)
			assert.are.equal("5.0.2: front, center, surround, front height", speakers.describe(l))
		end)

		it("describes a layout the way the contract shows it", function()
			local l = speakers.parse(fixture("speakers_5_1_2_hidden_back"))
			-- no surround back entry: its index is assumed, so its absence is unknown, not none (#57 review m2)
			assert.are.equal("unknown", l.surround_back)
			assert.are.equal("5.1.2: front, center, surround, front height, subwoofer", speakers.describe(l))
		end)

		it("reads surround back speakers", function()
			local l = speakers.parse(fixture("speakers_7_1_no_height"))
			assert.are.equal("small", l.surround_back)
			assert.are.equal("none", l.height)
			assert.are.equal("7.1: front, center, surround, surround back, subwoofer", speakers.describe(l))
		end)

		it("reads a front-only layout", function()
			local l = speakers.parse(fixture("speakers_front_only"))
			assert.are.equal("2.1: front, subwoofer", speakers.describe(l))
		end)

		it("leaves a value it does not know unknown", function()
			local l = speakers.parse(fixture("speakers_unknown_codes"))
			assert.are.equal("unknown", l.surround_back)
			assert.are.equal("unknown", l.height)
			assert.are.equal("large", l.front)
		end)

		it("refuses another page's answer, an empty one and one without the Front setting", function()
			assert.is_nil(speakers.parse(fixture("speakers_amp_assign")))
			assert.is_nil(speakers.parse(nil))
			assert.is_nil(speakers.parse(""))
			assert.is_nil(speakers.parse("<SpeakerConfig><Center>3</Center></SpeakerConfig>"))
		end)
	end)

	describe("gate (SM5)", function()
		local house = speakers.parse(fixture("speakers_5_x_2"))
		local wide = speakers.parse(fixture("speakers_7_1_no_height"))
		local front = speakers.parse(fixture("speakers_front_only"))

		it("bars the Virtual:X family while a height speaker is in use", function()
			for _, w in ipairs({ "VIRTUAL:X", "DTS+VIRTUAL:X", "DTS HD+VIRTUAL:X", "DTS:X+VIRTUAL:X",
				"M CH IN+VIRTUAL:X" }) do
				assert.are.equal("no height speakers", speakers.gate(house, mode(w)), w)
				assert.is_nil(speakers.gate(wide, mode(w)), w)
			end
		end)

		it("bars the ES 6.1 modes and Multi Ch In 7.1 only when surround back was read as none", function()
			for _, w in ipairs({ "DTS ES DSCRT6.1", "DTS ES MTRX6.1", "MULTI CH IN 7.1" }) do
				assert.are.equal("surround back speakers", speakers.gate(front, mode(w)), w)
				assert.is_nil(speakers.gate(house, mode(w)), w) -- absent from the page: unknown, never blocks
				assert.is_nil(speakers.gate(wide, mode(w)), w)
			end
		end)

		it("bars Dolby Surround on a front-only layout only", function()
			assert.are.equal("more than front speakers", speakers.gate(front, mode("DOLBY AUDIO-DSUR")))
			assert.is_nil(speakers.gate(house, mode("DOLBY AUDIO-DSUR")))
			assert.is_nil(speakers.gate(wide, mode("DOLBY AUDIO-DSUR")))
		end)

		it("gates nothing for a mode without a rule, whatever the layout", function()
			for _, w in ipairs({ "STEREO", "DIRECT", "DOLBY ATMOS", "DTS:X", "NEURAL:X", "DTS HD MSTR" }) do
				assert.is_nil(speakers.gate(front, mode(w)), w)
				assert.is_nil(speakers.gate(house, mode(w)), w)
			end
		end)

		it("gates nothing when the layout is unknown or a setting is", function()
			assert.is_nil(speakers.gate(nil, mode("VIRTUAL:X")))
			assert.is_nil(speakers.gate(nil, mode("MULTI CH IN 7.1")))
			local unknown = speakers.parse(fixture("speakers_unknown_codes"))
			assert.is_nil(speakers.gate(unknown, mode("VIRTUAL:X")))
			assert.is_nil(speakers.gate(unknown, mode("DTS ES MTRX6.1")))
			assert.is_nil(speakers.gate(house, nil))
		end)
	end)

	describe("the reader (SM6)", function()
		local fake, web, sp, shown, blocked, answers, requests, link

		local function new()
			shown, requests, blocked = {}, {}, false
			link = "connected"
			answers = { [3] = fixture("speakers_5_x_2") }
			fake = fake_c4.install({})
			fake.web = function(url)
				local ctype = tonumber(url:match("/ajax/speakers/get_config%?type=(%d+)$"))
				requests[#requests + 1] = ctype or url
				if answers.code then
					return answers.code, "", nil
				end
				if answers.err then
					return nil, nil, answers.err
				end
				return 200, answers[ctype] or fixture("speakers_amp_assign"), nil
			end
			package.loaded["dn.runtime"] = nil
			local runtime = require("dn.runtime")
			local deps = fake.deps()
			web = require("dn.websetup").new(deps, runtime.web())
			sp = speakers.new(deps, {
				web = web,
				session = function()
					return { link_state = function()
						return link
					end }
				end,
				blocked = function()
					return blocked
				end,
				show = function(text)
					shown[#shown + 1] = text
				end,
			})
		end

		local function advance(ms)
			fake.clock:advance(ms)
		end

		local function infos()
			local out = {}
			for _, l in ipairs(fake.logs) do
				if l.level == "info" and l.msg:find("speakers:", 1, true) then
					out[#out + 1] = l.msg
				end
			end
			return out
		end

		before_each(new)

		after_each(function()
			sp:stop()
			fake_c4.uninstall(fake)
		end)

		it("is unknown before the first read", function()
			assert.is_nil(sp:layout())
		end)

		it("reads once after the connect read and shows the layout in plain words", function()
			sp:on_probe_done()
			advance(speakers.SETTLE_MS - 1)
			assert.are.same({}, requests)
			advance(200)
			assert.are.same({ 3 }, requests)
			assert.are.equal("large", sp:layout().front)
			assert.are.same({ "5.0.2: front, center, surround, front height" }, shown)
			assert.are.same({ "speakers: layout 5.0.2: front, center, surround, front height" }, infos())
		end)

		it("asks the speakers menu only", function()
			sp:on_probe_done()
			advance(2000)
			assert.is_truthy(fake.urls[1].url:find(":10443/ajax/speakers/get_config?type=3", 1, true))
		end)

		it("reads 15 s after the main zone powers on, once, and not for another change", function()
			sp:on_probe_done()
			advance(2000)
			requests = {}
			sp:on_change("main.power", "off")
			sp:on_change("main.input", "BD")
			sp:on_change("zone2.power", "on")
			advance(speakers.POWER_ON_MS + 100)
			assert.are.same({}, requests)
			sp:on_change("main.power", "on")
			advance(speakers.POWER_ON_MS - 1000)
			assert.are.same({}, requests)
			advance(2000)
			assert.are.same({ 3 }, requests)
		end)

		it("reads every 6 hours while connected", function()
			sp:on_probe_done()
			advance(2000)
			requests = {}
			advance(speakers.PERIOD_MS - 3000)
			assert.are.same({}, requests)
			advance(2000)
			assert.are.same({ 3 }, requests)
			advance(speakers.PERIOD_MS + 100)
			assert.are.same({ 3, 3 }, requests)
		end)

		it("stops reading when the link goes down and starts again on the next connect", function()
			sp:on_probe_done()
			advance(2000)
			requests = {}
			sp:on_connection("lost")
			advance(speakers.PERIOD_MS * 2)
			assert.are.same({}, requests)
			sp:on_probe_done()
			advance(2000)
			assert.are.same({ 3 }, requests)
		end)

		it("reads when Refresh State runs, and not while the receiver is not connected", function()
			sp:refresh()
			advance(100)
			assert.are.same({ 3 }, requests)
			requests = {}
			link = "lost"
			sp:refresh()
			advance(100)
			assert.are.same({}, requests)
		end)

		it("makes one request at a time and ignores a trigger while one is under way", function()
			sp:refresh()
			sp:refresh()
			advance(100)
			assert.are.same({ 3 }, requests)
		end)

		it("logs one info line and updates the layout when it changes, and none when it does not", function()
			sp:refresh()
			advance(100)
			sp:refresh()
			advance(100)
			assert.are.equal(1, #infos())
			answers[3] = fixture("speakers_7_1_no_height")
			sp:refresh()
			advance(100)
			assert.are.equal(2, #infos())
			assert.are.equal("small", sp:layout().surround_back)
			assert.are.equal("7.1: front, center, surround, surround back, subwoofer", shown[#shown])
		end)

		it("asks the Speaker Config page, type 3, and only that", function()
			sp:refresh()
			advance(100)
			assert.are.same({ 3 }, requests)
			assert.is_truthy(sp:layout())
		end)

		it("keeps the last good layout on a failed read, and shows the error only when none was ever read", function()
			answers.code = 423
			sp:refresh()
			advance(100)
			assert.is_nil(sp:layout())
			assert.are.same({ "Not read: Setup Lock is on at the receiver" }, shown)
			answers.code = nil
			sp:refresh()
			advance(100)
			assert.is_truthy(sp:layout())
			shown = {}
			answers.code = 500
			sp:refresh()
			advance(100)
			advance(require("dn.websetup").RETRY_MS + 100) -- the quiet retry (FU9) fails as well
			assert.is_truthy(sp:layout())
			assert.are.same({}, shown)
			assert.is_truthy(infos()[#infos()]:find("layout not read: HTTP 500", 1, true))
		end)

		it("reads the layout through one transient HTTP 500 without saying anything (FU9)", function()
			local good = fake.web
			local first = true
			fake.web = function(url)
				if first then
					first = false
					return 500, "", nil
				end
				return good(url)
			end
			sp:refresh()
			advance(100)
			assert.is_nil(sp:layout())
			assert.are.same({}, shown)
			assert.are.same({}, infos())
			advance(require("dn.websetup").RETRY_MS + 100)
			assert.are.equal("large", sp:layout().front)
			assert.are.same({ "5.0.2: front, center, surround, front height" }, shown)
		end)

		it("says why when the answer is not the Speaker Config on any page", function()
			answers = {}
			sp:refresh()
			advance(100)
			assert.is_nil(sp:layout())
			assert.are.same({ 3 }, requests)
			assert.are.same({ "Not read: the Speaker Config was not in the answer" }, shown)
		end)

		it("keeps the layout unknown on a transport error", function()
			answers.err = "connection refused"
			sp:refresh()
			advance(100)
			assert.is_nil(sp:layout())
			assert.are.same({ "Not read: connection refused" }, shown)
		end)

		it("does not read while the identity check refuses commands", function()
			blocked = true
			sp:refresh()
			advance(100)
			assert.are.same({}, requests)
		end)

		it("does nothing after stop", function()
			sp:on_probe_done()
			sp:stop()
			advance(speakers.PERIOD_MS * 2)
			sp:refresh()
			advance(100)
			assert.are.same({}, requests)
		end)
	end)
end)
