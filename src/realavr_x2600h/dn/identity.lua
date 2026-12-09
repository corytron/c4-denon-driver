-- RealAVR: which receiver this is (D15). Copyright 2026 Cory Fair. Apache-2.0.
-- Contract: docs/stage3b-design.md section 2. The first serial read claims the receiver; a different
-- serial later blocks control until Confirm New Receiver. While a serial is stored, control also waits
-- from every link change until this connection's serial is read (or the read ends without one).
-- The serial is never logged.

local M = {}

local Identity = {}
Identity.__index = Identity

local KEY = "receiver_serial"
local TESTED = "X2600H"

M.NOT_READ = "Not read yet"
M.CHANGED = "Receiver changed: run Confirm New Receiver"

-- deps: {log}; store: {get(name), set(name, value)}; show(status, model, serial, firmware).
function M.new(deps, store, show)
	return setmetatable({
		log = deps.log,
		store = store,
		show = show,
		model = nil,
		serial = nil,
		firmware = nil,
		mismatch = false,
		verified = false, -- this connection's serial was read, or its read ended without one
	}, Identity)
end

function Identity:_status()
	if self.mismatch then
		return M.CHANGED
	end
	if self.model and not self.model:upper():find(TESTED, 1, true) then
		return self.model .. ": tested on the AVR-" .. TESTED .. " only"
	end
	if self.serial then
		return (self.model or "Receiver") .. ", serial confirmed"
	end
	return M.NOT_READ
end

function Identity:_show()
	self.show(self:_status(), self.model or "", self.serial or "", self.firmware or "")
end

-- Show what is known before the receiver answers (OnDriverLateInit).
function Identity:init()
	self:_show()
end

function Identity:_check_serial()
	local stored = self.store.get(KEY)
	if stored == nil or stored == "" then
		self.store.set(KEY, self.serial)
		self.mismatch = false
		self.log.info("identity: first receiver claimed")
	elseif stored == self.serial then
		self.mismatch = false
	else
		self.mismatch = true
		self.log.info("identity: a different receiver answers; control is blocked until Confirm New Receiver")
	end
end

-- The link left or entered "connected": the next connection must show its serial again.
function Identity:on_link(_state)
	self.verified = false
end

-- From the session's on_identity hook (silent read or not): info.model, info.serial, info.fw_MAIN.
function Identity:on_change(path, value)
	if path == "info.model" then
		self.model = value
	elseif path == "info.serial" then
		self.serial = value
		self.verified = true
		self:_check_serial()
	elseif path == "info.fw_MAIN" then
		self.firmware = value
	else
		return
	end
	self:_show()
end

-- The connect read ended. No serial in it never blocks (stage3b-design 2): open the gate.
function Identity:on_probe_done()
	self.verified = true
end

-- True while a different receiver answers and nobody has confirmed it.
function Identity:blocked()
	if self.mismatch then
		return true
	end
	if self.verified then
		return false
	end
	local stored = self.store.get(KEY)
	return stored ~= nil and stored ~= ""
end

-- Why blocked() refuses, for the log.
function Identity:why()
	if self.mismatch then
		return M.CHANGED
	end
	return "the receiver's serial is not read yet on this connection"
end

-- The Confirm New Receiver action. Returns false when no serial has been read yet.
function Identity:confirm()
	if not self.serial then
		self.log.info("identity: Confirm New Receiver before the receiver answered; nothing to confirm")
		return false
	end
	self.store.set(KEY, self.serial)
	self.mismatch = false
	self.log.info("identity: new receiver confirmed")
	self:_show()
	return true
end

return M
