-- RealAVR: specs for dn.surround, the surround mode list (stage3-design section 2.1, D20).
-- Copyright 2026 Cory Fair. Apache-2.0.

local surround = require("dn.surround")

-- the 16 modes the stock driver also lists, with the ids it uses (frozen, D19)
local STOCK_IDS = {
	["MATRIX"] = 21603, ["JAZZ CLUB"] = 21604, ["ROCK ARENA"] = 21605, ["STEREO"] = 21606,
	["VIDEO GAME"] = 21607, ["VIRTUAL"] = 21608, ["MONO MOVIE"] = 21609, ["DIRECT"] = 21618,
	["DOLBY DIGITAL"] = 21619, ["DTS SURROUND"] = 21620, ["MOVIE"] = 21630, ["MUSIC"] = 21631,
	["GAME"] = 21632, ["AUTO"] = 21633, ["PURE DIRECT"] = 21695, ["MCH STEREO"] = 21697,
}

local function by_wire(wire)
	for _, m in ipairs(surround.MODES) do
		if m.wire == wire then
			return m
		end
	end
end

describe("dn.surround", function()
	describe("the list", function()
		it("has unique ids, wire names and names", function()
			local ids, wires, names = {}, {}, {}
			for _, m in ipairs(surround.MODES) do
				assert.is_nil(ids[m.id], "duplicate id " .. m.id)
				assert.is_nil(wires[m.wire], "duplicate wire " .. m.wire)
				assert.is_nil(names[m.name], "duplicate name " .. m.name)
				ids[m.id], wires[m.wire], names[m.name] = true, true, true
				assert.are.equal(m.wire, m.wire:upper())
			end
		end)

		it("keeps the stock driver's ids", function()
			for wire, id in pairs(STOCK_IDS) do
				local m = by_wire(wire)
				assert.is_truthy(m, wire)
				assert.are.equal(id, m.id, wire)
			end
		end)

		it("numbers every other mode from 30001 in list order, with no gap", function()
			local want = 30001
			for _, m in ipairs(surround.MODES) do
				if not STOCK_IDS[m.wire] then
					assert.are.equal(want, m.id, m.wire)
					assert.are.equal(m.wire, m.name)
					want = want + 1
				end
			end
			assert.are.equal(30097, want - 1)
			assert.are.equal(113, #surround.MODES)
		end)

		it("is in Navigator order: genre, direct, stereo family, then Dolby, DTS, multi-channel in", function()
			local order = {}
			for i, m in ipairs(surround.MODES) do
				order[m.wire] = i
			end
			assert.are.equal(1, order["MOVIE"])
			assert.is_true(order["DIRECT"] < order["STEREO"])
			assert.is_true(order["VIRTUAL"] < order["DOLBY DIGITAL"])
			assert.is_true(order["DOLBY AUDIO-TRUEHD+NEURAL:X"] < order["DTS SURROUND"])
			assert.is_true(order["DTS:X+VIRTUAL:X"] < order["MULTI CH IN"])
			assert.are.equal("M CH IN+VIRTUAL:X", surround.MODES[#surround.MODES].wire)
		end)

		it("has both naming families of Dolby", function()
			for _, w in ipairs({ "DOLBY SURROUND", "DOLBY D+DS", "DOLBY AUDIO-DSUR", "DOLBY AUDIO-DD+DSUR",
				"DOLBY AUDIO-DD+ +NEURAL:X", "DOLBY PL2X C", "DOLBY D+ +NEO:X G", "NEURAL:X", "DTS:X" }) do
				assert.is_truthy(by_wire(w), w)
			end
		end)

		it("leaves out IMAX, Auro-3D, Japan AAC, the three --- modes and Quick Select", function()
			for _, m in ipairs(surround.MODES) do
				assert.is_nil(m.wire:find("IMAX", 1, true), m.wire)
				assert.is_nil(m.wire:find("AURO", 1, true), m.wire)
				assert.is_nil(m.wire:find("AAC", 1, true), m.wire)
				assert.is_nil(m.wire:find("QUICK", 1, true), m.wire)
			end
			for _, w in ipairs({ "WIDE SCREEN", "SUPER STADIUM", "CLASSIC CONCERT" }) do
				assert.is_nil(by_wire(w))
			end
		end)
	end)

	describe("by_id", function()
		it("finds a mode by number or numeric text", function()
			assert.are.equal("MOVIE", surround.by_id(21630).wire)
			assert.are.equal("MOVIE", surround.by_id("21630").wire)
			assert.are.equal("MULTI CH IN", surround.by_id(by_wire("MULTI CH IN").id).wire)
		end)

		it("returns nil for an unknown id", function()
			assert.is_nil(surround.by_id(1))
			assert.is_nil(surround.by_id(30098))
			assert.is_nil(surround.by_id(nil))
			assert.is_nil(surround.by_id("x"))
		end)
	end)

	describe("resolve", function()
		it("resolves every wire name to its own mode", function()
			for _, m in ipairs(surround.MODES) do
				assert.are.equal(m, surround.resolve(m.wire))
			end
		end)

		it("ignores case and surrounding blanks", function()
			assert.are.equal(21630, surround.resolve("  movie ").id)
		end)

		it("maps the aliases", function()
			assert.are.equal(21618, surround.resolve("DSD DIRECT").id)
			assert.are.equal(21695, surround.resolve("DSD PURE DIRECT").id)
			assert.are.equal("DOLBY AUDIO-DD+ +NEURAL:X", surround.resolve("DOLBY AUDIO-DD+ +NERUAL:X").wire)
			assert.are.equal("MULTI CH IN 7.1", surround.resolve("7.1IN").wire)
		end)

		it("resolves nothing else", function()
			assert.is_nil(surround.resolve("ALL ZONE STEREO"))
			assert.is_nil(surround.resolve("WIDE SCREEN"))
			assert.is_nil(surround.resolve("IMAX DTS"))
			assert.is_nil(surround.resolve(""))
			assert.is_nil(surround.resolve(nil))
			assert.is_nil(surround.resolve(5))
		end)

		it("lists the aliases of a mode as the reports the receiver may send", function()
			local direct = surround.by_id(21618)
			assert.are.same({ "DIRECT", "DSD DIRECT" }, surround.reports(direct))
			assert.are.same({ "MOVIE" }, surround.reports(surround.by_id(21630)))
		end)
	end)

	describe("command", function()
		it("is MS plus the wire text", function()
			assert.are.equal("MSMOVIE", surround.command(21630))
			assert.are.equal("MSPURE DIRECT", surround.command(21695))
			assert.are.equal("MSDOLBY D+ +NEO:X G", surround.command(by_wire("DOLBY D+ +NEO:X G").id))
		end)

		it("is nil for an unknown id", function()
			assert.is_nil(surround.command(7))
		end)

		it("has the next and previous commands", function()
			assert.are.equal("MSRIGHT", surround.NEXT)
			assert.are.equal("MSLEFT", surround.PREVIOUS)
		end)
	end)

	describe("capability", function()
		local body = surround.capability()

		it("is one surround_mode element per mode, with id and name, and no separators", function()
			local n = 0
			local pos = 1
			for id, name, stop in body:gmatch("<surround_mode><id>(%d+)</id><name>([^<]*)</name></surround_mode>()") do
				n = n + 1
				assert.are.equal(surround.MODES[n].id, tonumber(id))
				assert.are.equal(surround.MODES[n].name, name)
				pos = stop
			end
			assert.are.equal(#surround.MODES, n)
			assert.are.equal(#body + 1, pos)
		end)

		it("shows the Navigator names of the stock modes", function()
			assert.is_truthy(body:find("<surround_mode><id>21630</id><name>Movie</name></surround_mode>", 1, true))
			assert.is_truthy(body:find("<surround_mode><id>21697</id><name>MCH Stereo</name></surround_mode>", 1, true))
			assert.is_truthy(body:find("<name>DOLBY AUDIO-DD+ +NEURAL:X</name>", 1, true))
		end)

		it("is the same text every time", function()
			assert.are.equal(body, surround.capability())
		end)
	end)
end)
