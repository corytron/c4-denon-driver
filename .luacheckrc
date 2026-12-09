-- Drivers run under LuaJIT with Lua 5.1 semantics (<script jit="1">).
std = "lua51"
max_line_length = 120

read_globals = { "C4", "Properties", "C4SystemEvents" }

files["src/realavr_x2600h/driver.lua"] = {
	globals = {
		"OnDriverInit", "OnDriverLateInit", "OnDriverDestroyed", "OnDriverRemovedFromProject",
		"ExecuteCommand", "OnPropertyChanged", "ReceivedFromProxy", "OnBindingChanged",
		"TestCondition", "GetCommandParamList", "ReceivedFromNetwork", "OnNetworkBindingChanged",
		"OnConnectionStatusChanged", "OnTimerExpired", "OnSystemEvent",
	},
}

files["tests"] = {
	std = "+busted",
	globals = { "C4", "Properties", "print" },
	read_globals = {
		"OnDriverInit", "OnDriverLateInit", "OnDriverDestroyed", "OnPropertyChanged",
		"ReceivedFromNetwork", "OnConnectionStatusChanged", "OnNetworkBindingChanged", "ReceivedFromProxy", "ExecuteCommand",
		"OnDriverDestroyed", "TestCondition", "OnSystemEvent", "OnBindingChanged",
	},
}
