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
    local names = require("paintmanager.i18n").language_name
    local localeOptions = {}
    for _, code in ipairs(languages.choices) do
        localeOptions[#localeOptions+1] = {id=code, label=code == "auto" and t("ui.settings.language_auto") or names(code)}
    end
    local fields = {
        {id="showNames", type="boolean", default=false, label=t("ui.settings.names"), legacyAction="showNames"},
        {id="uiLanguage", valueType="string", default="auto", label=t("ui.settings.language"),
            domain={kind="choices",values=localeOptions}, ui={widget="segments"}},
        {id="tileDensity", type="enum", default="comfortable", label=t("ui.settings.density"), ui={widget="segments"},
            options=options("ui.settings.", {"comfortable","compact"})},
        {id="sort", type="enum", default="name_asc", label=t("ui.settings.sort"),
            options=options("ui.sort.", {"name_asc","name_desc","count_desc","count_asc"})},
        {id="lastPage", type="enum", default="learned", label=t("ui.caretakerkit.start_page"),
            options=options("ui.tab.", {"learned","ready","missing","presets","settings"})},
        {id="shipRadiusMeters", valueType="integer", default=35, unit="meter", label=t("ui.settings.ship_radius"),
            domain={kind="choices",values={35,40,45,50}}, ui={widget="slider"},
            acceptStored=function(v) return v >= 35 and v <= 50 and math.abs(v*100-math.floor(v*100+0.5)) < 1e-7 end},
        {id="paintTransferQuantity", type="string", default=tostring(quantity.default), ui={widget="quantity"},
            label=t("ui.settings.backpack_target"), validate=function(v)
                local count = v == "all" and v or tonumber(v)
                if quantity.valid(count) and tostring(count) == v then return true end
                return false,t("ui.settings.invalid_backpack_target",{maximum=quantity.maximum})
            end},
        {id="depositSimilarAllColors", type="boolean", default=true, label=t("ui.settings.deposit_similar_all_colors")},
        {id="showDepositAllPaints", type="boolean", default=false, label=t("ui.settings.show_deposit_all_paints")},
        {id="showDeveloperTools", type="boolean", default=false, label=t("ui.settings.developer"), tags={"debug"}},
    }
    local help = {{"names","showNames"},{"language","language"},{"density","density"},{"sort","sort"},
        {"lastPage"},{"ship_radius","ship_radius"},{"quantity","quantity"},{"similar","depositSimilarAllColors"},
        {"deposit","showDepositAllPaints"},{"developer","showDeveloperTools"}}
    for i, field in ipairs(fields) do
        field.shortDescription = t("ui.caretakerkit.short." .. help[i][1])
        field.description = t(help[i][2] and "ui.settings.help." .. help[i][2] or "ui.caretakerkit.help.lastPage")
    end
    return fields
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
