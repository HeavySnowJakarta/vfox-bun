-- Platform matrix. The probes shell out (and read /etc/alpine-release), which
-- vfox's test VM disables by default, so both are stubbed here. Every case
-- below then runs the real detection code against simulated host output.
local real_open = io.open

local stub = {
    -- Ordered { needle, stdout } pairs; the first command containing the needle
    -- wins. Commands that match nothing print "".
    commands = {},
    alpine_release = false,
    http_calls = 0,
}

local function answer(...)
    stub.commands = {}
    local count = select("#", ...)
    local i = 1
    while i <= count do
        stub.commands[#stub.commands + 1] = { select(i, ...), select(i + 1, ...) }
        i = i + 2
    end
end

io.open = function(path, mode)
    if path == "/etc/alpine-release" then
        if stub.alpine_release then
            return { close = function() end }
        end
        return nil
    end
    return real_open(path, mode)
end

io.popen = function(command)
    local output = ""
    for _, entry in ipairs(stub.commands) do
        if string.find(command, entry[1], 1, true) then
            output = entry[2]
            break
        end
    end
    return {
        read = function()
            return output
        end,
        close = function() end,
    }
end

-- Every asset Bun v1.5.0 publishes, minus the `-profile` debug builds.
local ASSETS = {
    "bun-darwin-aarch64.zip",
    "bun-darwin-x64.zip",
    "bun-darwin-x64-baseline.zip",
    "bun-linux-aarch64.zip",
    "bun-linux-aarch64-musl.zip",
    "bun-linux-x64.zip",
    "bun-linux-x64-baseline.zip",
    "bun-linux-x64-musl.zip",
    "bun-linux-x64-musl-baseline.zip",
    "bun-windows-aarch64.zip",
    "bun-windows-x64.zip",
    "bun-windows-x64-baseline.zip",
}

local function releases_body()
    local assets = {}
    for _, name in ipairs(ASSETS) do
        assets[#assets + 1] = string.format(
            '{"name":"%s","browser_download_url":"https://example.test/%s"}', name, name)
    end
    return '[{"tag_name":"bun-v1.3.3","assets":[' .. table.concat(assets, ",") .. ']}]'
end

local test = require("vfox.test")
local plugin = test.load({
    os = "linux",
    arch = "amd64",
    http = function()
        stub.http_calls = stub.http_calls + 1
        return { status_code = 200, headers = {}, body = releases_body() }
    end,
})
local util = require("util")

-- 1. Target selection, independently of how the probes are collected.
local matrix = {
    { "darwin", "arm64", {}, "bun-darwin-aarch64.zip" },
    { "darwin", "arm64", { avx2 = false }, "bun-darwin-aarch64.zip" },
    { "darwin", "amd64", { avx2 = true }, "bun-darwin-x64.zip" },
    { "darwin", "amd64", { avx2 = false }, "bun-darwin-x64-baseline.zip" },
    { "darwin", "amd64", { rosetta = true, avx2 = false }, "bun-darwin-aarch64.zip" },
    { "linux", "amd64", { avx2 = true }, "bun-linux-x64.zip" },
    { "linux", "amd64", { avx2 = false }, "bun-linux-x64-baseline.zip" },
    { "linux", "amd64", { avx2 = true, musl = true }, "bun-linux-x64-musl.zip" },
    { "linux", "amd64", { avx2 = false, musl = true }, "bun-linux-x64-musl-baseline.zip" },
    { "linux", "arm64", {}, "bun-linux-aarch64.zip" },
    { "linux", "arm64", { musl = true }, "bun-linux-aarch64-musl.zip" },
    { "windows", "amd64", { avx2 = true }, "bun-windows-x64.zip" },
    { "windows", "amd64", { avx2 = false }, "bun-windows-x64-baseline.zip" },
    { "windows", "arm64", {}, "bun-windows-aarch64.zip" },
    -- x64 Bun running on an ARM64 Windows host (x64 emulation).
    { "windows", "amd64", { windows_arch = "ARM64" }, "bun-windows-aarch64.zip" },
    -- vfox reports the OS in Go casing on some builds.
    { "Darwin", "AMD64", { avx2 = true }, "bun-darwin-x64.zip" },
}

for _, case in ipairs(matrix) do
    local target = util:resolve_target(case[1], case[2], case[3])
    assert(target == case[4], string.format("%s/%s: expected %s, got %s",
        case[1], case[2], case[4], tostring(target)))
end

-- 2. Platforms Bun does not build for keep the reason readable.
for _, case in ipairs({ { "freebsd", "amd64" }, { "linux", "386" }, { "linux", "armv7" },
    { "linux", "loong64" }, { "android", "arm64" } }) do
    local target, reason = util:resolve_target(case[1], case[2], {})
    assert(target == nil, case[1] .. "/" .. case[2] .. " should be unsupported")
    assert(reason == case[1] .. "/" .. case[2], "unexpected reason: " .. tostring(reason))
end

-- 3. Probe parsing.
answer("sysctl -n sysctl.proc_translated", "1\n")
assert(util:is_rosetta() == true)
answer("sysctl -n sysctl.proc_translated", "0\n")
assert(util:is_rosetta() == false)
-- Intel Macs do not know the sysctl at all.
answer("sysctl -n sysctl.proc_translated", "sysctl: unknown oid 'sysctl.proc_translated'\n")
assert(util:is_rosetta() == false)

stub.alpine_release = true
answer()
assert(util:is_musl() == true)
stub.alpine_release = false
answer("ldd --version", "musl libc (x86_64)\nVersion 1.2.4\n")
assert(util:is_musl() == true)
answer("ldd --version", "ldd (Ubuntu GLIBC 2.35-0ubuntu3.8) 2.35\n")
assert(util:is_musl() == false)

answer("grep machdep.cpu", "machdep.cpu.leaf7_features: RDTSBP AVX2 BMI1 BMI2\n")
assert(util:avx2_supported("darwin") == true)
answer("grep machdep.cpu", "")
assert(util:avx2_supported("darwin") == false)

answer("avx2 /proc/cpuinfo", "flags\t\t: fpu avx avx2 sse4_2\n")
assert(util:avx2_supported("linux") == true)
answer("avx2 /proc/cpuinfo", "")
assert(util:avx2_supported("linux") == false)

-- Windows answers the architecture and the AVX2 question in one call. The OS
-- architecture stays Arm64 for an x64 process under emulation, which is why
-- the process architecture cannot be used for the decision.
answer("powershell -NoProfile", "arch=Arm64\navx2=skip\n")
local windows = util:windows_probe()
assert(windows.arch == "ARM64" and windows.avx2 == nil)
answer("powershell -NoProfile", "arch=X64\navx2=yes\n")
windows = util:windows_probe()
assert(windows.arch == "X64" and windows.avx2 == true)
answer("powershell -NoProfile", "arch=X64\navx2=no\n")
assert(util:windows_probe().avx2 == false)
-- No PowerShell (or a locked-down one) leaves both probes unknown.
answer("powershell -NoProfile", "")
windows = util:windows_probe()
assert(windows.arch == nil and windows.avx2 == nil)

-- 4. End to end: Available lists the version whose asset matches the host, and
-- PreInstall downloads that asset.
local function install_case(name, osType, archType, expectedAsset, ...)
    RUNTIME.osType = osType
    RUNTIME.archType = archType
    answer(...)
    local versions = plugin:Available({})
    assert(#versions == 1, name .. ": expected one version, got " .. #versions)
    local archive = plugin:PreInstall({ version = "1.3.3" })
    assert(archive.url == "https://example.test/" .. expectedAsset,
        name .. ": got " .. tostring(archive.url))
end

install_case("alpine x64 without AVX2", "Linux", "amd64", "bun-linux-x64-musl-baseline.zip",
    "ldd --version", "musl libc\n",
    "avx2 /proc/cpuinfo", "")
install_case("alpine arm64", "Linux", "arm64", "bun-linux-aarch64-musl.zip",
    "ldd --version", "musl libc\n")
install_case("glibc arm64", "linux", "arm64", "bun-linux-aarch64.zip",
    "ldd --version", "ldd (GNU libc) 2.39\n")
install_case("windows on arm64", "Windows", "amd64", "bun-windows-aarch64.zip",
    "powershell -NoProfile", "arch=Arm64\navx2=skip\n")
install_case("windows x64 without AVX2", "windows", "amd64", "bun-windows-x64-baseline.zip",
    "powershell -NoProfile", "arch=X64\navx2=no\n")
install_case("windows x64, AVX2 probe unavailable", "windows", "amd64", "bun-windows-x64.zip",
    "powershell -NoProfile", "")
install_case("macOS under Rosetta", "Darwin", "amd64", "bun-darwin-aarch64.zip",
    "sysctl -n sysctl.proc_translated", "1\n")

-- 5. An unsupported host must fail before spending GitHub API quota.
RUNTIME.osType = "FreeBSD"
RUNTIME.archType = "amd64"
local before = stub.http_calls
local ok, err = pcall(function()
    util:getInfo()
end)
assert(not ok, "FreeBSD should not resolve to an asset")
assert(tostring(err):find("freebsd/amd64", 1, true), tostring(err))
assert(stub.http_calls == before, "unsupported platform must not request releases")
