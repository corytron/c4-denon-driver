-- A small fake of the DriverWorks runtime for busted specs.
-- Copyright 2026 Cory Fair. Apache-2.0. Written for this project; it grows
-- with the calls the driver makes (each one checked in ~/c4-tools/reference).

local M = {}

function M.install(opts)
	opts = opts or {}
	local fake = {
		properties = {},
		config = { version = opts.version or "7" },
		printed = {},
	}
	_G.Properties = opts.properties or { ["Debug Mode"] = "Off" }
	_G.C4 = {
		GetDriverConfigInfo = function(_, key)
			return fake.config[key]
		end,
		UpdateProperty = function(_, name, value)
			fake.properties[name] = value
			_G.Properties[name] = value
		end,
	}
	fake.restore_print = _G.print
	_G.print = function(s)
		table.insert(fake.printed, s)
	end
	return fake
end

function M.uninstall(fake)
	_G.print = fake.restore_print
	_G.C4 = nil
	_G.Properties = nil
end

return M
