-- CaretakerKitClient 1.4.0
-- SPDX-License-Identifier: MIT
--
-- Caretaker Kit SDK client for UE4SS mods in The Last Caretaker.
-- Ship this file and the MIT license with your mod, under Scripts/<your_module>/vendor/.
-- Require that copy from main.lua and call client.connect with your mod ID and version.
-- The returned handle registers actions, shortcuts, settings and menu entries.
-- Actions support live buttonLabel, readButtonLabel(), buttonHint and confirm prompts.
-- This module runs handlers in your mod's Lua state and exchanges descriptions with an installed Kit
-- host. Local actions, default shortcuts and local settings also work in standalone mode.
-- Without the host, connected clients share a collapsible install button and its local preference.
-- Documentation: SDK/README.md and docs/developers/ in the developer archive.

local CLIENT_VERSION = "1.4.0"

local PREFIX = "CaretakerKit/1/"
local PROTOCOLS = "1"
local ASYNC_SETTINGS = "settings.1.async"
local SCOPED_SETTINGS = "settings.1.scoped"
local FIELD_SETTINGS = "settings.2.fields"
local PAUSE_SETTINGS = "settings.2.pausePolling"
local SLIDER_INPUT = "settings.2.sliderInput"
local BUTTON_LABELS = "ui.1.buttonLabels"
local BUTTON_HINTS, CONFIRM = "ui.1.buttonHints", "ui.1.actionConfirmation"
local FEATURES = "actions.1.register,bindings.1.route,ui.1.registerPage,ui.1.providerValues,ui.1.rowImages,ui.1.modIcons,ui.1.modCategories,quickMenu.1.offer,quickMenu.1.appearance,settings.1.define,"
    .. ASYNC_SETTINGS .. "," .. SCOPED_SETTINGS .. "," .. FIELD_SETTINGS .. "," .. PAUSE_SETTINGS .. "," .. SLIDER_INPUT
    .. "," .. BUTTON_LABELS .. "," .. BUTTON_HINTS .. "," .. CONFIRM
local CONTROLLER_KEYS = "bindings.1.controllerKeys"
local MAX_RECORD = 32768
local MAX_ACTIONS = 24
local MAX_ID_BYTES = 64
local MAX_IMAGE_BYTES = 18 * 1024
local MAX_MOD_ICON_BYTES = 8 * 1024
local TIMEOUT = 3
local LEASE = 5
local POLL_MS = 50

-- Check mod, action and field IDs before using them as keys in shared records.
local function identifier(value)
    return type(value) == "string" and #value <= MAX_ID_BYTES and value:match("^[%w][%w_.%-]*$") ~= nil
end

-- Check a mod or host version string for the supported three-part version and optional suffix.
local function version(value)
    return type(value) == "string" and #value <= 48
        and (value:match("^%d+%.%d+%.%d+$") or value:match("^%d+%.%d+%.%d+[%-%+][%w%.%+%-]+$")) ~= nil
end

-- Extract a display string or a table's fallback text. Return nil for invalid UTF-8, controls or size.
local function label(value)
    if type(value) == "table" then value = value.resolve and value:resolve() or value.fallback end
    if type(value) ~= "string" or #value == 0 or #value > 160 or not utf8.len(value) then return end
    -- Windows character classes operate on individual bytes, including UTF-8 continuation bytes.
    for _, cp in utf8.codes(value) do if cp < 32 or (cp >= 127 and cp <= 159) then return end end
    return value
end

-- A broken translation must not interrupt publication or leave a blank button.
local function buttonLabel(value)
    if value == nil then return end
    local ok, text = pcall(label, value)
    if ok and text and text:find("[^ ]") then return text end
end

local alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local imageSignatures = { png = "iVBORw0KGgo", jpeg = "/9j/", webp = "UklGR" }
-- Validate a settings row's raster data URL and alt text. Use the returned pair when serializing a page.
local function rowImage(value)
    if type(value) ~= "table" or type(value.src) ~= "string" or #value.src > MAX_IMAGE_BYTES * 4 / 3 + 32 then
        return
    end
    local mime, data = value.src:match("^data:image/(%a+);base64,([A-Za-z0-9+/]+=?=?)$")
    local signature = imageSignatures[mime]
    if not signature or #data % 4 ~= 0 or data:sub(1, #signature) ~= signature then return end
    local alt = value.alt == "" and "" or label(value.alt)
    if not alt then return end
    return { src = value.src, alt = alt }
end

