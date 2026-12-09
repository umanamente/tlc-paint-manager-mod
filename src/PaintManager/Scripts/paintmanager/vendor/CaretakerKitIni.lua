-- CaretakerKitIni 1.0.0
-- SPDX-License-Identifier: MIT
--
-- Optional INI codec for mods using the Caretaker Kit SDK in The Last Caretaker.
-- Map settings field IDs to section/key pairs to read and update an existing INI file.
-- The codec edits mapped values while retaining comments, unrelated keys and line endings.
-- Pass ini.codec(mapping) to client.settingsFile(path, codec) to handle file I/O.
-- If your mod uses this codec, ship this file beside CaretakerKitClient.lua in your mod's
-- private vendor directory and include the MIT license.
-- Documentation: SDK/README.md and docs/developers/ in the developer archive.

local Ini = {}
local BOM = "\239\187\191"
local acceptedTypes = { boolean = true, number = true, string = true }
local booleanValues = { ["true"] = true, yes = true, on = true, ["1"] = true,
    ["false"] = false, no = false, off = false, ["0"] = false }
local opposite = { yes = "no", no = "yes", on = "off", off = "on", ["1"] = "0", ["0"] = "1",
    ["true"] = "false", ["false"] = "true" }

-- Remove leading and trailing spaces and tabs when comparing section names, keys or unquoted values.
local function trim(text)
    return text:match("^[ \t]*(.-)[ \t]*$")
end

