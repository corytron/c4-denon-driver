-- Specs for dn.link (session-design 5.2), on a virtual clock and a minimal line splitter written in this file.

local link = require("dn.link")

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

local function make_splitter()
	local buf = ""
	return {
		feed = function(_, chunk)
			buf = buf .. chunk
			local out = {}
			while true do
				local i = buf:find("\r", 1, true)
				if not i then
					break
				end
				local line = buf:sub(1, i - 1)
				buf = buf:sub(i + 1)
				if line ~= "" then
					out[#out + 1] = line
				end
			end
			return out
		end,
	}
end

describe("dn.link", function()
	local clock, calls, states, lines, connected_n, l

	local function count(name)
		local n = 0
		for _, c in ipairs(calls) do
			if c == name then
				n = n + 1
			end
		end
		return n
	end

	local function sent_data()
		local out = {}
		for _, c in ipairs(calls) do
			local d = c:match("^send:(.*)$")
			if d then
				out[#out + 1] = d
			end
		end
		return out
	end

	local function state_names()
		local out = {}
		for _, s in ipairs(states) do
			out[#out + 1] = s[1]
		end
		return out
	end

	local function last_detail()
		return states[#states][2]
	end

	local function new_link()
		clock = make_clock()
		calls, states, lines, connected_n = {}, {}, {}, 0
		local net = {
			connect = function()
				calls[#calls + 1] = "connect"
			end,
			disconnect = function()
				calls[#calls + 1] = "disconnect"
			end,
			send = function(data)
				calls[#calls + 1] = "send:" .. data
			end,
		}
		l = link.new({ now = clock.now, after = clock.after, log = { info = function() end, debug = function() end } }, net, {
			parser = make_splitter(),
			on_state = function(s, d)
				states[#states + 1] = { s, d }
			end,
			on_line = function(line)
				lines[#lines + 1] = line
			end,
			on_connected = function()
				connected_n = connected_n + 1
			end,
		})
	end

	local function go_online()
		l:status("ONLINE")
	end

	-- start, then bring the link online
	local function connect_up()
		l:start()
		go_online()
	end

	before_each(new_link)

	describe("connecting", function()
		it("starts idle", function()
			assert.are.equal("idle", l:state())
		end)

		it("connects on start", function()
			l:start()
			assert.are.equal("connecting", l:state())
			assert.are.equal(1, count("connect"))
		end)

		it("goes connected on ONLINE and reports each state change once", function()
			connect_up()
			assert.are.equal("connected", l:state())
			assert.are.same({ "connecting", "connected" }, state_names())
		end)

		it("ignores a second start", function()
			l:start()
			l:start()
			assert.are.equal(1, count("connect"))
		end)

		it("ignores status before start", function()
			go_online()
			assert.are.equal("idle", l:state())
		end)

		it("ignores an OFFLINE while connecting (a restart's stale disconnect, #11) and still times out", function()
			l:start()
			l:status("OFFLINE")
			assert.are.equal("connecting", l:state())
			go_online()
			assert.are.equal("connected", l:state())
		end)

		it("leaves a connect that only ever answers OFFLINE to the connect timeout", function()
			l:start()
			l:status("OFFLINE")
			clock.advance(10000)
			assert.are.equal("lost", l:state())
		end)

		it("adopts an ONLINE that arrives while a reconnect is pending", function()
			l:start()
			l:status("OFFLINE")
			go_online()
			assert.are.equal("connected", l:state())
			clock.advance(5000)
			assert.are.equal(1, count("connect"))
		end)
	end)

	describe("connect timeout", function()
		it("goes lost after 10 000 ms without ONLINE and disconnects", function()
			l:start()
			clock.advance(9999)
			assert.are.equal("connecting", l:state())
			clock.advance(1)
			assert.are.equal("lost", l:state())
			assert.are.equal(1, count("disconnect"))
		end)

		it("reconnects after 5 000 ms", function()
			l:start()
			clock.advance(10000)
			clock.advance(4999)
			assert.are.equal(1, count("connect"))
			clock.advance(1)
			assert.are.equal(2, count("connect"))
			assert.are.equal("connecting", l:state())
		end)

		it("is cancelled by ONLINE", function()
			l:start()
			clock.advance(9000)
			go_online()
			clock.advance(5000)
			assert.are.equal("connected", l:state())
		end)
	end)

	describe("heartbeat (PF4, #56)", function()
		it("sends PW? after 5 000 ms of silence", function()
			connect_up()
			clock.advance(4999)
			assert.are.same({}, sent_data())
			clock.advance(1)
			assert.are.same({ "PW?\r" }, sent_data())
		end)

		it("resets the silence timer on any line", function()
			connect_up()
			clock.advance(4999)
			l:data("MV45\r")
			clock.advance(4999)
			assert.are.same({}, sent_data())
			clock.advance(1)
			assert.are.same({ "PW?\r" }, sent_data())
		end)

		it("does not count a partial line as a line", function()
			connect_up()
			clock.advance(4000)
			l:data("MV4")
			clock.advance(1000)
			assert.are.same({ "PW?\r" }, sent_data())
		end)

		it("polls every 5 s and is lost on the sixth silent poll, 30 s in", function()
			connect_up()
			for i = 1, 5 do
				clock.advance(5000)
				assert.are.equal(i, #sent_data())
				assert.are.equal("connected", l:state())
			end
			clock.advance(4999)
			assert.are.equal("connected", l:state())
			clock.advance(1)
			assert.are.equal("lost", l:state())
			assert.are.equal(1, count("disconnect"))
			assert.are.equal(5, #sent_data())
		end)

		it("is not lost when an answer arrives after some polls", function()
			connect_up()
			clock.advance(20000)
			assert.are.equal(4, #sent_data())
			l:data("PWON\r")
			clock.advance(25000)
			assert.are.equal(9, #sent_data())
			assert.are.equal("connected", l:state())
			clock.advance(5000)
			assert.are.equal("lost", l:state())
		end)

		it("reconnects after loss in 5 000 ms", function()
			connect_up()
			clock.advance(30000)
			assert.are.equal("lost", l:state())
			clock.advance(4999)
			assert.are.equal(1, count("connect"))
			clock.advance(1)
			assert.are.equal(2, count("connect"))
		end)

		it("ignores the OFFLINE that echoes our own disconnect", function()
			connect_up()
			clock.advance(30000)
			l:status("OFFLINE")
			assert.are.equal("lost", l:state())
			clock.advance(5000)
			assert.are.equal(2, count("connect"))
		end)
	end)

	describe("lines", function()
		it("passes every complete line to on_line, in order", function()
			connect_up()
			l:data("MV45\rMUOFF\rSIGA")
			l:data("ME\r")
			assert.are.same({ "MV45", "MUOFF", "SIGAME" }, lines)
		end)

		it("ignores data when not connected", function()
			l:start()
			l:data("MV45\r")
			assert.are.same({}, lines)
		end)
	end)

	describe("on_connected", function()
		it("fires once on the first line, after on_line", function()
			local order = {}
			connect_up()
			local orig_line = l.handlers.on_line
			l.handlers.on_line = function(line)
				order[#order + 1] = "line"
				orig_line(line)
			end
			local orig_conn = l.handlers.on_connected
			l.handlers.on_connected = function()
				order[#order + 1] = "connected"
				orig_conn()
			end
			l:data("PWON\rMV45\r")
			assert.are.equal(1, connected_n)
			assert.are.same({ "line", "connected", "line" }, order)
			clock.advance(5000)
			l:data("MUOFF\r")
			assert.are.equal(1, connected_n)
		end)

		it("fires after 1 000 ms connected when no line comes", function()
			connect_up()
			clock.advance(999)
			assert.are.equal(0, connected_n)
			clock.advance(1)
			assert.are.equal(1, connected_n)
		end)

		it("does not fire a second time when a line follows the 1 000 ms", function()
			connect_up()
			clock.advance(1000)
			l:data("PWON\r")
			assert.are.equal(1, connected_n)
		end)

		it("does not fire at 1 000 ms after a line already fired it", function()
			connect_up()
			clock.advance(200)
			l:data("PWON\r")
			clock.advance(5000)
			assert.are.equal(1, connected_n)
		end)

		it("fires again for each ONLINE", function()
			connect_up()
			l:data("PWON\r")
			assert.are.equal(1, connected_n)
			l:status("OFFLINE")
			clock.advance(5000)
			go_online()
			assert.are.equal(1, connected_n)
			clock.advance(1000)
			assert.are.equal(2, connected_n)
		end)

		it("does not fire after OFFLINE inside the 1 000 ms", function()
			connect_up()
			clock.advance(500)
			l:status("OFFLINE")
			clock.advance(2000)
			assert.are.equal(0, connected_n)
		end)
	end)

	describe("refused", function()
		local function quick_drop(ms)
			go_online()
			clock.advance(ms)
			l:status("OFFLINE")
		end

		it("treats one quick drop with no data as an ordinary loss", function()
			l:start()
			quick_drop(1000)
			assert.are.equal("lost", l:state())
			clock.advance(5000)
			assert.are.equal(2, count("connect"))
		end)

		it("is refused after two quick drops in a row", function()
			l:start()
			quick_drop(1000)
			clock.advance(5000)
			quick_drop(2000)
			assert.are.equal("refused", l:state())
			assert.are.equal("another client may hold the receiver", last_detail())
		end)

		it("counts a drop at exactly 3 000 ms as quick", function()
			l:start()
			quick_drop(3000)
			clock.advance(5000)
			quick_drop(3000)
			assert.are.equal("refused", l:state())
		end)

		it("does not count a drop after 3 001 ms", function()
			l:start()
			quick_drop(3001)
			clock.advance(5000)
			quick_drop(3001)
			assert.are.equal("lost", l:state())
		end)

		it("does not count a quick drop that received a line", function()
			l:start()
			go_online()
			l:data("PWON\r")
			l:status("OFFLINE")
			clock.advance(5000)
			go_online()
			l:data("PWON\r")
			l:status("OFFLINE")
			assert.are.equal("lost", l:state())
		end)

		it("needs the two quick drops to be consecutive", function()
			l:start()
			quick_drop(1000)
			clock.advance(5000)
			go_online()
			l:data("PWON\r")
			clock.advance(5000)
			l:status("OFFLINE")
			clock.advance(10000)
			quick_drop(1000)
			assert.are.equal("lost", l:state())
		end)

		it("reconnects after 5 000 ms, as after any other loss (PF4)", function()
			l:start()
			quick_drop(1000)
			clock.advance(5000)
			quick_drop(1000)
			assert.are.equal("refused", l:state())
			clock.advance(4999)
			assert.are.equal(2, count("connect"))
			clock.advance(1)
			assert.are.equal(3, count("connect"))
			assert.are.equal("connecting", l:state())
		end)

		it("keeps reconnecting every 5 000 ms for the next failure", function()
			l:start()
			quick_drop(1000)
			clock.advance(5000)
			quick_drop(1000)
			clock.advance(5000)
			clock.advance(10000) -- connect timeout
			assert.are.equal("lost", l:state())
			clock.advance(4999)
			assert.are.equal(3, count("connect"))
			clock.advance(1)
			assert.are.equal(4, count("connect"))
		end)
	end)

	describe("reconnect cadence (PF4, #56)", function()
		it("stays at 5 000 ms however many times it fails", function()
			l:start()
			for i = 1, 8 do
				clock.advance(10000) -- connect timeout
				assert.are.equal("lost", l:state(), i)
				assert.are.equal(i, count("connect"), i)
				clock.advance(4999)
				assert.are.equal(i, count("connect"), i)
				clock.advance(1)
				assert.are.equal(i + 1, count("connect"), i)
			end
		end)

		it("is 5 000 ms after a long connection too", function()
			l:start()
			clock.advance(10000)
			clock.advance(5000)
			go_online()
			l:data("PWON\r")
			for _ = 1, 12 do
				clock.advance(5000)
				l:data("MV45\r")
			end
			l:status("OFFLINE")
			assert.are.equal("lost", l:state())
			local before = count("connect")
			clock.advance(4999)
			assert.are.equal(before, count("connect"))
			clock.advance(1)
			assert.are.equal(before + 1, count("connect"))
		end)
	end)

	describe("send", function()
		it("writes the line with a CR when connected", function()
			connect_up()
			assert.is_true(l:send("MV45"))
			assert.are.same({ "MV45\r" }, sent_data())
		end)

		it("does not double the CR", function()
			connect_up()
			l:send("MV45\r")
			assert.are.same({ "MV45\r" }, sent_data())
		end)

		it("refuses while not connected", function()
			assert.is_false(l:send("MV45"))
			l:start()
			assert.is_false(l:send("MV45"))
			assert.are.same({}, sent_data())
		end)
	end)

	describe("stop", function()
		it("cancels every timer while connected", function()
			connect_up()
			assert.is_true(clock.pending() > 0)
			l:stop()
			assert.are.equal(0, clock.pending())
			assert.are.equal("stopped", l:state())
			assert.are.equal(1, count("disconnect"))
		end)

		it("cancels the connect timer while connecting", function()
			l:start()
			l:stop()
			assert.are.equal(0, clock.pending())
			assert.are.equal(1, count("disconnect"))
		end)

		it("cancels the reconnect timer while lost", function()
			l:start()
			clock.advance(10000)
			assert.are.equal("lost", l:state())
			l:stop()
			assert.are.equal(0, clock.pending())
			clock.advance(100000)
			assert.are.equal(1, count("connect"))
		end)

		it("cancels the reconnect timer while refused", function()
			l:start()
			go_online()
			clock.advance(100)
			l:status("OFFLINE")
			clock.advance(5000)
			go_online()
			clock.advance(100)
			l:status("OFFLINE")
			assert.are.equal("refused", l:state())
			l:stop()
			assert.are.equal(0, clock.pending())
		end)

		it("ignores status and data afterwards", function()
			connect_up()
			l:stop()
			go_online()
			l:data("PWON\r")
			assert.are.equal("stopped", l:state())
			assert.are.same({}, lines)
			assert.are.equal(0, connected_n)
		end)

		it("can be started again", function()
			connect_up()
			l:stop()
			l:start()
			assert.are.equal("connecting", l:state())
			assert.are.equal(2, count("connect"))
		end)

		it("is harmless twice", function()
			connect_up()
			l:stop()
			l:stop()
			assert.are.equal(1, count("disconnect"))
		end)
	end)

	describe("retry_now (stage 3b, SDDP)", function()
		it("connects at once from lost", function()
			connect_up()
			clock.advance(5000)
			l:status("OFFLINE")
			assert.are.equal("lost", l:state())
			assert.are.equal(1, count("connect"))
			assert.is_true(l:retry_now())
			assert.are.equal(2, count("connect"))
			-- the old reconnect timer is gone: only the connect timeout is left
			assert.are.equal(1, clock.pending())
			assert.are.equal("connecting", l:state())
		end)

		it("connects at once from refused", function()
			l:start()
			go_online()
			clock.advance(1000)
			l:status("OFFLINE")
			clock.advance(5000)
			go_online()
			clock.advance(1000)
			l:status("OFFLINE")
			assert.are.equal("refused", l:state())
			local before = count("connect")
			assert.is_true(l:retry_now())
			assert.are.equal(before + 1, count("connect"))
		end)

		it("does nothing while connected, connecting, idle or stopped", function()
			assert.is_false(l:retry_now()) -- idle
			l:start()
			assert.is_false(l:retry_now()) -- connecting
			go_online()
			assert.is_false(l:retry_now()) -- connected
			l:stop()
			assert.is_false(l:retry_now()) -- stopped
			assert.are.equal(1, count("connect"))
		end)
	end)

	describe("heartbeat through the queue (FU2, #11, #61 m4)", function()
		local pushed, written

		-- A queue stand-in that holds each heartbeat until the test says it is written.
		before_each(function()
			new_link()
			pushed, written = 0, {}
			l.handlers.heartbeat = function(cmd, done)
				assert.are.equal("PW?", cmd)
				pushed = pushed + 1
				written[#written + 1] = done
			end
			connect_up()
		end)

		local function write_all()
			for _, done in ipairs(written) do
				done()
			end
			written = {}
		end

		it("does not send PW? itself", function()
			clock.advance(5000)
			assert.are.equal(1, pushed)
			assert.are.same({}, sent_data())
		end)

		it("counts a heartbeat only once it is written: a held heartbeat cannot drop the link", function()
			-- the queue sits in a long power pause: ten ticks, nothing written
			for _ = 1, 10 do
				clock.advance(5000)
			end
			assert.are.equal(10, pushed)
			assert.are.equal("connected", l:state())
			assert.are.equal(0, count("disconnect"))
		end)

		it("is lost at the sixth tick after five written heartbeats", function()
			for _ = 1, 5 do
				clock.advance(5000)
				write_all()
				assert.are.equal("connected", l:state())
			end
			clock.advance(4999)
			assert.are.equal("connected", l:state())
			clock.advance(1)
			assert.are.equal("lost", l:state())
			assert.are.equal(1, count("disconnect"))
		end)

		it("a line clears the count of written heartbeats", function()
			for _ = 1, 4 do
				clock.advance(5000)
				write_all()
			end
			l:data("PWON\r")
			for _ = 1, 5 do
				clock.advance(5000)
				write_all()
			end
			assert.are.equal("connected", l:state())
		end)

		it("ignores a heartbeat written after the link went down", function()
			clock.advance(5000)
			local done = written[1]
			l:status("OFFLINE")
			assert.are.equal("lost", l:state())
			done()
			written = {} -- the real queue is cleared with the link
			clock.advance(5000)
			go_online()
			for _ = 1, 5 do
				clock.advance(5000)
				write_all()
			end
			assert.are.equal("connected", l:state())
		end)
	end)
end)
