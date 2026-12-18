local commands = {}
os.execute = function(command)
    commands[#commands + 1] = command
    return 0
end

local test = require("vfox.test")
local plugin = test.load({ os = "windows", arch = "amd64" })

local path = "C:\\Users\\me\\.vfox\\cache\\bun\\v-1.3.3\\bun-1.3.3"
local ctx = {
    rootPath = "C:\\Users\\me\\.vfox\\cache\\bun\\v-1.3.3",
    sdkInfo = { bun = { name = "bun", version = "1.3.3", path = path } },
}

assert(plugin:PostInstall(ctx) == nil)
assert(#commands == 1, "expected one command, got " .. #commands)
local command = commands[1]
assert(
    command:find('mklink /H "' .. path .. '\\bunx.exe" "' .. path .. '\\bun.exe"', 1, true),
    "hard link command missing: " .. command
)
assert(
    command:find('copy /Y "' .. path .. '\\bun.exe" "' .. path .. '\\bunx.exe"', 1, true),
    "copy fallback missing: " .. command
)
