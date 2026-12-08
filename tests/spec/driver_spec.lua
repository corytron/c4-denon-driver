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
end)
