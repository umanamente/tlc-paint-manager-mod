-- Convert the mod's native preference values to the scalar fields accepted by Kit.
local languages = require("paintmanager.languages")
local quantity = require("paintmanager.transfer_quantity")
local M = {}

function M.fields(t)
    local function options(prefix, ids)
        local rows = {}
        for _, id in ipairs(ids) do rows[#rows + 1] = {id = id, label = t(prefix .. id)} end
        return rows
    end
    return {
        {id="showNames", type="boolean", default=false, label=t("ui.settings.names"), legacyAction="showNames"},
        {id="uiLanguage", type="string", default="auto", label=t("ui.settings.language"),
            hint=table.concat(languages.choices, ", ")},
        {id="tileDensity", type="enum", default="comfortable", label=t("ui.settings.density"),
            options=options("ui.settings.", {"comfortable", "compact"})},
        {id="sort", type="enum", default="name_asc", label=t("ui.settings.sort"),
            options=options("ui.sort.", {"name_asc", "name_desc", "count_desc", "count_asc"})},
        {id="lastPage", type="enum", default="learned", label=t("ui.caretakerkit.start_page"),
            options=options("ui.tab.", {"learned", "ready", "missing", "presets", "settings"})},
        {id="shipRadiusMeters", type="number", default=35, min=35, max=50, step=0.01, unit="m",
            label=t("ui.settings.ship_radius")},
        {id="paintTransferQuantity", type="string", default=tostring(quantity.default),
            label=t("ui.settings.backpack_target"), hint="1–2147483647 / all"},
        {id="depositSimilarAllColors", type="boolean", default=true, label=t("ui.settings.deposit_similar_all_colors")},
        {id="showDepositAllPaints", type="boolean", default=false, label=t("ui.settings.show_deposit_all_paints")},
        {id="showDeveloperTools", type="boolean", default=false, label=t("ui.settings.developer")},
    }
end

function M.toKit(values)
    local result = {}
    for key, value in pairs(values) do
        if key == "shipRadiusCm" then result.shipRadiusMeters = value / 100
        elseif key == "paintTransferQuantity" then result[key] = tostring(value)
        else result[key] = value end
    end
    return result
end

function M.fromKit(values)
    local result = {}
    for key, value in pairs(values) do
        if key == "shipRadiusMeters" then
            result.shipRadiusCm = math.floor(value * 100 + 0.5)
        elseif key == "paintTransferQuantity" then
            if type(value) ~= "string" then return nil, "settings_invalid_value" end
            local count = value == "all" and value or value:match("^[1-9]%d*$") and tonumber(value)
            if not quantity.valid(count) or tostring(count) ~= value then return nil, "settings_invalid_value" end
            result[key] = count
        elseif key == "uiLanguage" and not languages.valid(value) then return nil, "settings_invalid_value"
        else result[key] = value end
    end
    return result
end
return M
