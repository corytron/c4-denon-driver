-- RealAVR: which receiver this is (D15). Copyright 2026 Cory Fair. Apache-2.0.
-- Contract: docs/stage3b-design.md section 2. The first serial read claims the receiver; a different
-- serial later blocks control until Confirm New Receiver. The serial is never logged.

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

-- From the session's on_change: info.model, info.serial, info.fw_MAIN.
function Identity:on_change(path, value)
	if path == "info.model" then
		self.model = value
	elseif path == "info.serial" then
		self.serial = value
		self:_check_serial()
	elseif path == "info.fw_MAIN" then
		self.firmware = value
	else
		return
	end
	self:_show()
end

-- After the silent first read (it reports no changes): take what it found. `state` has get(path).
function Identity:on_probe_done(state)
	self.model = state:get("info.model") or self.model
	self.firmware = state:get("info.fw_MAIN") or self.firmware
	local serial = state:get("info.serial")
	if serial then
		self.serial = serial
		self:_check_serial()
	end
	self:_show()
end

-- True while a different receiver answers and nobody has confirmed it.
function Identity:blocked()
	return self.mismatch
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
