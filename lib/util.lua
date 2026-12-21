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

--- The asset file name of this machine's Bun build. Bun publishes `-baseline`
--- builds for x64 CPUs without AVX2.
--- @return string File name, or "" for a platform Bun has no build for
function util:assetName()
    local platform = string.lower(RUNTIME.osType .. "-" .. RUNTIME.archType)

    -- 检测 CPU 是否支持 AVX2 指令集，如果不支持则添加 -baseline 后缀
    if platform == "darwin-amd64" then
        local handle = io.popen("sysctl -a | grep machdep.cpu | grep AVX2")
        local result = handle:read("*a")
        handle:close()
        if result == "" then
            platform = platform .. "-baseline"
        end
    elseif platform == "linux-amd64" then
        local handle = io.popen("cat /proc/cpuinfo | grep avx2")
        local result = handle:read("*a")
        handle:close()
        if result == "" then
            platform = platform .. "-baseline"
        end
    end

    local platform_map = {
        ["windows-amd64"] = "bun-windows-x64.zip",
        ["linux-amd64"] = "bun-linux-x64.zip",
        ["linux-amd64-baseline"] = "bun-linux-x64-baseline.zip",
        ["linux-arm64"] = "bun-linux-aarch64.zip",
        ["darwin-amd64"] = "bun-darwin-x64.zip",
        ["darwin-amd64-baseline"] = "bun-darwin-x64-baseline.zip",
        ["darwin-arm64"] = "bun-darwin-aarch64.zip"
    }
    return platform_map[platform] or ""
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
    if asset_name == "" then
        return nil
    end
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
