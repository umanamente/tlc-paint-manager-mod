-- INI profiles read preferences from the existing account library once. Kit owns
-- revision checks and file publication for the separate scalar preferences file.
local Client = require("paintmanager.vendor.CaretakerKitClient")
local Ini = require("paintmanager.vendor.CaretakerKitIni")
local Library = require("paintmanager.local_library")
local Format = require("paintmanager.kit_preferences")
local M = {}

-- An unreadable existing file must still report a read error through the codec.
local function may_exist(path)
    local file, _, code = io.open(path, "rb")
    if not file then return code ~= 2 end
    file:close()
    return true
end

function M.new(fields, resolve)
    local mapping = {formatVersion = {type = "number"}}
    for _, field in ipairs(fields) do
        local kind = field.valueType or field.type
        mapping[field.id] = {type = kind == "enum" and "string" or kind == "integer" and "number" or kind}
    end
    local ini = assert(Ini.codec(mapping))
    local codec = {
        decode = function(bytes)
            local values, document = ini.decode(bytes)
            if not values then return nil, document end
            if values.formatVersion ~= nil and values.formatVersion ~= 1 then return nil, "settings_schema_version" end
            if bytes ~= "" and not next(values) then return nil, "settings_invalid_file" end
            values.formatVersion = nil
            return values, document
        end,
        encode = function(changes, document, values)
            local patch = {formatVersion = 1}
            for key, value in pairs(changes) do patch[key] = value end
            return ini.encode(patch, document, values)
        end,
    }
    local path, settings_path, file, import, failure
    local store = {}

    local function refreshScope()
        local current, early, has_directory = resolve()
        local target
        if current then
            target = assert(current:match("^(.*[/\\\\])PaintManager%.library%.json$"), "Unexpected PaintManager library path")
                .. "PaintManager.settings.ini"
            -- Keep a profile first configured at the title on its original file,
            -- including recovery from its backup after the game creates SaveGames.
            if early and (not has_directory or may_exist(early) or may_exist(early .. ".bak")) then target = early end
        end
        if current ~= path or target ~= settings_path then
            if import then import:cancel("Account changed") end
            path, settings_path, file, import, failure = current, target, nil, nil, nil
            if path then
                file = assert(Client.settingsFile(settings_path, codec))
                local existing, stamp = file.read()
                if existing and stamp == "" then import = Library.begin_load(path) end
            end
        end
    end

    function store.suspend()
        if import then import:cancel("Settings polling paused") end
        path, settings_path, file, import, failure = nil, nil, nil, nil, nil
    end

    function store.step(budget)
        refreshScope()
        if not import then return end
        local status = import:step(budget)
        if status.state == "running" then return end
        local document = import:get_result()
        import = nil
        if status.state ~= "done" then failure = "settings_import_failed"; return end
        if not document then return end
        local values = {}
        for _, field in ipairs(fields) do
            local key = field.id == "shipRadiusMeters" and "shipRadiusCm" or field.id
            values[key] = document.sections.settings.data[key]
        end
        local imported_file = file
        refreshScope()
        if file ~= imported_file then return end
        local ok, reason = file.apply(Format.toKit(values), "")
        if not ok and reason ~= "settings_conflict" then failure = reason end
    end

    function store.read()
        if not file or import then return nil, "settings_loading" end
        if failure then return nil, failure end
        local values, stamp = file.read()
        if not values then return nil, stamp end
        local valid, reason = Format.fromKit(values)
        if not valid then return nil, reason end
        return values, settings_path .. "|" .. stamp
    end
    function store.apply(changes, expected)
        refreshScope()
        local values, stamp = store.read()
        if not values then return nil, stamp end
        if stamp ~= expected then return nil, "settings_conflict" end
        local valid, reason = Format.fromKit(changes)
        if not valid then return nil, reason end
        return file.apply(changes, stamp:sub(#settings_path + 2))
    end
    function store.loading() return import ~= nil end
    return store
end
return M
