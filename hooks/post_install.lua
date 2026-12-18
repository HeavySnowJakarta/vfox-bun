-- Bun release archives contain only the `bun` executable. `bunx` is the same
-- binary under another name: Bun decides which CLI to run from the executable
-- name. The official installers create that second name (the Unix installer
-- runs `bun completions`, the PowerShell installer does the same), so the vfox
-- plugin has to create it as well. See
-- https://github.com/HeavySnowJakarta/vfox-bun/issues/4.

local function shell_quote(value)
    return "'" .. tostring(value):gsub("'", "'\\''") .. "'"
end

local function cmd_quote(value)
    return '"' .. tostring(value):gsub('"', '""') .. '"'
end

--- The main package path is where `bun` was unpacked. `ctx.rootPath` is its
--- parent, so the SDK entry is required; fall back to the only entry when an
--- older vfox version keys the map differently.
local function main_path(ctx)
    local sdk_info = ctx.sdkInfo or {}
    local sdk = sdk_info[PLUGIN.name]
    if sdk == nil then
        for _, item in pairs(sdk_info) do
            sdk = item
            break
        end
    end
    if sdk ~= nil and sdk.path ~= nil and sdk.path ~= "" then
        return sdk.path
    end
    return nil
end

function PLUGIN:PostInstall(ctx)
    local dir = main_path(ctx)
    if dir == nil then
        error("bun: cannot locate the installed SDK path, so bunx was not created")
    end

    local is_windows = string.lower(RUNTIME.osType) == "windows"
    local bun = dir .. (is_windows and "\\bun.exe" or "/bun")
    local bunx = dir .. (is_windows and "\\bunx.exe" or "/bunx")

    local command
    if is_windows then
        -- Hard links keep a second copy of the large executable from being
        -- written; `copy` is the fallback for filesystems without hard links.
        command = "if exist " .. cmd_quote(bunx) .. " del /f /q " .. cmd_quote(bunx) ..
            " & mklink /H " .. cmd_quote(bunx) .. " " .. cmd_quote(bun) .. " >NUL 2>&1" ..
            " || copy /Y " .. cmd_quote(bun) .. " " .. cmd_quote(bunx) .. " >NUL"
    else
        -- The relative target keeps working when vfox moves the SDK directory.
        command = "ln -sfn 'bun' " .. shell_quote(bunx)
    end

    local result = os.execute(command)
    if result ~= 0 and result ~= true then
        error("bun: failed to create " .. bunx .. " (command exited with " .. tostring(result) .. ")")
    end
end
