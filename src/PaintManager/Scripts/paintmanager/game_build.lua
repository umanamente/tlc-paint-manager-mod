-- Native workflows admitted on the original reference and the qualified Update 7 build.
local M = { update7 = "27024100" }
function M.supported(build, reference)
    return type(build) == "string" and (build == reference or build == M.update7)
end
return M
