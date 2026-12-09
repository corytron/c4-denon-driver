-- RealAVR: replay of the avrsim fixture through the real-Lua harness (docs/avrsim-model.md).
-- Copyright 2026 Cory Fair. Apache-2.0.

local harness = require("helpers.avrsim_harness")
local cases = require("fixtures.avrsim_cases")

describe("avrsim harness", function()
	for _, case in ipairs(cases) do
		it("replays " .. case.name, function()
			assert.are.equal(case.expected, harness.run(case.scenario))
		end)
	end

	it("models every query of the connect read", function()
		local session = require("dn.session")
		local known = {}
		for _, q in ipairs(harness.MODEL_QUERIES) do
			known[q] = true
		end
		for q in pairs(harness.FIXED) do
			known[q] = true
		end
		local probe = {}
		for _, q in ipairs(session.PROBE) do
			probe[q] = true
			assert.is_true(known[q] == true, "unmodelled probe query " .. q)
		end
		for q in pairs(known) do
			assert.is_true(probe[q] == true, "modelled query not probed: " .. q)
		end
	end)

	it("is deterministic and does not leak state between runs", function()
		local scenario = cases[1].scenario
		local first = harness.run(scenario)
		assert.are.equal(first, harness.run(scenario))
		assert.are.equal(first .. first, harness.run(scenario .. scenario))
	end)

	it("adds comment lines only in trace mode", function()
		local plain = harness.run(cases[1].scenario)
		local traced = harness.run(cases[1].scenario, { trace = true })
		assert.is_nil(plain:find("\n# ", 1, true))
		local stripped = {}
		for line in traced:gmatch("[^\n]+") do
			if line:sub(1, 2) ~= "# " then
				stripped[#stripped + 1] = line
			end
		end
		assert.are.equal(plain, table.concat(stripped, "\n") .. "\n")
	end)
end)
