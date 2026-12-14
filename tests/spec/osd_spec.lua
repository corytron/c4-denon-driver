-- RealAVR: dn.osd spec (docs/osd-design.md section 2). Copyright 2026 Cory Fair. Apache-2.0.

local fake_c4 = require("helpers.fake_c4")
local osd = require("dn.osd")

describe("dn.osd", function()
	describe("config", function()
		it("leaves everything alone by default", function()
			local cfg = osd.config({})
			for _, key in ipairs(osd.ORDER) do
				assert.is_nil(cfg[key], key)
			end
			assert.are.same({}, cfg.own)
		end)

		it("reads the settings and the inputs that show their own volume", function()
			local cfg = osd.config({
				["Volume OSD"] = "Top",
				["Volume OSD on Media Player"] = "Source's own",
				["Volume OSD on Blu-ray"] = "Receiver's",
				["Info OSD"] = "Off",
				["Now Playing OSD"] = "Auto Off",
				["ECO Meter OSD"] = "Off",
				["Notification Alerts"] = "Leave as set",
			})
			assert.are.same({ "Top", "Off", "Auto Off", "Off" }, { cfg.volume, cfg.info, cfg.now_playing, cfg.eco_meter })
			assert.is_nil(cfg.alerts)
			assert.are.same({ MPLAY = true }, cfg.own)
		end)

		it("ignores a value it has no code for", function()
			local cfg = osd.config({ ["Info OSD"] = "Maybe", ["Volume OSD"] = "Off" })
			assert.is_nil(cfg.info)
			assert.is_nil(cfg.volume)
		end)

		it("knows every OSD property by name", function()
			assert.is_true(osd.PROPERTIES["Volume OSD on CBL/SAT"])
			assert.is_true(osd.PROPERTIES["Notification Alerts"])
			assert.is_nil(osd.PROPERTIES["Panel Follows Room Light"])
		end)
	end)

	describe("wanted", function()
		local cfg = { volume = "Bottom", own = { MPLAY = true }, info = "Off" }

		it("turns the volume bar off on an input that shows its own, and uses the position elsewhere", function()
			assert.are.equal("Off", osd.wanted(cfg, "MPLAY").volume)
			assert.are.equal("Bottom", osd.wanted(cfg, "BD").volume)
		end)

		it("leaves the volume bar alone for an unknown input or Leave as set", function()
			assert.is_nil(osd.wanted(cfg, nil).volume)
			assert.is_nil(osd.wanted(cfg, "XYZ").volume)
			assert.is_nil(osd.wanted({ own = { MPLAY = true } }, "MPLAY").volume)
		end)

		it("lets an override win over the properties", function()
			local w = osd.wanted(cfg, "MPLAY", { volume = "Top", info = "On" })
			assert.are.same({ "Top", "On" }, { w.volume, w.info })
		end)
	end)

	describe("passes", function()
		local clock, receiver, props, st, shown, published, blocked, requests, fail, o, logs

		local function xml(menu)
			if menu == "video7" then
				local r = receiver.video7
				return "<OnScreenDisplay><Volume>" .. r.Volume .. "</Volume><Info>" .. r.Info .. "</Info><NowPlaying>"
					.. r.NowPlaying .. "</NowPlaying></OnScreenDisplay>"
			elseif menu == "general3" then
				return '<ECO><Mode display="3">3</Mode><OnScreenDisplay display="' .. receiver.eco_display .. '">'
					.. receiver.general3.OnScreenDisplay .. "</OnScreenDisplay></ECO>"
			end
			return "<Information><MainZone><ECOMode>3</ECOMode></MainZone><Notifications><Alerts>"
				.. receiver.general12.Alerts .. "</Alerts><Status>1</Status></Notifications></Information>"
		end

		local web = {
			host = function()
				return "10.0.2.170"
			end,
			get = function(_, menu, ctype, cb, host)
				assert.are.equal("10.0.2.170", host)
				requests[#requests + 1] = "get " .. menu .. ctype
				clock:after(10, function()
					if fail then
						return cb(false, fail.err, fail.code)
					end
					cb(true, xml(menu .. ctype), 200)
				end)
			end,
			set = function(_, menu, ctype, _parent, leaf, value, cb, host)
				assert.are.equal("10.0.2.170", host)
				requests[#requests + 1] = "set " .. menu .. ctype .. " " .. leaf .. "=" .. value
				clock:after(10, function()
					if fail then
						return cb(false, fail.err, fail.code)
					end
					if not receiver.stubborn then
						receiver[menu .. ctype][leaf] = value
					end
					cb(true, "", 200)
				end)
			end,
		}

		local function new()
			o = osd.new({
				now = function()
					return clock:now()
				end,
				after = function(ms, fn)
					return clock:after(ms, fn)
				end,
				log = {
					info = function(m)
						logs[#logs + 1] = m
					end,
					debug = function() end,
				},
			}, {
				web = web,
				config = function()
					return osd.config(props)
				end,
				session = function()
					return {
						state = function()
							return {
								get = function(_, p)
									return st[p]
								end,
							}
						end,
					}
				end,
				blocked = function()
					return blocked
				end,
				show = function(s)
					shown[#shown + 1] = s
				end,
				publish = function(key, label)
					published[#published + 1] = key .. "=" .. label
				end,
			})
		end

		before_each(function()
			clock = fake_c4.new_clock(0)
			receiver = {
				video7 = { Volume = 2, Info = 1, NowPlaying = 1 },
				general3 = { OnScreenDisplay = 1 },
				general12 = { Alerts = 1 },
				eco_display = "3",
			}
			props = {}
			st = { ["unit.power"] = "on", ["main.input"] = "BD" }
			shown, published, requests, logs = {}, {}, {}, {}
			blocked, fail = false, nil
			new()
		end)

		local function writes()
			local out = {}
			for _, r in ipairs(requests) do
				if r:sub(1, 3) == "set" then
					out[#out + 1] = r
				end
			end
			return out
		end

		it("reads all three menus, writes nothing by default, and shows what it read", function()
			o:on_probe_done()
			clock:advance(osd.SETTLE_MS + 100)
			assert.are.same({ "get video7", "get general3", "get general12" }, requests)
			assert.are.equal("Volume Top, Info On, Now Playing Always On, ECO meter Always On, Alerts On",
				shown[#shown])
			assert.are.same({ "info=On", "volume=Top" }, published)
		end)

		it("writes only what differs, one leaf per request, and reports the result", function()
			props = { ["Volume OSD"] = "Top", ["Info OSD"] = "Off", ["Now Playing OSD"] = "Auto Off",
				["ECO Meter OSD"] = "Off", ["Notification Alerts"] = "Off" }
			o:on_probe_done()
			clock:advance(2000 + osd.VERIFY_MS)
			assert.are.same({ "set video7 Info=0", "set video7 NowPlaying=2", "set general3 OnScreenDisplay=3",
				"set general12 Alerts=0" }, writes())
			assert.are.equal("Volume Top, Info Off, Now Playing Auto Off, ECO meter Off, Alerts Off", shown[#shown])
			assert.are.same({ "info=Off", "volume=Top" }, published)
		end)

		it("switches the volume bar with the input (the owner's Apple TV case)", function()
			props = { ["Volume OSD"] = "Top", ["Volume OSD on Media Player"] = "Source's own" }
			o:on_probe_done()
			clock:advance(2000)
			assert.are.same({}, writes())
			st["main.input"] = "MPLAY"
			o:on_change("main.input", "MPLAY")
			clock:advance(2000)
			assert.are.same({ "set video7 Volume=3" }, writes())
			st["main.input"] = "BD"
			o:on_change("main.input", "BD")
			clock:advance(2000)
			assert.are.same({ "set video7 Volume=3", "set video7 Volume=2" }, writes())
		end)

		it("makes one pass of a burst of triggers", function()
			o:on_probe_done()
			o:on_change("main.input", "BD")
			o:config_changed()
			clock:advance(2000)
			assert.are.equal(3, #requests)
		end)

		it("runs again after a pass when a trigger came during it", function()
			o:on_probe_done()
			clock:advance(osd.SETTLE_MS + 5)
			o:config_changed()
			clock:advance(5000)
			assert.are.equal(6, #requests)
		end)

		it("does nothing in standby, and power-on starts a pass", function()
			st["unit.power"] = "standby"
			o:on_probe_done()
			clock:advance(5000)
			assert.are.equal(0, #requests)
			st["unit.power"] = "on"
			o:on_change("unit.power", "on")
			clock:advance(2000)
			assert.are.equal(3, #requests)
		end)

		it("does nothing while the identity check refuses commands", function()
			blocked = true
			props = { ["Info OSD"] = "Off" }
			o:on_probe_done()
			clock:advance(5000)
			assert.are.equal(0, #requests)
		end)

		it("never writes a setting the page offers only greyed out", function()
			receiver.eco_display = "2"
			props = { ["ECO Meter OSD"] = "Off" }
			o:on_probe_done()
			clock:advance(2000)
			assert.are.same({}, writes())
		end)

		it("retries a failed pass once, 30 s later", function()
			fail = { err = "timed out" }
			o:on_probe_done()
			clock:advance(2000)
			assert.are.equal("Not read: timed out", shown[#shown])
			assert.are.equal(1, #requests)
			clock:advance(osd.RETRY_MS)
			assert.are.equal(2, #requests)
			clock:advance(osd.RETRY_MS * 3)
			assert.are.equal(2, #requests)
		end)

		it("keeps the last good status when a later pass fails, but still shows Setup Lock (FU9)", function()
			o:on_probe_done()
			clock:advance(2000)
			local good = shown[#shown]
			assert.are.equal(1, #shown)
			fail = { err = "HTTP 500", code = 500 }
			o:config_changed()
			clock:advance(2000)
			assert.are.equal(1, #shown)
			assert.is_truthy(logs[#logs]:find("HTTP 500", 1, true))
			fail = { err = "Setup Lock is on at the receiver", code = 423 }
			o:config_changed()
			clock:advance(2000)
			assert.are.equal("Not read: Setup Lock is on at the receiver", shown[#shown])
			fail = nil
			o:config_changed()
			clock:advance(2000)
			assert.are.equal(good, shown[#shown])
		end)

		it("says Source's own has no effect while Volume OSD is Leave as set (m6, #31)", function()
			props = { ["Volume OSD on Media Player"] = "Source's own", ["Volume OSD on Game"] = "Source's own" }
			o:on_probe_done()
			clock:advance(2000)
			assert.is_truthy(shown[#shown]:find("Volume OSD on Game, Media Player has no effect while Volume OSD is"
				.. " Leave as set", 1, true))
			shown = {}
			props["Volume OSD"] = "Top"
			o:config_changed()
			clock:advance(2000)
			assert.is_nil(shown[#shown]:find("no effect", 1, true))
		end)

		it("does not retry while Setup Lock is on", function()
			fail = { err = "Setup Lock is on at the receiver", code = 423 }
			props = { ["Info OSD"] = "Off" }
			o:on_probe_done()
			clock:advance(osd.RETRY_MS * 3)
			assert.are.equal(1, #requests)
			assert.are.equal("Not read: Setup Lock is on at the receiver", shown[#shown])
		end)

		it("holds a Programming override until the next power-on", function()
			props = { ["Info OSD"] = "Off" }
			o:on_probe_done()
			clock:advance(2000)
			assert.are.same({ "set video7 Info=0" }, writes())
			assert.are.equal("sent", o:command("INFO", { STATE = "On" }))
			clock:advance(2000)
			assert.are.same({ "set video7 Info=0", "set video7 Info=1" }, writes())
			o:on_change("main.input", "BD")
			clock:advance(2000)
			assert.are.equal(2, #writes())
			st["unit.power"] = "standby"
			o:on_change("unit.power", "standby")
			st["unit.power"] = "on"
			o:on_change("unit.power", "on")
			clock:advance(2000)
			assert.are.same({ "set video7 Info=0", "set video7 Info=1", "set video7 Info=0" }, writes())
		end)

		it("keeps a command sent in standby for the next power-on (#30 M1)", function()
			st["unit.power"] = "standby"
			o:on_probe_done()
			assert.are.equal("sent", o:command("INFO", { STATE = "Off" }))
			clock:advance(5000)
			assert.are.equal(0, #requests)
			st["unit.power"] = "on"
			o:on_change("unit.power", "on")
			clock:advance(5000)
			assert.are.same({ "set video7 Info=0" }, writes())
		end)

		it("writes nothing once the unit goes to standby or the identity gate closes mid-pass (#30 M2)", function()
			props = { ["Info OSD"] = "Off" }
			o:on_probe_done()
			clock:advance(osd.SETTLE_MS + 15) -- the first read is in flight
			st["unit.power"] = "standby"
			clock:advance(5000)
			assert.are.same({}, writes())
			st["unit.power"] = "on"
			o:config_changed()
			clock:advance(osd.SETTLE_MS + 15)
			blocked = true
			clock:advance(5000)
			assert.are.same({}, writes())
		end)

		it("reads back after writing and shows only what it read", function()
			props = { ["Info OSD"] = "Off" }
			receiver.stubborn = true
			o:on_probe_done()
			clock:advance(2000)
			assert.are.equal(4, #requests) -- the read-back waits
			clock:advance(osd.VERIFY_MS)
			assert.are.same({ "get video7", "get general3", "get general12", "set video7 Info=0",
				"get video7", "get general3", "get general12" }, requests)
			assert.is_truthy(shown[#shown]:find("Info On", 1, true))
			assert.are.same({ "info=On", "volume=Top" }, published)
			assert.is_truthy(logs[#logs]:find("did not keep Info Off", 1, true))
		end)

		it("says a failed write is a write", function()
			props = { ["Info OSD"] = "Off" }
			o:on_probe_done()
			clock:advance(osd.SETTLE_MS + 35) -- the three reads are done
			fail = { err = "HTTP 500", code = 500 }
			clock:advance(100)
			assert.are.equal("Not written: HTTP 500", shown[#shown])
		end)

		it("follows the property again on Follow Property, and refuses an unknown value", function()
			props = { ["Volume OSD"] = "Top" }
			o:command("VOLUME", { MODE = "Off" })
			o:on_probe_done()
			clock:advance(2000)
			assert.are.same({ "set video7 Volume=3" }, writes())
			o:command("VOLUME", { MODE = "Follow Property" })
			clock:advance(2000)
			assert.are.same({ "set video7 Volume=3", "set video7 Volume=2" }, writes())
			assert.are.equal("refused", o:command("VOLUME", { MODE = "Sideways" }))
			assert.are.equal("refused", o:command("NOPE", {}))
		end)

		it("drops a pass in flight on stop", function()
			o:on_probe_done()
			clock:advance(osd.SETTLE_MS + 5)
			o:stop()
			clock:advance(5000)
			assert.are.equal(1, #requests)
			assert.are.equal(0, #shown)
		end)
	end)
end)
