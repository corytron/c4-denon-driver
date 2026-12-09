-- RealAVR: dn.ambient spec (docs/ambient-panel-design.md). Copyright 2026 Cory Fair. Apache-2.0.

local ambient = require("dn.ambient")

local DAY = 86400000
local HOUR = 3600000

describe("dn.ambient", function()
	local t, timers, stored, shown, sets, logs, enabled, blocked, provider, binds, unbinds
	local st, link, a

	local function advance(ms)
		local target = t + ms
		while true do
			local best
			for _, h in ipairs(timers) do
				if h.live and h.at <= target and (not best or h.at < best.at) then
					best = h
				end
			end
			if not best then
				break
			end
			best.live = false
			t = best.at
			best.fn()
		end
		t = target
	end

	local session = {
		link_state = function()
			return link
		end,
		state = function()
			return {
				get = function(_, p)
					return st[p]
				end,
			}
		end,
		set = function(_, cmd, meta, path, expected)
			sets[#sets + 1] = { cmd = cmd, key = meta.key, path = path, expected = expected }
		end,
	}

	local function new()
		a = ambient.new({
			now = function()
				return t
			end,
			after = function(ms, fn)
				local h = { at = t + ms, fn = fn, live = true }
				timers[#timers + 1] = h
				return {
					cancel = function()
						h.live = false
					end,
				}
			end,
			log = {
				info = function(m)
					logs[#logs + 1] = m
				end,
				debug = function(m)
					logs[#logs + 1] = m
				end,
			},
		}, {
			session = function()
				return session
			end,
			blocked = function()
				return blocked
			end,
			store = {
				get = function(k)
					return stored[k]
				end,
				set = function(k, v)
					stored[k] = v
				end,
			},
			show = function(s)
				shown = s
			end,
			bound_provider = function()
				return provider
			end,
			bind = function(p, o)
				binds[#binds + 1] = { p, o }
				provider = p
			end,
			unbind = function()
				unbinds = unbinds + 1
				provider = nil
			end,
			enabled = function()
				return enabled
			end,
		})
	end

	local function reading(level, group)
		return a:command({ GROUP = group or "77", LEVEL = tostring(level), TARGET = "1" })
	end

	-- bound to device 77, past the settle window, range learned from 3 and 200
	local function learned()
		a:binding(true, 77, 400)
		advance(ambient.SETTLE_MS)
		reading(3)
		reading(200)
		sets = {}
	end

	before_each(function()
		t = 10 * DAY
		timers, stored, sets, logs, binds, unbinds = {}, {}, {}, {}, {}, 0
		shown, provider = nil, nil
		enabled, blocked, link = true, false, "connected"
		st = { ["unit.power"] = "on", ["settings.DIM"] = "BRI" }
		new()
	end)

	describe("verdict (AL7)", function()
		it("splits the range in thirds", function()
			assert.are.equal("Dark", ambient.verdict(0.5, 0, 3))
			assert.are.equal("Dim", ambient.verdict(1.5, 0, 3))
			assert.are.equal("Bright", ambient.verdict(2.5, 0, 3))
		end)

		it("needs span/12 past a boundary to change", function()
			-- b1 = 1, h = 0.25
			assert.are.equal("Dark", ambient.verdict(1.2, 0, 3, "Dark"))
			assert.are.equal("Dim", ambient.verdict(1.3, 0, 3, "Dark"))
			assert.are.equal("Dim", ambient.verdict(0.8, 0, 3, "Dim"))
			assert.are.equal("Dark", ambient.verdict(0.7, 0, 3, "Dim"))
			assert.are.equal("Bright", ambient.verdict(1.8, 0, 3, "Bright"))
			assert.are.equal("Dim", ambient.verdict(1.7, 0, 3, "Bright"))
		end)
	end)

	describe("readings that count (AL3)", function()
		it("ignores everything while nothing is bound", function()
			assert.is_false(reading(10))
			assert.are.equal("Not bound", shown or a:status())
		end)

		it("ignores the first message within 5 s of a bind, then counts", function()
			a:binding(true, 77, 400)
			assert.is_false(reading(0))
			assert.is_true(reading(10))
		end)

		it("counts a reading after the settle window", function()
			a:binding(true, 77, 400)
			advance(ambient.SETTLE_MS)
			assert.is_true(reading(10))
		end)

		it("ignores a foreign, missing or overlong GROUP and a bad LEVEL", function()
			a:binding(true, 77, 400)
			advance(ambient.SETTLE_MS)
			assert.is_false(reading(10, "78"))
			assert.is_false(a:command({ LEVEL = "10" }))
			assert.is_false(reading(10, string.rep("7", 40)))
			assert.is_false(reading(256))
			assert.is_false(reading("1.5"))
			assert.is_false(reading("x"))
			assert.is_false(a:command(nil))
			assert.is_nil(a.level)
		end)

		it("forgets the device on unbind", function()
			learned()
			a:binding(false)
			assert.are.equal("Not bound", shown)
			assert.is_false(reading(10))
		end)

		it("persists the source output on bind", function()
			a:binding(true, 77, 412)
			assert.are.equal("77:412", stored[ambient.SOURCE_KEY])
		end)
	end)

	describe("learning and acting (AL5-AL13)", function()
		it("learns until the range spans a factor of 4", function()
			a:binding(true, 77, 400)
			advance(ambient.SETTLE_MS)
			reading(10)
			assert.are.equal("10 (learning)", shown)
			reading(20)
			assert.are.equal(0, #sets)
			reading(60)
			assert.is_false(a.learning)
		end)

		it("steps through Dark, Dim and Bright", function()
			learned()
			reading(3)
			assert.are.same({ cmd = "DIM DAR", key = "ambient:DIM", path = "settings.DIM", expected = "DAR" }, sets[1])
			st["settings.DIM"] = "DAR"
			a:on_change("settings.DIM", "DAR")
			reading(20)
			assert.are.equal("DIM DIM", sets[2].cmd)
			st["settings.DIM"] = "DIM"
			a:on_change("settings.DIM", "DIM")
			reading(200)
			assert.are.equal("DIM BRI", sets[3].cmd)
			assert.is_false(a.paused)
		end)

		it("never sends Off and never resends what the receiver shows", function()
			learned()
			reading(200)
			assert.are.equal(0, #sets)
			for _, s in ipairs(sets) do
				assert.are_not.equal("DIM OFF", s.cmd)
			end
		end)

		it("persists the range by day and keeps 7 days", function()
			learned()
			assert.is_string(stored[ambient.RANGE_KEY])
			advance(8 * DAY)
			reading(50)
			local lo, hi = a:range()
			assert.are.equal(lo, hi) -- older days dropped
			new() -- a driver restart reads the stored range back
			local lo2 = a:range()
			assert.is_true(math.abs(lo2 - lo) < 0.001)
		end)

		it("ages a Dark verdict out to Bright after 6 h", function()
			learned()
			reading(3)
			st["settings.DIM"] = "DAR"
			a:on_change("settings.DIM", "DAR")
			advance(6 * HOUR)
			assert.are.equal("DIM BRI", sets[#sets].cmd)
			assert.are.equal("3: Bright", shown)
		end)

		it("sends nothing while off, standby, offline, blocked or disabled", function()
			learned()
			for _, setup in ipairs({
				function()
					st["unit.power"] = "standby"
				end,
				function()
					link = "lost"
				end,
				function()
					blocked = true
				end,
				function()
					enabled = false
				end,
			}) do
				st["unit.power"], link, blocked, enabled = "on", "connected", false, true
				st["settings.DIM"] = "BRI"
				a.base = nil
				reading(200)
				setup()
				reading(3)
			end
			assert.are.equal(0, #sets)
		end)

		it("applies at power-on, at probe end and when enabled", function()
			learned()
			st["unit.power"] = "standby"
			reading(3)
			assert.are.equal(0, #sets)
			st["unit.power"] = "on"
			a:on_change("unit.power", "on")
			assert.are.equal(1, #sets)
			sets = {}
			a:on_probe_done()
			assert.are.equal(1, #sets) -- the receiver still shows BRI
			enabled = false
			sets = {}
			a:on_probe_done()
			assert.are.equal(0, #sets)
			enabled = true
			a:set_enabled()
			assert.are.equal(1, #sets)
		end)
	end)

	describe("manual change (AL14)", function()
		it("pauses on a change it did not send, until the next power-on", function()
			learned()
			reading(3)
			st["settings.DIM"] = "DAR"
			a:on_change("settings.DIM", "DAR") -- our echo
			assert.is_false(a.paused)
			advance(10000)
			st["settings.DIM"] = "BRI"
			a:on_change("settings.DIM", "BRI") -- by hand
			assert.is_true(a.paused)
			assert.are.equal("3: Dark, paused (manual change)", shown)
			sets = {}
			reading(3)
			reading(20)
			assert.are.equal(0, #sets)
			a:on_change("unit.power", "on")
			assert.is_false(a.paused)
			assert.are.equal(1, #sets)
		end)

		it("takes a late echo of an earlier send as its own (#26 review)", function()
			learned() -- the panel shows BRI
			advance(10000)
			reading(20) -- sends DIM DIM
			reading(3) -- sends DIM DAR before the first echo
			assert.are.equal(2, #sets)
			a:on_change("settings.DIM", "DIM") -- late echo of the first
			a:on_change("settings.DIM", "DAR")
			assert.is_false(a.paused)
		end)

		it("does not count the first DIM value it ever sees (#26 review)", function()
			st["settings.DIM"] = nil -- the connect read never got DIM
			learned()
			advance(10000)
			a:on_change("settings.DIM", "DAR")
			assert.is_false(a.paused)
			a:on_change("settings.DIM", "BRI")
			assert.is_true(a.paused)
		end)

		it("counts a report of its own value after the echo window", function()
			learned()
			reading(3) -- sends DIM DAR
			a:on_change("settings.DIM", "DAR")
			advance(ambient.ECHO_WINDOW_MS + 1000)
			a:on_change("settings.DIM", "BRI")
			assert.is_true(a.paused)
		end)

		it("does not count a report within 5 s of power-on", function()
			learned()
			a:on_change("unit.power", "on")
			a:on_change("settings.DIM", "DIM")
			assert.is_false(a.paused)
		end)

		it("clears the pause when the property is turned on again", function()
			learned()
			advance(10000)
			a:on_change("settings.DIM", "BRI")
			a:on_change("settings.DIM", "DAR")
			assert.is_true(a.paused)
			a:set_enabled()
			assert.is_false(a.paused)
		end)
	end)

	describe("re-bind (AL4)", function()
		it("binds the dealer's device again 30 s after late init with the stored output", function()
			provider = 77
			stored[ambient.SOURCE_KEY] = "77:412"
			a:late_init()
			advance(ambient.REBIND_MS - 1)
			assert.are.equal(0, unbinds)
			advance(1)
			assert.are.equal(1, unbinds)
			assert.are.same({ { 77, 412 } }, binds)
			assert.is_false(reading(0)) -- the bind's first message
		end)

		it("re-binds nothing when no output was recorded for that device, and says so", function()
			provider = 78
			stored[ambient.SOURCE_KEY] = "77:412"
			a:late_init()
			advance(ambient.REBIND_MS)
			assert.are.equal(0, unbinds)
			assert.are.same({}, binds)
			assert.is_truthy(shown:find("connect the sensor again once", 1, true))
			a:binding(true, 78, 202) -- the dealer connects it again
			assert.are.equal("78:202", stored[ambient.SOURCE_KEY])
			assert.is_nil(shown:find("connect the sensor again", 1, true))
		end)

		it("binds nothing the dealer did not bind", function()
			a:late_init()
			advance(ambient.REBIND_MS)
			assert.are.equal(0, unbinds)
			assert.are.same({}, binds)
			assert.are.equal("Not bound", shown)
		end)

		it("binds nothing when the dealer unbound in the meantime", function()
			provider = 77
			a:late_init()
			provider = nil
			advance(ambient.REBIND_MS)
			assert.are.same({}, binds)
		end)
	end)
end)
