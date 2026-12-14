-- RealAVR: specs for dn.surround, the surround mode lists (docs/surround-design.md SM1-SM4, D20).
-- Copyright 2026 Cory Fair. Apache-2.0.

local surround = require("dn.surround")

-- the ids of the first list (113 entries, D19): the 16 the stock driver also lists, then 30001 up in list order
local STOCK_IDS = {
	["MATRIX"] = 21603, ["JAZZ CLUB"] = 21604, ["ROCK ARENA"] = 21605, ["STEREO"] = 21606,
	["VIDEO GAME"] = 21607, ["VIRTUAL"] = 21608, ["MONO MOVIE"] = 21609, ["DIRECT"] = 21618,
	["DOLBY DIGITAL"] = 21619, ["DTS SURROUND"] = 21620, ["MOVIE"] = 21630, ["MUSIC"] = 21631,
	["GAME"] = 21632, ["AUTO"] = 21633, ["PURE DIRECT"] = 21695, ["MCH STEREO"] = 21697,
}

local NAVIGATOR_NAMES = {
	"Direct", "Pure Direct", "Stereo", "Auto", "Dolby Digital", "DTS Surround", "Multi Ch Stereo", "Rock Arena",
	"Jazz Club", "Mono Movie", "Matrix", "Video Game", "Virtual", "Dolby Surround", "DTS Neural:X",
	"DTS Virtual:X", "Quick Select 1", "Quick Select 2", "Quick Select 3", "Quick Select 4",
	"Zone 2 Quick Select 1", "Zone 2 Quick Select 2", "Zone 2 Quick Select 3", "Zone 2 Quick Select 4",
}

-- what the research doc (section 2, class D) says the X2600H never selects
local NEVER = {
	"DOLBY PRO LOGIC", "DOLBY PLII MV", "DOLBY PLII MS", "DOLBY PLII GM", "DOLBY PL2X C", "DOLBY PL2X M",
	"DOLBY PL2Z H", "DOLBY D EX", "DOLBY D+PL2X C", "DOLBY D+ +NEO:X G", "DOLBY HD+EX", "DOLBY HD+PL2Z H",
	"DOLBY AUDIO-DD+NEURAL:X", "DOLBY AUDIO-DD+ +NEURAL:X", "DOLBY AUDIO-TRUEHD+NEURAL:X", "DTS NEO:6 C",
	"DTS NEO:X G", "DTS+PL2X C", "DTS+NEO:6", "DTS HD+PL2Z H", "DTS HD+NEO:X C", "DTS96 ES MTRX",
	"DTS ES MTRX+NEURAL:X", "DTS ES DSCRT+NEURAL:X", "DTS ES 8CH DSCRT", "M CH IN+DOLBY EX", "M CH IN+PL2X C",
	"M CH IN+PL2Z H", "M CH IN+NEO:X M",
}

local function by_wire(list, wire)
	for _, m in ipairs(list) do
		if m.wire == wire then
			return m
		end
	end
end

local function names_of(list)
	local out = {}
	for i, m in ipairs(list) do
		out[i] = m.name
	end
	return out
end

