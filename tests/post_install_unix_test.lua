local commands = {}
os.execute = function(command)
    commands[#commands + 1] = command
    return 0
end

local test = require("vfox.test")
local plugin = test.load({ os = "linux", arch = "amd64" })

local path = "/home/me/.vfox/cache/bun/v-1.3.3/bun-1.3.3"
local ctx = {
    rootPath = "/home/me/.vfox/cache/bun/v-1.3.3",
    sdkInfo = { bun = { name = "bun", version = "1.3.3", path = path } },
}

assert(plugin:PostInstall(ctx) == nil)
assert(#commands == 1, "expected one command, got " .. #commands)
assert(
    commands[1] == "ln -sfn 'bun' '" .. path .. "/bunx'",
    "unexpected command: " .. commands[1]
)

-- A failed alias command must fail the installation instead of silently
-- leaving users without bunx.
os.execute = function()
    return 1
end
local ok, err = pcall(function()
    plugin:PostInstall(ctx)
end)
assert(not ok and tostring(err):find("bunx", 1, true), tostring(err))
