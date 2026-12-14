-- Specs for dn.volume (stage2-design 2): caps, level/half conversion, MV text, steps.

local volume = require("dn.volume")

describe("dn.volume", function()
	describe("cap_half", function()
		local rows = {
			-- max_db, mvmax, expected
			{ 0, nil, 160 },
			{ 0, 80, 160 },
			{ 0, 60, 120 },
			{ 0, 60.5, 121 },
			{ -10, nil, 140 },
			{ -10, 80, 140 },
			{ -10, 50, 100 },
			{ 18, nil, 196 },
			{ 18, 98, 196 },
			{ 20, nil, 196 },
			{ -40, nil, 80 },
			{ -80, nil, 0 },
			{ -90, nil, 0 },
			{ 0, -5, 0 },
			{ 0, 120, 160 },
			{ nil, nil, 160 },
		}
		for _, r in ipairs(rows) do
			it(("max_db %s mvmax %s -> %d"):format(tostring(r[1]), tostring(r[2]), r[3]), function()
				assert.are.equal(r[3], volume.cap_half(r[1], r[2]))
			end)
		end

		it("limits only by the property when mvmax is nil", function()
			assert.are.equal(120, volume.cap_half(-20, nil))
		end)

		it("takes the receiver limit when it is below the property", function()
			assert.are.equal(100, volume.cap_half(0, 50))
		end)

		it("clamps to 0 and 196", function()
			assert.are.equal(196, volume.cap_half(100, nil))
			assert.are.equal(0, volume.cap_half(-200, nil))
		end)
	end)

	describe("level_to_half / half_to_level (the stock driver's scale, #18)", function()
		local rows = {
			-- level, cap, half
			{ 0, 160, 0 },
			{ 80, 160, 160 },
			{ 100, 160, 160 },
			{ 50, 160, 100 },
			{ 1, 160, 2 },
			{ 33, 196, 66 },
			{ 98, 196, 196 },
			{ 100, 196, 196 },
			{ 150, 196, 196 },
			{ 90, 179, 179 },
			{ 50, 0, 0 },
			{ -5, 160, 0 },
		}
		for _, r in ipairs(rows) do
			it(("level %d cap %d -> half %d"):format(r[1], r[2], r[3]), function()
				assert.are.equal(r[3], volume.level_to_half(r[1], r[2]))
			end)
		end

		it("reports the whole-dB MV number, +18 dB as 100", function()
			assert.are.equal(0, volume.half_to_level(0, 160))
			assert.are.equal(80, volume.half_to_level(160, 160))
			assert.are.equal(45, volume.half_to_level(91, 160))
			assert.are.equal(97, volume.half_to_level(195, 196))
			assert.are.equal(100, volume.half_to_level(196, 196))
			assert.are.equal(100, volume.half_to_level(250, 196))
			assert.are.equal(0, volume.half_to_level(-4, 160))
		end)

		it("reads an MV 99 (or 99.5) as level 0, as the stock driver does (#52)", function()
			assert.are.equal(0, volume.half_to_level(198, 196))
			assert.are.equal(0, volume.half_to_level(199, 196))
			assert.are.equal(100, volume.half_to_level(196, 196))
		end)

		it("does not scale the report by the cap", function()
			assert.are.equal(25, volume.half_to_level(50, 0))
			assert.are.equal(25, volume.half_to_level(50, 196))
		end)

		it("round-trips every level up to the cap, for every cap", function()
			for cap = 0, 196 do
				for level = 0, 100 do
					local half = volume.level_to_half(level, cap)
					assert.is_true(half >= 0 and half <= cap)
					local want = math.min(level, 98, math.floor(cap / 2))
					local back = volume.half_to_level(half, cap)
					assert.are.equal(want >= 98 and 100 or want, back, ("cap %d level %d"):format(cap, level))
				end
			end
		end)
	end)

	describe("ramp_factor (#52)", function()
		local rows = {
			-- half-step, step dB, factor
			{ 0, 0.5, 4 }, { 80, 0.5, 4 }, { 81, 0.5, 2 }, -- up to MV 40: x4 for 0.5 dB
			{ 0, 1, 3 }, { 80, 1, 3 }, { 81, 1, 2 }, -- x3 for 1 dB
			{ 40, 2, 3 }, { 80, 2, 3 }, -- and for 2 dB
			{ 100, 0.5, 2 }, { 140, 1, 2 }, { 140, 2, 2 }, -- up to MV 70: x2
			{ 141, 0.5, 1 }, { 141, 1, 1 }, { 160, 2, 1 }, { 196, 1, 1 }, -- above 70: plain
		}
		for _, r in ipairs(rows) do
			it(("half %d, step %s dB -> x%d"):format(r[1], tostring(r[2]), r[3]), function()
				assert.are.equal(r[3], volume.ramp_factor(r[1], r[2]))
			end)
		end

		it("makes the bigger step the receiver sees", function()
			local half = volume.to_half(30)
			local got = volume.step(half, 0.5 * volume.ramp_factor(half, 0.5), 1, 160)
			assert.are.equal(volume.to_half(32), got)
		end)
	end)

	describe("to_half / from_half", function()
		local rows = { { 0, 0 }, { 45.5, 91 }, { 45, 90 }, { 80, 160 }, { 98, 196 }, { 0.5, 1 } }
		for _, r in ipairs(rows) do
			it(("%s <-> %d"):format(tostring(r[1]), r[2]), function()
				assert.are.equal(r[2], volume.to_half(r[1]))
				assert.are.equal(r[1], volume.from_half(r[2]))
			end)
		end
	end)

	describe("text", function()
		local rows = {
			{ 0, "00" },
			{ 1, "005" },
			{ 2, "01" },
			{ 18, "09" },
			{ 90, "45" },
			{ 91, "455" },
			{ 160, "80" },
			{ 161, "805" },
			{ 195, "975" },
			{ 196, "98" },
		}
		for _, r in ipairs(rows) do
			it(("half %d -> %q"):format(r[1], r[2]), function()
				assert.are.equal(r[2], volume.text(r[1]))
			end)
		end

		it("writes even halves as two digits and odd halves as three", function()
			for half = 0, 196 do
				local t = volume.text(half)
				assert.are.equal(half % 2 == 0 and 2 or 3, #t, "half " .. half)
				-- the text is receiver units: "455" is 45.5, "45" is 45
				local mv = #t == 3 and tonumber(t) / 10 or tonumber(t)
				assert.are.equal(half, volume.to_half(mv))
			end
		end)
	end)

	describe("step", function()
		local rows = {
			-- half, step_db, dir, cap, expected
			{ 80, 1, 1, 160, 82 },
			{ 80, 1, -1, 160, 78 },
			{ 80, 0.5, 1, 160, 81 },
			{ 80, 0.5, -1, 160, 79 },
			{ 80, 2, 1, 160, 84 },
			{ 80, 2, -1, 160, 76 },
			{ 160, 1, 1, 160, 160 },
			{ 159, 1, 1, 160, 160 },
			{ 159, 0.5, 1, 160, 160 },
			{ 0, 1, -1, 160, 0 },
			{ 1, 1, -1, 160, 0 },
			{ 0, 0.5, -1, 160, 0 },
			{ 170, 1, 1, 160, 160 },
			{ 170, 1, -1, 160, 160 },
		}
		for _, r in ipairs(rows) do
			it(("half %d %+d x %s dB cap %d -> %d"):format(r[1], r[3], tostring(r[2]), r[4], r[5]), function()
				assert.are.equal(r[5], volume.step(r[1], r[2], r[3], r[4]))
			end)
		end

		it("stays unchanged at the cap going up and at 0 going down", function()
			assert.are.equal(120, volume.step(120, 1, 1, 120))
			assert.are.equal(0, volume.step(0, 2, -1, 120))
		end)
	end)
end)
