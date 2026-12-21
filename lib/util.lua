local http = require("http")
local json = require("json")
local util = {}

util.__index = util
local utilSingleton = setmetatable({}, util)
utilSingleton.SOURCE_URL = "https://api.github.com/repos/oven-sh/bun/releases"
-- The canary build is a single prerelease whose assets are replaced in place,
-- so it is not a version: it is asked for by its tag, one request instead of
-- the whole release list. See `getCanary`.
utilSingleton.CANARY_URL = "https://api.github.com/repos/oven-sh/bun/releases/tags/canary"
utilSingleton.CANARY_VERSION = "canary"
utilSingleton.RELEASES = {}

--- Answer both Windows questions in one PowerShell call: the OS architecture
--- (which stays ARM64 for an x64 process running under emulation, unlike the
--- process architecture) and AVX2 support.
---
--- Bun's own installer probes AVX2 with
--- `IsProcessorFeaturePresent(PF_AVX2_INSTRUCTIONS_AVAILABLE)`, feature 40.
--- PowerShell 7 exposes the same check through the .NET intrinsics APIs, so
--- try that first and fall back to the Win32 call. `[char]34` builds the C#
--- quotes at runtime and no double quote appears in the command: `cmd.exe /c`
--- receives it through Go's argv escaping, which would mangle one.
local WINDOWS_PROBE_COMMAND = "powershell -NoProfile -NonInteractive -Command " ..
    [[$a=$null; try{$a=[System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture}catch{};]] ..
    [[ Write-Output ('arch='+$a); if($a -eq 'Arm64'){Write-Output 'avx2=skip'}else{]] ..
    [[$r=$null; try{$r=[System.Runtime.Intrinsics.X86.Avx2]::IsSupported}catch{};]] ..
    [[ if($null -eq $r){try{$q=[char]34; $d='[DllImport('+$q+'kernel32.dll'+$q+')] public static extern bool IsProcessorFeaturePresent(int f);';]] ..
    [[ $t=Add-Type -MemberDefinition $d -Name K32 -Namespace W -PassThru; $r=$t::IsProcessorFeaturePresent(40)}catch{}};]] ..
    [[ if($r -eq $true){Write-Output 'avx2=yes'}elseif($r -eq $false){Write-Output 'avx2=no'}else{Write-Output 'avx2=unknown'}}]]

function util:split_versions(version)
    local parts = {}
    for part in string.gmatch(version, "[^.]+") do
        table.insert(parts, tonumber(part))
    end
    return parts
end

function util:compare_versions(v1o, v2o)
    local v1 = v1o.version
    local v2 = v2o.version
    local v1_parts = {}
    for part in string.gmatch(v1, "[^.]+") do
        table.insert(v1_parts, tonumber(part))
    end

    local v2_parts = {}
    for part in string.gmatch(v2, "[^.]+") do
        table.insert(v2_parts, tonumber(part))
    end

    for i = 1, math.max(#v1_parts, #v2_parts) do
        local v1_part = v1_parts[i] or 0
        local v2_part = v2_parts[i] or 0
        if v1_part > v2_part then
            return true
        elseif v1_part < v2_part then
            return false
        end
    end

    return false
end

-- 解析 GitHub API 响应中的 Link 头部，提取下一页 URL
function util:parseLinkHeader(linkHeader)
    if not linkHeader then
        return nil
    end

    -- 匹配 rel="next" 的链接
    local nextUrl = linkHeader:match('<([^>]+)>%s*;%s*rel="next"')
    return nextUrl
end

--- Run a shell command and return its stdout. Probes must never abort an
--- install, so a missing shell (or a test harness that disables `io.popen`)
--- degrades to empty output.
function util:run_command(command)
    local ok, handle = pcall(io.popen, command)
    if not ok or handle == nil then
        return ""
    end
    local output = handle:read("*a")
    handle:close()
    return output or ""
end

--- Linux systems built against musl (Alpine and friends) need the `-musl`
--- assets: the glibc build does not load. Alpine marks itself with a release
--- file; everything else is identified by musl's `ldd`.
function util:is_musl()
    local ok, release = pcall(io.open, "/etc/alpine-release", "r")
    if ok and release ~= nil then
        release:close()
        return true
    end
    return string.find(string.lower(util:run_command("ldd --version 2>&1")), "musl", 1, true) ~= nil
end

--- Rosetta 2: an x64 process on Apple Silicon runs emulated, so upstream
--- installers switch to the native aarch64 build. Intel Macs report an
--- unknown sysctl instead of 1.
function util:is_rosetta()
    local output = util:run_command("sysctl -n sysctl.proc_translated 2>/dev/null")
    return string.match(output, "^%s*1%s*$") ~= nil
end

--- @return table {arch = "ARM64"|"X64"|nil, avx2 = boolean|nil}
function util:windows_probe()
    local output = util:run_command(WINDOWS_PROBE_COMMAND)
    local probe = {}
    local arch = string.match(output, "arch=([%w_]+)")
    if arch ~= nil and arch ~= "" then
        probe.arch = string.upper(arch)
    end
    -- `avx2=skip` (native ARM64) and `avx2=unknown` leave this nil: neither
    -- has a baseline build to pick.
    local avx2 = string.match(output, "avx2=(%a+)")
    if avx2 == "yes" then
        probe.avx2 = true
    elseif avx2 == "no" then
        probe.avx2 = false
    end
    return probe
end

--- @return boolean|nil true/false when the CPU feature is known, nil when the
--- probe is unavailable (the caller then keeps the non-baseline build).
function util:avx2_supported(osType)
    local command
    if osType == "darwin" then
        command = "sysctl -a 2>/dev/null | grep machdep.cpu | grep -i avx2"
    elseif osType == "linux" then
        command = "grep -m1 -i avx2 /proc/cpuinfo 2>/dev/null"
    else
        return nil
    end
    return util:run_command(command) ~= ""
end

--- Collect the probes a target decision depends on for one host.
function util:probe(osType, archType)
    local probes = {}
    if osType == "darwin" then
        probes.rosetta = util:is_rosetta()
        if archType == "amd64" and not probes.rosetta then
            probes.avx2 = util:avx2_supported("darwin")
        end
    elseif osType == "linux" then
        probes.musl = util:is_musl()
        if archType == "amd64" then
            probes.avx2 = util:avx2_supported("linux")
        end
    elseif osType == "windows" then
        if archType == "amd64" then
            local probe = util:windows_probe()
            probes.windows_arch = probe.arch
            probes.avx2 = probe.avx2
        end
    end
    return probes
end

--- Map the host reported by vfox plus its probes to the asset Bun publishes.
--- @return string|nil Asset name, or nil plus "<os>/<arch>" when Bun has no build.
function util:resolve_target(osType, archType, probes)
    osType = string.lower(tostring(osType or ""))
    archType = string.lower(tostring(archType or ""))
    probes = probes or {}
    local reason = osType .. "/" .. archType

    -- A x64 process can still be running on an ARM64 machine (Rosetta 2 on
    -- macOS, x64 emulation on Windows); prefer the native build there.
    if archType == "amd64" and probes.rosetta then
        archType = "arm64"
    elseif archType == "amd64" and probes.windows_arch == "ARM64" then
        archType = "arm64"
    end

    if archType ~= "amd64" and archType ~= "arm64" then
        return nil, reason
    end

    -- Bun only publishes `-baseline` builds for x64, and the musl suffix comes
    -- before it: bun-linux-x64-musl-baseline.zip.
    local packageArch = (archType == "arm64") and "aarch64" or "x64"
    local baseline = ""
    if archType == "amd64" and probes.avx2 == false then
        baseline = "-baseline"
    end
    local musl = (osType == "linux" and probes.musl) and "-musl" or ""

    local target
    if osType == "darwin" then
        target = "darwin-" .. packageArch .. baseline
    elseif osType == "linux" then
        target = "linux-" .. packageArch .. musl .. baseline
    elseif osType == "windows" then
        target = "windows-" .. packageArch .. baseline
    else
        return nil, reason
    end
    return "bun-" .. target .. ".zip"
end

--- The asset file name of this machine's Bun build. An unsupported platform
--- fails here, before any API request, instead of reporting an empty list.
--- @return string File name
function util:assetName()
    local osType = string.lower(tostring(RUNTIME.osType or ""))
    local archType = string.lower(tostring(RUNTIME.archType or ""))
    local target, reason = util:resolve_target(osType, archType, util:probe(osType, archType))
    if target == nil then
        error("bun: no release build is available for " .. reason ..
            " (Bun publishes darwin, linux and windows builds for x64 and aarch64 only)")
    end
    return target
end

--- @param resp table Response of `http.get`
--- @return table Decoded JSON body
local function decode(resp)
    return json.decode(resp.body)
end

--- Prints the wait time of an exhausted GitHub API quota, which the anonymous
--- limit makes a common cause of a failed fetch.
--- @param resp table Response of `http.get`
local function reportRateLimit(resp)
    local remaining = resp.headers["X-Ratelimit-Remaining"] or resp.headers["x-ratelimit-remaining"]
    local reset = resp.headers["X-Ratelimit-Reset"] or resp.headers["x-ratelimit-reset"]
    if remaining ~= "0" or reset == nil then
        return
    end

    local wait_seconds = reset - os.time()
    local minutes = math.floor(wait_seconds / 60)
    local seconds = math.floor(wait_seconds % 60)
    local time = (minutes > 0) and (minutes .. " minutes") or (seconds .. " seconds")
    local ok, body = pcall(json.decode, resp.body)
    if ok and body ~= nil and body.message ~= nil then
        print("📢 [Github] " .. body.message .. " " .. tostring(body.documentation_url))
    end
    print("📢 Please try again in " .. time)
end

--- Performs a GET and fails with the plugin's usual message when the API
--- answers anything but 200.
--- @param url string
--- @return table Response of `http.get`
local function get(url)
    local resp, err = http.get({
        url = url
    })
    if err ~= nil then
        error("Failed to get information: " .. err)
    end
    if resp.status_code ~= 200 then
        reportRateLimit(resp)
        error("Failed to get information: status_code =>" .. resp.status_code)
    end
    return resp
end

--- @param release table Release of the GitHub API
--- @param asset_name string
--- @return string|nil Download URL of the asset
local function findAsset(release, asset_name)
    for _, asset in ipairs(release.assets or {}) do
        if asset.name == asset_name then
            return asset.browser_download_url
        end
    end
    return nil
end

--- Only `bun-v*` tags are versions. The repository also carries the rolling
--- `canary` prerelease, `not-quite-v0` and early `bun-build-*` tags; keeping
--- them out of the list keeps the version list meaningful for vfox, which
--- treats a version as an installation name, sorts it and takes the first
--- entry as `latest`.
--- @param tag string|nil
--- @return boolean
local function isReleaseTag(tag)
    return tag ~= nil and string.match(tag, "^bun%-v") ~= nil
end

--- All stable versions installable on this machine, newest first.
function util:getInfo()
    local target = util:assetName()
    local result = {}
    -- A second call in the same process starts from the list it fetches now.
    utilSingleton.RELEASES = {}

    -- 获取所有分页的 releases 数据
    local allReleases = {}
    local currentUrl = utilSingleton.SOURCE_URL
    while currentUrl do
        local resp = get(currentUrl)
        for _, release in ipairs(decode(resp)) do
            -- 将当前页的 releases 添加到总列表中
            table.insert(allReleases, release)
        end

        -- 检查是否有下一页
        local linkHeader = resp.headers["Link"] or resp.headers["link"]
        currentUrl = util:parseLinkHeader(linkHeader)
    end

    -- 处理所有获取到的 releases
    for _, release in ipairs(allReleases) do
        if isReleaseTag(release.tag_name) then
            local version = release.tag_name:gsub("bun%-v", ""):gsub("^v", "")
            local url = findAsset(release, target)
            if url ~= nil then
                table.insert(result, { version = version, note = "" })
                table.insert(utilSingleton.RELEASES, { version = version, url = url })
            end
        end
    end

    table.sort(result, function(a, b)
        return util:compare_versions(a, b)
    end)
    return result
end

--- The canary build for this machine, or nil when Bun publishes none.
---
--- Canary is a channel, not a version: one release, tagged `canary`, whose
--- assets are replaced with every new build. It installs under the name
--- `canary`, so a plain `vfox install bun@canary` reports it as installed once
--- it exists and `--reinstall` fetches the build current at that moment. It is
--- kept out of `Available` so that the version list, `latest` and `vfox
--- search` only ever name immutable releases.
--- @return table|nil { version = "canary", url = string }
function util:getCanary()
    local release = decode(get(utilSingleton.CANARY_URL))
    local url = findAsset(release, util:assetName())
    if url == nil then
        return nil
    end
    return { version = utilSingleton.CANARY_VERSION, url = url }
end

return utilSingleton
