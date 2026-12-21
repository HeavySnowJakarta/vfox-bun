-- The plugin asks the host CPU for AVX2 support and the GitHub API for
-- releases. Both are replaced here: the tests must not run host commands or
-- reach the network.

local function cpuOutput(content)
    return {
        read = function() return content end,
        close = function() return true end,
    }
end

io.popen = function(command)
    if string.find(command, "cpuinfo", 1, true) ~= nil then
        return cpuOutput("flags : fpu avx2\n")
    end
    return cpuOutput("")
end

local test = require("vfox.test")

local API = "https://api.github.com/repos/oven-sh/bun/releases"
local PAGE2 = API .. "?page=2"
local CANARY = API .. "/tags/canary"

-- Two pages, because the plugin follows the Link header. Only `bun-v` tags
-- with an archive for this platform are versions: `canary`, `not-quite-v0`,
-- `bun-build-8` and a release without the archive are not.
local page1 = [[
[
  {
    "tag_name": "bun-v1.5.0",
    "assets": [
      {"name": "bun-linux-x64.zip", "browser_download_url": "https://example.com/1.5.0/bun-linux-x64.zip"}
    ]
  },
  {
    "tag_name": "bun-v1.4.5",
    "assets": [
      {"name": "bun-linux-x64.zip", "browser_download_url": "https://example.com/1.4.5/bun-linux-x64.zip"},
      {"name": "bun-linux-aarch64.zip", "browser_download_url": "https://example.com/1.4.5/bun-linux-aarch64.zip"}
    ]
  }
]
]]

local page2 = [[
[
  {
    "tag_name": "bun-v1.4.4",
    "assets": [
      {"name": "bun-linux-x64.zip", "browser_download_url": "https://example.com/1.4.4/bun-linux-x64.zip"}
    ]
  },
  {
    "tag_name": "canary",
    "assets": [
      {"name": "bun-linux-x64.zip", "browser_download_url": "https://example.com/canary/bun-linux-x64.zip"}
    ]
  },
  {
    "tag_name": "not-quite-v0",
    "assets": [
      {"name": "bun-linux-x64.zip", "browser_download_url": "https://example.com/not-quite-v0/bun-linux-x64.zip"}
    ]
  },
  {
    "tag_name": "bun-build-8",
    "assets": [
      {"name": "bun-linux-x64.zip", "browser_download_url": "https://example.com/bun-build-8/bun-linux-x64.zip"}
    ]
  },
  {
    "tag_name": "bun-v0.0.0-12",
    "assets": []
  }
]
]]

local canaryAssets = {
    { name = "bun-linux-x64.zip", url = "https://example.com/canary/bun-linux-x64.zip" },
}

local function canaryBody()
    local assets = {}
    for _, asset in ipairs(canaryAssets) do
        assets[#assets + 1] = '{"name":"' .. asset.name .. '","browser_download_url":"' .. asset.url .. '"}'
    end
    return '{"tag_name":"canary","assets":[' .. table.concat(assets, ",") .. "]}"
end

local requests = {}

local function handler(request)
    requests[#requests + 1] = request.url
    if request.url == API then
        return {
            status_code = 200,
            headers = { Link = "<" .. PAGE2 .. '>; rel="next"' },
            body = page1,
        }
    elseif request.url == PAGE2 then
        return { status_code = 200, headers = {}, body = page2 }
    elseif request.url == CANARY then
        return { status_code = 200, headers = {}, body = canaryBody() }
    end
    error("unexpected request: " .. tostring(request.url))
end

local plugin = test.load({ os = "linux", arch = "amd64", http = handler })

-- A partial version asks for the whole list and resolves the newest match.
local before = #requests
local archive = plugin:PreInstall({ version = "1.4" })
assert(archive.version == "1.4.5", "expected 1.4.5, got " .. tostring(archive.version))
assert(archive.url == "https://example.com/1.4.5/bun-linux-x64.zip", tostring(archive.url))
assert(#requests - before == 2, "expected two release pages, got " .. tostring(#requests - before))

-- The listed versions are the stable releases with an archive for this
-- platform: no rolling or early tags, and `latest` is the newest one.
local versions = plugin:Available({})
local listed = {}
for _, item in ipairs(versions) do
    listed[item.version] = true
end
assert(listed["1.5.0"] and listed["1.4.5"] and listed["1.4.4"], "stable releases missing")
assert(versions[1].version == "1.5.0", "expected newest first, got " .. tostring(versions[1].version))
assert(not listed["canary"], "canary must not be listed as a version")
assert(not listed["not-quite-v0"], "only bun-v tags are versions")
assert(not listed["bun-build-8"], "only bun-v tags are versions")
assert(not listed["0.0.0-12"], "a release without the archive is not installable")

-- canary is a channel: resolved by its own tag, in one request, and it never
-- appears in the list.
local before = #requests
local canary = plugin:PreInstall({ version = "canary" })
assert(canary.version == "canary", tostring(canary.version))
assert(canary.url == "https://example.com/canary/bun-linux-x64.zip", tostring(canary.url))
assert(requests[#requests] == CANARY, "canary must ask its tag, got " .. tostring(requests[#requests]))
assert(#requests - before == 1, "canary must cost one request, got " .. tostring(#requests - before))

-- latest stays the newest stable release, and the list fetched in this
-- process is reused.
local before = #requests
local latest = plugin:PreInstall({ version = "latest" })
assert(latest.version == "1.5.0", "latest must be a stable release, got " .. tostring(latest.version))
assert(#requests == before, "latest must not fetch again in the same process")

-- An unknown version resolves to nothing; vfox reports it as not found.
local missing = plugin:PreInstall({ version = "9.9.9" })
assert((missing.version or "") == "", "an unknown version must not resolve to one")
assert((missing.url or "") == "", "an unknown version must not have a download")

-- A platform Bun publishes no canary build for fails with its own message.
canaryAssets = {
    { name = "bun-darwin-aarch64.zip", url = "https://example.com/canary/bun-darwin-aarch64.zip" },
}
local ok, err = pcall(function()
    plugin:PreInstall({ version = "canary" })
end)
assert(not ok, "canary without an archive for the platform must fail")
assert(string.find(tostring(err), "canary", 1, true) ~= nil, tostring(err))
