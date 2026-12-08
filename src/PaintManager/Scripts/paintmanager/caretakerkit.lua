local Client = require("paintmanager.vendor.CaretakerKitClient")
local Format = require("paintmanager.kit_preferences")
local M = {}

local function register(mod, owner)
    local t = owner.text
    assert(mod.ui.setIcon("paint"))
    local messages = require("paintmanager.i18n")
    local languages = require("paintmanager.languages")
    local catalogs, localeNames = {}, {}
    for _, code in ipairs(languages.choices) do
        if code ~= "auto" then
            catalogs[code] = function(key) return messages.text_for(code,key) end
            localeNames[code] = messages.language_name(code)
        end
    end
    local L = assert(mod.i18n.define({sourceLocale="en", catalogs=catalogs, names=localeNames,
        gameLanguage=function() return languages.resolve("auto", languages.game_language()) end,
        picker={bind="display.uiLanguage",widget="segments",autoKey="ui.settings.language_auto"}}))
    local fields = Format.fields(function(key, values)
        if values then return t(key, values) end
        return L:key(key)
    end)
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
    local prefs
    local function current()
        local values = {}
        for _, field in ipairs(fields) do
            local value, status = prefs:get(field.id)
            if status ~= "ready" then return nil end
            values[field.id] = value
        end
        return Format.fromKit(values)
    end
    local toggle = assert(mod.actions.register("open", {
        label=L:key("ui.button.open_paintmanager"), ownsInput=owner.ownsInput, run=owner.toggle,
    }))
    local settings = assert(mod.actions.register("settings", {label=L:key("ui.caretakerkit.settings"), run=owner.openSettings}))
    prefs = assert(mod.settings.define("display", {label="PaintManager", fields=fields,
        storage=storage, async=not owner.accountStore and not owner.sessionOnly}))
    if owner.accountStore then
        assert(prefs:onChanged(function()
            if prefs:isPollingPaused() then storage.suspend() end
        end))
    end
    if owner.publish then
        assert(prefs:onChanged(function() owner.publish(current()) end))
        owner.publish(current())
    end

    local names = assert(mod.actions.register("showNames", {
        label=L:key("ui.settings.names"), context="any",
        readValue=function() return t(prefs:get("showNames") and "ui.processing.on" or "ui.processing.off") end,
        run=function() return prefs:apply({showNames=not prefs:get("showNames")}, nil, owner.report) end,
    }))
    assert(mod.quickMenu.offer(toggle, {text="🎨", background="#214847", foreground="#B4EEDF", direction="N"}))
    assert(mod.quickMenu.offer(settings, {text="PM", background="#353A53", foreground="#DFDEFF", direction="W"}))
    assert(mod.ui.registerPage("main", {label="PaintManager", buttons={toggle, settings, names}}))
    if owner.shortcut then assert(mod.bindings.register(toggle, {default=owner.shortcut})) end
    for _, diagnostic in ipairs(owner.diagnostics or {}) do
        local command = assert(mod.actions.register(diagnostic.id, {label=L:key(diagnostic.labelKey), tags={"debug"},
            canRun=owner.developerEnabled, run=diagnostic.run}))
        if diagnostic.shortcut then assert(mod.bindings.register(command, {default=diagnostic.shortcut})) end
    end
    return {disconnect=function() mod:disconnect() end,
        apply=function(changes) return prefs:apply(Format.toKit(changes), nil, owner.report) end,
        refresh=function(budget)
            if prefs:isPollingPaused() then return end
            if owner.accountStore then storage.step(budget) end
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
