-- Version constants shared by the mod, the handshake and the build gate.
local M = {}

M.mod = "0.2.0-test9-dev" -- branch m2-next, not released

-- Side-channel protocol version. Bump on any incompatible message change.
M.protocol = 4 -- 4: OBJECTIVES carries the cleared objectives too (step 7 world check)

-- Steam build IDs of Monster Hunter Wilds this mod version was verified on (ISteamApps::GetAppBuildId).
-- 26623353 (Ver.1.43, Dec 2026) is added only after every registry entry resolved in game on it.
M.verified_builds = {
    [24705561] = "Ver.1.042 (2026-08)",
}

-- REFramework nightly the mod and seamless_net.dll are built and tested against.
M.reframework = "nightly-01476 (726412d)"

-- "major.minor" part used for handshake compatibility (patch releases interoperate).
function M.compat_key(version)
    local major, minor = tostring(version or ""):match("^(%d+)%.(%d+)")
    if not major then return nil end
    return major .. "." .. minor
end

return M