describe("dn.surround", function()
	describe("the Navigator list (SM1)", function()
		it("holds the model's modes in order, then the eight Quick Selects", function()
			assert.are.same(NAVIGATOR_NAMES, names_of(surround.NAVIGATOR))
			assert.are.equal(24, #surround.NAVIGATOR)
		end)

		it("keeps the ids of the modes that stay", function()
			for wire, id in pairs(STOCK_IDS) do
				local m = by_wire(surround.NAVIGATOR, wire)
				if m then
					assert.are.equal(id, m.id, wire)
				end
			end
			assert.are.equal(30009, by_wire(surround.NAVIGATOR, "DOLBY AUDIO-DSUR").id)
			assert.are.equal(30051, by_wire(surround.NAVIGATOR, "NEURAL:X").id)
			assert.are.equal(30052, by_wire(surround.NAVIGATOR, "VIRTUAL:X").id)
		end)

		it("takes fresh ids for the Quick Selects, clear of everything the first list used", function()
			for i, q in ipairs(surround.QUICK_SELECTS) do
				assert.are.equal(31000 + i, q.id)
				assert.is_true(q.id > 30097)
			end
			assert.are.equal(8, #surround.QUICK_SELECTS)
			assert.are.equal("MSQUICK3", by_wire(surround.QUICK_SELECTS, "MSQUICK3").wire)
			assert.are.equal("Z2QUICK4", surround.QUICK_SELECTS[8].wire)
		end)

		it("has no Movie, Music, Game, tone shortcut or unselectable mode", function()
			for _, m in ipairs(surround.NAVIGATOR) do
				assert.is_truthy(m.kind == "mode" or m.kind == "quick", m.name)
				assert.is_nil(m.name:find("Tone", 1, true))
			end
		end)

		it("has unique ids and names", function()
			local ids, names = {}, {}
			for _, m in ipairs(surround.NAVIGATOR) do
				assert.is_nil(ids[m.id])
				assert.is_nil(names[m.name])
				ids[m.id], names[m.name] = true, true
			end
		end)
	end)

	describe("the Set Surround Mode list (SM2)", function()
		it("starts with the Navigator modes and adds the decoders and combinations", function()
			for i = 1, 16 do
				assert.are.equal(NAVIGATOR_NAMES[i], surround.MODES[i].name)
			end
			assert.are.equal(42, #surround.MODES)
			for _, w in ipairs({ "DOLBY ATMOS", "DTS+NEURAL:X", "MULTI CH IN", "MULTI CH IN 7.1", "DTS ES DSCRT6.1",
				"DTS:X", "DTS HD MSTR", "DOLBY AUDIO-TRUEHD+DSUR", "M CH IN+NEURAL:X" }) do
				assert.is_truthy(by_wire(surround.MODES, w), w)
			end
		end)

		it("has unique ids, wire names and names, and every wire in upper case", function()
			local ids, wires, names = {}, {}, {}
			for _, m in ipairs(surround.MODES) do
				assert.is_nil(ids[m.id], "duplicate id " .. m.id)
				assert.is_nil(wires[m.wire], "duplicate wire " .. m.wire)
				assert.is_nil(names[m.name], "duplicate name " .. m.name)
				ids[m.id], wires[m.wire], names[m.name] = true, true, true
				assert.are.equal(m.wire, m.wire:upper())
				assert.are.equal("mode", m.kind)
			end
		end)

		it("leaves out every mode the model does not have, Movie, Music, Game and the Quick Selects", function()
			for _, w in ipairs(NEVER) do
				assert.is_nil(by_wire(surround.MODES, w), w)
			end
			for _, m in ipairs(surround.MODES) do
				assert.is_nil(m.wire:find("IMAX", 1, true), m.wire)
				assert.is_nil(m.wire:find("AURO", 1, true), m.wire)
				assert.is_nil(m.wire:find("QUICK", 1, true), m.wire)
				assert.are_not.equal("MOVIE", m.wire)
				assert.are_not.equal("WIDE SCREEN", m.wire)
			end
		end)

		it("marks the modes that need particular speakers", function()
			local needs = {}
			for _, m in ipairs(surround.MODES) do
				if m.needs then
					needs[m.wire] = m.needs
				end
			end
			assert.are.same({
				["VIRTUAL:X"] = "no_height", ["DTS+VIRTUAL:X"] = "no_height", ["DTS HD+VIRTUAL:X"] = "no_height",
				["DTS:X+VIRTUAL:X"] = "no_height", ["M CH IN+VIRTUAL:X"] = "no_height",
				["DTS ES DSCRT6.1"] = "surround_back", ["DTS ES MTRX6.1"] = "surround_back",
				["MULTI CH IN 7.1"] = "surround_back", ["DOLBY AUDIO-DSUR"] = "more_than_front",
			}, needs)
		end)
	end)

	describe("ids (D19)", function()
		it("never gives one id to two things, and every id is the first list's", function()
			local seen = {}
			local function check(list)
				for _, r in ipairs(list) do
					assert.is_nil(seen[r.id], "duplicate id " .. r.id .. " " .. r.name)
					seen[r.id] = true
				end
			end
			check(surround.MODES)
			check(surround.CATEGORIES)
			check(surround.QUICK_SELECTS)
			check(surround.RETIRED)
			for wire, id in pairs(STOCK_IDS) do
				local m = by_wire(surround.MODES, wire) or by_wire(surround.CATEGORIES, wire)
					or by_wire(surround.RETIRED, wire)
				if m then
					assert.are.equal(id, m.id, wire)
				end
			end
		end)

		it("accounts for all 113 entries of the first list", function()
			local aliased = 0
			for id = 30001, 30097 do
				local r = surround.by_id(id)
				if r and r.id ~= id then
					aliased = aliased + 1
				end
			end
			-- 42 listed + 3 categories + 61 retired + 7 twin spellings = 113
			assert.are.equal(42, #surround.MODES)
			assert.are.equal(3, #surround.CATEGORIES)
			assert.are.equal(61, #surround.RETIRED)
			assert.are.equal(7, aliased)
		end)

		it("reserves the id of every retired entry and refuses to command it", function()
			for _, r in ipairs(surround.RETIRED) do
				assert.are.equal("retired", surround.by_id(r.id).kind)
				assert.is_nil(surround.command(r.id), r.wire)
			end
		end)

		it("retires exactly what the research says the X2600H never selects", function()
			for _, w in ipairs(NEVER) do
				assert.are.equal("retired", surround.find(w).kind, w)
			end
		end)

		it("sends an old twin id to the listed mode it stands for", function()
			assert.are.equal("DOLBY AUDIO-DSUR", surround.by_id(surround.find("DOLBY SURROUND").id).wire)
			assert.are.equal("DOLBY AUDIO-TRUEHD", surround.by_id(surround.find("DOLBY HD").id).wire)
		end)
	end)

	describe("by_id", function()
		it("finds a record by number or numeric text", function()
			assert.are.equal("MOVIE", surround.by_id(21630).wire)
			assert.are.equal("category", surround.by_id("21630").kind)
			assert.are.equal("quick", surround.by_id(31005).kind)
			assert.are.equal("MULTI CH IN", surround.by_id(by_wire(surround.MODES, "MULTI CH IN").id).wire)
		end)

		it("returns nil for an unknown id", function()
			assert.is_nil(surround.by_id(1))
			assert.is_nil(surround.by_id(30098))
			assert.is_nil(surround.by_id(31009))
			assert.is_nil(surround.by_id(nil))
			assert.is_nil(surround.by_id("x"))
		end)
	end)

	describe("by_name (what Programming stored)", function()
		it("finds the current names, the categories and the Quick Selects, ignoring case", function()
			assert.are.equal(30052, surround.by_name("DTS Virtual:X").id)
			assert.are.equal(21630, surround.by_name("movie").id)
			assert.are.equal(31006, surround.by_name("Zone 2 Quick Select 2").id)
		end)

		it("finds a name or wire text the first list showed", function()
			assert.are.equal(21697, surround.by_name("MCH Stereo").id)
			assert.are.equal(30052, surround.by_name("VIRTUAL:X").id)
			assert.are.equal("retired", surround.by_name("DOLBY PL2X C").kind)
			assert.are.equal("DOLBY AUDIO-DSUR", surround.by_name("DOLBY SURROUND").wire)
		end)

		it("is nil for a name nothing used", function()
			assert.is_nil(surround.by_name("Quadraphonic"))
			assert.is_nil(surround.by_name(nil))
		end)
	end)

	describe("find and resolve (SM4, SM7)", function()
		it("resolves every listed wire name to its own mode", function()
			for _, m in ipairs(surround.MODES) do
				assert.are.equal(m, surround.resolve(m.wire))
			end
		end)

		it("ignores case and surrounding blanks", function()
			assert.are.equal(21606, surround.resolve("  stereo ").id)
		end)

		it("maps the aliases, S1 spellings included", function()
			assert.are.equal(21618, surround.resolve("DSD DIRECT").id)
			assert.are.equal(21695, surround.resolve("DSD PURE DIRECT").id)
			assert.are.equal("MULTI CH IN 7.1", surround.resolve("7.1IN").wire)
			assert.are.equal("DOLBY AUDIO-DSUR", surround.resolve("DOLBY SURROUND").wire)
			assert.are.equal("DOLBY AUDIO-DD+DSUR", surround.resolve("DOLBY D+DS").wire)
			assert.are.equal("DOLBY AUDIO-TRUEHD", surround.resolve("DOLBY HD").wire)
			assert.are.equal("DOLBY DIGITAL", surround.resolve("DOLBY AUDIO-DD").wire)
		end)

		it("still names a retired entry exactly (SM4)", function()
			local r = surround.find("DOLBY PL2X C")
			assert.are.equal("retired", r.kind)
			assert.are.equal("DOLBY PL2X C", r.name)
			assert.are.equal("retired", surround.find("DOLBY AUDIO-DD+ +NERUAL:X").kind) -- the sheet's typo
		end)

		it("resolves a retired name to the listed decoder it starts with (SM7)", function()
			local cases = {
				["DOLBY PL2X C"] = "DOLBY AUDIO-DSUR", ["DOLBY PRO LOGIC"] = "DOLBY AUDIO-DSUR",
				["DOLBY D+PL2X C"] = "DOLBY DIGITAL", ["DOLBY D EX"] = "DOLBY DIGITAL",
				["DOLBY D+ +NEO:X G"] = "DOLBY AUDIO-DD+", ["DOLBY AUDIO-DD+ +NEURAL:X"] = "DOLBY AUDIO-DD+",
				["DOLBY HD+PL2X M"] = "DOLBY AUDIO-TRUEHD", ["DTS HD+PL2X C"] = "DTS HD",
				["DTS+PL2Z H"] = "DTS SURROUND", ["DTS NEO:6 C"] = "DTS SURROUND", ["DTS96 ES MTRX"] = "DTS96/24",
				["DTS ES MTRX+NEURAL:X"] = "DTS ES MTRX6.1", ["DTS ES 8CH DSCRT"] = "DTS ES DSCRT6.1",
				["M CH IN+PL2X C"] = "MULTI CH IN", ["M CH IN+DOLBY EX"] = "MULTI CH IN",
			}
			for text, want in pairs(cases) do
				assert.are.equal(want, surround.resolve(text).wire, text)
			end
		end)

		it("resolves every retired name to some listed mode", function()
			for _, r in ipairs(surround.RETIRED) do
				local m = surround.resolve(r.wire)
				assert.is_truthy(m, r.wire)
				assert.are.equal("mode", m.kind)
			end
		end)

		it("resolves Movie, Music and Game, the Quick Selects and anything unknown to nothing", function()
			assert.is_nil(surround.resolve("MOVIE"))
			assert.is_nil(surround.resolve("MSQUICK1"))
			assert.is_nil(surround.resolve("ALL ZONE STEREO"))
			assert.is_nil(surround.resolve("WIDE SCREEN"))
			assert.is_nil(surround.resolve("IMAX DTS"))
			assert.is_nil(surround.resolve(""))
			assert.is_nil(surround.resolve(nil))
			assert.is_nil(surround.resolve(5))
		end)

		it("lists the aliases of a mode as the reports the receiver may send", function()
			assert.are.same({ "DIRECT", "DSD DIRECT" }, surround.reports(surround.by_id(21618)))
			assert.are.same({ "DOLBY AUDIO-DSUR", "DOLBY SURROUND" }, surround.reports(surround.find("DOLBY AUDIO-DSUR")))
			assert.are.same({ "STEREO" }, surround.reports(surround.by_id(21606)))
		end)
	end)

	describe("command", function()
		it("is MS plus the wire text for a mode and a category, the Quick Select command for a Quick Select", function()
			assert.are.equal("MSMOVIE", surround.command(21630))
			assert.are.equal("MSPURE DIRECT", surround.command(21695))
			assert.are.equal("MSDTS+NEURAL:X", surround.command(by_wire(surround.MODES, "DTS+NEURAL:X").id))
			assert.are.equal("MSQUICK1", surround.command(31001))
			assert.are.equal("Z2QUICK4", surround.command(31008))
		end)

		it("is nil for an unknown id and for a retired entry", function()
			assert.is_nil(surround.command(7))
			assert.is_nil(surround.command(surround.find("DOLBY PL2X C").id))
		end)

		it("has the next and previous commands", function()
			assert.are.equal("MSRIGHT", surround.NEXT)
			assert.are.equal("MSLEFT", surround.PREVIOUS)
		end)
	end)

	describe("capability", function()
		local body = surround.capability()

		it("is one surround_mode element per Navigator entry, with id and name, and no separators", function()
			local n = 0
			local pos = 1
			for id, name, stop in body:gmatch("<surround_mode><id>(%d+)</id><name>([^<]*)</name></surround_mode>()") do
				n = n + 1
				assert.are.equal(surround.NAVIGATOR[n].id, tonumber(id))
				assert.are.equal(surround.NAVIGATOR[n].name, name)
				pos = stop
			end
			assert.are.equal(#surround.NAVIGATOR, n)
			assert.are.equal(#body + 1, pos)
		end)

		it("shows the Navigator names", function()
			assert.is_truthy(body:find("<surround_mode><id>21697</id><name>Multi Ch Stereo</name></surround_mode>", 1, true))
			assert.is_truthy(body:find("<surround_mode><id>31005</id><name>Zone 2 Quick Select 1</name>", 1, true))
			assert.is_nil(body:find("<name>Movie</name>", 1, true))
		end)

		it("is the same text every time", function()
			assert.are.equal(body, surround.capability())
		end)
	end)
	describe("echo of an upmixer (#57 review M2)", function()
		it("accepts the upmixer with the stream's decoder in front, and nothing else", function()
			local dsur = surround.echo(surround.find("DOLBY AUDIO-DSUR"))
			assert.is_true(dsur("DOLBY AUDIO-DSUR"))
			assert.is_true(dsur("DOLBY AUDIO-DD+DSUR"))
			assert.is_true(dsur("DOLBY SURROUND"))
			assert.is_false(dsur("DOLBY DIGITAL"))
			local vx = surround.echo(surround.find("VIRTUAL:X"))
			assert.is_true(vx("DTS HD+VIRTUAL:X"))
			assert.is_false(vx("VIRTUAL"))
			assert.is_true(surround.echo(surround.find("NEURAL:X"))("DTS HD+NEURAL:X"))
		end)

		it("keeps the plain list for every other mode", function()
			assert.are.equal("table", type(surround.echo(surround.find("STEREO"))))
		end)
	end)

	describe("navigator_entry (SM7, #57 review M1)", function()
		it("gives every Set Surround Mode entry an id the Navigator list holds", function()
			local nav = {}
			for _, m in ipairs(surround.NAVIGATOR) do
				nav[m.id] = true
			end
			for _, m in ipairs(surround.MODES) do
				local e = surround.navigator_entry(m)
				assert.is_truthy(e, m.wire)
				assert.is_true(nav[e.id], m.wire)
			end
		end)
	end)
end)
