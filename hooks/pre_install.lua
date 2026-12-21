local util = require("util")

--- Canary is a channel, not a version: Bun publishes one rolling prerelease
--- whose assets are replaced with every new build, so it has no immutable
--- version of its own. It is resolved by its own request (one instead of the
--- whole release list) and installs under the name `canary`.
---
--- That name is a channel name, so a plain `vfox install bun@canary` reports it
--- as installed once it exists. `vfox install bun@canary --reinstall` fetches
--- the build that is current then, and `--as <name>` keeps a snapshot next to
--- it (for example `--as canary-20261221`).
--- @return table Version information
local function canary()
    local build = util:getCanary()
    if build == nil then
        error(
            "bun: Bun publishes no canary build for " .. RUNTIME.osType .. "/" .. RUNTIME.archType
        )
    end
    return build
end

--- Returns some pre-installed information, such as version number, download address, local files, etc.
--- If checksum is provided, vfox will automatically check it for you.
--- @param ctx table
--- @field ctx.version string User-input version
--- @return table Version information
function PLUGIN:PreInstall(ctx)
    -- Before the release list: canary costs one request and never paginates.
    if ctx.version == util.CANARY_VERSION then
        return canary()
    end

    if #util.RELEASES == 0 then
        util:getInfo()
    end
    local releases = util.RELEASES
    table.sort(releases, function(a, b)
        return util:compare_versions(a, b)
    end)
    if ctx.version == "latest" then
        return releases[1]
    end
    for _, release in ipairs(releases) do
        if release.version == ctx.version then
            return release
        end
    end

    -- Match `major` OR `major.minor`
    local ctx_version_parts = util:split_versions(ctx.version)
    for _, release in ipairs(releases) do
        local release_version_parts = util:split_versions(release.version)
        if #ctx_version_parts == 1 then
            -- major
            if ctx_version_parts[1] == release_version_parts[1] then
                return release
            end
        elseif #ctx_version_parts == 2 then
            -- major.minor
            if ctx_version_parts[1] == release_version_parts[1] and ctx_version_parts[2] == release_version_parts[2] then
                return release
            end
        end
    end

    return {}
end
