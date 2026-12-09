-- RealAVR: dn.identity spec (docs/stage3b-design.md section 2). Copyright 2026 Cory Fair. Apache-2.0.

local identity = require("dn.identity")

describe("dn.identity", function()
	local stored, shown, logs, id

	local function new()
		local store = {
			get = function(name)
				return stored[name]
			end,
			set = function(name, value)
				stored[name] = value
			end,
		}
		local deps = {
			log = {
				info = function(m)
					logs[#logs + 1] = m
				end,
				debug = function(m)
					logs[#logs + 1] = m
				end,
			},
		}
		id = identity.new(deps, store, function(status, model, serial, firmware)
			shown = { status = status, model = model, serial = serial, firmware = firmware }
		end)
	end

	before_each(function()
		stored, logs, shown = {}, {}, nil
		new()
	end)

	it("shows Not read yet before the receiver answers", function()
		id:init()
		assert.are.same({ status = identity.NOT_READ, model = "", serial = "", firmware = "" }, shown)
		assert.is_false(id:blocked())
	end)

	it("claims the first serial without a click", function()
		id:on_change("info.model", "AVR-X2600H")
		id:on_change("info.serial", "DNTEST0000001")
		id:on_change("info.fw_MAIN", "1000-0000-0000-0000")
		assert.are.equal("DNTEST0000001", stored.receiver_serial)
		assert.are.same({
			status = "AVR-X2600H, serial confirmed",
			model = "AVR-X2600H",
			serial = "DNTEST0000001",
			firmware = "1000-0000-0000-0000",
		}, shown)
		assert.is_false(id:blocked())
	end)

	it("confirms a matching serial after a restart", function()
		stored.receiver_serial = "DNTEST0000001"
		id:on_change("info.serial", "DNTEST0000001")
		assert.is_false(id:blocked())
		assert.are.equal("Receiver, serial confirmed", shown.status)
	end)

	it("blocks a different serial until Confirm New Receiver", function()
		stored.receiver_serial = "DNTEST0000001"
		id:on_change("info.serial", "DNTEST0000002")
		assert.is_true(id:blocked())
		assert.are.equal(identity.CHANGED, shown.status)
		assert.are.equal("DNTEST0000001", stored.receiver_serial)
		assert.is_true(id:confirm())
		assert.is_false(id:blocked())
		assert.are.equal("DNTEST0000002", stored.receiver_serial)
		assert.are.equal("Receiver, serial confirmed", shown.status)
	end)

	it("unblocks when the original receiver comes back", function()
		stored.receiver_serial = "DNTEST0000001"
		id:on_change("info.serial", "DNTEST0000002")
		assert.is_true(id:blocked())
		id:on_change("info.serial", "DNTEST0000001")
		assert.is_false(id:blocked())
	end)

	it("refuses Confirm New Receiver before any serial is read", function()
		assert.is_false(id:confirm())
		assert.is_nil(stored.receiver_serial)
	end)

	it("warns about an untested model but keeps working", function()
		id:on_change("info.model", "AVR-X3700H")
		id:on_change("info.serial", "DNTEST0000001")
		assert.are.equal("AVR-X3700H: tested on the AVR-X2600H only", shown.status)
		assert.is_false(id:blocked())
	end)

	it("never logs the serial", function()
		stored.receiver_serial = "DNTEST0000001"
		id:on_change("info.serial", "DNTEST0000002")
		id:confirm()
		for _, m in ipairs(logs) do
			assert.is_nil(m:find("DNTEST", 1, true), m)
		end
	end)

	it("waits for this connection's serial while one is stored (#24 review)", function()
		stored.receiver_serial = "DNTEST0000001"
		assert.is_true(id:blocked()) -- driver start
		id:on_change("info.serial", "DNTEST0000001")
		assert.is_false(id:blocked())
		id:on_link("lost")
		assert.is_true(id:blocked())
		id:on_link("connected")
		assert.is_true(id:blocked())
		id:on_probe_done() -- a read with no serial never blocks
		assert.is_false(id:blocked())
	end)

	it("does not wait when no serial is stored yet", function()
		id:on_link("connected")
		assert.is_false(id:blocked())
	end)

	it("ignores other paths", function()
		id:on_change("main.volume", 40)
		assert.is_nil(shown)
	end)
end)
