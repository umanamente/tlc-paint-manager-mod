-- Independent qualifications for game-facing operations. A new Steam build
-- starts with account-scoped files only. Their resolvers must still prove the
-- active account and validate the files before any local change.
local M = { update7 = "27024100", update8 = "27464364" }

local reference_build = { recipes=true, inventory=true, apply=true, editor=true, mirror=true, settings="library" }
local qualified = {
    [M.update7] = { recipes=true, inventory=true, apply=true, editor=true, mirror=true, settings="ini" },
    [M.update8] = { recipes=true, inventory=true, apply=true, editor=true, mirror=true, settings="ini" },
}
local unverified = { settings="ini" }

function M.for_build(build, reference)
    local profile = qualified[build] or unverified
    if type(build) == "string" and build:match("^%d+$") and build == reference then profile = reference_build end
    -- Applying a layout always moves inventory, even when the preset is local.
    local apply = profile.apply and profile.inventory or false
    return {
        recipes = profile.recipes == true,
        inventory = profile.inventory == true,
        apply = apply,
        editor = profile.editor == true,
        mirror = profile.mirror == true,
        accountIni = profile.settings == "ini",
        limited = not (profile.recipes and profile.inventory and apply and profile.editor and profile.mirror),
    }
end

return M
