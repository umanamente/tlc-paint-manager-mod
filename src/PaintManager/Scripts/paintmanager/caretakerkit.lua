local Client = require("paintmanager.vendor.CaretakerKitClient")
local Format = require("paintmanager.kit_preferences")
local M = {}

local function register(mod, owner)
    local t = owner.text
    assert(mod.ui.setIcon("paint"))
    local fields = Format.fields(t)
    local sessionValues = {}
    local sessionStorage = {
        read = function() return sessionValues end,
        apply = function(changes)
            for key, value in pairs(changes) do sessionValues[key] = value end
            return true
        end,
    }
    local storage = owner.sessionOnly and sessionStorage or owner.accountStore and require("paintmanager.kit_account_settings").new(fields, owner.accountStore)
        or {read=function()
            local native, stamp = owner.read()
            if not native then return nil, stamp end
            return Format.toKit(native), stamp
        end, apply=function(delta, _, complete)
            local native, reason = Format.fromKit(delta)
            if not native then return nil, reason end
            return owner.write(native, complete)
        end}
    local prefs, language
    local function current()
        local values = {}
        for _, field in ipairs(fields) do
            local value, status = prefs:get(field.id)
            if status ~= "ready" then return nil end
            values[field.id] = value
        end
        return Format.fromKit(values)
    end
    -- Replace descriptors under the same IDs after the game or mod language changes.
    -- Existing assignments remain owned by the SDK and physical bindings are registered once.
    local function describe(first)
        language = owner.language and owner.language()
        fields = Format.fields(t)
        local toggle = assert(mod.actions.register("open", {
            label=t("ui.button.open_paintmanager"), ownsInput=owner.ownsInput, run=owner.toggle,
        }))
        local settings = assert(mod.actions.register("settings", {label=t("ui.caretakerkit.settings"), run=owner.openSettings}))
        prefs = assert(mod.settings.define("display", {label="PaintManager", fields=fields,
            storage=storage, async=not owner.accountStore and not owner.sessionOnly}))
        if owner.publish then
            assert(prefs:onChanged(function() owner.publish(current()) end))
            owner.publish(current())
        end

        local names = assert(mod.actions.register("showNames", {
            label=t("ui.settings.names"), context="any",
            readValue=function() return t(prefs:get("showNames") and "ui.processing.on" or "ui.processing.off") end,
            run=function() return prefs:apply({showNames=not prefs:get("showNames")}, nil, owner.report) end,
        }))
        assert(mod.quickMenu.offer(toggle, {text="🎨", background="#214847", foreground="#B4EEDF", direction="N"}))
        assert(mod.quickMenu.offer(settings, {text="PM", background="#353A53", foreground="#DFDEFF", direction="W"}))
        assert(mod.ui.registerPage("main", {label="PaintManager", buttons={toggle, settings, names}}))
        if first and owner.shortcut then assert(mod.bindings.register(toggle, {default=owner.shortcut})) end
        for _, diagnostic in ipairs(owner.diagnostics or {}) do
            local command = assert(mod.actions.register(diagnostic.id, {label=t(diagnostic.labelKey),
                canRun=owner.developerEnabled, run=diagnostic.run}))
            if first and diagnostic.shortcut then assert(mod.bindings.register(command, {default=diagnostic.shortcut})) end
        end
    end
    describe(true)
    return {disconnect=function() mod:disconnect() end,
        apply=function(changes) return prefs:apply(Format.toKit(changes), nil, owner.report) end,
        refresh=function(budget)
            if owner.accountStore then storage.step(budget) end
            if owner.language and language ~= owner.language() and not owner.writing() then describe(false) end
            prefs:reload()
        end,
        importing=function() return owner.accountStore and storage.loading() end}
end

function M.connect(owner)
    local mod = assert(Client.connect({modId="paintmanager", modVersion=owner.version, modName="PaintManager"}))
    local ok, result = pcall(register, mod, owner)
    if not ok then mod:disconnect(); error(result) end
    return result
end
return M
