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

	describe("spacing", function()
		it("sends the first command at once and adds the CR", function()
			q:push("MV45", { kind = "volume" })
			assert.are.same({ { 0, "MV45\r" } }, sent)
		end)

		it("spaces following commands by 100 ms by default", function()
			q:push("A", { kind = "set" })
			q:push("B", { kind = "set" })
			q:push("C", { kind = "set" })
			assert.are.equal(1, #sent)
			assert.are.equal(2, q:size())
			clock.advance(99)
			assert.are.equal(1, #sent)
			clock.advance(1)
			assert.are.equal(2, #sent)
			clock.advance(100)
			assert.are.same({ { 0, "A\r" }, { 100, "B\r" }, { 200, "C\r" } }, sent)
			assert.are.equal(0, q:size())
		end)

		it("honours a custom spacing", function()
			q = new_queue({ spacing_ms = 250 })
			q:push("A", {})
			q:push("B", {})
			clock.advance(249)
			assert.are.equal(1, #sent)
			clock.advance(1)
			assert.are.equal(250, sent[2][1])
		end)

		it("raises a spacing below 50 ms to 50 ms", function()
			q = new_queue({ spacing_ms = 10 })
			q:push("A", {})
			q:push("B", {})
			clock.advance(49)
			assert.are.equal(1, #sent)
			clock.advance(1)
			assert.are.equal(50, sent[2][1])
		end)

		it("sends at once when the queue was idle for at least the spacing", function()
			q:push("A", {})
			clock.advance(100)
			q:push("B", {})
			assert.are.same({ { 0, "A\r" }, { 100, "B\r" } }, sent)
		end)

		it("delays a command pushed before the spacing has passed", function()
			q:push("A", {})
			clock.advance(60)
			q:push("B", {})
			assert.are.equal(1, #sent)
			clock.advance(39)
			assert.are.equal(1, #sent)
			clock.advance(1)
			assert.are.same({ { 0, "A\r" }, { 100, "B\r" } }, sent)
		end)

		it("leaves no timer behind once drained", function()
			q:push("A", {})
			q:push("B", {})
			clock.advance(100)
			clock.advance(100)
			assert.are.equal(0, clock.pending())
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
				clock.advance(3999)
				assert.are.equal(1, #sent, cmd)
				clock.advance(1)
				assert.are.equal(2, #sent, cmd)
				assert.are.equal(4000, sent[2][1], cmd)
			end
		end)

		it("does not pause after a power command that is not ON", function()
			for _, cmd in ipairs({ "PWSTANDBY", "ZMOFF", "Z2OFF", "PW?" }) do
				clock = make_clock()
				sent = {}
				q = new_queue()
				q:push(cmd, { kind = "power" })
				q:push("MV45", { kind = "volume" })
				clock.advance(100)
				assert.are.equal(2, #sent, cmd)
				assert.are.equal(100, sent[2][1], cmd)
			end
		end)

		it("does not pause after an ON command of another kind", function()
			q:push("MUON", { kind = "set" })
			q:push("MV45", { kind = "volume" })
			clock.advance(100)
			assert.are.equal(2, #sent)
		end)

		it("honours power_pause_ms", function()
			q = new_queue({ power_pause_ms = 2500 })
			q:push("PWON", { kind = "power" })
			q:push("PW?", { kind = "query" })
			clock.advance(2499)
			assert.are.equal(1, #sent)
			clock.advance(1)
			assert.are.equal(2, #sent)
		end)

		it("waits 1250 ms after an input command, as Denon's driver does (#47)", function()
			q:push("SIGAME", { kind = "input" })
			q:push("MV45", { kind = "volume" })
			clock.advance(1249)
			assert.are.equal(1, #sent)
			clock.advance(1)
			assert.are.same({ { 0, "SIGAME\r" }, { 1250, "MV45\r" } }, sent)
		end)

		it("honours input_pause_ms", function()
			q = new_queue({ input_pause_ms = 400 })
			q:push("SIGAME", { kind = "input" })
			q:push("MV45", { kind = "volume" })
			clock.advance(399)
			assert.are.equal(1, #sent)
			clock.advance(1)
			assert.are.equal(2, #sent)
		end)

		it("applies the pause only to the command after, then returns to the spacing", function()
			q:push("SIGAME", { kind = "input" })
			q:push("A", {})
			q:push("B", {})
			clock.advance(1250)
			assert.are.equal(2, #sent)
			clock.advance(100)
			assert.are.equal(3, #sent)
			assert.are.equal(1350, sent[3][1])
		end)

		it(":pause(ms) holds the next send", function()
			q:push("A", {})
			q:pause(500)
			q:push("B", {})
			clock.advance(499)
			assert.are.equal(1, #sent)
			clock.advance(1)
			assert.are.equal(2, #sent)
		end)

		it(":pause(ms) never shortens a longer wait", function()
			q:push("SIGAME", { kind = "input" })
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
			assert.are.equal(2, q:size())
			clock.advance(1000)
			assert.are.same({ "FIRST\r", "MV45\r", "SIGAME\r" }, lines())
		end)

		it("keeps different keys apart", function()
			q:push("FIRST", {})
			q:push("MV40", { key = "main.vol" })
			q:push("Z240", { key = "zone2.vol" })
			assert.are.equal(2, q:size())
		end)

		it("never coalesces entries without a key", function()
			q:push("FIRST", {})
			q:push("PW?", { kind = "query" })
			q:push("PW?", { kind = "query" })
			assert.are.equal(2, q:size())
		end)

		it("takes the meta of the newest push", function()
			q:push("FIRST", {})
			q:push("PWSTANDBY", { key = "p", kind = "power" })
			q:push("PWON", { key = "p", kind = "power" })
			q:push("SIGAME", { kind = "input" })
			clock.advance(100)
			assert.are.equal("PWON\r", sent[2][2])
			clock.advance(3999)
			assert.are.equal(2, #sent)
			clock.advance(1)
			assert.are.equal(3, #sent)
		end)

		it("does not touch a command that was already sent", function()
			q:push("MV40", { key = "vol" })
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
			allow = true
			q:kick()
			assert.are.same({ "A\r" }, lines())
		end)

		it("still coalesces while held", function()
			allow = false
			q:push("MV40", { key = "vol" })
			q:push("MV45", { key = "vol" })
			assert.are.equal(1, q:size())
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
			assert.are.equal(1, #sent)
		end)

		it(":clear() keeps the spacing owed for the next push", function()
			q:push("A", {})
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
		assert.are.same({ "A\r" }, out)
		clock.advance(100)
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
		q:push("MV?", { key = "probe:MV?", kind = "query", low = true })
		q:push("MU?", { key = "probe:MU?", kind = "query", low = true })
		q:push("MV40", { key = "MV", kind = "volume" })
		advance(1000)
		assert.are.same({ "SI?\r", "MV40\r", "MV?\r", "MU?\r" }, sent)
	end)
end)