-- Split the text after '=' into its value, preserved suffix and optional quote character.
-- A malformed quoted value yields nil.
local function valueParts(text)
    local quote = text:sub(1, 1)
    if quote == '"' or quote == "'" then
        local characters, index = {}, 2
        while index <= #text do
            local char = text:sub(index, index)
            if char == quote then
                local suffix = text:sub(index + 1)
                local tail = trim(suffix)
                if tail ~= "" and not tail:match("^[#;]") then return end
                return table.concat(characters), suffix, quote
            end
            local nextChar = text:sub(index + 1, index + 1)
            if char == "\\" and (nextChar == quote or nextChar == "\\") then
                char, index = nextChar, index + 1
            end
            characters[#characters + 1] = char
            index = index + 1
        end
        return
    end
    if quote == "#" or quote == ";" then return "", " " .. text end
    local comment = text:find("[ \t]+[#;]") or (#text + 1)
    local value, padding = text:sub(1, comment - 1):match("^(.-)([ \t]*)$")
    return value, padding .. text:sub(comment)
end

-- Convert a parsed string to its mapped Lua type.
-- A bad boolean or non-finite number yields nil, so check false separately.
local function typed(text, kind)
    if kind == "boolean" then return booleanValues[text:lower()] end
    if kind == "number" then
        local number = tonumber(text)
        if number and number == number and math.abs(number) < math.huge then return number end
        return
    end
    return text
end

-- Format an edited Lua value for its mapped type, reusing
-- the previous quoting and boolean style where possible.
-- Returns INI text or nil for a type mismatch or a value that cannot fit on one line.
local function renderValue(value, kind, quote, previous)
    if type(value) ~= kind then return end
    if kind == "number" then
        if value ~= value or math.abs(value) == math.huge then return end
        value = math.type(value) == "integer" and tostring(value) or string.format("%.17g", value)
    elseif kind == "boolean" then
        local original = previous and previous:lower()
        local text = original and (booleanValues[original] == value and original or opposite[original]) or tostring(value)
        if previous and previous:match("^[A-Z]+$") then text = text:upper()
        elseif previous and previous:match("^[A-Z][a-z]+$") then text = text:sub(1, 1):upper() .. text:sub(2) end
        value = text
    end
    if value:find("[%z\r\n]") then return end
    if not quote and (trim(value) ~= value or value:find("[ \t]+[#;]") or value:match([=[^[#;'"]]=])) then quote = '"' end
    if not quote then return value end
    value = value:gsub("\\", "\\\\"):gsub(quote, "\\" .. quote)
    return quote .. value .. quote
end

-- Build a case-insensitive lookup key from a section and key.
-- The empty section addresses keys before the first header.
local function wireName(section, key)
    return section:lower() .. "\0" .. key:lower()
end

-- Parse file bytes using the indexed mapping.
-- Return typed settings plus a document retaining the original lines for editing.
-- Duplicate mapped keys or invalid mapped values return nil, reason.
local function decode(configured, bytes)
    local doc = { lines = {}, mapped = {}, before = {}, bom = bytes:sub(1, 3) == BOM and BOM or "",
        eol = bytes:match("\r?\n") or "\n" }
    local values, section, start = {}, "", #doc.bom + 1
    while start <= #bytes do
        local offset, tail = bytes:find("\r?\n", start)
        local line = { text = bytes:sub(start, offset and offset - 1 or #bytes),
            eol = offset and bytes:sub(offset, tail) or "" }
        doc.lines[#doc.lines + 1] = line
        start = tail and tail + 1 or #bytes + 1
        local name, suffix = line.text:match("^[ \t]*%[([^%]]+)%][ \t]*(.*)$")
        if name and (suffix == "" or suffix:match("^[#;]")) then
            doc.before[section] = #doc.lines
            section = trim(name):lower()
        elseif not line.text:match("^[ \t]*[;#]") then
            local key, equals, text = line.text:match("^([^=]-)([ \t]*=[ \t]*)(.*)$")
            local field = key and configured[wireName(section, trim(key))]
            if field then
                if doc.mapped[field.id] then return nil, "settings_invalid_file" end
                local value, rest, quote = valueParts(text)
                if value == nil then return nil, "settings_invalid_file" end
                values[field.id] = typed(value, field.kind)
                if values[field.id] == nil then return nil, "settings_invalid_value" end
                doc.mapped[field.id] = line
                line.prefix, line.suffix, line.quote, line.raw = key .. equals, rest, quote, value
            end
        end
    end
    doc.before[section] = #doc.lines + 1
    return values, doc
end

-- Build a codec for client.settingsFile(path, codec). Key the mapping by settings field ID, e.g.
-- { enabled = { section = "Display", key = "Enabled", type = "boolean" } }.
-- Defaults are the unnamed section, the field ID as the key, and type "string".
-- Returns a codec or nil, "invalid_ini_mapping".
function Ini.codec(mapping)
    if type(mapping) ~= "table" then return nil, "invalid_ini_mapping" end
    local byName, fields = {}, {}
    for id, options in pairs(mapping) do
        if type(id) ~= "string" or type(options) ~= "table" then return nil, "invalid_ini_mapping" end
        local section, key, kind = options.section or "", options.key or id, options.type or "string"
        if type(section) ~= "string" or type(key) ~= "string" or trim(section) ~= section or trim(key) ~= key or key == ""
            or section:find("[%[%]%c]") or key:find("[=%[%]%c]") or key:match("^[;#]") or not acceptedTypes[kind] then
            return nil, "invalid_ini_mapping"
        end
        local name = wireName(section, key)
        if byName[name] then return nil, "invalid_ini_mapping" end
        local field = { id = id, section = section, key = key, kind = kind }
        fields[id], byName[name] = field, field
    end
    return {
        -- Decode file bytes with this mapping.
        -- Pass the returned document back to encode when applying edits.
        decode = function(bytes) return decode(byName, bytes) end,
        -- Encode changed field IDs against the document from decode.
        -- Update mapped lines or insert missing keys and sections.
        -- Returns the new file bytes or nil, "settings_invalid_value".
        encode = function(changes, doc)
            local added, sections, newSections, ids = {}, {}, {}, {}
            for id in pairs(changes) do ids[#ids + 1] = id end
            table.sort(ids)
            for _, id in ipairs(ids) do
                local field, line = fields[id], doc.mapped[id]
                local value = field and renderValue(changes[id], field.kind, line and line.quote, line and line.raw)
                if value == nil then return nil, "settings_invalid_value" end
                if line then
                    line.text = line.prefix .. value .. line.suffix
                else
                    local section = field.section:lower()
                    local index = doc.before[section]
                    local entries
                    if index then
                        added[index] = added[index] or {}
                        entries = added[index]
                    else
                        if not sections[section] then
                            sections[section] = { "[" .. field.section .. "]" }
                            newSections[#newSections + 1] = sections[section]
                        end
                        entries = sections[section]
                    end
                    entries[#entries + 1] = field.key .. "=" .. value
                end
            end
            local output, lastEol = { doc.bom }, doc.eol
            -- Append an inserted line using the document's newline style,
            -- including a separator if the preceding line had none.
            local function append(entry)
                if lastEol == "" then output[#output + 1] = doc.eol end
                output[#output + 1], lastEol = entry .. doc.eol, doc.eol
            end
            for index = 1, #doc.lines + 1 do
                for _, entry in ipairs(added[index] or {}) do append(entry) end
                local line = doc.lines[index]
                if line then
                    output[#output + 1], lastEol = line.text .. line.eol, line.eol
                end
            end
            for _, lines in ipairs(newSections) do
                for _, entry in ipairs(lines) do append(entry) end
            end
            return table.concat(output)
        end,
    }
end

return Ini
