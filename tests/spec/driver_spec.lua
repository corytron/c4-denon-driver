local fake_c4 = require("helpers.fake_c4")

describe("driver skeleton", function()
	local fake

	before_each(function()
		package.loaded["dn.log"] = nil
		fake = fake_c4.install({ version = "12" })
		dofile("src/realavr_x2600h/driver.lua")
	end)

	after_each(function()
		fake_c4.uninstall(fake)
	end)

	it("shows its version after late init", function()
		OnDriverInit()
		OnDriverLateInit()
		assert.are.equal("12", fake.properties["Driver Version"])
	end)

	it("switches debug logging with the Debug Mode property", function()
		local log = require("dn.log")
		OnDriverInit()
		assert.is_false(log.is_debug())
		Properties["Debug Mode"] = "On"
		OnPropertyChanged("Debug Mode")
		assert.is_true(log.is_debug())
	end)

	it("turns Debug Mode Off by itself after 90 minutes, as Denon's driver does (#45, PF13)", function()
		local log = require("dn.log")
		OnDriverInit()
		Properties["Debug Mode"] = "On"
		OnPropertyChanged("Debug Mode")
		fake.clock:advance(89 * 60 * 1000)
		assert.is_true(log.is_debug())
		Properties["Debug Mode"] = "On" -- turned on again: the 90 minutes start over
		OnPropertyChanged("Debug Mode")
		fake.clock:advance(89 * 60 * 1000)
		assert.is_true(log.is_debug())
		fake.clock:advance(60 * 1000)
		assert.is_false(log.is_debug())
		assert.are.equal("Off", fake.properties["Debug Mode"])
	end)
end)
