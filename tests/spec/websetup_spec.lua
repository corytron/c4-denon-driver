-- RealAVR: dn.websetup spec (docs/osd-design.md OS1-OS4). Copyright 2026 Cory Fair. Apache-2.0.

local fake_c4 = require("helpers.fake_c4")
local websetup = require("dn.websetup")

local VIDEO7 = '<?xml version="1.0" encoding="utf-8"?><OnScreenDisplay><Volume>2</Volume><Info>1</Info>'
	.. "<NowPlaying>1</NowPlaying></OnScreenDisplay>"

describe("dn.websetup", function()
	describe("leaf", function()
		it("reads a leaf inside its parent", function()
			assert.are.same({ 2, true }, { websetup.leaf(VIDEO7, "OnScreenDisplay", "Volume") })
			assert.are.same({ 1, true }, { websetup.leaf(VIDEO7, "OnScreenDisplay", "NowPlaying") })
		end)

		it("honours the display attribute: 3 selectable, 1 and 2 not", function()
			local eco = '<ECO><Mode display="3" gray="0">3</Mode><OnScreenDisplay display="3" gray="0">2'
				.. "</OnScreenDisplay></ECO>"
			assert.are.same({ 2, true }, { websetup.leaf(eco, "ECO", "OnScreenDisplay") })
			local grey = '<ECO><OnScreenDisplay display="2">1</OnScreenDisplay></ECO>'
			assert.are.same({ 1, false }, { websetup.leaf(grey, "ECO", "OnScreenDisplay") })
			local gone = '<ECO><OnScreenDisplay display="1">1</OnScreenDisplay></ECO>'
			local grayed = '<ECO><OnScreenDisplay display="3" gray="1">1</OnScreenDisplay></ECO>'
			assert.are.same({ 1, false }, { websetup.leaf(grayed, "ECO", "OnScreenDisplay") })
			assert.are.same({ 1, false }, { websetup.leaf(gone, "ECO", "OnScreenDisplay") })
		end)

		it("finds the parent by its exact name, not a longer tag", function()
			local info = "<Information><MainZone><ECOMode>3</ECOMode></MainZone>"
				.. "<Notifications><Alerts>1</Alerts><Status>1</Status></Notifications></Information>"
			assert.is_nil(websetup.leaf(info, "ECO", "Mode"))
			assert.are.equal(1, (websetup.leaf(info, "Notifications", "Alerts")))
		end)

		it("returns nil for a missing leaf, a missing parent, a non-number or a non-string", function()
			assert.is_nil(websetup.leaf(VIDEO7, "OnScreenDisplay", "WideCinematicDisplay"))
			assert.is_nil(websetup.leaf(VIDEO7, "ECO", "Mode"))
			assert.is_nil(websetup.leaf("<A><B>on</B></A>", "A", "B"))
			assert.is_nil(websetup.leaf(nil, "A", "B"))
			assert.is_nil(websetup.leaf(VIDEO7, "On.Screen", "Volume"))
		end)
	end)

	it("encodes the write data as the page does", function()
		local d = websetup.data("OnScreenDisplay", "Volume", 3)
		assert.are.equal("<OnScreenDisplay><Volume>3</Volume></OnScreenDisplay>", d)
		assert.are.equal("%3COnScreenDisplay%3E%3CVolume%3E3%3C%2FVolume%3E%3C%2FOnScreenDisplay%3E",
			websetup.encode(d))
	end)

	describe("client", function()
		local clock, host, answers, urls, results, web, pending

		before_each(function()
			clock = fake_c4.new_clock(0)
			host = "10.0.2.170"
			answers, urls, results, pending = {}, {}, {}, {}
			web = websetup.new({
				now = function()
					return clock:now()
				end,
				after = function(ms, fn)
					return clock:after(ms, fn)
				end,
				log = { debug = function() end, info = function() end },
			}, {
				host = function()
					return host
				end,
				get = function(url, done)
					urls[#urls + 1] = url
					local a = table.remove(answers, 1)
					if a == "hang" then
						pending[#pending + 1] = done
						return
					end
					clock:after(5, function()
						done(a[1], a[2], a[3])
					end)
				end,
			})
		end)

		local function cb(tag)
			return function(ok, body, code)
				results[#results + 1] = { tag = tag, ok = ok, body = body, code = code }
			end
		end

		it("builds the read and write URLs", function()
			answers = { { 200, VIDEO7 }, { 200, "" } }
			web:get("video", 7, cb("r"))
			web:set("video", 7, "OnScreenDisplay", "Volume", 3, cb("w"))
			clock:advance(20)
			assert.are.same({
				"https://10.0.2.170:10443/ajax/video/get_config?type=7",
				"https://10.0.2.170:10443/ajax/video/set_config?type=7&data="
					.. "%3COnScreenDisplay%3E%3CVolume%3E3%3C%2FVolume%3E%3C%2FOnScreenDisplay%3E",
			}, urls)
			assert.are.same({ "r", true, VIDEO7 }, { results[1].tag, results[1].ok, results[1].body })
			assert.are.same({ "w", true }, { results[2].tag, results[2].ok })
		end)

		it("sends one request at a time, in order", function()
			answers = { { 200, "a" }, { 200, "b" } }
			web:get("video", 7, cb(1))
			web:get("general", 3, cb(2))
			assert.are.equal(1, #urls)
			clock:advance(5)
			assert.are.equal(2, #urls)
			clock:advance(5)
			assert.are.same({ 1, 2 }, { results[1].tag, results[2].tag })
		end)

		it("reports Setup Lock, other codes, transport errors and oversized answers", function()
			answers = {
				{ 423, "" }, { 404, "" }, { nil, nil, "connection refused" }, { 200, string.rep("x", 20000) },
			}
			for i = 1, 4 do
				web:get("video", 7, cb(i))
			end
			clock:advance(100)
			assert.are.same({ false, "Setup Lock is on at the receiver", 423 },
				{ results[1].ok, results[1].body, results[1].code })
			assert.are.equal("HTTP 404", results[2].body)
			assert.are.equal("connection refused", results[3].body)
			assert.are.equal("answer too large", results[4].body)
		end)

		it("retries a 5xx or a timeout once after two seconds, quietly (FU9)", function()
			answers = { { 500, "" }, { 200, VIDEO7 }, { nil, nil, "Timeout was reached" }, { 200, VIDEO7 } }
			web:get("general", 12, cb("a"))
			web:get("video", 7, cb("b"))
			clock:advance(5)
			assert.are.equal(1, #urls)
			assert.are.equal(0, #results) -- the 500 is not reported
			clock:advance(websetup.RETRY_MS - 1)
			assert.are.equal(1, #urls)
			clock:advance(1)
			assert.are.equal(2, #urls)
			assert.are.equal(urls[1], urls[2])
			clock:advance(5)
			assert.are.same({ "a", true, VIDEO7 }, { results[1].tag, results[1].ok, results[1].body })
			clock:advance(websetup.RETRY_MS + 20)
			assert.are.equal(4, #urls)
			assert.are.same({ "b", true }, { results[2].tag, results[2].ok })
		end)

		it("reports a second failure, and never retries again (FU9)", function()
			answers = { { 503, "" }, { 502, "" }, { 200, VIDEO7 } }
			web:get("video", 7, cb("a"))
			web:get("video", 7, cb("b"))
			clock:advance(websetup.RETRY_MS + 50)
			assert.are.same({ "a", false, "HTTP 502", 502 },
				{ results[1].tag, results[1].ok, results[1].body, results[1].code })
			clock:advance(10)
			assert.are.equal(3, #urls)
			assert.is_true(results[2].ok)
		end)

		it("does not retry what will not pass by itself (FU9)", function()
			answers = { { 423, "" }, { 404, "" }, { nil, nil, "connection refused" }, { 200, string.rep("x", 20000) } }
			for i = 1, 4 do
				web:get("video", 7, cb(i))
			end
			clock:advance(100)
			assert.are.equal(4, #urls)
			assert.are.equal(4, #results)
		end)

		it("retries a transfer that hung, and ignores the first one's late answer (FU9)", function()
			answers = { "hang", { 200, "second" } }
			web:get("video", 7, cb("a"))
			clock:advance(websetup.TIMEOUT_MS + websetup.RETRY_MS + 10)
			assert.are.equal(2, #urls)
			assert.are.equal("second", results[1].body)
			pending[1](200, "late")
			clock:advance(10)
			assert.are.equal(1, #results)
		end)

		it("stops retrying after stop (FU9)", function()
			answers = { { 500, "" }, { 200, "x" } }
			web:get("video", 7, cb("a"))
			clock:advance(5)
			web:stop()
			clock:advance(websetup.RETRY_MS * 2)
			assert.are.equal(1, #urls)
			assert.are.equal(0, #results)
		end)

		it("gives up on a transfer that never ends, and ignores its late answer", function()
			answers = { "hang", "hang", { 200, "next" } }
			web:get("video", 7, cb("hung"))
			web:get("video", 7, cb("next"))
			clock:advance(websetup.TIMEOUT_MS * 2 + websetup.RETRY_MS)
			assert.are.same({ false, "timed out" }, { results[1].ok, results[1].body })
			pending[1](200, "late")
			clock:advance(10)
			assert.are.equal(2, #results)
			assert.are.equal("next", results[2].body)
		end)

		it("refuses a bad host, menu, type or value without sending", function()
			host = "10.0.2.170/evil?"
			web:get("video", 7, cb("host"))
			host = nil
			web:get("video", 7, cb("nohost"))
			host = "10.0.2.170"
			web:get("account", 7, cb("menu"))
			web:get("video", 7.5, cb("type"))
			web:set("video", 7, "OnScreenDisplay", "Volume", "3<x>", cb("value"))
			web:set("video", 7, "On/Screen", "Volume", 3, cb("parent"))
			assert.are.equal(0, #urls)
			assert.are.same({ "no receiver address", "no receiver address", "invalid request", "invalid request",
				"invalid setting", "invalid setting" }, {
				results[1].body, results[2].body, results[3].body, results[4].body, results[5].body, results[6].body,
			})
		end)

		it("drops everything after stop", function()
			answers = { { 200, "a" } }
			web:get("video", 7, cb(1))
			web:get("video", 7, cb(2))
			web:stop()
			clock:advance(100)
			assert.are.equal(0, #results)
			assert.are.equal(1, #urls)
		end)
	end)

	describe("the production transport (dn.runtime.web)", function()
		local fake

		after_each(function()
			fake_c4.uninstall(fake)
		end)

		it("turns off certificate checks, refuses redirects and passes the last response", function()
			local runtime = require("dn.runtime")
			local codes = { ["https://h/a"] = 200, ["https://h/r"] = 302 }
			fake = fake_c4.install({
				web = function(url)
					if url == "https://h/x" then
						return nil, nil, "SSL connect error"
					end
					return codes[url], "body"
				end,
			})
			local got = {}
			local t = runtime.web()
			assert.are.equal("10.0.2.170", t.host())
			for _, u in ipairs({ "https://h/a", "https://h/r", "https://h/x" }) do
				t.get(u, function(code, body, err)
					got[u] = { code, body, err }
				end)
			end
			fake.clock:advance(10)
			assert.are.same({ 200, "body" }, got["https://h/a"])
			assert.are.same({ nil, nil, "redirect 302 refused" }, got["https://h/r"])
			assert.are.same({ nil, nil, "SSL connect error" }, got["https://h/x"])
			local o = fake.urls[1].options
			assert.is_false(o.ssl_verify_peer)
			assert.is_false(o.ssl_verify_host)
			assert.is_false(o.fail_on_error)
			assert.are.equal(10, o.timeout)
		end)

		it("stops at the size cap while the chunks arrive, not after buffering (FU9)", function()
			local runtime = require("dn.runtime")
			fake = fake_c4.install({
				web = function()
					return 200, string.rep("x", 1000000)
				end,
			})
			fake.chunk_size = 4096
			local got
			runtime.web().get("https://h/big", function(code, body, err)
				got = { code, body, err }
			end, websetup.MAX_BODY)
			fake.clock:advance(10)
			assert.are.same({ nil, nil, "answer too large" }, got)
			assert.is_true(fake.chunk_bytes <= websetup.MAX_BODY + 4096)
		end)

		it("assembles the chunks of an answer under the cap", function()
			local runtime = require("dn.runtime")
			fake = fake_c4.install({
				web = function()
					return 200, string.rep("abc", 1000)
				end,
			})
			fake.chunk_size = 700
			local got
			runtime.web().get("https://h/ok", function(code, body, err)
				got = { code, body, err }
			end, websetup.MAX_BODY)
			fake.clock:advance(10)
			assert.are.same({ 200, string.rep("abc", 1000) }, got)
		end)
	end)
end)