-- Encode raw image bytes as padded Base64 for a data URL.
local function base64(data)
    local parts = {}
    -- Look up the Base64 character for a six-bit value in the current three-byte group.
    local function digit(index) return alphabet:sub(index + 1, index + 1) end
    for i = 1, #data, 3 do
        local a, b, c = data:byte(i, i + 2)
        local bits = a << 16 | (b or 0) << 8 | (c or 0)
        parts[#parts + 1] = digit(bits >> 18) .. digit((bits >> 12) & 63)
            .. (b and digit((bits >> 6) & 63) or "=") .. (c and digit(bits & 63) or "=")
    end
    return table.concat(parts)
end

local source = debug.getinfo(1, "S").source:gsub("\\", "/")
local modRoot = source:match("^@(.*)/Scripts/")
-- Read a mod-relative image within maxBytes and return its data URL or nil, reason.
-- Enable allowSvg when loading a mod icon.
local function loadImage(path, maxBytes, allowSvg)
    if type(path) ~= "string" or #path > 240 or not path:match("^[%w_][%w_./%-]*$")
        or path:find("//", 1, true) or path:find("/.", 1, true) then return nil, "invalid_image_path" end
    local ext = (path:match("%.([%a]+)$") or ""):lower()
    local mime = ext == "jpg" and "jpeg" or ext
    if mime == "svg" and allowSvg then mime = "svg+xml" end
    if not imageSignatures[mime] and mime ~= "svg+xml" then return nil, "invalid_image_format" end
    if not modRoot then return nil, "image_root_unavailable" end
    local file = io.open(modRoot .. "/" .. path, "rb")
    if not file then return nil, "image_file_unavailable" end
    local data = file:read(maxBytes + 1)
    file:close()
    if not data or #data > maxBytes then return nil, "invalid_image_size" end
    if mime == "svg+xml" then
        local header = data:gsub("^\239\187\191", ""):gsub("^%s*<%?xml.-%?>", "")
        while header:match("^%s*<!%-%-.-%-%->") do header = header:gsub("^%s*<!%-%-.-%-%->", "", 1) end
        if not header:match("^%s*<svg[%s/>]") or not utf8.len(data) then return nil, "invalid_mod_icon" end
    end
    return "data:image/" .. mime .. ";base64," .. base64(data)
end

-- Use mod.ui.image(path, alt) to load a picture for a settings row. Paths start at the mod root.
-- Pass an empty alt string for a decorative image. Returns the image table or nil, reason.
local function loadRowImage(path, alt)
    local src, reason = loadImage(path, MAX_IMAGE_BYTES)
    if not src then return nil, reason end
    local image = rowImage({ src = src, alt = alt or "" })
    if not image then return nil, "invalid_row_image" end
    return image
end

-- Check the syntax of a built-in icon ID before advertising it to the host.
local function presetIcon(id)
    return type(id) == "string" and #id <= 32 and id:match("^[a-z][a-z0-9_%-]*$") ~= nil
end

-- Return a mod icon's data URL if its encoded format and decoded size fit the icon limits.
local function modIconSource(src)
    if type(src) ~= "string" or #src > math.ceil(MAX_MOD_ICON_BYTES / 3) * 4 + 32 then return end
    local mime, data, padding = src:match("^data:image/([a-z+]+);base64,([A-Za-z0-9+/]+)(=?=?)$")
    if not mime then return end
    local length = #data + #padding
    if length % 4 ~= 0 or length / 4 * 3 - #padding > MAX_MOD_ICON_BYTES then return end
    if mime == "svg+xml" or rowImage({ src = src, alt = "" }) then return src end
end

-- Check one level of a mod-list category. A built-in category is an ID; an author's own needs a label.
-- IDs ignore case so several mods can share a category. Keep the label's source for live translations.
local function categoryLevel(value, builtin)
    if builtin and identifier(value) then return { id = value:lower() } end
    if type(value) == "table" and identifier(value.id) and label(value.label) then
        return { id = value.id:lower(), label = label(value.label), title = value.label }
    end
end

-- Normalize a #RRGGBB wheel color to uppercase. An invalid color returns nil.
local function color(value)
    if type(value) == "string" and value:match("^#%x%x%x%x%x%x$") then return value:upper() end
end

local directions = { N = true, NE = true, E = true, SE = true, S = true, SW = true, W = true, NW = true }
-- Validate a quick-menu offer's optional text, texture, colors and compass direction together.
-- Use the returned appearance table when publishing the action.
local function quickStyle(options)
    local text, icon = options.text, options.icon
    if text ~= nil and (type(text) ~= "string" or not label(text) or utf8.len(text) > 4 or text:match("^ *$")) then return end
    if icon ~= nil and (type(icon) ~= "string" or #icon > 240 or not icon:match("^/[%w_][%w_/]*%.[%w_]+$")) then return end
    local bg, fg = color(options.background), color(options.foreground)
    if (options.background ~= nil and not bg) or (options.foreground ~= nil and not fg)
        or (options.direction ~= nil and not directions[options.direction]) then return end
    return { text = text, icon = icon, background = bg, foreground = fg, direction = options.direction }
end

-- Serialize a field map in key order, using length-prefixed string values.
local function encodeRecord(fields, maxBytes, maxFields)
    local keys, parts = {}, {}
    for key in pairs(fields) do
        if #keys >= maxFields or #key > 132 or not key:match("^[%w_./%-]+$") then return end
        keys[#keys + 1] = key
    end
    table.sort(keys)
    for _, key in ipairs(keys) do
        local value = tostring(fields[key])
        parts[#parts + 1] = key .. "=" .. #value .. ":" .. value
    end
    local record = table.concat(parts)
    if #record <= maxBytes then return record end
end

local function decodeRecord(record, maxBytes, maxFields, lengthDigits)
    if type(record) ~= "string" or #record > maxBytes then return end
    local fields, offset, count = {}, 1, 0
    while offset <= #record do
        local first, last, key, digits = record:find("([%w_./%-]+)=(%d+):", offset)
        if first ~= offset or #key > 132 or #digits > lengthDigits or fields[key] ~= nil or count >= maxFields then return end
        local tail = last + tonumber(digits)
        if tail > #record then return end
        fields[key], offset, count = record:sub(last + 1, tail), tail + 1, count + 1
    end
    return fields
end

-- Disk layouts and shared messages use the same field framing with separate size limits.
local function recordCodec(maxBytes, maxFields)
    local lengthDigits = #tostring(maxBytes)
    return {
        maxBytes = maxBytes,
        encode = function(fields) return encodeRecord(fields, maxBytes, maxFields) end,
        decode = function(bytes) return decodeRecord(bytes, maxBytes, maxFields, lengthDigits) end,
    }
end

local sharedRecord = recordCodec(MAX_RECORD, 128)
local encode, decode = sharedRecord.encode, sharedRecord.decode

local Preferences = {}
local MAX_PREFERENCE_GROUPS, MAX_PREFERENCE_FIELDS = 8, 24
local MAX_SLIDER_STOPS = 32
local NULL = {}

-- Check that a settings number can be stored and compared as a finite Lua number.
local function finite(value)
    return type(value) == "number" and value == value and math.abs(value) < math.huge
end

-- Format a scalar for publication, keeping enough digits for a floating-point value to round-trip.
local function valueText(value)
    if math.type(value) == "float" then return string.format("%.17g", value) end
    return tostring(value)
end

-- Check a string setting for the UTF-8, length and control-character limits before storing it.
local function preferenceText(value, limit, multiline)
    if type(value) ~= "string" or #value > (limit or 192) or not utf8.len(value) then return false end
    for _, cp in utf8.codes(value) do
        if cp < 32 and not (multiline and (cp == 9 or cp == 10 or cp == 13))
            or cp >= 127 and cp <= 159 then return false end
    end
    return true
end

-- Validate a Lua value against a normalized field, including its enum choices or numeric bounds and step.
local function valueAllowed(field, value)
    if field.multiple then
        if type(value) ~= "string" or #value > MAX_RECORD then return false end
        local last, bytes = 0, 0
        for id in value:gmatch("[^,]+") do
            local index = field.order[id]
            if not index or index <= last then return false end
            bytes = bytes + #id + (last > 0 and 1 or 0)
            last = index
        end
        return bytes == #value
    end
    if field.optionIds and not field.optionIds[value] then return false end
    if field.integer and not math.tointeger(value) then return false end
    if field.widget == "color" and not color(value) then return false end
    if field.widget == "quantity" then
        return value == "all" or type(value) == "string" and value:match("^[1-9]%d*$") and tonumber(value) <= 2147483647
    end
    if field.widget == "textarea" then
        return preferenceText(value, 192, true)
    end
    if field.type == "boolean" then return type(value) == "boolean" end
    if field.type == "string" then return preferenceText(value) end
    if field.type == "enum" then return type(value) == "string" and field.optionIds[value] == true end
    if not finite(value) or (field.min and value < field.min) or (field.max and value > field.max) then return false end
    if not field.step then return true end
    local steps = (value - (field.min or 0)) / field.step
    return finite(steps) and math.abs(steps - math.floor(steps + 0.5)) <= 1e-7
end

-- Read ui.stops and ui.editable for a range slider. Stops must ascend from min to max through allowed values.
local function sliderOptions(field, ui)
    if ui.stops == nil and ui.editable == nil then return true end
    if field.widget ~= "slider" or field.options or ui.editable ~= nil and type(ui.editable) ~= "boolean" then return false end
    field.editable = ui.editable == true
    if ui.stops == nil then return true end
    if type(ui.stops) ~= "table" or #ui.stops < 2 or #ui.stops > MAX_SLIDER_STOPS then return false end
    local stops = {}
    for index, value in ipairs(ui.stops) do
        if not finite(value) or not valueAllowed(field, value) or index > 1 and value <= ui.stops[index-1] then return false end
        stops[index] = valueText(value)
    end
    if ui.stops[1] ~= field.min or ui.stops[#ui.stops] ~= field.max then return false end
    field.stops = table.concat(stops, ",")
    return true
end

local function selection(field, values)
    if type(values) ~= "table" then return end
    local seen, ordered = {}, {}
    for _, id in ipairs(values) do
        if not field.optionIds[id] or seen[id] then return end
        seen[id] = true
    end
    for _, option in ipairs(field.options) do
        if seen[option.id] then ordered[#ordered+1] = option.id end
    end
    if #ordered == #values then return table.concat(ordered, ",") end
end

local function publicValue(field, value)
    if not field.multiple then return value end
    local result = {}
    for id in value:gmatch("[^,]+") do result[#result+1] = id end
    return result
end

local function storedAllowed(field, value)
    if valueAllowed(field, value) then return true end
    if field.acceptStored and type(value) == field.type then
        local ok, accept = pcall(field.acceptStored, value)
        return ok and accept == true
    end
    return false
end

local function description(value)
    if type(value) == "table" then value = value.resolve and value:resolve() or value.fallback end
    if preferenceText(value, 8192, true) then return value end
end

local function tagsText(tags)
    if tags == nil then return "" end
    if type(tags) ~= "table" then return end
    local result = {}
    for _, tag in ipairs(tags) do
        if not identifier(tag) then return end
        result[#result+1] = tag:lower()
    end
    return table.concat(result, ",")
end

-- Quote a Lua string for inclusion as a JSON key or scalar value.
local function jsonString(value)
    -- Escape each matched byte as a JSON Unicode escape, including '<' for embedded UI data.
    return '"' .. value:gsub('[%z\1-\31\\"<]', function(char)
        return string.format("\\u%04x", char:byte())
    end) .. '"'
end

-- Encode one settings scalar as JSON. Lua nil and the parser's null sentinel both produce the literal null.
function Preferences.jsonValue(value)
    if value == NULL or value == nil then return "null" end
    if type(value) == "string" then return jsonString(value) end
    if type(value) == "boolean" or finite(value) then return valueText(value) end
end

local jsonEscapes = { ['"'] = '"', ['\\'] = '\\', ['/'] = '/', b = '\b', f = '\f', n = '\n', r = '\r', t = '\t' }

-- Read a flat JSON object into typed values and original scalar literals.
-- The codec reuses the literals to preserve unknown fields.
-- Malformed or oversized documents return nil.
local function readJson(text)
    if type(text) ~= "string" or #text > MAX_RECORD or not utf8.len(text) then return end
    local i = 1
    -- Advance the shared parser cursor past JSON whitespace before reading a token.
    local function skip()
        local _, last = text:find("^[ \t\r\n]*", i)
        i = last + 1
    end
    -- Consume the requested delimiter after optional whitespace and report whether it matched.
    local function take(character)
        skip()
        if text:sub(i, i) ~= character then return false end
        i = i + 1
        return true
    end
    -- Read one quoted JSON string at the cursor, resolving escapes and UTF-16 surrogate pairs.
    local function readString()
        if not take('"') then return nil end
        local parts = {}
        while i <= #text do
            local j = text:find('[%z\1-\31"\\]', i)
            if not j then return end
            parts[#parts + 1] = text:sub(i, j - 1)
            local char = text:sub(j, j)
            i = j + 1
            if char == '"' then return table.concat(parts) end
            if char ~= '\\' then return end
            local escape = text:sub(i, i)
            i = i + 1
            if escape == "u" then
                local digits = text:match("^(%x%x%x%x)", i)
                if not digits then return end
                local code = tonumber(digits, 16)
                i = i + 4
                if code >= 0xD800 and code <= 0xDBFF then
                    local low = tonumber(text:match("^\\u(%x%x%x%x)", i) or "", 16)
                    if not low or low < 0xDC00 or low > 0xDFFF then return end
                    code, i = 0x10000 + (code - 0xD800) * 1024 + low - 0xDC00, i + 6
                elseif code >= 0xDC00 and code <= 0xDFFF then
                    return
                end
                parts[#parts + 1] = utf8.char(code)
            elseif jsonEscapes[escape] then
                parts[#parts + 1] = jsonEscapes[escape]
            else
                return
            end
        end
    end
    -- Read one string, boolean, finite number or null at the cursor.
    -- The NULL sentinel preserves an explicit null.
    local function scalar()
        skip()
        if text:sub(i, i) == '"' then return readString() end
        local tokenValue = text:match("^([%w.+%-]+)", i)
        if not tokenValue then return end
        i = i + #tokenValue
        if tokenValue == "true" then return true end
        if tokenValue == "false" then return false end
        if tokenValue == "null" then return NULL end
        local whole, remainder = tokenValue:match("^(-?%d+)(.*)$")
        if not whole or whole:match("^-?0%d") then return end
        if remainder:sub(1, 1) == "." then
            remainder = remainder:match("^%.%d+(.*)$")
            if not remainder then return end
        end
        if remainder ~= "" and not remainder:match("^[eE][+-]?%d+$") then return end
        local value = tonumber(tokenValue)
        if finite(value) then return value end
    end
    if not take("{") then return end
    local values, literals = {}, {}
    if not take("}") then
        repeat
            local key = readString()
            if not key or values[key] ~= nil or not take(":") then return end
            skip()
            local start = i
            local value = scalar()
            if value == nil then return end
            values[key] = value
            literals[key] = text:sub(start, i - 1)
        until not take(",")
        if not take("}") then return end
    end
    skip()
    if i > #text then return values, literals end
end

-- Read up to MAX_RECORD + 1 bytes so the decoder can detect oversized files.
-- Return nil, reason on I/O failure.
local function readFile(path)
    local file, _, code = io.open(path, "rb")
    if not file then return nil, code == 2 and "missing" or "settings_read_failed" end
    local text, readError = file:read(MAX_RECORD + 1)
    local closed = file:close()
    if readError or not closed then return nil, "settings_read_failed" end
    return text or ""
end

-- Create a JSON codec for one schema version. Use it for local files and host-backed settings snapshots.
local function jsonCodec(version)
    return {
        -- Decode bytes for this schema into values and their source literals,
        -- or return nil and the file/version error.
        decode = function(bytes)
            local document, literals = readJson(bytes)
            if not document then return nil, "settings_invalid_file" end
            if math.tointeger(document.schemaVersion) ~= version then return nil, "settings_schema_version" end
            literals.schemaVersion = tostring(version)
            document.schemaVersion = nil
            return document, literals
        end,
        -- Merge changed values into the saved literal map
        -- and emit a sorted JSON object with the schema version.
        encode = function(changes, literals)
            local rows = {}
            literals.schemaVersion = tostring(version)
            for id, value in pairs(changes) do literals[id] = Preferences.jsonValue(value) end
            for id, literal in pairs(literals) do rows[#rows + 1] = jsonString(id) .. ": " .. literal end
            table.sort(rows)
            return "{\n  " .. table.concat(rows, ",\n  ") .. "\n}\n"
        end,
    }
end

-- Build a file storage adapter from a path and codec. Use its read/apply pair for revision-checked updates.
function Preferences.file(path, codec)
    local temporary, backup = path .. ".tmp", path .. ".bak"
    -- Run the codec on bounded bytes.
    -- Return its values and document, or a settings error if decoding fails.
    local function decodeFile(bytes)
        if #bytes > MAX_RECORD then return nil, "settings_invalid_file" end
        local ok, values, document = pcall(codec.decode, bytes)
        if ok and type(values) == "table" then return values, document end
        return nil, ok and label(document) or "settings_invalid_file"
    end
    -- Read and decode one candidate file, returning its values,
    -- a byte-based revision and the codec document.
    local function loadPath(name)
        local bytes, reason = readFile(name)
        if not bytes then return nil, reason end
        local values, document = decodeFile(bytes)
        if not values then return nil, document end
        return values, "file:" .. bytes, document
    end
    -- Read the primary file, falling back to the backup if the primary is missing.
    -- An empty revision identifies a new file.
    local function load()
        local document, stamp, literals = loadPath(path)
        if document or stamp ~= "missing" then return document, stamp, literals end
        document, stamp, literals = loadPath(backup)
        if document then return document, "backup:" .. stamp, literals end
        if stamp == "missing" then
            local values, document = decodeFile("")
            if values then return values, "", document end
            return {}, ""
        end
        return nil, stamp
    end
    -- Apply a delta against the revision from read().
    -- Verify the encoded values and temporary file before replacing the primary.
    local function save(changes, expected)
        local values, stamp, document = load()
        if not values then return nil, stamp end
        if stamp ~= expected then return nil, "settings_conflict" end
        if document == nil then document = {} end
        local encoded, bytes, reason = pcall(codec.encode, changes, document, values)
        if not encoded or type(bytes) ~= "string" then return nil, encoded and label(reason) or "settings_write_failed" end
        local roundTrip = decodeFile(bytes)
        if not roundTrip then return nil, "settings_write_failed" end
        for id, value in pairs(changes) do if roundTrip[id] ~= value then return nil, "settings_write_failed" end end
        local file = io.open(temporary, "wb")
        if not file then return nil, "settings_write_failed" end
        local written, closed
        written = file:write(bytes)
        closed = file:close()
        if not written or not closed or readFile(temporary) ~= bytes then return nil, "settings_write_failed" end
        local _, current = load()
        if current ~= stamp then return nil, "settings_conflict" end
        if stamp ~= "" and stamp:sub(1, 7) ~= "backup:" then
            os.remove(backup)
            if not os.rename(path, backup) then return nil, "settings_write_failed" end
        end
        if not os.rename(temporary, path) then
            if stamp ~= "" and stamp:sub(1, 7) ~= "backup:" then os.rename(backup, path) end
            return nil, "settings_write_failed"
        end
        return true
    end
    return { read = load, apply = save }
end

-- Wrap a local backend's read method with a one-time importer.
-- Supply the schema's field map to validate imported values.
local function withImport(backend, fields, importer)
    local read = backend.read
    -- On a missing destination, read the legacy values,
    -- validate and save them, then reread the winning revision.
    backend.read = function()
        local values, stamp = read()
        if not values or stamp ~= "" then return values, stamp end
        local ok, imported, reason = pcall(importer)
        if ok and imported == nil and reason == "missing" then return values, stamp end
        if not ok or type(imported) ~= "table" then return nil, "settings_import_failed" end
        for id, value in pairs(imported) do
            if not fields[id] or not storedAllowed(fields[id], value) then return nil, "settings_import_invalid" end
        end
        local saved, failure = backend.apply(imported, stamp)
        if not saved and failure ~= "settings_conflict" then return nil, failure end
        local loaded, revision = read()
        if loaded and revision == "" then return nil, "settings_conflict" end
        return loaded, revision
    end
end

-- Encode the case of a validated ID so distinct IDs also get distinct filenames on Windows.
local function fileName(id)
    local capitals = 0
    for index in id:gmatch("()[A-Z]") do capitals = capitals | (1 << (index - 1)) end
    if capitals == 0 then return id end
    return id:lower() .. "~" .. string.format("%x", capitals)
end

-- Pin the winning writer's ticket with an open CRT handle. Windows rejects
-- deletion while pinned and releases the handle if the process exits.
local function withFileLock(path, operation)
    if package.config:sub(1, 1) ~= "\\" then return operation() end
    local lock = path .. ".lock"
    local token = os.tmpname():match("([^/\\]+)$") .. tostring({}):match("%x+$")
    local ticket = lock .. "." .. token
    local file = io.open(ticket, "wb")
    if not file then return nil, "settings_write_failed" end
    local wrote = file:write(token)
    local closed = file:close()
    if not wrote or not closed then os.remove(ticket); return nil, "settings_write_failed" end
    os.remove(lock) -- Recover an unpinned ticket from a terminated or interrupted writer.
    if not os.rename(ticket, lock) then os.remove(ticket); return nil, "settings_conflict" end
    local held = io.open(lock, "rb")
    if not held then return nil, "settings_conflict" end
    if held:read(#token + 1) ~= token then held:close(); return nil, "settings_conflict" end
    local ok, result, reason = pcall(operation)
    held:close()
    os.remove(lock)
    if not ok then return nil, "settings_write_failed" end
    return result, reason
end

-- An ANSI CRT may substitute '?' when reading a Unicode environment variable.
-- Use a Windows-generated ASCII alias when the volume provides one.
local profileAliases = {}
local function localProfile()
    local root = os.getenv("LOCALAPPDATA")
    if not root or not root:find("?", 1, true) or root:find('[\r\n"]') then return root end
    if profileAliases[root] then return profileAliases[root] end
    local ok, alias = pcall(function()
        local pipe = io.popen('for %I in ("%LOCALAPPDATA%") do @echo "%~sI"', "r")
        if not pipe then return end
        local line = pipe:read("*l")
        local closed = pipe:close()
        return closed and line and line:match('^"([ -~]+)"%s*$')
    end)
    profileAliases[root] = ok and alias and not alias:find('[?"\r\n]') and alias or root
    return profileAliases[root]
end

-- Windows treats case, trailing dots and DOS device names specially in path components.
local function pathComponent(id)
    local name = fileName(id)
    local stem = name:match("^[^.]+")
    if stem == "aux" or stem == "con" or stem == "prn" or stem == "nul"
        or stem:match("^com[1-9]$") or stem:match("^lpt[1-9]$") then name = "~" .. name end
    if name:sub(-1) == "." then name = name .. "~" end
    return name
end

-- Directory suffixes contain only encoded IDs; quote the profile path for the shell.
local function makeLocalDirectory(root, relative)
    if relative ~= "host" and not relative:match("^mods/[a-z0-9_%.~%-]+$") then return false end
    local command
    if package.config:sub(1, 1) == "\\" then
        if root:find('[\r\n"]') then return false end
        local base = root:find("[%%!]") and "%LOCALAPPDATA%" or root:gsub("/", "\\")
        local folder = '"' .. base .. '\\CaretakerKit\\' .. relative:gsub("/", "\\") .. '"'
        command = "if not exist " .. folder .. " mkdir " .. folder
    else
        local folder = (root .. "/CaretakerKit/" .. relative):gsub("'", "'\\''")
        command = "mkdir -p '" .. folder .. "'"
    end
    local ok, made = pcall(os.execute, command)
    return ok and made == true
end

local function ensureLocalDirectory(root, directory, parent)
    if os.rename(parent, parent) or makeLocalDirectory(root, directory) or os.rename(parent, parent) then
        return true
    end
    return nil, "settings_write_failed"
end

-- Publish a checked copy on the destination volume while the caller holds the file lock.
local function publishCopy(dest, bytes)
    local temporary = dest .. ".import"
    local file = io.open(temporary, "wb")
    if not file then return nil, "settings_write_failed" end
    local written = file:write(bytes)
    local closed = file:close()
    if not written or not closed or readFile(temporary) ~= bytes or not os.rename(temporary, dest) then
        os.remove(temporary)
        return nil, "settings_write_failed"
    end
    if readFile(dest) ~= bytes then return nil, "settings_conflict" end
    return true
end

-- Migration is scoped to one registered group. Windows rename publishes or moves
-- a complete file and fails if another writer has already claimed its destination.
local function localLocation(root, directory, name, previous, valid, fallback)
    local parent = root .. "/CaretakerKit/" .. directory
    local path = parent .. "/" .. name
    local checked = false

    local function ensure()
        return ensureLocalDirectory(root, directory, parent)
    end
    local function pair(base)
        local files = {}
        for _, suffix in ipairs({"", ".bak"}) do
            local bytes, reason = readFile(base .. suffix)
            if not bytes and reason ~= "missing" then return nil, reason end
            files[suffix] = bytes
        end
        return files
    end
    local function sourcePair()
        local files, reason = pair(previous)
        if not files or next(files) or not fallback then return files, reason, previous end
        files, reason = pair(fallback)
        return files, reason, fallback
    end
    local function migrate()
        local target, reason = pair(path)
        if not target then return nil, reason end
        local old, err, source = sourcePair()
        if not old then return nil, err end
        if next(target) and old[""] then
            if target[""] ~= old[""] then
                print("[CaretakerKit] Preserved both settings files: " .. source .. " and " .. path)
            end
            return true
        end
        for _, suffix in ipairs({"", ".bak"}) do
            local bytes, dest = old[suffix], path .. suffix
            if bytes and not target[suffix] then
                if #bytes > MAX_RECORD then return nil, "settings_invalid_file" end
                local ok, why = valid(bytes)
                if not ok then return nil, why or "settings_invalid_file" end
                if source == fallback then
                    -- An installation-local fallback can belong to other Windows
                    -- users and may reside on another volume. Import it read-only.
                    local copied, reason = publishCopy(dest, bytes)
                    if not copied then return nil, reason end
                else
                    local from = source .. suffix
                    if not os.rename(from, dest) then return nil, "settings_write_failed" end
                    if readFile(dest) ~= bytes then
                        os.rename(dest, from)
                        return nil, "settings_conflict"
                    end
                end
            end
        end
        return true
    end
    local function prepare()
        if checked then return true end
        if root:find("?", 1, true) then return nil, "settings_path_unavailable" end
        local old, reason = sourcePair()
        if old and next(old) then
            local ok
            ok, reason = ensure()
            if ok then ok, reason = withFileLock(path, migrate) end
        end
        if reason then
            -- A leftover legacy file must not disable a usable new store.
            local bytes = readFile(path) or readFile(path .. ".bak")
            if not bytes or not valid(bytes) then return nil, reason end
            print("[CaretakerKit] Preserved legacy settings for " .. path .. " (" .. reason .. ")")
        end
        checked = true
        return true
    end
    local function write(operation)
        local ok, reason = prepare()
        if not ok then return nil, reason end
        ok, reason = ensure()
        if not ok then return nil, reason end
        return withFileLock(path, operation)
    end
    return path, prepare, write
end

-- Build a settings group from a mod ID, group ID and schema.
-- Validate defaults and select storage before registration.
function Preferences.define(modId, id, spec)
    if not identifier(id) or type(spec) ~= "table" or not label(spec.label) or type(spec.fields) ~= "table"
        or #spec.fields == 0 or #spec.fields > MAX_PREFERENCE_FIELDS
        or spec.validate ~= nil and type(spec.validate) ~= "function" then return nil, "invalid_settings_schema" end
    local schemaVersion = spec.schemaVersion or 1
    if math.type(schemaVersion) ~= "integer" or schemaVersion < 1 then return nil, "invalid_settings_schema" end
    local storage = spec.storage
    local scoped = storage == "save" or storage == "mirrored"
    if scoped and spec.scope ~= "profile" and spec.scope ~= "world" then return nil, "invalid_settings_scope" end
    if not scoped and spec.scope ~= nil then return nil, "invalid_settings_scope" end
    local backend
    if storage == "session" then
        local values = {}
        backend = {
            -- Expose the current in-memory values to the settings reader.
            read = function() return values end,
            -- Merge changed fields into this session's values and acknowledge the write immediately.
            apply = function(changes)
                for key, value in pairs(changes) do values[key] = value end
                return true
            end
        }
    elseif type(storage) == "table" and type(storage.read) == "function" and type(storage.apply) == "function" then
        backend = storage
    elseif storage == nil or storage == "local" then
        local root = localProfile()
        if root and root ~= "" then
            local codec = jsonCodec(schemaVersion)
            local legacy = root .. "/CaretakerKit-" .. fileName(modId) .. "~~" .. fileName(id) .. ".json"
            local path, prepare, write = localLocation(root, "mods/" .. pathComponent(modId),
                pathComponent(id) .. ".json", legacy, codec.decode)
            backend = Preferences.file(path, codec)
            local read, apply = backend.read, backend.apply
            backend.read = function()
                local ready, reason = prepare()
                if not ready then return nil, reason end
                return read()
            end
            backend.apply = function(changes, revision)
                return write(function() return apply(changes, revision) end)
            end
        end
    elseif not scoped then
        return nil, "invalid_settings_storage"
    end
    local fields, byId = {}, {}
    for index, specField in ipairs(spec.fields) do
        if type(specField) ~= "table" or not identifier(specField.id) or specField.id == "schemaVersion"
            or byId[specField.id] or not label(specField.label) then return nil, "invalid_settings_field" end
        local domain, ui = specField.domain or {}, specField.ui or {}
        if type(domain) ~= "table" or type(ui) ~= "table" then return nil, "invalid_settings_field" end
        local kind = specField.valueType or specField.type
        local field = { id = specField.id, label = label(specField.label), type = kind == "integer" and "number" or kind, default = specField.default,
            integer = kind == "integer", widget = ui.widget, spec = specField, tags = tagsText(specField.tags),
            validate = specField.validate, acceptStored = specField.acceptStored, multiple = specField.multiple == true,
            restart = specField.restart == true, unit = label(specField.unit), hint = label(specField.hint),
            legacyAction = identifier(specField.legacyAction) and specField.legacyAction or nil }
        if specField.alwaysVisible ~= nil and type(specField.alwaysVisible) ~= "boolean" then return nil, "invalid_settings_schema" end
        if not field.tags or field.validate and type(field.validate) ~= "function"
            or field.acceptStored and type(field.acceptStored) ~= "function"
            or domain.kind and domain.kind ~= "choices" and domain.kind ~= "range" and domain.kind ~= "free" then
            return nil, "invalid_settings_field"
        end
        if field.type == "number" then
            field.min, field.max, field.step = domain.min or specField.min, domain.max or specField.max, domain.step or specField.step
            if (field.min ~= nil and not finite(field.min)) or (field.max ~= nil and not finite(field.max))
                or (field.min and field.max and field.min > field.max)
                or (field.step ~= nil and (not finite(field.step) or field.step <= 0)) then
                return nil, "invalid_settings_field"
            end
        elseif field.type ~= "enum" and field.type ~= "boolean" and field.type ~= "string" then
            return nil, "invalid_settings_field"
        end
        if domain.kind == "range" and field.type ~= "number" then return nil, "invalid_settings_field" end
        if kind == "enum" or domain.kind == "choices" then
            local choices = domain.values or specField.options
            if type(choices) ~= "table" or #choices < 1 then return nil, "invalid_settings_field" end
            field.options, field.optionIds = {}, {}
            for _, option in ipairs(choices) do
                local item = type(option) == "table" and option or {value=option}
                local value = item.value
                if value == nil then value = item.id end
                local id = valueText(value)
                local valid = field.type == "number" and finite(value) and (not field.integer or math.tointeger(value))
                    or field.type == "boolean" and type(value) == "boolean"
                    or (field.type == "enum" or field.type == "string") and identifier(value)
                if not valid or not label(item.label or id) or field.optionIds[value] then
                    return nil, "invalid_settings_field"
                end
                field.options[#field.options + 1] = { id = id, label = item.label or id }
                field.optionIds[value] = true
            end
            if #field.options ~= #choices then return nil, "invalid_settings_field" end
        end
        if field.multiple then
            if field.type ~= "string" or not field.options then return nil, "invalid_settings_field" end
            field.order = {}
            for index, option in ipairs(field.options) do field.order[option.id] = index end
            field.default = selection(field, field.default)
        end
        if field.widget then
            local supported = {slider = field.type == "number" and (field.options or field.min and field.max),
                segments = field.options, select = field.options, checkboxes = field.multiple,
                input = not field.options and field.type ~= "boolean", toggle = field.type == "boolean" and not field.options,
                color = field.type == "string" and not field.options,
                textarea = field.type == "string" and not field.options, quantity = field.type == "string" and not field.options}
            if not supported[field.widget] or field.multiple and field.widget ~= "checkboxes" then return nil, "invalid_settings_widget" end
        end
        if not sliderOptions(field, ui) then return nil, "invalid_settings_widget" end
        if not valueAllowed(field, field.default) then return nil, "invalid_settings_default" end
        fields[index], byId[field.id] = field, field
    end
    if #fields ~= #spec.fields then return nil, "invalid_settings_schema" end
    if spec.importFrom ~= nil then
        if (storage ~= nil and storage ~= "local") or type(spec.importFrom) ~= "function" then return nil, "invalid_settings_import" end
        if backend then withImport(backend, byId, spec.importFrom) end
    end
    if spec.async and not scoped and type(storage) ~= "table" then return nil, "invalid_settings_storage" end
    return { fields = fields, byId = byId, label = label(spec.label), backend = backend, async = scoped or spec.async == true,
        scope = spec.scope, storage = scoped and storage or nil, codec = scoped and jsonCodec(schemaVersion) or nil,
        external = type(storage) == "table", revision = 0, values = {}, callbacks = {}, validate = spec.validate, title = spec.label }
end

-- Read the backend, fill defaults and validate the group.
-- Notify listeners when the snapshot or status changes.
-- Returns a readiness boolean and the current status.
function Preferences.refresh(group)
    local ok, loaded, stamp, persistence
    if group.backend and not group.pollingPaused then ok, loaded, stamp, persistence = pcall(group.backend.read) end
    -- Only scoped stores report persistence. File readers also return a freshly parsed codec document.
    if not group.scope then persistence = nil end
    local values, status = {}, "ready"
    if group.pollingPaused then
        status = "settings_polling_paused"
    elseif not ok or type(loaded) ~= "table" then
        status = not group.backend and "settings_storage_unavailable"
            or (ok and label(stamp) or "settings_provider_error")
        if status == "settings_polling_paused" then status = "settings_provider_error" end
    else
        for _, field in ipairs(group.fields) do
            local value = loaded[field.id]
            if value == nil then value = field.default end
            if not storedAllowed(field, value) then status = "settings_invalid_value"; break end
            values[field.id] = value
        end
    end
    local updated = status ~= group.status or persistence ~= group.persistence or (status == "ready" and stamp ~= group.stamp)
    if status == "ready" then
        for key, value in pairs(values) do if group.values[key] ~= value then updated = true end end
        group.values, group.stamp = values, stamp
    elseif group.scope then
        group.values, group.stamp = {}, nil
    end
    group.status, group.persistence = status, persistence
    if updated then
        group.revision = group.revision + 1
        group.changed()
        for _, callback in ipairs(group.callbacks) do pcall(callback, group.handle) end
    end
    return status == "ready", status
end

-- Refresh the group, check the optional expected revision
-- and return only validated changes that affect a value.
local function preferenceChanges(group, changes, expected)
    if type(changes) ~= "table" then return nil, "settings_invalid_value" end
    local ready, status = Preferences.refresh(group)
    if not ready then return nil, status end
    if expected and expected ~= group.revision then return nil, "settings_conflict" end
    local delta = {}
    for id, value in pairs(changes) do
        local field = group.byId[id]
        if not field then return nil, "settings_invalid_value" end
        if field.multiple and type(value) == "table" then value = selection(field, value) end
        if group.values[id] ~= value then
            if not valueAllowed(field, value) then return nil, "settings_invalid_value" end
            delta[id] = value
        end
    end
    if next(delta) then
        local proposed = {}
        for id, field in pairs(group.byId) do
            local v = delta[id]
            if v == nil then v = group.values[id] end
            proposed[id] = publicValue(field, v)
        end
        for id in pairs(delta) do
            local validate = group.byId[id].validate
            if validate then
                local ok, reason = validate(proposed[id], proposed)
                if ok ~= true then return nil, label(reason) or "settings_invalid_value" end
            end
        end
        if group.validate then
            local ok, reason = group.validate(proposed)
            if ok ~= true then return nil, label(reason) or "settings_invalid_value" end
        end
    end
    return delta
end

-- Reread the backend after apply and verify that every acknowledged change is visible.
-- Return true or nil, reason.
local function confirmPreferences(group, delta, saved, reason)
    local ready, status = Preferences.refresh(group)
    if saved ~= true then return nil, label(reason) or "settings_write_failed" end
    if not ready then return nil, status end
    for id, value in pairs(delta) do
        if group.values[id] ~= value then return nil, "result_unknown" end
    end
    return true
end

-- Apply a validated delta at the optional group revision. Synchronous writes return directly.
-- A deferred write returns "pending" and passes the verified result to callback(result, reason).
function Preferences.apply(group, changes, expected, callback)
    if group.applying then return nil, "settings_busy" end
    local request = {}
    group.applying = request
    local ok, delta, failure = pcall(preferenceChanges, group, changes, expected)
    if not ok or not delta or not next(delta) then
        group.applying = nil
        if not ok then return nil, "result_unknown" end
        if not delta then return nil, failure end
        return true
    end
    -- Verify the backend result and release this group's write lock on synchronous or deferred completion.
    local function finish(saved, reason)
        local checked, result, errorCode = pcall(confirmPreferences, group, delta, saved, reason)
        group.applying = nil
        if not checked then return nil, "result_unknown" end
        return result, errorCode
    end
    -- Record the first completion from the backend.
    -- Notify the caller if apply has already returned pending.
    local function settled(saved, reason)
        if group.applying ~= request or request.receipt then return end
        request.receipt = { saved = saved, reason = reason }
        if request.deferred then
            local result, errorCode = finish(saved, reason)
            if callback then pcall(callback, result, errorCode) end
        end
    end
    local applied, saved, reason = pcall(group.backend.apply, delta, group.stamp, group.async and settled or nil)
    if not applied then return finish(nil, "result_unknown") end
    if group.async and saved == "pending" then
        if not request.receipt then request.deferred = true; return "pending" end
        saved, reason = request.receipt.saved, request.receipt.reason
    end
    return finish(saved, reason)
end

-- Build the host's settings description from a group,
-- with ordered fields, current revision and available values.
-- Without sliderInput, sliders that use stops or typed values are published as number inputs.
function Preferences.packet(group, expanded, sliderInput, emit, compact)
    local packet = { label = label(group.title), status = group.status, revision = group.revision, gen = group.gen,
        async = group.async and "1" or nil, scope = group.scope, storage = group.storage, persistence = group.persistence,
        textRevision = tostring(group.textRevision or 0) }
    for index, field in ipairs(group.fields) do
        local choices, inline = field.options or {}, {}
        local help = expanded and description(field.spec.description)
        local count = expanded and (#choices > 0 or help) and math.max(1, math.ceil(#choices / 48)) or 0
        if count > 0 and emit then
            for page = 1, count do
                local part = { gen = group.gen, textRevision = packet.textRevision, help = page == 1 and help or nil }
                for i = (page-1)*48 + 1, math.min(page*48, #choices) do
                    local option = choices[i]
                    part[tostring(i-(page-1)*48)] = encode({id=option.id, label=label(option.label) or option.id})
                end
                if not emit(field.id, page, part) then return end
            end
        elseif not compact and count == 0 and #choices <= 12 then
            for i, option in ipairs(choices) do
                inline[tostring(i)] = encode({id=option.id,label=label(option.label) or option.id})
            end
        end
        local wireType = field.type
        if not expanded and wireType == "enum" and (compact or #choices > 12) then wireType = "string" end
        local widget = field.widget
        if not sliderInput and (field.stops or field.editable) then widget = "input" end
        local record = encode({ id = field.id, label = label(field.spec.label) or field.label, type = wireType,
            default = valueText(field.default), value = group.status == "ready" and valueText(group.values[field.id]) or nil,
            min = field.min and valueText(field.min), max = field.max and valueText(field.max), step = field.step and valueText(field.step),
            unit = label(field.spec.unit), hint = label(field.spec.shortDescription or field.spec.hint), legacyAction = field.legacyAction,
            widget = expanded and widget or nil, tags = expanded and field.tags or nil,
            alwaysVisible = expanded and field.spec.alwaysVisible and "1" or nil,
            stops = expanded and sliderInput and field.stops or nil,
            editable = expanded and sliderInput and field.editable and "1" or nil,
            language = expanded and group.languageField == field.id and "1" or nil,
            integer = expanded and field.integer and "1" or nil, multiple = expanded and field.multiple and "1" or nil,
            parts = count > 0 and count or nil, optionCount = count > 0 and #choices or nil,
            restart = field.restart and "1" or nil, options = next(inline) and encode(inline) or nil })
        if not record then return end
        packet[tostring(index)] = record
    end
    return packet
end

-- Convert a wire string to the declared field type. Test for nil on failure because false is a valid value.
function Preferences.decodeValue(field, value)
    local decoded = value
    if field.type == "number" then
        decoded = tonumber(value)
    elseif field.type == "boolean" then
        if value ~= "true" and value ~= "false" then return nil end
        decoded = value == "true"
    end
    if valueAllowed(field, decoded) then return decoded end
end

-- Read a prefixed UE4SS shared variable and decode its record.
-- Missing transport or invalid data yields nil.
local function read(key)
    if not ModRef then return end
    -- Look up this key through ModRef inside pcall so an
    -- unavailable transport can fall back to local operation.
    local ok, value = pcall(function() return ModRef:GetSharedVariable(PREFIX .. key) end)
    if ok then return decode(value) end
end

-- Publish fields under a shared key, or clear it when fields is nil.
-- The first return value reports success.
local function write(key, fields)
    if not ModRef then return false end
    local record = fields == nil and "" or encode(fields)
    if not record then return false end
    -- Store the prepared record through ModRef and let pcall report an engine-side write failure.
    return pcall(function() ModRef:SetSharedVariable(PREFIX .. key, record) end)
end

-- Check a record's timestamp against the lease before accepting its owner or session as live.
local function live(fields)
    local age = fields and tonumber(fields.time) and os.time() - tonumber(fields.time)
    return age and age >= -1 and age <= LEASE
end

-- Advance the shared sequence and return its decimal token for ownership, session or request IDs.
local function token()
    local counter = read("sequence") or {}
    local n = (math.tointeger(counter.value) or 0) + 1
    if write("sequence", { value = n }) then return tostring(n) end
end

-- Read a comma-separated field into a membership set. An absent or oversized field gives an empty set.
local function words(value, limit)
    local result = {}
    if type(value) == "string" and #value <= (limit or 1024) then
        for word in value:gmatch("[^,]+") do result[word] = true end
    end
    return result
end

-- Parse a shortcut such as Ctrl+Shift+F10 into canonical text,
-- UE4SS key/modifier codes, base key and modifier set.
local function chord(value)
    if type(value) ~= "string" or #value > 48 or value == "" then return end
    local modifiers = { Ctrl = "CONTROL", Shift = "SHIFT", Alt = "ALT" }
    local seen, base, parts = {}, nil, 0
    for part in (value .. "+"):gmatch("([^+]*)%+") do
        if base or seen[part] or part == "" then return end
        if modifiers[part] then seen[part] = true else base = part end
    end
    if not base or not base:match("^[A-Z0-9_]+$") then return end
    local names, codes = {}, {}
    for _, name in ipairs({ "Ctrl", "Shift", "Alt" }) do
        if seen[name] then
            parts = parts + 1
            names[#names + 1] = name
            codes[parts] = ModifierKey and ModifierKey[modifiers[name]]
        end
    end
    names[#names + 1] = base
    return table.concat(names, "+"), Key and Key[base], #codes == parts and codes or nil, base, seen
end

-- Translate a supported shortcut to an Unreal controller key name and modifier set for per-frame sampling.
local function controllerChord(value)
    local _, _, _, base, modifiers = chord(value)
    if not base then return end
    local names = { ZERO = "Zero", ONE = "One", TWO = "Two", THREE = "Three", FOUR = "Four", FIVE = "Five",
        SIX = "Six", SEVEN = "Seven", EIGHT = "Eight", NINE = "Nine", SPACE = "SpaceBar", TAB = "Tab",
        BACKSPACE = "BackSpace", RETURN = "Enter", LEFT = "Left", RIGHT = "Right", UP = "Up", DOWN = "Down",
        HOME = "Home", END = "End", INSERT = "Insert", DELETE = "Delete", PRIOR = "PageUp", NEXT = "PageDown" }
    if base:match("^[A-Z]$") or base:match("^F%d%d?$") then return base, modifiers end
    if names[base] then return names[base], modifiers end
end

-- Test a UE4SS object before accessing it.
-- Call Entry.valid when the object may already have been destroyed.
local function valid(object)
    return object and object:IsValid()
end

local Entry = {
    buttonPackage = "/Game/UI/Game/HUD/BP_VoyageCheat_MenuButton_Widget",
    buttonName = "BP_VoyageCheat_MenuButton_Widget_C",
    emptyPackage = "/Game/UI/Game/HUD/BP_VoyageIngameEmpty",
    emptyName = "BP_VoyageIngameEmpty_C",
    titleClass = "/Game/UI/Menu/BP_VoyageMainMenu.BP_VoyageMainMenu_C",
    pauseClass = "/Game/UI/Menu/BP_VoyageInGameMenu.BP_VoyageInGameMenu_C",
    screens = {
        { class = "BP_VoyageMainMenu_C", name = "title" },
        { class = "BP_VoyageModsMenu_C", name = "catalog", label = "Mod Settings" },
        { class = "BP_VoyageInGameMenu_C", name = "pause" },
    },
}
Entry.click = Entry.buttonPackage .. "." .. Entry.buttonName ..
    ":BndEvt__BP_VoyageCheat_MenuButton_Widget_Button_" ..
    "K2Node_ComponentBoundEvent_0_OnButtonClickedEvent__DelegateSignature"

-- Safely check a possibly stale Unreal object.
-- Use this before inspecting menu controls or removing widgets.
function Entry.valid(object)
    local ok, result = pcall(valid, object)
    return ok and result == true
end

-- Check that a valid widget has a visible Slate visibility mode before using it as a menu surface.
function Entry.visible(widget)
    if not Entry.valid(widget) then return false end
    local visibility = widget:GetVisibility()
    return visibility ~= 1 and visibility ~= 2 and visibility ~= "Collapsed" and visibility ~= "Hidden"
end

-- Check whether a menu can show the entry now, including
-- pause state and parent visibility for the pause menu.
function Entry.active(state)
    local screen = state.screen
    if not Entry.visible(screen) then return false end
    if state.name ~= "pause" then return true end
    if not Entry.valid(state.pc) or not Entry.valid(state.game) or not state.game:IsGamePaused(state.pc) then return false end
    local parent = screen:GetParent()
    if not Entry.valid(parent) then return screen:IsInViewport() end
    while Entry.valid(parent) do
        if not Entry.visible(parent) then return false end
        parent = parent:GetParent()
    end
    return true
end

-- Resolve a widget class by package and generated class name, trying the asset registry if needed.
-- Returns the verified class or raises an error for the caller's protected UI setup.
function Entry.widgetClass(package, name)
    local path = package .. "." .. name
    local class = StaticFindObject(path)
    if not Entry.valid(class) then
        local registry = StaticFindObject("/Script/AssetRegistry.Default__AssetRegistryHelpers")
        if Entry.valid(registry) then
            class = registry:GetAsset({ PackageName = FName(package, EFindName.FNAME_Add),
                AssetName = FName(name, EFindName.FNAME_Add) })
        end
    end
    assert(Entry.valid(class) and class:IsA("/Script/CoreUObject.Class")
        and class:GetFullName():match("^[^ ]+ (.+)$") == path, "menu class unavailable: " .. name)
    return class
end

-- Create the game's menu button for the local player, set its caption and return the widget for placement.
function Entry.button(library, class, state, title)
    local widget = library:Create(state.pc, class, state.pc)
    assert(Entry.valid(widget), "button creation failed in " .. state.name)
    assert(Entry.valid(widget.Button) and Entry.valid(widget.ButtonText), "button controls unavailable in " .. state.name)
    widget.Text = title
    widget.ButtonText:SetText(FText(title))
    return widget
end

-- Create an empty viewport widget to host a menu entry when the native pause menu lacks a canvas root.
function Entry.viewportHost(library, pc)
    local host = library:Create(pc, Entry.widgetClass(Entry.emptyPackage, Entry.emptyName), pc)
    assert(Entry.valid(host) and Entry.valid(host.WidgetTree), "menu host unavailable")
    return host
end

-- Place a widget in a canvas with the given size and position.
-- Optional anchor and alignment control the origin.
-- Returns the slot so the caller can adjust its drawing order.
function Entry.attach(canvas, widget, x, y, width, height, anchor, alignment)
    assert(Entry.valid(canvas) and canvas:IsA("/Script/UMG.CanvasPanel"), "menu canvas unavailable")
    local slot = canvas:AddChildToCanvas(widget)
    assert(Entry.valid(slot), "could not attach menu to canvas")
    anchor = anchor or { X = 1, Y = 0.5 }
    slot:SetAnchors({ Minimum = anchor, Maximum = anchor })
    slot:SetAlignment(alignment or anchor)
    slot:SetPosition({ X = x, Y = y })
    slot:SetSize({ X = width, Y = height })
    slot:SetZOrder(200)
    return slot
end

-- Wrap an RGBA value as a specified Slate color for a brush or text widget.
function Entry.slateColor(color)
    return { SpecifiedColor = color, ColorUseRule = 0 }
end

-- Style a brush in place as a rounded box with a fill and optional outline.
function Entry.rounded(brush, fill, radius, edge, width)
    brush.DrawAs = 4 -- ESlateBrushDrawType.RoundedBox
    brush.TintColor = Entry.slateColor(fill)
    local outline = brush.OutlineSettings
    outline.RoundingType = 0
    outline.CornerRadii = { X = radius, Y = radius, Z = radius, W = radius }
    outline.Width = width or 0
    if edge then outline.Color = Entry.slateColor(edge) end
end

-- Inspect a candidate menu screen and its screen spec.
-- Return placement state only for an active local-player menu.
function Entry.surface(screen, spec)
    if not Entry.visible(screen) or (spec.name == "title" and Entry.visible(screen.ModsBtn)) then return end
    local pc = screen:GetOwningPlayer()
    if not Entry.valid(pc) or not pc:IsLocalController() then
        if spec.name == "title" then
            local game = StaticFindObject("/Script/Engine.Default__GameplayStatics")
            if Entry.valid(game) then pc = game:GetPlayerController(screen, 0) end
        else
            for _, candidate in ipairs(FindAllOf("VoyagePlayerController") or {}) do
                if Entry.valid(candidate) and candidate:IsLocalController() and Entry.valid(candidate:GetWorld()) then
                    pc = candidate
                    break
                end
            end
        end
    end
    local tree = screen.WidgetTree
    if not Entry.valid(pc) or not pc:IsLocalController() or not Entry.valid(tree)
        or not Entry.valid(tree.RootWidget) then return end
    local state = { screen = screen, pc = pc, tree = tree, name = spec.name,
        game = spec.name == "pause" and StaticFindObject("/Script/Engine.Default__GameplayStatics") or nil }
    if Entry.active(state) then return state end
end

-- Attach the entry to the appropriate menu canvas or pause overlay
-- and return the dimensions and position for controls that can change size.
function Entry.place(library, state, widget)
    local canvas = state.tree.RootWidget
    if state.name == "catalog" then
        local position = { X = -42, Y = -286 }
        Entry.attach(canvas, widget, position.X, position.Y, 240, 48)
        return 240, 48, position
    end
    if state.name == "pause" and not canvas:IsA("/Script/UMG.CanvasPanel") then
        state.entryHost = Entry.viewportHost(library, state.pc)
        canvas = state.entryHost.WidgetTree.RootWidget
        state.entryHost:SetVisibility(4) -- SelfHitTestInvisible
        canvas:SetVisibility(4)
    end
    local position = { X = -32, Y = -28 }
    Entry.attach(canvas, widget, position.X, position.Y, 278, 60, { X = 1, Y = 1 })
    return 278, 60, position
end

-- Pass the menu's current open state to add or remove its separate pause overlay from the viewport.
function Entry.syncViewport(state, open)
    local host = state.entryHost
    if Entry.valid(host) and open ~= host:IsInViewport() then
        if open then host:AddToViewport(9799) else host:RemoveFromParent() end
    end
end

-- Check the game's current language when choosing a menu caption. A missing language API selects English.
function Entry.gameLanguage()
    -- Read the Unreal language tag as a Lua string inside the protected call used during early startup.
    local ok, language = pcall(function()
        local api = StaticFindObject("/Script/Engine.Default__KismetInternationalizationLibrary")
        local tag = api:GetCurrentLanguage()
        return type(tag) == "string" and tag or tag:ToString()
    end)
    return ok and type(language) == "string" and language or nil
end

-- Unreal and platform culture tags may have different region or script subtags.
Entry.locales = {
    {"en","English"}, {"de","Deutsch"}, {"es-ES","Español (España)"}, {"es-419","Español (Latinoamérica)"},
    {"fi","Suomi"}, {"fr","Français"}, {"it","Italiano"}, {"ja","日本語"}, {"pl","Polski"},
    {"pt-BR","Português (Brasil)"}, {"ru","Русский"}, {"sv-FI","Svenska (Finland)"}, {"uk","Українська"}, {"zh-Hans","简体中文"},
}
local cultures = {es="es-ES", pt="pt-BR", sv="sv-FI", zh="zh-Hans", ["zh-chs"]="zh-Hans",
    ["zh-tw"]="en", ["zh-mo"]="en", ["zh-hk"]="en", ["zh-hant"]="en", ["zh-cht"]="en"}
for _, locale in ipairs(Entry.locales) do cultures[locale[1]:lower()] = locale[1] end
for region in ("ar bo cl co cr cu do ec gt hn mx ni pa pe pr py sv us uy ve"):gmatch("%S+") do
    cultures["es-" .. region] = "es-419"
end
function Entry.resolveLanguage(tag)
    local code = (type(tag) == "string" and tag or ""):lower():gsub("_", "-"):gsub("^es%-latn%-", "es-")
    while code do
        if cultures[code] then return cultures[code] end
        code = code:match("^(.*)%-[^-]+$")
    end
    return "en"
end

function Entry.russian()
    local tag = (Entry.gameLanguage() or ""):lower():match("^[a-z]+")
    return tag == "ru"
end

-- Check whether this source can invoke an action now.
-- A hotkey may close the mod's own UI when ownsInput() is true.
local function contextAllows(mode, source, ownsInput)
    if mode == "any" and source ~= "hotkey" then return true end
    local player = FindFirstOf("VoyagePlayerController")
    if not valid(player) or not player:IsLocalController() then return false end
    local gameplay = StaticFindObject("/Script/Engine.Default__GameplayStatics")
    if not valid(gameplay) or gameplay:IsGamePaused(player) then return false end
    if player.bShowMouseCursor == true and not (source == "hotkey" and ownsInput and ownsInput()) then return false end
    return mode == "any" or valid(player.Pawn)
end

local Client = { CLIENT_VERSION = CLIENT_VERSION }
-- Prepare one player-editable file before loading gameplay settings or connecting a host.
-- Sources are read-only. Return the user path, or nil and a settings error.
function Client.prepareUserFile(modId, name, options)
    if options == nil then options = {} end
    if not identifier(modId) or not identifier(name) or type(options) ~= "table" then
        return nil, "invalid_settings_path"
    end
    -- Keep the author's filename and extension. SDK transaction sidecars share this directory.
    local lower = name:lower()
    local extension = lower:match("%.([^.]+)$")
    if pathComponent(lower) ~= lower or lower:find(".lock.", 1, true)
        or extension == "bak" or extension == "tmp" or extension == "import" or extension == "lock" then
        return nil, "invalid_settings_path"
    end
    for _, key in ipairs({"legacyPath", "defaultPath"}) do
        local source = options[key]
        if source ~= nil and (type(source) ~= "string" or source == "" or source:find("%z")) then
            return nil, "invalid_settings_path"
        end
    end
    local root = localProfile()
    if not root or root == "" or root:find("?", 1, true) then return nil, "settings_path_unavailable" end
    local directory = "mods/" .. pathComponent(modId)
    local parent = root .. "/CaretakerKit/" .. directory
    local path = parent .. "/" .. name
    local function readUserFile(source)
        local bytes, reason = readFile(source)
        if bytes and #bytes > MAX_RECORD then return nil, "settings_invalid_file" end
        return bytes, reason
    end
    local current, reason = readUserFile(path)
    if current then return path end
    if reason ~= "missing" then return nil, reason end
    local made, why = ensureLocalDirectory(root, directory, parent)
    if not made then return nil, why end
    local prepared, failure = withFileLock(path, function()
        -- Another mod instance may have initialized the file before we acquired the lock.
        local sources = {path, path .. ".bak"}
        if options.legacyPath then
            sources[#sources + 1] = options.legacyPath
            sources[#sources + 1] = options.legacyPath .. ".bak"
        end
        if options.defaultPath then sources[#sources + 1] = options.defaultPath end
        for _, source in ipairs(sources) do
            local bytes, err = readUserFile(source)
            if bytes then
                if source == path then return true end
                return publishCopy(path, bytes)
            end
            if err ~= "missing" then return nil, err end
        end
        return nil, "missing"
    end)
    if prepared then return path end
    return nil, failure
end

-- Create storage for an existing file.
-- Pass client.settingsFile(path, codec) to settings.define as spec.storage.
-- codec.decode(bytes) returns values and a document. codec.encode(changes, document, values) returns bytes.
-- Returns the adapter or nil, "invalid_settings_codec".
function Client.settingsFile(path, codec)
    if type(path) ~= "string" or path == "" or path:find("%z") or type(codec) ~= "table"
        or type(codec.decode) ~= "function" or type(codec.encode) ~= "function" then return nil, "invalid_settings_codec" end
    return Preferences.file(path, codec)
end
Client._menuEntry = Entry
-- Private implementation shared with the packaged host. Consumer mods use connect().
Client._wire = { localProfile = localProfile, localLocation = localLocation, read = read, write = write, encode = encode, decode = decode, token = token,
    recordCodec = recordCodec, maxBytes = MAX_RECORD,
    -- Read the host's comma-separated button IDs as a set, using the maximum size of a full action page.
    pageButtons = function(ids) return words(ids, MAX_ACTIONS * (MAX_ID_BYTES + 1) - 1) end,
    live = live, words = words, chord = chord, label = label, buttonLabel = buttonLabel, identifier = identifier,
    controllerChord = controllerChord, version = version, protocols = PROTOCOLS, quickStyle = quickStyle, rowImage = rowImage,
    presetIcon = presetIcon, modIconSource = modIconSource,
    features = FEATURES .. "," .. CONTROLLER_KEYS, timeout = TIMEOUT, jsonValue = Preferences.jsonValue }

local physical, mods = {}, {}
local loop, keyLoop, loading = nil, nil, false
local nextGeneration = 0

-- Keep the ownership key and widget marker stable across SDK releases.
Entry.noticeOwnerKey = "missing-host-owner"
local NOTICE_PREFERENCE = "missing-host-preference"
local NOTICE_MARKER = "CaretakerKitMissingHostNotice_"
local NEXUS_URL = "https://www.nexusmods.com/thelastcaretaker/mods/491"
local NOTICE_GRACE = 5
local modsRoot = modRoot and modRoot:match("^(.*)/[^/]+$")
local notice, missingSince, checkedAt, entryMissing, noticeError

-- Remove leftover install-notice markers and their viewport
-- hosts when taking over from a previous SDK owner.
function Entry.removeNotices()
    local parents = {}
    for _, widget in ipairs(FindAllOf("CanvasPanel") or {}) do
        if Entry.valid(widget) and widget:GetFullName():match("[.:]" .. NOTICE_MARKER .. "%d+_%d+$") then
            local parent = widget:GetParent()
            if Entry.valid(parent) then
                parents[parent:GetAddress()] = true
                widget:RemoveFromParent()
            end
        end
    end
    if next(parents) then
        for _, host in ipairs(FindAllOf(Entry.emptyName) or {}) do
            if Entry.valid(host) and host:IsInViewport() and Entry.valid(host.WidgetTree) then
                local root = host.WidgetTree.RootWidget
                if Entry.valid(root) and parents[root:GetAddress()] then host:RemoveFromParent() end
            end
        end
    end
end

-- Forget a notice screen by address and detach its marker and overlay when that menu disappears.
local function dropNoticeEntry(current, address, state)
    current.screens[address] = nil
    for _, key in ipairs(state.addresses or {}) do current.buttons[key] = nil end
    if Entry.valid(state.marker) then state.marker:RemoveFromParent() end
    if Entry.valid(state.entryHost) then state.entryHost:RemoveFromParent() end
end

-- Stop this copy's install notice, remove owned widgets and hooks, and release its shared ownership claim.
local function stopNotice()
    local current = notice
    if not current then return end
    notice = nil
    for address, state in pairs(current.screens) do dropNoticeEntry(current, address, state) end
    if current.hookPre then pcall(UnregisterHook, Entry.click, current.hookPre, current.hookPost) end
    local owner = read(Entry.noticeOwnerKey)
    if owner and owner.owner == current.owner then write(Entry.noticeOwnerKey) end
end

-- Check the shared host announcement for a live lease and a session ID before displaying an install notice.
local function hostLive()
    local hello = read("host")
    return live(hello) and math.tointeger(hello.session) ~= nil
end

-- Check once per clock second whether the host's main.lua is missing.
-- Other file errors suppress the notice.
local function hostEntryMissing(now)
    if not modsRoot then return false end
    if checkedAt ~= now then
        checkedAt = now
        local file, _, code = io.open(modsRoot .. "/CaretakerKit/Scripts/main.lua", "rb")
        if file then file:close() end
        entryMissing = not file and code == 2
    end
    return entryMissing
end

-- Standalone captions: install, collapse, restore, owning mods, other participants.
local noticeLabels = {
    en={"Install CaretakerKit", "Hide install button", "Show install button", "Button provided by", "Also using Kit"},
    de={"CaretakerKit installieren", "Schaltfläche ausblenden", "Schaltfläche anzeigen", "Schaltfläche von", "Nutzen ebenfalls Kit"},
    ["es-ES"]={"Instalar CaretakerKit", "Ocultar botón de instalación", "Mostrar botón de instalación", "Botón añadido por", "También usan Kit"},
    fi={"Asenna CaretakerKit", "Piilota asennuspainike", "Näytä asennuspainiketta", "Painikkeen lisäsi", "Muut Kitin käyttäjät"},
    fr={"Installer CaretakerKit", "Masquer le bouton d’installation", "Afficher le bouton d’installation", "Bouton ajouté par", "Utilisent aussi Kit"},
    it={"Installa CaretakerKit", "Nascondi pulsante di installazione", "Mostra pulsante di installazione", "Pulsante aggiunto da", "Usano anche Kit"},
    ja={"CaretakerKit をインストール", "インストールボタンを隠す", "インストールボタンを表示", "ボタンを追加した MOD", "Kit を使う他の MOD"},
    pl={"Zainstaluj CaretakerKit", "Ukryj przycisk instalacji", "Pokaż przycisk instalacji", "Przycisk dodany przez", "Inne mody używające Kit"},
    ["pt-BR"]={"Instalar CaretakerKit", "Ocultar botão de instalação", "Mostrar botão de instalação", "Botão adicionado por", "Também usam Kit"},
    ru={"Установить CaretakerKit", "Свернуть кнопку установки", "Развернуть кнопку установки", "Источник кнопки", "Также используют Kit"},
    ["sv-FI"]={"Installera CaretakerKit", "Dölj installationsknappen", "Visa installationsknappen", "Knappen lades till av", "Använder också Kit"},
    uk={"Встановити CaretakerKit", "Згорнути кнопку встановлення", "Розгорнути кнопку встановлення", "Джерело кнопки", "Також використовують Kit"},
    ["zh-Hans"]={"安装 CaretakerKit", "隐藏安装按钮", "显示安装按钮", "添加此按钮的模组", "也在使用 Kit 的模组"},
}
noticeLabels["es-419"] = noticeLabels["es-ES"]

-- The client roster is live even without a host. Only this SDK copy knows which
-- registrations supplied the button. Older peers may publish only a mod ID.
local function noticeRoster()
    local own, others, names = {}, {}, {}
    for id, mod in pairs(mods) do
        if mod.active then own[id] = mod.name or id end
    end
    for id, owner in pairs(read("roster") or {}) do
        if not own[id] and identifier(id) then
            local peer = read("client/" .. id)
            if peer and peer.owner == owner and live(peer) then others[id] = label(peer.modName) or id end
        end
    end
    for _, group in ipairs({ own, others }) do
        for _, name in pairs(group) do names[name] = (names[name] or 0) + 1 end
    end
    local function sorted(group)
        local rows = {}
        for id, name in pairs(group) do
            rows[#rows + 1] = names[name] > 1 and (name .. " (" .. id .. ")") or name
        end
        table.sort(rows, function(a, b)
            local x, y = a:lower(), b:lower()
            return x < y or (x == y and a < b)
        end)
        return rows
    end
    own, others = sorted(own), sorted(others)
    return { first = own[1] or others[1], count = #own + #others,
        own = table.concat(own, "\n"), others = table.concat(others, "\n") }
end

-- Log a notice failure when its text differs from the last one,
-- so a failing menu scan does not flood the log.
local function reportNoticeError(err)
    err = tostring(err)
    if noticeError ~= err then
        noticeError = err
        print("[CaretakerKitClient] Install notice: " .. err .. "\n")
    end
end

-- Read once per owner and write only on an explicit toggle. The session record
-- keeps the choice across map loads and owner changes even on a read-only profile.
local function noticeFile(collapsed)
    local root = localProfile()
    if not root or root == "" or root:find("?", 1, true) then return nil, "settings_path_unavailable" end
    local directory = root .. "/CaretakerKit/host"
    local path = directory .. "/install-notice.json"
    local file = Preferences.file(path, jsonCodec(1))
    if collapsed == nil then
        local values, reason = file.read()
        if not values then return nil, reason end
        return values.collapsed == true
    end
    local ready, reason = ensureLocalDirectory(root, "host", directory)
    if not ready then return nil, reason end
    return withFileLock(path, function()
        local values, revision = file.read()
        if not values then return nil, revision end
        return file.apply({ collapsed = collapsed }, revision)
    end)
end

local function noticePreference(collapsed)
    if collapsed == nil then
        local session = read(NOTICE_PREFERENCE)
        if session and session.collapsed then return session.collapsed == "1" end
    else
        write(NOTICE_PREFERENCE, { collapsed = collapsed and "1" or "0" })
    end
    local ok, result, reason = pcall(noticeFile, collapsed)
    if not ok or result == nil then reportNoticeError(ok and reason or result) end
    return ok and result == true
end

local noticeFace = { R = .055, G = .106, B = .125, A = 1 }
local noticeText = { R = .93, G = .95, B = .92, A = 1 }
local noticeAccent = { R = 1, G = .75, B = .44, A = 1 }
local noticeFrame = { R = .83, G = .63, B = .39, A = 1 }
local topLeft, center = { X = 0, Y = 0 }, { X = .5, Y = .5 }
local noPadding = { Left = 0, Right = 0, Top = 0, Bottom = 0 }
local TOGGLE_SIZE, TOGGLE_GAP = 32, 8
local INSTALL_HEIGHT, SUMMARY_HEIGHT = 46, 32
local NOTICE_HEIGHT = INSTALL_HEIGHT + SUMMARY_HEIGHT
local noticePanel = { R = .019, G = .043, B = .053, A = 1 }
local noticeMuted = { R = .58, G = .84, B = .83, A = 1 }

-- Construct a uniquely named, transient UMG widget in this menu's widget tree for the install notice.
local function noticeWidget(current, state, name)
    local class = StaticFindObject("/Script/UMG." .. name)
    assert(Entry.valid(class), "notice class unavailable: " .. name)
    current.serial = current.serial + 1
    local widget = StaticConstructObject(class, state.tree,
        FName("CaretakerKitNotice_" .. current.owner .. "_" .. current.serial), EObjectFlags.RF_Transient)
    assert(Entry.valid(widget), "could not construct notice " .. name)
    widget:SetVisibility(3) -- HitTestInvisible
    return widget
end

-- Keep all three controls stationary. The list grows up from the title and
-- pause menus, or down from the catalog where the entry is near the top.
local function layoutNotice(state, collapsed)
    local down = state.name == "catalog"
    local open = not collapsed and state.open
    local extra = open and (state.listHeight + 6) or 0
    local y = down and 0 or extra
    local inset = (NOTICE_HEIGHT - TOGGLE_SIZE) / 2
    local base = state.origin.Y - (down and 24 or 0)
    if collapsed then base = base + (down and inset or -inset) end
    state.marker.Slot:SetPosition({ X = state.origin.X, Y = base })
    state.marker.Slot:SetSize({ X = collapsed and TOGGLE_SIZE or state.width,
        Y = collapsed and TOGGLE_SIZE or NOTICE_HEIGHT + extra })
    state.toggle.Slot:SetPosition({ X = 0, Y = collapsed and 0 or y + inset })
    state.body.Slot:SetPosition({ X = 0, Y = y })
    state.summary.Slot:SetPosition({ X = 0, Y = y + INSTALL_HEIGHT })
    state.details.Slot:SetPosition({ X = 0, Y = down and NOTICE_HEIGHT + 6 or 0 })
    state.details:SetVisibility(open and 0 or 1)
    state.chevron:SetRenderTransformAngle((not not open) == down and 0 or 180)
    if collapsed and (state.button.Button:HasUserFocus(state.pc) or state.summary.Button:HasUserFocus(state.pc)) then
        state.toggle.Button:SetUserFocus(state.pc)
    end
    state.body:SetVisibility(collapsed and 1 or 4) -- Collapsed / SelfHitTestInvisible
    state.summary:SetVisibility(collapsed and 1 or 0)
    state.cross:SetVisibility(collapsed and 1 or 3)
    state.arrows:SetVisibility(collapsed and 3 or 1)
    state.toggle.Button:SetToolTipText(FText(state.labels[collapsed and 3 or 2]))
end

local function noticeTextStyle(text, size, color, wrap)
    local font = text.Font
    font.Size = size
    text:SetFont(font)
    text:SetColorAndOpacity(Entry.slateColor(color))
    text:SetAutoWrapText(wrap)
end

-- Reuse the same text blocks so a heartbeat never resets the player's scroll position.
local function syncNotice(current, state)
    local labels, roster = current.labels, current.roster
    state.labels, state.roster = labels, roster
    state.button.Text = labels[1]
    state.button.ButtonText:SetText(FText(labels[1]))
    state.summary.Text = roster.first
    state.summary.ButtonText:SetText(FText(roster.first))
    state.summary.Button:SetToolTipText(FText(labels[4] .. "\n" .. roster.own))
    state.count:SetText(FText(roster.count > 1 and ("+" .. (roster.count - 1)) or ""))
    state.ownerTitle:SetText(FText(labels[4]))
    state.owners:SetText(FText(roster.own))
    state.otherTitle:SetText(FText(labels[5]))
    state.others:SetText(FText(roster.others))
    local more = roster.others ~= ""
    state.otherTitle:SetVisibility(more and 3 or 1)
    state.others:SetVisibility(more and 3 or 1)
    state.listHeight = math.min(210, (more and 78 or 46) + 24 * roster.count)
    state.details.Slot:SetSize({ X = state.bodyWidth, Y = state.listHeight })
    layoutNotice(state, current.collapsed)
end

local function styleNoticeButton(button, framed)
    local style = button.WidgetStyle
    Entry.rounded(style.Normal, noticeFace, 6, framed and noticeFrame, framed and 1)
    Entry.rounded(style.Hovered, { R = .09, G = .16, B = .18, A = 1 }, 6, framed and noticeAccent, framed and 2)
    Entry.rounded(style.Pressed, { R = .04, G = .08, B = .10, A = 1 }, 6, framed and noticeAccent, framed and 2)
    style.NormalPadding, style.PressedPadding = noPadding, noPadding
    button:SetBackgroundColor({ R = 1, G = 1, B = 1, A = 1 })
end

-- Draw both symbols with Slate brushes so the native font needs no special glyphs.
local function styleNotice(current, state, width, height)
    -- Draw one rounded line segment on the supplied canvas.
    -- Position its center at x, y and rotate it by angle degrees.
    local function stroke(canvas, x, y, length, thickness, angle, color)
        local part = noticeWidget(current, state, "Border")
        Entry.rounded(part.Background, color, thickness / 2)
        local slot = Entry.attach(canvas, part, x, y, length, thickness, topLeft, center)
        slot:SetZOrder(201)
        if angle ~= 0 then part:SetRenderTransformAngle(angle) end
    end

    local columns = math.floor(width / 18)
    local spacing = (width - 24) / (columns - 1)
    for column = 1, columns do
        local x = 12 + (column - 1) * spacing
        stroke(state.body, x, 1, 9, 1.5, 0, noticeFrame)
        stroke(state.body, x, height - 1, 9, 1.5, 0, noticeFrame)
    end
    for row = 1, 3 do
        local y = row * height / 4
        stroke(state.body, 1, y, 7, 1.5, 90, noticeFrame)
        stroke(state.body, width - 1, y, 7, 1.5, 90, noticeFrame)
    end

    local icon = noticeWidget(current, state, "CanvasPanel")
    stroke(icon, 7.2, 12.4, 19.6, 2, -62, noticeAccent)
    stroke(icon, 16.8, 12.4, 19.6, 2, 62, noticeAccent)
    stroke(icon, 12, 21, 19.4, 2, 0, noticeAccent)
    stroke(icon, 12, 11.5, 5.5, 2, 90, noticeAccent)
    stroke(icon, 12, 17, 2.2, 2.2, 0, noticeAccent)

    local button, label = state.button.Button, state.button.ButtonText
    styleNoticeButton(button)

    local iconSize = noticeWidget(current, state, "SizeBox")
    iconSize:SetWidthOverride(24)
    iconSize:SetHeightOverride(24)
    iconSize:SetContent(icon)
    icon.Slot:SetPadding(noPadding)
    local row = noticeWidget(current, state, "HorizontalBox")
    row:AddChild(iconSize):SetVerticalAlignment(2)
    label:RemoveFromParent()
    local font = label.Font
    font.Size = state.name == "catalog" and 15 or 16
    label:SetFont(font)
    label:SetColorAndOpacity(Entry.slateColor(noticeText))
    label:SetAutoWrapText(false)
    local labelSlot = row:AddChild(label)
    labelSlot:SetPadding({ Left = 10, Right = 0, Top = 0, Bottom = 0 })
    labelSlot:SetVerticalAlignment(2)
    button:SetContent(row)
    row.Slot:SetPadding({ Left = 13, Right = 13, Top = 0, Bottom = 0 })
    row.Slot:SetHorizontalAlignment(1)
    row.Slot:SetVerticalAlignment(2)

    -- A separate native button opens the roster without activating the Nexus link.
    local summary = state.summary.Button
    styleNoticeButton(summary)
    Entry.rounded(summary.WidgetStyle.Normal, noticePanel, 5)
    local strip = noticeWidget(current, state, "CanvasPanel")
    summary:SetContent(strip)
    strip.Slot:SetPadding(noPadding)
    strip.Slot:SetHorizontalAlignment(0)
    strip.Slot:SetVerticalAlignment(0)
    local name = state.summary.ButtonText
    noticeTextStyle(name, 13, noticeMuted, false)
    name:SetTextOverflowPolicy(1)
    name:SetClipping(1)
    name:SetJustification(0)
    Entry.attach(strip, name, 14, 5, width - 89, 23, topLeft)
    state.count = noticeWidget(current, state, "TextBlock")
    noticeTextStyle(state.count, 13, noticeAccent, false)
    state.count:SetJustification(2)
    Entry.attach(strip, state.count, width - 72, 5, 34, 23, topLeft)
    state.chevron = noticeWidget(current, state, "CanvasPanel")
    Entry.attach(strip, state.chevron, width - 20, 16, 16, 16, topLeft, center)
    stroke(state.chevron, 5, 8, 9, 2, -45, noticeMuted)
    stroke(state.chevron, 11, 8, 9, 2, 45, noticeMuted)

    state.details = noticeWidget(current, state, "Border")
    Entry.rounded(state.details.Background, noticePanel, 6, noticeMuted, 1)
    state.details:SetPadding({ Left = 14, Right = 10, Top = 10, Bottom = 10 })
    Entry.attach(state.marker, state.details, 0, 0, width, 1, topLeft)
    local scroll = noticeWidget(current, state, "ScrollBox")
    scroll:SetVisibility(0)
    state.details:SetContent(scroll)
    local function lines(title, top)
        local text = noticeWidget(current, state, "TextBlock")
        noticeTextStyle(text, title and 12 or 14, title and noticeAccent or noticeText, true)
        scroll:AddChild(text):SetPadding({ Left = 0, Right = 4, Top = top, Bottom = 0 })
        return text
    end
    state.ownerTitle, state.owners = lines(true, 0), lines(false, 3)
    state.otherTitle, state.others = lines(true, 10), lines(false, 3)

    local toggle = state.toggle.Button
    styleNoticeButton(toggle, true)
    local glyph = noticeWidget(current, state, "CanvasPanel")
    toggle:SetContent(glyph)
    glyph.Slot:SetPadding(noPadding)
    glyph.Slot:SetHorizontalAlignment(0)
    glyph.Slot:SetVerticalAlignment(0)
    local function layer()
        local canvas = noticeWidget(current, state, "CanvasPanel")
        Entry.attach(glyph, canvas, 0, 0, TOGGLE_SIZE, TOGGLE_SIZE, center)
        return canvas
    end
    state.cross, state.arrows = layer(), layer()
    for _, angle in ipairs({-45, 45}) do stroke(state.cross, 16, 16, 17, 2, angle, noticeText) end
    for _, x in ipairs({12, 20}) do
        stroke(state.arrows, x, 13, 10, 2.5, -45, noticeAccent)
        stroke(state.arrows, x, 19, 10, 2.5, 45, noticeAccent)
    end
end

-- One marker owns all controls, so the host and older clients can remove them together.
local function attachNotice(current, state)
    if not current.hookPre then
        current.library = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary")
        assert(Entry.valid(current.library), "widget library unavailable")
        current.buttonClass = Entry.widgetClass(Entry.buttonPackage, Entry.buttonName)
        -- Record clicks on this owner's registered buttons
        -- for the next notice tick to handle on the game thread.
        current.hookPre, current.hookPost = RegisterHook(Entry.click, function(context)
            if notice ~= current then return end
            local widget = context:get()
            if Entry.valid(widget) then current.clicked = current.buttons[widget:GetAddress()] or current.clicked end
        end)
    end
    local class = StaticFindObject("/Script/UMG.CanvasPanel")
    assert(Entry.valid(class), "notice canvas class unavailable")
    current.serial = current.serial + 1
    state.marker = StaticConstructObject(class, state.tree,
        FName(NOTICE_MARKER .. current.owner .. "_" .. current.serial), EObjectFlags.RF_Transient)
    assert(Entry.valid(state.marker), "notice canvas creation failed")
    state.marker:SetVisibility(4) -- SelfHitTestInvisible
    local width, _, origin = Entry.place(current.library, state, state.marker)
    state.width, state.bodyWidth, state.origin = width + TOGGLE_GAP + TOGGLE_SIZE, width, origin
    if state.name == "catalog" then state.marker.Slot:SetAlignment({ X = 1, Y = 0 }) end
    state.body = noticeWidget(current, state, "CanvasPanel")
    Entry.attach(state.marker, state.body, 0, 0, width, INSTALL_HEIGHT, topLeft)
    state.addresses = {}
    local function control(action, text)
        local widget = Entry.button(current.library, current.buttonClass, state, text)
        local address = widget:GetAddress()
        state.addresses[#state.addresses + 1] = address
        current.buttons[address] = { state = state, address = address, action = action }
        return widget
    end
    state.button = control("install", current.labels[1])
    state.toggle = control("toggle", "")
    state.summary = control("list", current.roster.first)
    Entry.attach(state.body, state.button, 0, 0, width, INSTALL_HEIGHT, topLeft)
    Entry.attach(state.marker, state.toggle, 0, 0, TOGGLE_SIZE, TOGGLE_SIZE, { X = 1, Y = 0 })
    Entry.attach(state.marker, state.summary, 0, 0, width, SUMMARY_HEIGHT, topLeft)
    styleNotice(current, state, width, INSTALL_HEIGHT)
    syncNotice(current, state)
end

-- Refresh notice captions, remove expired screens and attach
-- buttons to newly discovered menus for the current owner.
local function scanNotices(current)
    current.labels = noticeLabels[Entry.resolveLanguage(Entry.gameLanguage())] or noticeLabels.en
    local checked
    local function refreshRoster()
        if checked then return end
        checked = true
        local rows = noticeRoster()
        local last = current.roster
        if not last or rows.own ~= last.own or rows.others ~= last.others then current.roster = rows end
    end
    for address, state in pairs(current.screens) do
        if not Entry.valid(state.screen) or not Entry.valid(state.button) or not Entry.valid(state.marker)
            or not Entry.valid(state.toggle) or not Entry.valid(state.body) or not Entry.valid(state.summary)
            or not Entry.valid(state.marker:GetParent())
            or (state.name == "title" and Entry.visible(state.screen.ModsBtn)) then
            dropNoticeEntry(current, address, state)
        else
            if not current.collapsed and Entry.active(state) then refreshRoster() end
            if state.labels ~= current.labels or state.roster ~= current.roster then syncNotice(current, state) end
        end
    end
    for _, spec in ipairs(Entry.screens) do
        for _, screen in ipairs(FindAllOf(spec.class) or {}) do
            if Entry.valid(screen) and not current.screens[screen:GetAddress()]
                and not screen:GetFullName():find("Default__", 1, true) then
                local state = Entry.surface(screen, spec)
                if state then
                    local address = screen:GetAddress()
                    current.screens[address] = state
                    refreshRoster()
                    local ok, err = pcall(attachNotice, current, state)
                    if not ok then
                        dropNoticeEntry(current, address, state)
                        reportNoticeError(err)
                    end
                end
            end
        end
    end
end

-- Releases use numeric major.minor.patch. A live owner from before the toggle
-- has no clientVersion. Equal versions keep the existing owner.
local function newerNoticeClient(other)
    if other == CLIENT_VERSION then return false end
    if not version(other) then return true end
    local mine, theirs = CLIENT_VERSION:gmatch("%d+"), other:gmatch("%d+")
    for _ = 1, 3 do
        local a, b = tonumber(mine()), tonumber(theirs())
        if a ~= b then return a > b end
    end
    return false
end

local function publishNoticeOwner(id, now)
    return write(Entry.noticeOwnerKey, { owner = id, time = now, clientVersion = CLIENT_VERSION })
end

-- All contenders run on the game thread. Publish and verify the new claim
-- before detaching the previous owner's marker, including its pause overlay.
local function pumpNotice()
    if loading or not next(mods) or not modsRoot or hostLive() then
        missingSince = nil
        stopNotice()
        return
    end
    local now = os.time()
    missingSince = missingSince or now
    local owner = read(Entry.noticeOwnerKey)
    -- A client that already owns the button has waited through the grace period.
    if (now - missingSince < NOTICE_GRACE and not live(owner)) or not hostEntryMissing(now) then
        stopNotice()
        return
    end

    if notice and (not owner or notice.owner ~= owner.owner) then stopNotice() end
    if not notice then
        if type(FindAllOf) ~= "function" or (live(owner) and not newerNoticeClient(owner.clientVersion)) then return end
        local id = token()
        if not id or not publishNoticeOwner(id, now) then return end
        local claim = read(Entry.noticeOwnerKey)
        if not claim or claim.owner ~= id then return end
        if owner and owner.owner then Entry.removeNotices() end
        notice = { owner = id, screens = {}, buttons = {}, serial = 0, collapsed = noticePreference() }
    end
    if notice.lastScan ~= now then
        if notice.lastScan and not publishNoticeOwner(notice.owner, now) then
            stopNotice()
            return
        end
        notice.lastScan = now
        scanNotices(notice)
    end
    for _, state in pairs(notice.screens) do Entry.syncViewport(state, Entry.active(state)) end

    local clicked = notice.clicked
    notice.clicked = nil
    if not clicked or notice.buttons[clicked.address] ~= clicked or not Entry.active(clicked.state)
        or not Entry.valid(clicked.state.marker) or not Entry.valid(clicked.state.marker:GetParent()) then return end
    local latest = read(Entry.noticeOwnerKey)
    if not latest or latest.owner ~= notice.owner or hostLive() then return end
    if clicked.action == "toggle" then
        notice.collapsed = not notice.collapsed
        if not notice.collapsed then notice.roster = noticeRoster() end
        for _, state in pairs(notice.screens) do
            state.open = false
            syncNotice(notice, state)
        end
        noticePreference(notice.collapsed)
    elseif notice.collapsed then
        return
    elseif clicked.action == "list" then
        local state = clicked.state
        state.open = not state.open
        layoutNotice(state, false)
    elseif clicked.action == "install" and notice.lastLaunch ~= now then
        notice.lastLaunch = now
        local system = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
        assert(Entry.valid(system), "browser launcher unavailable")
        system:LaunchURL(NEXUS_URL)
    end
end

-- Write a client diagnostic with the owning mod ID so authors can identify it in the UE4SS log.
local function log(state, message)
    print("[CaretakerKitClient " .. state.id .. "] " .. message .. "\n")
end

-- Construct an Unreal FKey from its engine name for controller input queries.
local function nativeKey(name)
    return { KeyName = FName(name, EFindName.FNAME_Find) }
end

-- A confirmation started from gameplay belongs to the embedded SDK. Even a standalone
-- shortcut or a command sent by an earlier host must pass through the same guard.
local Confirmation = { key = "action-confirmation", seconds = 10 }
function Client._wire.confirming()
    return Confirmation.active ~= nil or live(read(Confirmation.key))
end

local confirmKeys = {
    en={"Confirm","Cancel"}, de={"Bestätigen","Abbrechen"}, ["es-ES"]={"Confirmar","Cancelar"},
    fi={"Vahvista","Peruuta"}, fr={"Confirmer","Annuler"}, it={"Conferma","Annulla"},
    ja={"確認","キャンセル"}, pl={"Potwierdź","Anuluj"}, ["pt-BR"]={"Confirmar","Cancelar"},
    ru={"Подтвердить","Отмена"}, ["sv-FI"]={"Bekräfta","Avbryt"}, uk={"Підтвердити","Скасувати"},
    ["zh-Hans"]={"确认","取消"},
}
confirmKeys["es-419"] = confirmKeys["es-ES"]

-- Reuse the game's empty HUD widget and the wheel's input blocking pattern.
-- No cursor, focus or pause changes need to be undone on cancellation.
function Confirmation.show(p)
    local pc = p.pc
    local host = Entry.viewportHost(StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary"), pc)
    p.host, p.tree, p.serial = host, host.WidgetTree, 0
    local border = noticeWidget(p, p, "Border")
    Entry.rounded(border.Background, noticeFace, 10, noticeFrame, 2)
    border:SetPadding({Left=24, Right=24, Top=16, Bottom=16})
    local panel = noticeWidget(p, p, "VerticalBox")
    border:SetContent(panel)
    panel.Slot:SetVerticalAlignment(2)
    local function line(text, size, color)
        local node = noticeWidget(p, p, "TextBlock")
        local font = node.Font
        font.Size = size
        node:SetFont(font)
        node:SetJustification(1)
        node:SetAutoWrapText(true)
        node:SetColorAndOpacity(Entry.slateColor(color))
        node:SetText(FText(text))
        panel:AddChild(node):SetPadding({Left=0, Right=0, Top=5, Bottom=5})
        return node
    end
    line(p.title, 18, noticeText)
    if p.question then line(p.question, 16, noticeAccent) end
    local keys = confirmKeys[Entry.resolveLanguage(Entry.gameLanguage())] or confirmKeys.en
    p.legend = "[Enter / A]  " .. keys[1] .. "      [Esc / B]  " .. keys[2] .. "      "
    p.timer = line(p.legend .. Confirmation.seconds, 14, noticeText)
    Entry.attach(p.tree.RootWidget, border, 0, 0, 630, 282, center)
    host:SetVisibility(3)
    if not Entry.valid(host.InputComponent) then
        local class = StaticFindObject("/Script/EnhancedInput.EnhancedInputComponent")
        if not Entry.valid(class) then class = StaticFindObject("/Script/Engine.InputComponent") end
        host.InputComponent = StaticConstructObject(class, pc, FName("CaretakerKitConfirm_" .. p.owner), EObjectFlags.RF_Transient)
        assert(Entry.valid(host.InputComponent))
    end
    host:SetInputActionPriority(2147483647)
    host:SetInputActionBlocking(true)
    host:RegisterInputComponent()
    host:AddToViewport(9802)
    assert(host:IsInViewport())
end

function Confirmation.hide(p)
    if Entry.valid(p.host) then
        pcall(function() p.host:UnregisterInputComponent() end)
        pcall(function() p.host:RemoveFromParent() end)
    end
end

function Confirmation.finish(accepted, reason)
    local p = Confirmation.active
    if not p then return end
    Confirmation.active = nil
    local lease = read(Confirmation.key)
    if lease and lease.owner == p.owner then write(Confirmation.key) end
    if type(IsInGameThread) == "function" and not IsInGameThread() and type(ExecuteInGameThread) == "function" then
        ExecuteInGameThread(function() Confirmation.hide(p) end)
    else
        Confirmation.hide(p)
    end
    if p.state.active then p.done(accepted, reason or "cancelled") end
end

function Confirmation.begin(state, action, source, done)
    local pc = FindFirstOf("VoyagePlayerController")
    if not contextAllows("gameplay", "quickMenu") or not valid(pc.PlayerInput) then
        return nil, "confirmation_unavailable"
    end
    local now, owner = os.time(), token()
    if not owner then return nil, "confirmation_unavailable" end
    local binding = source == "hotkey" and state.bindings[action.id]
    local p = {state=state, action=action, session=state.session, owner=owner, done=done,
        command=(source == "quickMenu" or source == "menu") and tostring(state.lastCommand) or nil,
        title=label(action.title) or action.label, question=buttonLabel(action.confirm),
        pc=pc, pawn=pc.Pawn:GetAddress(), started=now, updated=now,
        binding=binding, chord=binding and binding.effective}
    if not write(Confirmation.key, {owner=owner, time=now}) then return nil, "confirmation_unavailable" end
    Confirmation.active = p
    local ok, err = pcall(Confirmation.show, p)
    if not ok then
        log(state, "confirmation: " .. tostring(err))
        p.done = function() end
        Confirmation.finish(false)
        return nil, "confirmation_unavailable"
    end
    return true, "confirmation_pending"
end

-- Wait for a neutral frame, then a fresh confirm edge and its release. The
-- shortcut, wheel release and controller repeat cannot accept their own prompt.
function Confirmation.sample()
    local p = Confirmation.active
    if not p then return end
    local state, pc, now = p.state, p.pc, os.time()
    local remaining = p.started + Confirmation.seconds - now
    local lease = read(Confirmation.key)
    local player = FindFirstOf("VoyagePlayerController")
    if loading or not state.active or state.collision or state.session ~= p.session
        or state.actions[p.action.id] ~= p.action or now < p.started or remaining <= 0
        or not lease or lease.owner ~= p.owner or not live(lease)
        or not Entry.valid(p.host) or not p.host:IsInViewport() or not valid(pc) or not valid(pc.Pawn)
        or not valid(player) or player:GetAddress() ~= pc:GetAddress()
        or pc.Pawn:GetAddress() ~= p.pawn or not valid(pc.PlayerInput) or pc.bShowMouseCursor
        or not pc:IsLocalController() or StaticFindObject("/Script/Engine.Default__GameplayStatics"):IsGamePaused(pc)
        or (p.binding and (state.bindings[p.action.id] ~= p.binding or p.binding.effective ~= p.chord)) then
        return Confirmation.finish(false)
    end
    if now ~= p.updated then
        if not write(Confirmation.key, {owner=p.owner, time=now}) then return Confirmation.finish(false) end
        p.updated = now
        p.timer:SetText(FText(p.legend .. remaining))
    end
    local function pressed(name)
        local key = nativeKey(name)
        return pc:IsInputKeyDown(key) or pc:WasInputKeyJustPressed(key)
    end
    if pressed("Escape") or pressed("Gamepad_FaceButton_Right") or pressed("Tab") then
        return Confirmation.finish(false)
    end
    if pressed("Enter") or pressed("Gamepad_FaceButton_Bottom") then
        if p.ready then p.accepting = true end
    elseif p.accepting then
        -- The host can cancel a queued command before the next client poll.
        if p.session then
            local host = read("host")
            if not live(host) or host.session ~= p.session then return Confirmation.finish(false) end
        end
        if p.command then
            local command = read("command/" .. state.id)
            if not command or command.seq ~= p.command or command.owner ~= state.owner
                or command.session ~= p.session or command.gen ~= p.action.gen then return Confirmation.finish(false) end
        end
        return Confirmation.finish(true)
    else
        p.ready = true
    end
end

-- Dispatch an action from the given source.
-- Check its registration, input context and canRun(event) before calling run(event).
-- Returns true on success or nil and the reason the action could not run.
local function invoke(state, action, source, session, confirmed, reply)
    if not state.active or loading or not action or state.actions[action.id] ~= action then
        return nil, "stale_action"
    end
    if Client._wire.confirming() then return nil, "confirmation_busy" end
    local ok, allowed = pcall(contextAllows, action.context, source, action.ownsInput)
    if not ok or not allowed then return nil, "input_context_unavailable" end
    local context = { source = source, session = session, actionId = state.id .. "/" .. action.id }
    if action.canRun then
        local checked, available, reason = pcall(action.canRun, context)
        if not checked then log(state, tostring(available)); return nil, "availability_error" end
        if available ~= true then return nil, label(reason) or "action_unavailable" end
    end
    if action.confirm and not confirmed then
        if source == "menu" and state.features[CONFIRM] then return nil, "confirmation_required" end
        local function finish(accepted, reason)
            local ran
            if accepted then ran, reason = invoke(state, action, source, session, true) end
            if reply then reply(ran and "ok" or reason)
            elseif not ran and reason ~= "cancelled" then log(state, action.id .. ": " .. tostring(reason)) end
        end
        local started, queued, reason = pcall(Confirmation.begin, state, action, source, finish)
        if not started then return nil, "confirmation_unavailable" end
        return queued, reason
    end
    local ran, result, reason = pcall(action.run, context)
    if not ran then log(state, tostring(result)); return nil, "handler_error" end
    if result == false then return nil, label(reason) or "action_rejected" end
    return true
end

-- Invoke a queued shortcut with its host session, if any, and log a rejection against the action ID.
local function runHotkey(state, action, session)
    local done, reason = invoke(state, action, "hotkey", session)
    if not done then log(state, "hotkey " .. action.id .. ": " .. tostring(reason)) end
end

-- Queue a shortcut and the current action object so dispatch can detect a later rebind or replacement.
local function enqueuePress(state, id, name)
    if Confirmation.active then return end
    if #state.presses < 16 and state.actions[id] then
        state.presses[#state.presses + 1] = { chord = name, id = id, action = state.actions[id] }
    end
end

-- Install one UE4SS key callback per canonical chord in this client copy. Returns true or nil, reason.
local function installPhysical(name)
    if physical[name] then return true end
    local _, key, modifiers = chord(name)
    if math.type(key) ~= "integer" or not modifiers or type(RegisterKeyBind) ~= "function" then
        return nil, "key_unavailable"
    end
    -- Queue the matching action for each active mod on keypress. The game-thread loop handles invocation.
    local ok = pcall(RegisterKeyBind, key, modifiers, function()
        if loading then return end
        for _, state in pairs(mods) do
            if state.active and not state.collision and #state.presses < 16 then
                for id, binding in pairs(state.bindings) do
                    if binding.effective == name then
                        enqueuePress(state, id, name)
                        break
                    end
                end
            end
        end
    end)
    if not ok then return nil, "key_registration_failed" end
    physical[name] = true
    return true
end

-- Sample rebound keys once per frame.
-- Queue a new press when its modifiers match and a physical binding is absent.
local function sampleChangedKeys()
    if loading then return end
    local pc, currentModifiers
    for _, state in pairs(mods) do
        if state.active and not state.collision then
            for id, binding in pairs(state.bindings) do
                local sample = binding.sample
                -- A later registration may have installed a physical callback for this chord.
                if sample and not physical[binding.effective] then
                    if not pc then
                        pc = FindFirstOf("VoyagePlayerController")
                        if not valid(pc) or not pc:IsLocalController() or not valid(pc.PlayerInput) then return end
                    end
                    local down = pc:IsInputKeyDown(sample.key)
                    local pulse = pc:WasInputKeyJustPressed(sample.key)
                    if sample.down == false and (down or (pulse and not sample.pulse)) then
                        currentModifiers = currentModifiers or {
                            Ctrl = pc:IsInputKeyDown(nativeKey("LeftControl")) or pc:IsInputKeyDown(nativeKey("RightControl")),
                            Shift = pc:IsInputKeyDown(nativeKey("LeftShift")) or pc:IsInputKeyDown(nativeKey("RightShift")),
                            Alt = pc:IsInputKeyDown(nativeKey("LeftAlt")) or pc:IsInputKeyDown(nativeKey("RightAlt")),
                        }
                        local matches = true
                        for name, held in pairs(currentModifiers) do
                            if held ~= (sample.modifiers[name] == true) then matches = false; break end
                        end
                        if matches then enqueuePress(state, id, binding.effective) end
                    end
                    sample.down, sample.pulse = down, pulse
                end
            end
        end
    end
end

-- Build the shared record key for images belonging to one mod page.
local function imageKey(state, pageId)
    return "page-images/" .. state.id .. "/" .. pageId
end

-- Clear a page's published images only while the shared record still matches this owner and image revision.
local function clearPageImages(state, pageId, page)
    if not page.imagePublished then return end
    local key = imageKey(state, pageId)
    local record = read(key)
    if record and record.owner == state.owner and record.revision == tostring(page.imageRevision) then write(key) end
end

-- Remove this mod's published custom icon if its shared record still belongs to this client.
local function clearModIcon(state)
    if not state.icon or not state.icon.published then return end
    local key = "mod-icon/" .. state.id
    local record = read(key)
    if record and record.owner == state.owner then write(key) end
end

-- Build the shared record key for a mod's settings group description.
local function preferenceKey(state, groupId)
    return "preferences/" .. state.id .. "/" .. groupId
end

-- Create the host-backed storage adapter for a profile or world group.
-- Its poll method completes outstanding requests.
local function scopedBackend(state, id, group)
    local suffix = state.id .. "/" .. id
    local requestKey, replyKey, stateKey = "save-request/" .. suffix, "save-reply/" .. suffix, "save-state/" .. suffix
    local pending, document, cachedStamp, cachedValues
    -- Read the host's save-state packet only when it matches this session, owner and group generation.
    local function snapshot()
        if loading or not state.session or not state.features[SCOPED_SETTINGS] then return end
        local packet = read(stateKey)
        if packet and packet.session == state.session and packet.owner == state.owner and packet.gen == group.gen then
            return packet
        end
    end
    -- Send a save edit or replica choice against the current stamp. Returns "pending" or nil, reason.
    local function submit(stamp, bytes, choice, callback)
        if pending then return nil, "settings_busy" end
        local current = snapshot()
        if not current or current.stamp ~= stamp then return nil, "settings_conflict" end
        local seq = token()
        if not seq or not write(requestKey, { session = current.session, owner = current.owner,
            gen = current.gen, stamp = stamp, seq = seq, time = os.time(), data = bytes, choice = choice }) then
            return nil, "transport_error"
        end
        pending = { seq = seq, callback = callback, session = current.session, time = os.time() }
        return "pending"
    end
    return {
        -- Read the scoped snapshot, reusing decoded values at the same stamp.
        -- Return values, stamp and persistence,
        -- or nil and the loading, conflict or failure status.
        read = function()
            local packet = snapshot()
            if not packet then
                return nil, (state.session and not state.features[SCOPED_SETTINGS])
                    and "settings_storage_unavailable" or "settings_loading"
            end
            if packet.status ~= "ready" then return nil, packet.status, packet.persistence end
            if cachedStamp ~= packet.stamp then
                local values, literals
                if packet.data == "" then values, literals = {}, {}
                else values, literals = group.codec.decode(packet.data) end
                if not values then return nil, literals end
                cachedStamp, cachedValues, document = packet.stamp, values, literals
            end
            return cachedValues, packet.stamp, packet.persistence
        end,
        -- Merge changed fields into the current snapshot and submit the encoded group for the host to save.
        apply = function(changes, stamp, callback)
            local literals = {}
            for id, value in pairs(document) do literals[id] = value end
            local bytes = group.codec.encode(changes, literals)
            if #bytes > 8192 then return nil, "settings_save_limit" end
            return submit(stamp, bytes, nil, callback)
        end,
        -- Choose the saved or local replica after a conflict.
        -- Validate the local copy against the schema before requesting it.
        resolve = function(choice, callback)
            local packet = snapshot()
            if not packet or packet.status ~= "settings_replica_conflict" then return nil, "settings_conflict" end
            if choice == "local" then
                local values, reason = group.codec.decode(packet.localData)
                if not values then return nil, reason end
                for id, value in pairs(values) do
                    if group.byId[id] and not storedAllowed(group.byId[id], value) then
                        return nil, "settings_invalid_value"
                    end
                end
            end
            return submit(packet.stamp, nil, choice, callback)
        end,
        -- Poll for the pending request's reply.
        -- Complete its callback on acknowledgement, session loss or timeout.
        poll = function()
            if not pending then return end
            local reply = read(replyKey)
            local status
            if reply and reply.seq == pending.seq and reply.session == pending.session
                and reply.owner == state.owner and reply.gen == group.gen then
                status = reply.status
            elseif loading or pending.session ~= state.session then
                status = "cancelled"
            elseif os.time() - pending.time >= TIMEOUT then
                status = "result_unknown"
            end
            if status then
                local callback = pending.callback
                pending = nil
                if callback then callback(status == "ok", status) end
            end
        end,
    }
end

local function writePart(state, groupId, key, packet)
    if not write(key, packet) then return false end
    state.partKeys = state.partKeys or {}
    local keys = state.partKeys[groupId] or {}
    state.partKeys[groupId], keys[key] = keys, true
    return true
end

local function clearOwned(state, key)
    local record = read(key)
    if state.owner and record and record.owner == state.owner then write(key) end
end

-- A replaced or removed group can leave more choice pages than its successor uses.
local function clearPreferences(state, groupId)
    clearOwned(state, preferenceKey(state,groupId))
    if state.partKeys and state.partKeys[groupId] then
        for key in pairs(state.partKeys[groupId]) do clearOwned(state,key) end
        state.partKeys[groupId] = nil
    end
end

-- Keep the last sampled reference for language previews. Never poll mod code for a draft.
local function actionText(fields, id, action)
    fields["b." .. id] = buttonLabel(action.sampledButton) or buttonLabel(action.buttonLabel)
    fields["h." .. id] = buttonLabel(action.buttonHint)
    if action.confirm and action.confirm ~= true then
        fields["c." .. id] = buttonLabel(action.confirm)
    end
end

-- Advertise this mod's declarations, requested features and lease to the target host session.
-- Write referenced settings and images before publishing the client record that points to them.
local function publish(state, target)
    local fields = { owner = state.owner, time = os.time(), revision = state.revision,
        modVersion = state.version, clientVersion = CLIENT_VERSION, protocols = PROTOCOLS,
        features = keyLoop and Client._wire.features or FEATURES,
        target = target or "", modName = state.name }
    local requested = {}
    for key in pairs(state.requested) do requested[key] = true end
    local icon = state.icon
    if icon then
        requested["ui.1.modIcons"] = true
        fields.iconPreset = icon.preset
        if icon.src then
            if icon.published ~= state.owner then
                if not write("mod-icon/" .. state.id, { owner = state.owner, revision = icon.revision, src = icon.src }) then return end
                icon.published = state.owner
            end
            fields.iconRevision = icon.revision
        end
    end
    local category = state.category
    if category then
        requested["ui.1.modCategories"] = true
        fields.category, fields.categoryLabel = category.id, label(category.title) or category.label
        local nested = category.nested
        if nested then
            fields.subcategory, fields.subcategoryLabel = nested.id, label(nested.title) or nested.label
        end
    end
    for id, action in pairs(state.actions) do
        local binding = state.bindings[id]
        requested["actions.1.register"] = true
        if binding then requested["bindings.1.route"] = true end
        if action.readValue then requested["ui.1.providerValues"] = true end
        if action.buttonLabel or action.readButtonLabel then requested[BUTTON_LABELS] = true end
        if action.buttonHint then requested[BUTTON_HINTS] = true end
        if action.confirm then requested[CONFIRM] = true end
        actionText(fields, id, action)
        if action.quick ~= nil then requested["quickMenu.1.offer"] = true end
        if action.quickStyle and next(action.quickStyle) then requested["quickMenu.1.appearance"] = true end
        fields["a." .. id] = encode({ label = label(action.title) or action.label, tags = action.tags ~= "" and action.tags or nil, context = action.context, gen = action.gen,
            default = binding and binding.default, show = binding and (binding.show and 1 or 0),
            showGame = binding and (binding.showGame and 1 or 0),
            canRoute = binding and 1, quick = action.quick and 1, value = action.value,
            confirm = action.confirm and 1 or nil,
            appearance = action.quickStyle and encode(action.quickStyle) })
    end
    for id, page in pairs(state.pages) do
        requested["ui.1.registerPage"] = true
        if page.imageFields then requested["ui.1.rowImages"] = true end
        if page.imageFields and page.imagePublished ~= state.owner then
            page.imageFields.owner = state.owner
            if not write(imageKey(state, id), page.imageFields) then return end
            page.imagePublished = state.owner
        end
        fields["p." .. id] = encode({ label = label(page.title) or page.label, buttons = table.concat(page.buttons, ","),
            imageRevision = page.imageRevision })
    end
    for id, group in pairs(state.preferences) do
        requested["settings.1.define"] = true
        if group.async then requested[ASYNC_SETTINGS] = true end
        if group.scope then requested[SCOPED_SETTINGS] = true end
        if not group.async or state.session == target and state.features[ASYNC_SETTINGS] then
            local expanded = state.features[FIELD_SETTINGS] == true
            local sliderInput = state.features[SLIDER_INPUT] == true
            if group.rich then requested[FIELD_SETTINGS] = true end
            if group.sliderOptions then requested[SLIDER_INPUT] = true end
            if group.published ~= group.revision or group.owner ~= state.owner or group.expanded ~= expanded
                or group.sliderInput ~= sliderInput then
                local key = preferenceKey(state, id)
                local function emit(field, page, record)
                    record.owner = state.owner
                    return writePart(state, id, key .. "/" .. field .. "/" .. page, record)
                end
                local needsParts = expanded and (group.partsOwner ~= state.owner or group.partsText ~= group.textRevision)
                local packet = Preferences.packet(group, expanded, sliderInput, needsParts and emit)
                if not packet then return end
                packet.owner = state.owner
                if needsParts then group.partsOwner,group.partsText = state.owner,group.textRevision end
                group.expanded, group.sliderInput = expanded, sliderInput
                if not expanded and not encode(packet) then
                    -- The initial advertisement must fit before a modern host can negotiate paging.
                    packet = Preferences.packet(group, false, false, nil, true)
                    if not packet then return end
                    packet.owner = state.owner
                end
                if not write(key, packet) then return end
                group.published, group.owner = group.revision, state.owner
            end
            fields["s." .. id] = group.gen .. "/" .. group.revision
        end
    end
    if next(requested) then
        local keys = {}
        for key in pairs(requested) do keys[#keys + 1] = key end
        table.sort(keys)
        fields.requested = table.concat(keys, ",")
    end
    local fieldKey = "client/" .. state.id
    local published = write(fieldKey, fields)
    if not published and (requested[BUTTON_LABELS] or requested[BUTTON_HINTS] or requested[CONFIRM]) then
        -- Drop optional text under size pressure. The confirmation flag stays on the action.
        for id in pairs(state.actions) do
            fields["b." .. id], fields["h." .. id], fields["c." .. id] = nil, nil, nil
        end
        published = write(fieldKey, fields)
    end
    if not published and (fields.requested or fields.modName) then
        -- Optional names and diagnostics cannot displace registrations near the wire size limit.
        fields.requested, fields.modName = nil, nil
        fields.category, fields.categoryLabel, fields.subcategory, fields.subcategoryLabel = nil, nil, nil, nil
        published = write(fieldKey, fields)
    end
    if published then
        state.published, state.target, state.lastPublish = state.revision, target, fields.time
    end
end

-- Claim this mod ID in the live roster. A competing owner or a full roster prevents host registration.
local function claim(state)
    local roster = read("roster") or {}
    local current = read("client/" .. state.id)
    if roster[state.id] and roster[state.id] ~= state.owner and current and current.owner == roster[state.id]
        and live(current) then
        if not state.collision then log(state, "duplicate_mod_id") end
        state.collision = true
        state.status = "duplicate_mod_id"
        return false
    end
    if not state.owner then state.owner = token() end
    if not state.owner then return false end
    if roster[state.id] ~= state.owner then
        local count = 0
        for id, owner in pairs(roster) do
            local other = read("client/" .. id)
            if other and other.owner == owner and live(other) then count = count + 1 else roster[id] = nil end
        end
        if count >= 48 then state.status = "roster_full"; return false end
        roster[state.id] = state.owner
        if not write("roster", roster) then return false end
        state.published = nil
    end
    state.collision = false
    return true
end

-- Drop host-session features, pending shortcut grants
-- and route ownership when the host changes or the mod disconnects.
local function clearHost(state)
    state.session, state.features, state.inflight = nil, {}, nil
    state.sent, state.lastCommand = {}, 0
    for _, binding in pairs(state.bindings) do binding.hosted = false end
end

-- Accept a welcome matching the client's revision and owner,
-- then adopt the negotiated features and usable shortcut routes.
local function handleReply(state, hello, reply)
    if not hello or not reply or reply.session ~= hello.session or reply.owner ~= state.owner
        or reply.revision ~= tostring(state.revision) then return end
    local features = words(reply.features)
    if reply.status ~= "ok" or not words(PROTOCOLS)[reply.protocol] or not words(hello.protocols)[reply.protocol]
        or not version(hello.hostVersion) or reply.hostVersion ~= hello.hostVersion then
        state.status = reply.status == "no_common_protocol" and reply.status or "invalid_welcome"
        return
    end
    local first = state.session == nil
    for _, feature in ipairs({ ASYNC_SETTINGS, FIELD_SETTINGS, SLIDER_INPUT }) do
        if state.features[feature] ~= features[feature] then state.revision = state.revision + 1; break end
    end
    state.session, state.features, state.status = hello.session, features, "connected"
    for id, binding in pairs(state.bindings) do
        local route = features["bindings.1.route"] and decode(reply["r." .. id])
        if route and route.gen == state.actions[id].gen and (route.status == "ok" or route.status == "conflict")
            and (route.chord == "" or route.chord == chord(route.chord)) then
            local available = route.chord == "" or physical[route.chord]
            if binding.effective ~= route.chord then binding.sample = nil end
            if not available and keyLoop and features[CONTROLLER_KEYS] then
                local name, modifiers = controllerChord(route.chord)
                if name then
                    binding.sample = binding.sample or { key = nativeKey(name), modifiers = modifiers }
                    available = true
                end
            end
            if available then
                binding.effective, binding.hosted, binding.status = route.chord, true, route.status
            else
                binding.status = "key_unavailable"
            end
        end
    end
    if first then log(state, "connected to " .. hello.hostVersion .. " via protocol " .. reply.protocol) end
end

-- Report a host command result only while its session, owner and sequence still match.
-- Publish changed state first.
local function commandResult(state, command, seq, status)
    if state.session ~= command.session or state.owner ~= command.owner or state.lastCommand ~= seq then return end
    if state.published ~= state.revision then publish(state, state.session) end
    write("result/" .. state.id, { session = state.session, owner = state.owner, seq = seq, status = status })
end

-- Consume a fresh host command for this mod on the game thread.
-- Dispatch the action or settings request and reply with its status.
local function previewLanguage(state, group, command)
    local loc = state.locale
    if not state.features[FIELD_SETTINGS] or not loc or group ~= loc.bound
        or not group or not valueAllowed(group.byId[loc.field], command.preview) then
        return nil, "settings_unavailable"
    end
    local stamp = command.session .. "/" .. command.seq
    local function emit(groupId, key, packet)
        packet.owner, packet.preview = state.owner, stamp
        return writePart(state, groupId, key, packet)
    end
    loc.previewCode = loc:resolveCode(command.preview)
    local ok, published = pcall(function()
        for id, current in pairs(state.preferences) do
            local key = "preview/" .. state.id .. "/" .. id
            local packet = Preferences.packet(current, true, state.features[SLIDER_INPUT] == true, function(field, page, part)
                return emit(id, key .. "/" .. field .. "/" .. page, part)
            end)
            if not packet or not emit(id, key, packet) then return false end
        end
        local actions = {}
        for id, action in pairs(state.actions) do
            actions["a." .. id] = label(action.title) or action.label
            actionText(actions, id, action)
        end
        return emit(loc.group, "preview-actions/" .. state.id, actions)
    end)
    loc.previewCode = nil
    if ok and published then return true end
    return nil, "settings_unavailable"
end

local function handleCommand(state)
    local command = read("command/" .. state.id)
    local seq = command and math.tointeger(command.seq)
    if not seq or seq <= state.lastCommand or command.session ~= state.session or command.owner ~= state.owner then
        return
    end
    state.lastCommand = seq
    local action = state.actions[command.action or ""]
    local done, reason
    local source = command.source
    if live(command) and os.time() - tonumber(command.time) < TIMEOUT then
        if command.group and state.features["settings.1.define"] then
            local group = state.preferences[command.group]
            local revision, changes = math.tointeger(command.revision), decode(command.changes)
            if command.refresh == "pause" and state.features[PAUSE_SETTINGS] and group and group.gen == command.gen then
                if group.applying or group.status == "ready" or group.revision ~= revision then
                    reason = "settings_conflict"
                else
                    group.pollingPaused = true
                    Preferences.refresh(group)
                    done = true
                end
            elseif command.refresh == "1" and group and group.gen == command.gen then
                group.pollingPaused = false
                done, reason = Preferences.refresh(group)
            elseif command.preview and group and group.gen == command.gen and revision == group.revision then
                done, reason = previewLanguage(state, group, command)
            elseif group and group.gen == command.gen and revision and command.choice and group.scope
                and (command.choice == "save" or command.choice == "local") and revision == group.revision then
                -- Refresh the resolved group and send the deferred
                -- replica-choice result to the originating command.
                done, reason = group.backend.resolve(command.choice, function(saved, failure)
                    Preferences.refresh(group)
                    commandResult(state, command, seq, saved and "ok" or failure)
                end)
            elseif group and group.gen == command.gen and revision and changes and not command.choice
                and (not group.async or state.features[ASYNC_SETTINGS]) then
                for id, value in pairs(changes) do
                    local field = group.byId[id]
                    local decoded
                    if field then decoded = Preferences.decodeValue(field, value) end
                    if decoded == nil then reason = "settings_invalid_value"; break end
                    changes[id] = decoded
                end
                if not reason then
                    -- Report the deferred settings write to the host.
                    -- A group replaced while the write was pending is reported as unavailable.
                    done, reason = Preferences.apply(group, changes, revision, function(saved, failure)
                        if state.preferences[command.group] ~= group then saved, failure = nil, "settings_unavailable" end
                        commandResult(state, command, seq, saved and "ok" or failure)
                    end)
                end
            else
                reason = "settings_unavailable"
            end
        elseif action and action.gen == command.gen and (source == "menu" or source == "quickMenu") then
            local confirmed = source == "menu" and state.features[CONFIRM]
                and command.confirmed == state.owner .. "." .. action.gen
            done, reason = invoke(state, action, source, state.session, confirmed, function(status)
                commandResult(state, command, seq, status)
            end)
        end
    end
    local status = done == "pending" and "settings_pending" or (done and "ok" or reason or "stale_action")
    if done and reason == "confirmation_pending" then status = reason end
    commandResult(state, command, seq, status)
end

-- Resolve a pending shortcut grant, then dispatch the next valid press locally or request the host's grant.
local function dispatchPresses(state)
    local job = state.inflight
    if (job or #state.presses > 0) and Client._wire.confirming() then
        state.presses, state.inflight = {}, nil
        return
    end
    if job then
        local reply = read("grant/" .. state.id)
        if reply and reply.session == state.session and reply.owner == state.owner and reply.seq == tostring(job.seq) then
            state.inflight = nil
            local binding = state.bindings[job.action.id]
            if reply.status == "ok" and not loading and binding and binding.hosted and binding.effective == job.chord then
                runHotkey(state, job.action, state.session)
            end
        elseif os.time() - job.time >= TIMEOUT then
            state.inflight = nil
            log(state, "hotkey acknowledgement timed out")
        end
    end
    if state.inflight or loading then return end
    local press = table.remove(state.presses, 1)
    if not press then return end
    local binding = state.bindings[press.id]
    if not binding or binding.effective ~= press.chord or state.actions[press.id] ~= press.action then return end
    if not binding.hosted then runHotkey(state, press.action); return end
    state.seq = state.seq + 1
    local now = os.time()
    if write("press/" .. state.id, { session = state.session, owner = state.owner, seq = state.seq,
        action = press.id, gen = press.action.gen, chord = press.chord, time = now }) then
        state.inflight = { seq = state.seq, action = press.action, chord = press.chord, time = now }
    end
end

-- Advance one mod's session on each game-thread tick,
-- refreshing settings, registrations and leases before dispatching input.
local function poll(state)
    if state.locale and state.localeTick ~= os.time() then
        state.localeTick = os.time()
        state.locale:refresh()
    end
    local hello = read("host")
    if not live(hello) or not math.tointeger(hello.session) then hello = nil end
    local target = hello and hello.session
    if state.observed ~= target then
        clearHost(state)
        state.observed, state.since = target, os.time()
    end
    state.status = state.session and "connected" or (target and "negotiating" or "host_unavailable")
    for _, group in pairs(state.preferences) do
        if group.scope then
            group.backend.poll()
            if not group.pollingPaused then Preferences.refresh(group) end
        end
    end
    if claim(state) then
        if state.sampled ~= os.time() then
            state.sampled = os.time()
            for _, action in pairs(state.actions) do
                if action.readButtonLabel then
                    local ok, ref = pcall(action.readButtonLabel)
                    local text = ok and buttonLabel(ref) or nil
                    action.sampledButton = text and ref or nil
                    if action.lastCaption ~= text then
                        action.lastCaption = text
                        state.revision = state.revision + 1
                    end
                end
                if action.readValue then
                    local ok, value = pcall(action.readValue)
                    local current = ok and label(value) or nil
                    if action.value ~= current then
                        action.value = current
                        state.revision = state.revision + 1
                    end
                end
            end
            for _, group in pairs(state.preferences) do
                if group.external and not group.pollingPaused then Preferences.refresh(group) end
            end
        end
        if state.published ~= state.revision or state.target ~= target or state.lastPublish ~= os.time() then
            publish(state, target)
        end
        if target then
            handleReply(state, hello, read("welcome/" .. state.id))
            if state.status == "negotiating" and os.time() - state.since >= TIMEOUT then
                state.status = "handshake_timeout"
            end
        end
        if state.session then
            for _, subscription in ipairs(state.subscriptions) do
                if not state.sent[subscription] and state.features[subscription.feature] then
                    state.sent[subscription] = true
                    local ok, err = pcall(subscription.handler, state.api[subscription.namespace])
                    if not ok then log(state, tostring(err)) end
                end
            end
            handleCommand(state)
        end
        dispatchPresses(state)
    elseif not state.collision then
        -- A loader without shared variables still gets the local key path.
        dispatchPresses(state)
    end
end

function Confirmation.pump()
    if not Confirmation.active then return end
    local ok = pcall(Confirmation.sample)
    if not ok then Confirmation.finish(false, "confirmation_unavailable") end
end

-- Start one game-thread poller for this client copy.
-- Also register frame sampling and map-load hooks when UE4SS provides them.
local function startLoop()
    if loop then return true end
    if type(LoopInGameThreadWithDelay) ~= "function" then return nil, "game_thread_unavailable" end
    -- Poll each connected mod independently, log new failures and update this copy's install notice.
    local ok, handle = pcall(LoopInGameThreadWithDelay, POLL_MS, function()
        if not keyLoop then Confirmation.pump() end
        for _, state in pairs(mods) do
            local ran, err = pcall(poll, state)
            if not ran and state.lastError ~= tostring(err) then
                state.lastError = tostring(err)
                log(state, state.lastError)
            end
        end
        local ran, err = pcall(pumpNotice)
        if not ran then reportNoticeError(err) end
    end)
    if not ok or not handle then return nil, "game_thread_unavailable" end
    loop = handle
    if type(LoopInGameThreadAfterFrames) == "function" then
        -- Sample controller shortcuts each frame and log a sampling error when its text changes.
        local scheduled, frames = pcall(LoopInGameThreadAfterFrames, 1, function()
            if Confirmation.active then
                Confirmation.pump()
                return
            end
            local ran, err = pcall(sampleChangedKeys)
            if not ran then
                for _, state in pairs(mods) do
                    if state.keyError ~= tostring(err) then
                        state.keyError = tostring(err)
                        log(state, "controller shortcut: " .. state.keyError)
                    end
                end
            end
        end)
        if scheduled then keyLoop = frames end
    end
    if type(RegisterLoadMapPreHook) == "function" and type(RegisterLoadMapPostHook) == "function" then
        -- Suspend input before a map load, discard queued presses,
        -- remove the notice and refresh scoped groups during the transition.
        RegisterLoadMapPreHook(function()
            loading = true
            Confirmation.finish(false)
            local stopped, err = pcall(stopNotice)
            if not stopped then reportNoticeError(err) end
            for _, state in pairs(mods) do
                state.presses, state.inflight = {}, nil
                for _, group in pairs(state.preferences) do
                    if group.scope then
                        group.backend.poll()
                        if not group.pollingPaused then Preferences.refresh(group) end
                    end
                end
            end
        end)
        -- Resume input and scoped snapshot processing after the map has loaded.
        RegisterLoadMapPostHook(function() loading = false end)
    end
    return true
end

-- Resolve a local action ID or the current registration handle. A missing or replaced handle yields nil.
local function actionId(state, ref)
    if type(ref) == "string" then return state.actions[ref] and ref end
    if type(ref) == "table" then
        local action = state.actions[ref.id]
        if action and action.handle == ref then return ref.id end
    end
end

-- Increment the mod's description revision so the next poll republishes it to the host.
local function changed(state)
    state.revision = state.revision + 1
end

-- Create the public handle for a registered item.
-- Pass optional cleanup to run when that handle unregisters the item.
local function registration(state, collection, id, item, remove)
    local handle = { id = id }
    item.handle = handle
    -- Call registration:unregister() to remove this item and its owned resources.
    -- A replaced handle returns nil, "stale_registration".
    function handle:unregister()
        if not state.active or collection[id] ~= item then return nil, "stale_registration" end
        collection[id] = nil
        if remove then remove() end
        changed(state)
        return true
    end
    -- Call registration:invalidate() to request republication of this item's description.
    -- Returns true while the handle is current.
    function handle:invalidate()
        if not state.active or collection[id] ~= item then return nil, "stale_registration" end
        changed(state)
        return true
    end
    changed(state)
    return handle
end

-- Call client.connect({ modId = "author.mod", modVersion = "1.0.0", modName = "My Mod" }) from main.lua.
-- Use a stable unique ID and your mod's own version. modName is the optional public name for the mod list and diagnostics.
-- Returns the mod handle or nil, reason. Repeating the same ID and version in this copy reuses its handle.
function Client.connect(options)
    if type(options) ~= "table" or not identifier(options.modId) or not version(options.modVersion) then
        return nil, "invalid_consumer"
    end
    local id = options.modId
    if mods[id] then
        if mods[id].version == options.modVersion then return mods[id].api end
        return nil, "duplicate_mod_id"
    end
    local mod = { actions = {}, bindings = {}, ui = {}, quickMenu = {}, settings = {}, i18n = {} }
    local state = { id = id, version = options.modVersion, name = label(options.modName), active = true,
        api = mod, revision = 0, seq = 0,
        status = "starting", actions = {}, bindings = {}, pages = {}, presses = {}, features = {},
        subscriptions = {}, requested = {}, requestCount = 0, sent = {}, lastCommand = 0, preferences = {} }
    mods[id] = state
    local ready, reason = startLoop()
    if not ready then state.status = reason end

    -- Catalogs belong to this mod. Keys remain live when the game or bound preference changes.
    function mod.i18n.define(config)
        if type(config) ~= "table" or type(config.catalogs) ~= "table" or not config.catalogs[config.sourceLocale]
            or state.locale then return nil, "invalid_locale_catalog" end
        local loc = { code = config.sourceLocale, source = config.sourceLocale, options = {} }
        local choices, canonical = {}, {}
        for code, catalog in pairs(config.catalogs) do
            if not identifier(code) or code:lower() == "auto" or canonical[code:lower()]
                or type(catalog) ~= "table" and type(catalog) ~= "function" then return nil, "invalid_locale_catalog" end
            canonical[code:lower()] = code
            choices[#choices+1] = code
        end
        table.sort(choices)
        function loc:text(key, fallback)
            for _, code in ipairs({ self.previewCode or self.code, canonical.en or self.source, self.source }) do
                local catalog = config.catalogs[code]
                local value
                if type(catalog) == "table" then value = catalog[key]
                elseif catalog then
                    local ok, translated = pcall(catalog, key)
                    if ok then value = translated end
                end
                if type(value) == "string" and value ~= "" then return value end
            end
            return fallback or key
        end
        function loc:key(key, fallback)
            return {resolve = function() return self:text(key, fallback) end, fallback = fallback or key}
        end
        function loc:resolveCode(preference)
            local code = config.picker ~= false and canonical[tostring(preference):lower()]
            if not code then
                local ok, gameTag = pcall(config.gameLanguage or Entry.gameLanguage)
                local tag = ok and type(gameTag) == "string" and gameTag:lower():gsub("_","-") or ""
                while tag ~= "" and not code do
                    code = canonical[tag] or config.aliases and config.aliases[tag]
                    if not config.catalogs[code] then code = nil end
                    tag = tag:match("^(.*)%-[^-]+$") or ""
                end
            end
            return code or canonical.en or self.source
        end
        function loc:refresh()
            local preference = self.bound and self.bound.values[self.field] or "auto"
            local code = self:resolveCode(preference)
            if self.code ~= code then
                self.code = code
                for _, group in pairs(state.preferences) do
                    group.published = nil
                    group.textRevision = (group.textRevision or 0)+1
                end
                changed(state)
            end
        end
        local picker = type(config.picker) == "table" and config.picker or {}
        if config.picker ~= false and #choices > 1 then
            local bind = picker.bind or "localization.language"
            if type(bind) ~= "string" then return nil, "invalid_language_binding" end
            loc.group, loc.field = bind:match("^([%w_%-]+)%.([%w_%-]+)$")
            if not loc.group or not identifier(loc.group) or not identifier(loc.field) then return nil, "invalid_language_binding" end
            loc.options[1] = {id="auto", label=picker.autoLabel or loc:key(picker.autoKey or "language.auto","Game language")}
            for _, code in ipairs(choices) do
                loc.options[#loc.options+1] = {id=code,label=config.names and config.names[code] or code}
            end
        end
        function loc:decorate(spec)
            if type(spec) ~= "table" or type(spec.fields) ~= "table" then return spec end
            local copy, fields, found = {}, {}, false
            for k,v in pairs(spec) do copy[k]=v end
            for _, field in ipairs(spec.fields) do
                if field.id == self.field then
                    local bound = {}
                    for k,v in pairs(field) do bound[k]=v end
                    bound.type, bound.valueType, bound.domain = nil, "string", {kind="choices", values=self.options}
                    bound.ui, bound.default = {widget=picker.widget or "select"}, "auto"
                    field, found = bound, true
                end
                fields[#fields+1] = field
            end
            if not found then fields[#fields+1] = {id=self.field, label=picker.label or self:key("language","Language"),
                valueType="string", domain={kind="choices",values=self.options}, ui={widget=picker.widget or "select"}, default="auto"} end
            copy.fields = fields
            return copy
        end
        state.locale = loc
        loc:refresh()
        if loc.group and not picker.bind then
            local handle, err = mod.settings.define(loc.group,{label=picker.label or loc:key("language","Language"), fields={}})
            if not handle then state.locale=nil; return nil,err end
        end
        return loc
    end

    -- Declare a group with mod.settings.define(id, spec).
    -- Give the group a label and fields, each with an id, label, type and default.
    -- Choose storage for session, custom or save-backed data. The default is a local JSON file.
    -- Returns a settings handle or nil, reason.
    function mod.settings.define(id, spec)
        if not state.active then return nil, "disconnected" end
        if state.locale and state.locale.group == id then spec = state.locale:decorate(spec) end
        local group, errorCode = Preferences.define(state.id, id, spec)
        if not group then return nil, errorCode end
        local count = 0
        for _ in pairs(state.preferences) do count = count + 1 end
        if count >= MAX_PREFERENCE_GROUPS and not state.preferences[id] then return nil, "settings_group_limit" end
        for _, field in ipairs(group.fields) do
            if field.widget or field.spec.description or field.spec.domain or field.tags ~= "" or field.options and #field.options > 12 then group.rich = true end
            if field.stops or field.editable then group.sliderOptions = true end
        end
        local model = Preferences.packet(group, true, true)
        local sample = model and encode(model)
        if not sample or #sample > MAX_RECORD - MAX_PREFERENCE_FIELDS * 230 then return nil, "settings_schema_too_large" end
        nextGeneration = nextGeneration + 1
        group.gen = tostring(nextGeneration)
        -- Mark this mod for republication when a refresh changes the group's revision.
        group.changed = function() changed(state) end
        if state.preferences[id] then clearPreferences(state, id) end
        state.preferences[id] = group
        -- Clear the group's shared settings record when its current handle unregisters it.
        local handle = registration(state, state.preferences, id, group, function() clearPreferences(state, id) end)
        if group.scope then group.backend = scopedBackend(state, id, group) end
        -- Check that this handle still owns its group before reading or changing settings.
        local function active() return state.active and state.preferences[id] == group end
        -- Read a field as value, status.
        -- A field without a cached value returns its declared default.
        -- Apply it to gameplay on "ready".
        function handle:get(fieldId)
            if not active() then return nil, "stale_registration" end
            local field = group.byId[fieldId]
            if not field then return nil, "unknown_settings_field" end
            local value = group.values[fieldId]
            if value == nil then value = field.default end
            return publicValue(field, value), group.status
        end
        -- Call prefs:reload() after editing backing storage to refresh values and notify listeners.
        -- Returns readiness and status.
        function handle:reload()
            if not active() then return nil, "stale_registration" end
            return Preferences.refresh(group)
        end
        -- Check before fetching data on a mod-owned timer outside storage.read().
        function handle:isPollingPaused()
            return active() and group.pollingPaused == true
        end
        -- Apply a table of changes keyed by field ID.
        -- Pass a group revision to reject stale edits, or nil to use the current values.
        -- Returns true on success, nil and a reason on failure, or "pending".
        -- For deferred writes, call prefs:apply(changes, nil, callback) to receive the result.
        function handle:apply(changes, revision, callback)
            if not active() then return nil, "stale_registration" end
            return Preferences.apply(group, changes, revision, callback)
        end
        -- Set one field by ID through the same validation and write path as apply.
        -- Use apply with a callback to track deferred writes.
        function handle:set(fieldId, value)
            if not active() then return nil, "stale_registration" end
            if not group.byId[fieldId] or value == nil then return nil, "settings_invalid_value" end
            return self:apply({ [fieldId] = value })
        end
        -- Read the persistence status and scope of a save-backed group.
        -- A world edit awaiting a native save can return "staged", "world".
        function handle:persistence()
            if not active() then return nil, "stale_registration" end
            return group.persistence, group.scope
        end
        -- For a mirrored group in replica conflict, pass "save"
        -- or "local" to choose the authoritative copy.
        -- A submitted choice returns "pending".
        -- The optional callback receives (success, status) on completion.
        function handle:resolve(choice, callback)
            if not active() then return nil, "stale_registration" end
            if group.storage ~= "mirrored" or (choice ~= "save" and choice ~= "local") then
                return nil, "invalid_settings_resolution"
            end
            return group.backend.resolve(choice, callback)
        end
        -- Subscribe with prefs:onChanged(function(group) ... end)
        -- for subsequent value, revision or status changes.
        -- Read the initial value with prefs:get after subscribing.
        function handle:onChanged(callback)
            if not active() then return nil, "stale_registration" end
            if type(callback) ~= "function" then return nil, "invalid_callback" end
            group.callbacks[#group.callbacks + 1] = callback
            return true
        end
        if state.locale and state.locale.group == id then
            group.languageField = state.locale.field
            state.locale.bound = group
            handle:onChanged(function() state.locale:refresh() end)
        end
        Preferences.refresh(group)
        return handle
    end

    -- Register or replace an action by stable local ID.
    -- Supply a label and run(event).
    -- Optional fields are context, canRun, readValue, buttonLabel, readButtonLabel, buttonHint,
    -- confirm, ownsInput and tags. Text accepts a string or L:key. confirm also accepts a boolean.
    -- A valid readValue() wins over readButtonLabel(), then buttonLabel, then localized Open.
    -- buttonHint replaces the automatic value hint. Confirmation covers all invocation routes.
    -- Read event.source, event.actionId and, for a host-routed action, event.session in the handler.
    -- Use the returned handle in bindings, pages and wheel offers. Invalid declarations return nil, reason.
    function mod.actions.register(actionIdValue, spec)
        if not state.active or not identifier(actionIdValue) or type(spec) ~= "table" or not label(spec.label)
            or type(spec.run) ~= "function" or (spec.canRun ~= nil and type(spec.canRun) ~= "function")
            or (spec.readValue ~= nil and type(spec.readValue) ~= "function")
            or (spec.buttonLabel ~= nil and not buttonLabel(spec.buttonLabel))
            or (spec.readButtonLabel ~= nil and type(spec.readButtonLabel) ~= "function")
            or (spec.buttonHint ~= nil and not buttonLabel(spec.buttonHint))
            or (spec.confirm ~= nil and type(spec.confirm) ~= "boolean" and not buttonLabel(spec.confirm))
            or (spec.ownsInput ~= nil and type(spec.ownsInput) ~= "function")
            or (spec.context and spec.context ~= "any" and spec.context ~= "gameplay") then
            return nil, "invalid_action"
        end
        local count = 0
        for _ in pairs(state.actions) do count = count + 1 end
        if count >= MAX_ACTIONS and not state.actions[actionIdValue] then return nil, "action_limit" end
        nextGeneration = nextGeneration + 1
        if not tagsText(spec.tags) then return nil, "invalid_action" end
        local item = { id = actionIdValue, tags = tagsText(spec.tags), gen = tostring(nextGeneration), label = label(spec.label), title = spec.label,
            context = spec.context or "gameplay", run = spec.run, canRun = spec.canRun,
            readValue = spec.readValue, buttonLabel = spec.buttonLabel, readButtonLabel = spec.readButtonLabel,
            buttonHint = spec.buttonHint, confirm = spec.confirm, ownsInput = spec.ownsInput }
        state.actions[actionIdValue] = item
        -- Discard the matching shortcut when this action's current handle unregisters it.
        return registration(state, state.actions, actionIdValue, item, function() state.bindings[actionIdValue] = nil end)
    end

    -- Call mod.actions.invoke(idOrHandle) on the game thread to run the action locally.
    -- Returns true or nil, reason. A guarded action returns true, "confirmation_pending"
    -- when its prompt opens. Its handler runs only after acceptance and a new context check.
    function mod.actions.invoke(ref)
        return invoke(state, state.actions[actionId(state, ref) or ""], "local")
    end

    -- Bind a default shortcut to an action ID or handle.
    -- For example, call mod.bindings.register(action, { default = "Ctrl+F10" }).
    -- Set showIn.framework and showIn.game for visibility in the two editors.
    -- Returns a binding handle or nil, reason.
    function mod.bindings.register(ref, spec)
        local action = actionId(state, ref)
        if not state.active or not action or type(spec) ~= "table" or type(spec.showIn or {}) ~= "table"
            or not chord(spec.default) then return nil, "invalid_binding" end
        if not ready then return nil, reason end
        local name = chord(spec.default)
        for other, existing in pairs(state.bindings) do
            if other ~= action and (existing.effective == name or existing.default == name) then
                return nil, "binding_conflict"
            end
        end
        local installed, err = installPhysical(name)
        if not installed then return nil, err end
        local old = state.bindings[action]
        local effective = old and old.effective or name
        if old and not old.hosted and old.effective == old.default then effective = name end
        local visibility = spec.showIn or {}
        local show = visibility.framework ~= false
        local showGame = visibility.game
        if showGame == nil then showGame = show end
        local binding = { default = name, effective = effective, hosted = old and old.hosted or false,
            show = show, showGame = showGame, sample = old and old.sample }
        state.bindings[action] = binding
        return registration(state, state.bindings, action, binding)
    end

    -- Query the shortcut for an action ID or handle.
    -- Read assigned, chord, default, route and status from the result, or handle nil, reason.
    function mod.bindings.get(ref)
        local idValue = actionId(state, ref)
        local binding = idValue and state.bindings[idValue]
        if not binding then return nil, "binding_missing" end
        return { chord = binding.effective ~= "" and binding.effective or nil, default = binding.default,
            assigned = binding.effective ~= "", route = binding.hosted and "host" or "local", status = binding.status }
    end

    -- Offer a registered action to the host's quick wheel.
    -- Optional text, icon, foreground, background and direction style the slot.
    -- Set defaultPinned = false for a catalog-only initial offer. Returns true or nil, reason.
    function mod.quickMenu.offer(ref, options)
        local action = state.actions[actionId(state, ref) or ""]
        if options == nil then options = {} end
        if not state.active or not action or type(options) ~= "table"
            or (options.defaultPinned ~= nil and type(options.defaultPinned) ~= "boolean") then return nil, "invalid_offer" end
        local appearance = quickStyle(options)
        if not appearance then return nil, "invalid_offer_style" end
        action.quickStyle = appearance
        action.quick = options.defaultPinned ~= false
        changed(state)
        return true
    end

    -- Use mod.ui.image(path, alt) to prepare the image value for an individual button row in registerPage.
    mod.ui.image = loadRowImage

    -- Publish a page with a label and ordered buttons.
    -- Use action IDs, action handles, or rows like { action = handle, image = picture }.
    -- Returns a page handle or nil, reason. Reusing pageId replaces its previous registration.
    function mod.ui.registerPage(pageId, spec)
        if not state.active or not identifier(pageId) or type(spec) ~= "table" or not label(spec.label)
            or type(spec.buttons) ~= "table" or #spec.buttons > MAX_ACTIONS then return nil, "invalid_page" end
        local count = 0
        for _ in pairs(state.pages) do count = count + 1 end
        if count >= 4 and not state.pages[pageId] then return nil, "page_limit" end
        local ids, imageFields = {}, {}
        for _, ref in ipairs(spec.buttons) do
            local row = type(ref) == "table" and ref.action ~= nil and ref or nil
            local action = actionId(state, row and row.action or ref)
            if not action then return nil, "unknown_action" end
            ids[#ids + 1] = action
            if row and row.image ~= nil then
                local image = rowImage(row.image)
                if not image then return nil, "invalid_row_image" end
                imageFields["a." .. action] = encode(image)
            end
        end
        local page = { label = label(spec.label), title = spec.label, buttons = ids }
        if next(imageFields) then
            page.imageRevision = state.revision + 1
            imageFields.revision = page.imageRevision
            imageFields.owner = string.rep("0", 32) -- Reserve space before the consumer has claimed a token.
            if not encode(imageFields) then return nil, "page_images_too_large" end
            page.imageFields = imageFields
        end
        local previous = state.pages[pageId]
        if previous then clearPageImages(state, pageId, previous) end
        state.pages[pageId] = page
        -- Remove this page's published images when its current registration is removed.
        return registration(state, state.pages, pageId, page, function() clearPageImages(state, pageId, page) end)
    end

    -- Set the mod-list icon using a catalog ID or { file = "UI/icon.svg" } relative to the mod root.
    -- Pass nil to clear it.
    -- Custom SVG, PNG, JPEG and WebP files may use up to 8 KiB. Returns true or nil, reason.
    function mod.ui.setIcon(spec)
        if not state.active then return nil, "disconnected" end
        local icon
        if presetIcon(spec) then
            icon = { preset = spec }
        elseif type(spec) == "table" then
            local src, reason = loadImage(spec.file, MAX_MOD_ICON_BYTES, true)
            if not src then return nil, reason end
            if not modIconSource(src) then return nil, "invalid_mod_icon" end
            icon = { src = src, revision = state.revision + 1 }
        elseif spec ~= nil then
            return nil, "invalid_mod_icon"
        end
        clearModIcon(state)
        state.icon = icon
        changed(state)
        return true
    end

    -- Suggest where the mod appears in the Mod Settings list, e.g. mod.ui.setCategory("power").
    -- Pass a built-in category ID or your own { id = "my-mods", label = "My Mods" }.
    -- An optional second { id = ..., label = ... } places the mod in a nested category.
    -- Pass nil to clear it. The player can move the mod. Returns true or nil, reason.
    function mod.ui.setCategory(category, nested)
        if not state.active then return nil, "disconnected" end
        local chosen
        if category ~= nil then
            chosen = categoryLevel(category, true)
            if not chosen then return nil, "invalid_category" end
        end
        if nested ~= nil then
            nested = chosen and categoryLevel(nested)
            if not nested then return nil, "invalid_category" end
            chosen.nested = nested
        end
        state.category = chosen
        changed(state)
        return true
    end

    -- Build the canonical capability key from a valid namespace,
    -- positive integer major version and feature name.
    local function capability(namespace, major, name)
        if identifier(namespace) and math.type(major) == "integer" and major > 0 and identifier(name) then
            return namespace .. "." .. major .. "." .. name
        end
    end

    -- Query the current session, e.g. mod:supports("ui", 1, "registerPage").
    -- Returns true when available, otherwise false, reason.
    function mod:supports(namespace, major, name)
        local key = capability(namespace, major, name)
        if not key then return false, "invalid_capability" end
        if not words(keyLoop and Client._wire.features or FEATURES)[key] then return false, "client_unsupported" end
        if not state.session then return false, state.status end
        if not state.features[key] then return false, "host_unsupported" end
        return true
    end

    -- Subscribe to a feature with mod:whenAvailable(namespace, major, name, handler).
    -- The game thread calls handler(namespaceTable)
    -- once per negotiated session that supports it. Returns true on subscription or nil, reason.
    function mod:whenAvailable(namespace, major, name, handler)
        local key = capability(namespace, major, name)
        if not key or type(handler) ~= "function" then return nil, "invalid_subscription" end
        if state.active and #key <= 64 and not state.requested[key] and state.requestCount < 24 then
            state.requested[key], state.requestCount = true, state.requestCount + 1
            changed(state)
        end
        if not words(keyLoop and Client._wire.features or FEATURES)[key] then return nil, "client_unsupported" end
        local subscription = { feature = key, namespace = namespace, handler = handler }
        state.subscriptions[#state.subscriptions + 1] = subscription
        return true
    end

    -- Read mod:status().status for connection diagnostics.
    -- The returned table also includes clientVersion and the session ID if connected.
    function mod:status()
        return { status = state.status, session = state.session, clientVersion = CLIENT_VERSION }
    end

    -- Call mod:disconnect() from your unload handler to release this mod's session and published resources.
    -- Repeated calls are harmless.
    function mod:disconnect()
        if not state.active then return end
        state.active, state.status = false, "disconnected"
        if Confirmation.active and Confirmation.active.state == state then Confirmation.finish(false) end
        clearHost(state)
        mods[id] = nil
        if not next(mods) then
            missingSince = nil
            if type(IsInGameThread) == "function" and IsInGameThread() then
                local stopped, err = pcall(stopNotice)
                if not stopped then reportNoticeError(err) end
            elseif notice then
                -- OnUnload can run outside the game thread. Let the next owner remove the marker.
                local owner = read(Entry.noticeOwnerKey)
                if owner and owner.owner == notice.owner then
                    write(Entry.noticeOwnerKey, { owner = notice.owner })
                end
            end
        end
        if state.owner then
            clearModIcon(state)
            for groupId in pairs(state.preferences) do clearPreferences(state, groupId) end
            for pageId, page in pairs(state.pages) do clearPageImages(state, pageId, page) end
            local published = read("client/" .. id)
            if published and published.owner == state.owner then write("client/" .. id) end
        end
    end

    return mod
end

--[[
MIT License
Copyright (c) 2026 CaretakerKit contributors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
]]
return Client
