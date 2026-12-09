-- Specs for dn.inputs (stage2-design 1 and 3): the source table, lookups, resolve and notifications.

local inputs = require("dn.inputs")

local ROWS = {
	-- n, name, code, video, audio
	{ 1, "CBL/SAT", "SAT/CBL", 1001, 3001 },
	{ 2, "DVD", "DVD", 1002, 3002 },
	{ 3, "Blu-ray", "BD", 1003, 3003 },
	{ 4, "Game", "GAME", 1004, 3004 },
	{ 5, "Media Player", "MPLAY", 1005, 3005 },
	{ 6, "AUX1", "AUX1", 1006, 3006 },
	{ 7, "AUX2", "AUX2", 1007, 3007 },
	{ 8, "TV Audio", "TV", 1008, 3008 },
	{ 9, "CD", "CD", 1009, 3009 },
	{ 10, "Phono", "PHONO", nil, 3010 },
	{ 11, "Tuner", "TUNER", nil, 3011 },
	{ 12, "HEOS Music", "NET", nil, 3012 },
	{ 13, "Bluetooth", "BT", nil, 3013 },
}

describe("dn.inputs", function()
	it("has the 13 sources of the table, in order", function()
		assert.are.equal(#ROWS, #inputs.SOURCES)
		for i, r in ipairs(ROWS) do
			local s = inputs.SOURCES[i]
			assert.are.same({ r[1], r[2], r[3], r[4], r[5] }, { s.n, s.name, s.code, s.video, s.audio })
		end
	end)

	for _, r in ipairs(ROWS) do
		describe(r[2], function()
			it("is found by code", function()
				assert.are.equal(inputs.SOURCES[r[1]], inputs.by_code(r[3]))
			end)

			it("is found by audio binding", function()
				assert.are.equal(inputs.SOURCES[r[1]], inputs.by_binding(r[5]))
			end)

			it("is found by video binding only when it has video", function()
				if r[4] then
					assert.are.equal(inputs.SOURCES[r[1]], inputs.by_binding(r[4]))
				end
			end)

			it("builds the main and zone 2 commands", function()
				local s = inputs.SOURCES[r[1]]
				assert.are.equal("SI" .. r[3], inputs.command("main", s))
				assert.are.equal("Z2" .. r[3], inputs.command("zone2", s))
			end)

			it("notifies main with video only when it has video", function()
				local s = inputs.SOURCES[r[1]]
				local expected = { { INPUT = r[5], OUTPUT = 4000 } }
				if r[4] then
					expected[2] = { INPUT = r[4], OUTPUT = 2000 }
				end
				assert.are.same(expected, inputs.notifications("main", s))
			end)

			it("notifies zone 2 with audio only", function()
				local s = inputs.SOURCES[r[1]]
				assert.are.same({ { INPUT = r[5], OUTPUT = 4001 } }, inputs.notifications("zone2", s))
			end)
		end)
	end

	describe("by_binding", function()
		it("accepts video ids", function()
			assert.are.equal("Blu-ray", inputs.by_binding(1003).name)
			assert.are.equal("CD", inputs.by_binding(1009).name)
		end)

		it("accepts audio ids", function()
			assert.are.equal("Phono", inputs.by_binding(3010).name)
			assert.are.equal("Bluetooth", inputs.by_binding(3013).name)
		end)

		it("accepts string ids", function()
			assert.are.equal("Game", inputs.by_binding("1004").name)
		end)

		it("returns nil for unknown ids", function()
			for _, id in ipairs({ 0, 1010, 1000, 3014, 3000, 4011, 2000, 7000, "x" }) do
				assert.is_nil(inputs.by_binding(id), tostring(id))
			end
			assert.is_nil(inputs.by_binding(nil))
		end)
	end)

	describe("by_code", function()
		it("returns nil for an unknown code", function()
			assert.is_nil(inputs.by_code("NOPE"))
			assert.is_nil(inputs.by_code(""))
		end)
	end)

	describe("resolve", function()
		local heos = inputs.by_code("NET")
		local bt = inputs.by_code("BT")
		local game = inputs.by_code("GAME")

		it("returns the last source for NET when it is HEOS Music", function()
			assert.are.equal(heos, inputs.resolve("NET", heos))
		end)

		it("returns the last source for NET when it is Bluetooth (R37)", function()
			assert.are.equal(bt, inputs.resolve("NET", bt))
		end)

		it("returns nil for NET with no last", function()
			assert.is_nil(inputs.resolve("NET", nil))
		end)

		it("returns nil for NET when last is some other source", function()
			assert.is_nil(inputs.resolve("NET", game))
		end)

		it("returns Bluetooth for BT whatever last is", function()
			assert.are.equal(bt, inputs.resolve("BT", nil))
			assert.are.equal(bt, inputs.resolve("BT", heos))
			assert.are.equal(bt, inputs.resolve("BT", game))
		end)

		it("returns by_code for every other code", function()
			for _, s in ipairs(inputs.SOURCES) do
				if s.code ~= "NET" and s.code ~= "BT" then
					assert.are.equal(s, inputs.resolve(s.code, nil))
					assert.are.equal(s, inputs.resolve(s.code, heos))
				end
			end
		end)

		it("returns nil for an unknown code", function()
			assert.is_nil(inputs.resolve("NOPE", nil))
			assert.is_nil(inputs.resolve("NOPE", heos))
		end)
	end)

	describe("notifications", function()
		it("sends audio then video for a main source with video", function()
			local list = inputs.notifications("main", inputs.by_code("BD"))
			assert.are.same({ { INPUT = 3003, OUTPUT = 4000 }, { INPUT = 1003, OUTPUT = 2000 } }, list)
		end)

		it("sends audio only for a main source without video", function()
			assert.are.same({ { INPUT = 3011, OUTPUT = 4000 } }, inputs.notifications("main", inputs.by_code("TUNER")))
		end)

		it("sends audio only for zone 2, even for a source with video", function()
			assert.are.same({ { INPUT = 3003, OUTPUT = 4001 } }, inputs.notifications("zone2", inputs.by_code("BD")))
		end)
	end)
end)
