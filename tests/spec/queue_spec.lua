-- Specs for dn.queue (session-design 5.1), on a virtual clock written in this file.

local queue = require("dn.queue")

local function make_clock()
	local c = { t = 0, timers = {}, seq = 0 }
	function c.now()
		return c.t
	end
	function c.after(ms, fn)
		c.seq = c.seq + 1
		local h = { at = c.t + ms, fn = fn, seq = c.seq, live = true }
		function h:cancel()
			self.live = false
		end
		c.timers[#c.timers + 1] = h
		return h
	end
	function c.advance(ms)
		local target = c.t + ms
		while true do
			local best, bi
			for i, h in ipairs(c.timers) do
				local earlier = not best or h.at < best.at or (h.at == best.at and h.seq < best.seq)
				if h.live and h.at <= target and earlier then
					best, bi = h, i
				end
			end
			if not best then
				break
			end
			table.remove(c.timers, bi)
			if best.at > c.t then
				c.t = best.at
			end
			best.live = false
			best.fn()
		end
		c.t = target
	end
	function c.pending()
		local n = 0
		for _, h in ipairs(c.timers) do
			if h.live then
				n = n + 1
			end
		end
		return n
	end
	return c
end

describe("dn.queue", function()
	local clock, sent, q, allow

	-- sent entries are { time, line }
	local function new_queue(opts)
		opts = opts or {}
		opts.spacing_ms = opts.spacing_ms or 100
		opts.send = function(line)
			sent[#sent + 1] = { clock.now(), line }
		end
		opts.can_send = opts.can_send or function()
			return allow
		end
		local noop = function() end
		return queue.new({ now = clock.now, after = clock.after, log = { info = noop, debug = noop } }, opts)
	end

	local function lines()
		local out = {}
		for _, s in ipairs(sent) do
			out[#out + 1] = s[2]
		end
		return out
	end

	before_each(function()
		clock = make_clock()
		sent = {}
		allow = true
		q = new_queue()
	end)

	-- Every test but the defaults one runs at 100 ms spacing; the first command after idle waits it too (PF1).
	describe("spacing", function()
		it("defaults to 250 ms (PF1, #50)", function()
			q = queue.new({ now = clock.now, after = clock.after }, {
				send = function(line)
					sent[#sent + 1] = { clock.now(), line }
				end,
			})
			q:push("A", {})
			q:push("B", {})
			clock.advance(249)
			assert.are.equal(0, #sent)
			clock.advance(1)
			assert.are.same({ { 250, "A\r" } }, sent)
			clock.advance(249)
			assert.are.equal(1, #sent)
			clock.advance(1)
			assert.are.same({ { 250, "A\r" }, { 500, "B\r" } }, sent)
		end)

		it("makes the first command after idle wait the spacing, and adds the CR (PF1)", function()
			q:push("MV45", { kind = "volume" })
			assert.are.equal(0, #sent)
			clock.advance(99)
			assert.are.equal(0, #sent)
			clock.advance(1)
			assert.are.same({ { 100, "MV45\r" } }, sent)
		end)

		it("makes a command pushed after a quiet spell wait the spacing again (PF1)", function()
			q:push("A", {})
			clock.advance(500)
			q:push("B", {})
			clock.advance(99)
			assert.are.equal(1, #sent)
			clock.advance(1)
			assert.are.same({ { 100, "A\r" }, { 600, "B\r" } }, sent)
		end)

		it("spaces following commands by the spacing", function()
			q:push("A", { kind = "set" })
			q:push("B", { kind = "set" })
			q:push("C", { kind = "set" })
			assert.are.equal(3, q:size())
			clock.advance(99)
			assert.are.equal(0, #sent)
			clock.advance(1)
			assert.are.equal(1, #sent)
			clock.advance(99)
			assert.are.equal(1, #sent)
			clock.advance(1)
			clock.advance(100)
			assert.are.same({ { 100, "A\r" }, { 200, "B\r" }, { 300, "C\r" } }, sent)
			assert.are.equal(0, q:size())
		end)

		it("honours a custom spacing", function()
			q = new_queue({ spacing_ms = 400 })
			q:push("A", {})
			q:push("B", {})
			clock.advance(400)
			clock.advance(399)
			assert.are.equal(1, #sent)
			clock.advance(1)
			assert.are.equal(800, sent[2][1])
		end)

		it("raises a spacing below 50 ms to 50 ms", function()
			q = new_queue({ spacing_ms = 10 })
			q:push("A", {})
			q:push("B", {})
			clock.advance(49)
			assert.are.equal(0, #sent)
			clock.advance(1)
			clock.advance(49)
			assert.are.equal(1, #sent)
			clock.advance(1)
			assert.are.equal(100, sent[2][1])
		end)

		it("lowers a spacing above 2500 ms to 2500 ms", function()
			q = new_queue({ spacing_ms = 9000 })
			q:push("A", {})
			clock.advance(2499)
			assert.are.equal(0, #sent)
			clock.advance(1)
			assert.are.equal(1, #sent)
		end)

		it("delays a command pushed before the spacing has passed", function()
			q:push("A", {})
			clock.advance(100)
			clock.advance(60)
			q:push("B", {})
			assert.are.equal(1, #sent)
			clock.advance(39)
			assert.are.equal(1, #sent)
			clock.advance(1)
			assert.are.same({ { 100, "A\r" }, { 200, "B\r" } }, sent)
		end)

		it("leaves no timer behind once drained", function()
			q:push("A", {})
			q:push("B", {})
			clock.advance(100)
			clock.advance(100)
			assert.are.equal(0, clock.pending())
		end)
	end)

	describe("live timing (PF2, #50)", function()
		it("takes a new spacing for the commands after, with no reconnect", function()
			q:push("A", {})
			q:push("B", {})
			q:push("C", {})
			clock.advance(100)
			q:set_timing({ spacing_ms = 300 })
			clock.advance(299)
			assert.are.equal(1, #sent)
			clock.advance(1)
			assert.are.same({ { 100, "A\r" }, { 400, "B\r" } }, sent)
			clock.advance(300)
			assert.are.equal(700, sent[3][1])
		end)

		it("shortens a wait that is already running", function()
			q = new_queue({ spacing_ms = 2000 })
			q:push("A", {})
			q:push("B", {})
			clock.advance(2000)
			clock.advance(500)
			q:set_timing({ spacing_ms = 600 })
			assert.are.equal(1, #sent)
			clock.advance(99)
			assert.are.equal(1, #sent)
			clock.advance(1)
			assert.are.same({ { 2000, "A\r" }, { 2600, "B\r" } }, sent)
		end)

		it("sends at once when the new spacing has already passed", function()
			q = new_queue({ spacing_ms = 2000 })
			q:push("A", {})
			q:push("B", {})
			clock.advance(2000)
			clock.advance(300)
			q:set_timing({ spacing_ms = 100 })
			assert.are.same({ { 2000, "A\r" }, { 2300, "B\r" } }, sent)
		end)

		it("takes the input and power pauses live", function()
			q:push("SIGAME", { kind = "input" })
			q:push("MV45", { kind = "volume" })
			clock.advance(100)
			q:set_timing({ input_pause_ms = 400 })
			clock.advance(399)
			assert.are.equal(1, #sent)
			clock.advance(1)
			assert.are.same({ { 100, "SIGAME\r" }, { 500, "MV45\r" } }, sent)

			clock = make_clock()
			sent = {}
			q = new_queue()
			q:push("PWON", { kind = "power" })
			q:push("MV45", { kind = "volume" })
			clock.advance(100)
			q:set_timing({ power_pause_ms = 1500 })
			clock.advance(1499)
			assert.are.equal(1, #sent)
			clock.advance(1)
			assert.are.equal(1600, sent[2][1])
		end)

		it("keeps a field it is not given", function()
			q:set_timing({ input_pause_ms = 700 })
			q:set_timing({ spacing_ms = 150 })
			q:push("SIGAME", { kind = "input" })
			q:push("MV45", { kind = "volume" })
			clock.advance(150)
			clock.advance(699)
			assert.are.equal(1, #sent)
			clock.advance(1)
			assert.are.equal(850, sent[2][1])
		end)

		it("clamps the spacing like the constructor", function()
			q:set_timing({ spacing_ms = 7000 })
			q:push("A", {})
			clock.advance(2499)
			assert.are.equal(0, #sent)
			clock.advance(1)
			assert.are.equal(1, #sent)
			q:set_timing({ spacing_ms = 5 })
			q:push("B", {})
			clock.advance(49)
			assert.are.equal(1, #sent)
			clock.advance(1)
			assert.are.equal(2, #sent)
		end)

		it("does not lose a :pause", function()
			q:push("A", {})
			clock.advance(100)
			q:pause(1000)
			q:push("B", {})
			q:set_timing({ spacing_ms = 50 })
			clock.advance(999)
			assert.are.equal(1, #sent)
			clock.advance(1)
			assert.are.equal(2, #sent)
		end)
	end)

	describe("pauses", function()
		it("waits 4000 ms after a power command ending in ON, as Denon's driver does (#47)", function()
			for _, cmd in ipairs({ "PWON", "ZMON", "Z2ON" }) do
				clock = make_clock()
				sent = {}
				q = new_queue()
				q:push(cmd, { kind = "power" })
				q:push("SIGAME", { kind = "input" })
				clock.advance(4099)
				assert.are.equal(1, #sent, cmd)
				clock.advance(1)
				assert.are.equal(2, #sent, cmd)
				assert.are.equal(4100, sent[2][1], cmd)
			end
		end)

		it("does not pause after a power command that is not ON", function()
			for _, cmd in ipairs({ "PWSTANDBY", "ZMOFF", "Z2OFF", "PW?" }) do
				clock = make_clock()
				sent = {}
				q = new_queue()
				q:push(cmd, { kind = "power" })
				q:push("MV45", { kind = "volume" })
				clock.advance(200)
				assert.are.equal(2, #sent, cmd)
				assert.are.equal(200, sent[2][1], cmd)
			end
		end)

		it("does not pause after an ON command of another kind", function()
			q:push("MUON", { kind = "set" })
			q:push("MV45", { kind = "volume" })
			clock.advance(200)
			assert.are.equal(2, #sent)
		end)

		it("honours power_pause_ms", function()
			q = new_queue({ power_pause_ms = 2500 })
			q:push("PWON", { kind = "power" })
			q:push("PW?", { kind = "query" })
			clock.advance(2599)
			assert.are.equal(1, #sent)
			clock.advance(1)
			assert.are.equal(2, #sent)
		end)

		it("waits 1250 ms after an input command, as Denon's driver does (#47)", function()
			q:push("SIGAME", { kind = "input" })
			q:push("MV45", { kind = "volume" })
			clock.advance(1349)
			assert.are.equal(1, #sent)
			clock.advance(1)
			assert.are.same({ { 100, "SIGAME\r" }, { 1350, "MV45\r" } }, sent)
		end)

		it("honours input_pause_ms", function()
			q = new_queue({ input_pause_ms = 400 })
			q:push("SIGAME", { kind = "input" })
			q:push("MV45", { kind = "volume" })
			clock.advance(499)
			assert.are.equal(1, #sent)
			clock.advance(1)
			assert.are.equal(2, #sent)
		end)

		it("applies the pause only to the command after, then returns to the spacing", function()
			q:push("SIGAME", { kind = "input" })
			q:push("A", {})
			q:push("B", {})
			clock.advance(1350)
			assert.are.equal(2, #sent)
			clock.advance(100)
			assert.are.equal(3, #sent)
			assert.are.equal(1450, sent[3][1])
		end)

		it("sends an input that repeats the zone's input without the input pause (PF3, #39)", function()
			q:push("SIGAME", { kind = "input", key = "SI", repeat_input = true })
			q:push("MV45", { kind = "volume" })
			clock.advance(199)
			assert.are.equal(1, #sent)
			clock.advance(1)
			assert.are.same({ { 100, "SIGAME\r" }, { 200, "MV45\r" } }, sent)
		end)

		it("keeps the input pause for an input that is not a repeat (PF3)", function()
			q:push("SIGAME", { kind = "input", repeat_input = false })
			q:push("MV45", { kind = "volume" })
			clock.advance(1249)
			assert.are.equal(1, #sent)
		end)

		it("holds the next command for a command's own pause_ms (PF5)", function()
			q:push("TMAN", { kind = "input", key = "TM", pause_ms = 2000 })
			q:push("MV45", { kind = "volume" })
			clock.advance(2099)
			assert.are.equal(1, #sent)
			clock.advance(1)
			assert.are.same({ { 100, "TMAN\r" }, { 2100, "MV45\r" } }, sent)
		end)

		it("waits the longer of the kind's pause and pause_ms (PF5)", function()
			q:push("TMAN", { kind = "input", pause_ms = 1250 })
			q:push("A", {})
			q:push("PWON", { kind = "power", pause_ms = 500 })
			q:push("B", {})
			clock.advance(1349)
			assert.are.equal(1, #sent)
			clock.advance(1)
			clock.advance(100)
			assert.are.equal(3, #sent)
			clock.advance(3999)
			assert.are.equal(3, #sent)
			clock.advance(1)
			assert.are.equal(4, #sent)
		end)

		it("applies pause_ms only to the command after, then returns to the spacing (PF5)", function()
			q:push("TMFM", { pause_ms = 2000 })
			q:push("A", {})
			q:push("B", {})
			clock.advance(2100)
			clock.advance(100)
			assert.are.same({ { 100, "TMFM\r" }, { 2100, "A\r" }, { 2200, "B\r" } }, sent)
		end)

		it(":pause(ms) holds the next send", function()
			q:push("A", {})
			clock.advance(100)
			q:pause(500)
			q:push("B", {})
			clock.advance(499)
			assert.are.equal(1, #sent)
			clock.advance(1)
			assert.are.equal(2, #sent)
		end)

		it(":pause(ms) never shortens a longer wait", function()
			q:push("SIGAME", { kind = "input" })
			clock.advance(100)
			q:pause(100)
			q:push("B", {})
			clock.advance(1249)
			assert.are.equal(1, #sent)
			clock.advance(1)
			assert.are.equal(2, #sent)
		end)

		it(":pause(ms) works on an idle queue", function()
			q:pause(300)
			q:push("A", {})
			assert.are.equal(0, #sent)
			clock.advance(300)
			assert.are.same({ { 300, "A\r" } }, sent)
		end)
	end)

	describe("coalescing", function()
		it("replaces a waiting entry with the same key in place", function()
			q:push("FIRST", {})
			q:push("MV40", { key = "vol", kind = "volume" })
			q:push("SIGAME", { kind = "input" })
			q:push("MV42", { key = "vol", kind = "volume" })
			q:push("MV45", { key = "vol", kind = "volume" })
			assert.are.equal(3, q:size())
			clock.advance(1000)
			assert.are.same({ "FIRST\r", "MV45\r", "SIGAME\r" }, lines())
		end)

		it("keeps different keys apart", function()
			q:push("FIRST", {})
			q:push("MV40", { key = "main.vol" })
			q:push("Z240", { key = "zone2.vol" })
			assert.are.equal(3, q:size())
		end)

		it("never coalesces entries without a key", function()
			q:push("FIRST", {})
			q:push("PW?", { kind = "query" })
			q:push("PW?", { kind = "query" })
			assert.are.equal(3, q:size())
		end)

		it("takes the meta of the newest push", function()
			q:push("FIRST", {})
			q:push("PWSTANDBY", { key = "p", kind = "power" })
			q:push("PWON", { key = "p", kind = "power" })
			q:push("SIGAME", { kind = "input" })
			clock.advance(200)
			assert.are.equal("PWON\r", sent[2][2])
			clock.advance(3999)
			assert.are.equal(2, #sent)
			clock.advance(1)
			assert.are.equal(3, #sent)
		end)

		it("does not touch a command that was already sent", function()
			q:push("MV40", { key = "vol" })
			clock.advance(100)
			q:push("MV45", { key = "vol" })
			assert.are.equal(1, #sent)
			assert.are.equal(1, q:size())
			clock.advance(100)
			assert.are.same({ "MV40\r", "MV45\r" }, lines())
		end)
	end)

	describe("can_send", function()
		it("holds the queue while can_send() is false", function()
			allow = false
			q:push("A", {})
			q:push("B", {})
			clock.advance(5000)
			assert.are.equal(0, #sent)
			assert.are.equal(2, q:size())
		end)

		it("resumes by itself once can_send() turns true", function()
			allow = false
			q:push("A", {})
			q:push("B", {})
			clock.advance(1000)
			allow = true
			clock.advance(100)
			assert.are.equal(1, #sent)
			clock.advance(100)
			assert.are.same({ "A\r", "B\r" }, lines())
		end)

		it(":kick() sends at once when can_send() turns true", function()
			allow = false
			q:push("A", {})
			clock.advance(100)
			allow = true
			q:kick()
			assert.are.same({ "A\r" }, lines())
		end)

		it("still coalesces while held", function()
			allow = false
			q:push("MV40", { key = "vol" })
			q:push("MV45", { key = "vol" })
			assert.are.equal(1, q:size())
			clock.advance(100)
			allow = true
			q:kick()
			assert.are.same({ "MV45\r" }, lines())
		end)
	end)

	describe("clear and stop", function()
		it(":clear() drops waiting entries and their timer", function()
			q:push("A", {})
			q:push("B", {})
			q:push("C", {})
			q:clear()
			assert.are.equal(0, q:size())
			assert.are.equal(0, clock.pending())
			clock.advance(1000)
			assert.are.equal(0, #sent)
		end)

		it(":clear() keeps the spacing owed for the next push", function()
			q:push("A", {})
			clock.advance(100)
			q:clear()
			q:push("B", {})
			assert.are.equal(1, #sent)
			clock.advance(100)
			assert.are.same({ "A\r", "B\r" }, lines())
		end)

		it(":clear() works on a held queue", function()
			allow = false
			q:push("A", {})
			q:clear()
			allow = true
			clock.advance(1000)
			assert.are.equal(0, #sent)
		end)

		it(":stop() cancels the timer", function()
			q:push("A", {})
			q:push("B", {})
			q:stop()
			assert.are.equal(0, clock.pending())
		end)
	end)

	it("copes with a push made from inside the send callback", function()
		local out = {}
		local q2
		q2 = queue.new({ now = clock.now, after = clock.after }, {
			send = function(line)
				out[#out + 1] = line
				if line == "A\r" then
					q2:push("B", {})
				end
			end,
		})
		q2:push("A", {})
		clock.advance(250)
		assert.are.same({ "A\r" }, out)
		clock.advance(250)
		assert.are.same({ "A\r", "B\r" }, out)
	end)
end)

describe("dn.queue background reads (#12)", function()
	it("sends a Control4 command ahead of waiting low-priority reads", function()
		local t, timers, sent = 0, {}, {}
		local deps = {
			now = function()
				return t
			end,
			after = function(ms, fn)
				local h = { at = t + ms, fn = fn }
				function h.cancel()
					h.fn = nil
				end
				table.insert(timers, h)
				return h
			end,
		}
		local function advance(ms)
			local stop = t + ms
			while true do
				table.sort(timers, function(a, b)
					return a.at < b.at
				end)
				local h = timers[1]
				if not h or h.at > stop then
					break
				end
				table.remove(timers, 1)
				t = h.at
				if h.fn then
					h.fn()
				end
			end
			t = stop
		end
		local q = require("dn.queue").new(deps, {
			spacing_ms = 100,
			send = function(d)
				table.insert(sent, d)
			end,
		})
		q:push("SI?", { key = "probe:SI?", kind = "query", low = true })
		advance(100)
		q:push("MV?", { key = "probe:MV?", kind = "query", low = true })
		q:push("MU?", { key = "probe:MU?", kind = "query", low = true })
		q:push("MV40", { key = "MV", kind = "volume" })
		advance(1000)
		assert.are.same({ "SI?\r", "MV40\r", "MV?\r", "MU?\r" }, sent)
	end)
end)

-- FU1 (#11): the wall clock stepping backwards (NTP at boot) must not stretch a wait.
describe("dn.queue after a clock step back (FU1)", function()
	local clock, sent, q

	-- The wall clock jumps back by `ms`; the timers already armed are durations and keep their time left.
	local function step_back(ms)
		clock.t = clock.t - ms
		for _, h in ipairs(clock.timers) do
			h.at = h.at - ms
		end
	end

	before_each(function()
		clock = make_clock()
		sent = {}
		local noop = function() end
		q = queue.new({ now = clock.now, after = clock.after, log = { info = noop, debug = noop } }, {
			spacing_ms = 100,
			power_pause_ms = 1000,
			input_pause_ms = 500,
			send = function(line)
				sent[#sent + 1] = line
			end,
		})
	end)

	it("sends the next command within the spacing owed, whatever the step", function()
		q:push("A", { key = "a", kind = "set" })
		clock.advance(100)
		assert.are.same({ "A\r" }, sent)
		q:push("B", { key = "b", kind = "set" })
		step_back(60000)
		clock.advance(99)
		assert.are.equal(1, #sent)
		clock.advance(1)
		assert.are.same({ "A\r", "B\r" }, sent)
	end)

	it("keeps the power pause but no more, after a step back", function()
		q:push("ZMON", { key = "z", kind = "power" })
		clock.advance(100)
		q:push("MV40", { key = "v", kind = "volume" })
		step_back(600000)
		clock.advance(999)
		assert.are.equal(1, #sent)
		clock.advance(1)
		assert.are.same({ "ZMON\r", "MV40\r" }, sent)
	end)

	it("keeps a pause_ms of its own but no more, after a step back", function()
		q:push("TMAN", { key = "t", kind = "input", pause_ms = 2000 })
		clock.advance(100)
		q:push("TFAN", { key = "f", kind = "set" })
		step_back(30000)
		clock.advance(1999)
		assert.are.equal(1, #sent)
		clock.advance(1)
		assert.are.equal(2, #sent)
	end)

	it("keeps an explicit pause but no more, after a step back", function()
		q:pause(2000)
		q:push("A", { key = "a", kind = "set" })
		step_back(45000)
		clock.advance(1999)
		assert.are.equal(0, #sent)
		clock.advance(1)
		assert.are.same({ "A\r" }, sent)
	end)

	it("still waits the full gap when the clock does not step", function()
		q:push("A", { key = "a", kind = "set" })
		clock.advance(100)
		q:push("B", { key = "b", kind = "set" })
		clock.advance(99)
		assert.are.equal(1, #sent)
		clock.advance(1)
		assert.are.equal(2, #sent)
	end)

	it("calls meta.on_sent once the command is written, not when it is pushed", function()
		local calls = 0
		q:push("PW?", { key = "hb", kind = "query", on_sent = function()
			calls = calls + 1
		end })
		assert.are.equal(0, calls)
		clock.advance(100)
		assert.are.same({ "PW?\r" }, sent)
		assert.are.equal(1, calls)
	end)
end)
