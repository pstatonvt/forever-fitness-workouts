-- Every file of the addon shares one private table (names defined at the top
-- of any file are visible in all of them; Lua's 200-locals limit doesn't apply).
local addonName, ns = ...
if not getmetatable(ns) then setmetatable(ns, { __index = _G }) end
setfenv(1, ns)

-------------------------------------------------------------------------------
-- Sharing progress between computers
-- Each computer keeps its own history by date. An export holds this computer's
-- history plus any it has imported, each under its computer's ID. Importing
-- stores the others next to yours, never on top: a newer export from the same
-- computer replaces its copy, an older or identical one changes nothing, and
-- your own history is never touched. So nothing is counted twice.
--
-- Format (short enough for a chat message, no "|" which WoW treats as code):
--   FF1;D=<id>,<label>,<time>;T=<done,skipped per exercise>;<day>=<eat,flight,quest,dungeon,death,level>;...;#<check>
-- Numbers in base 36, zeros left empty, day = days since 1970-01-01.
-------------------------------------------------------------------------------
Sync = { MAX_DEVICES = 20, B36 = "0123456789abcdefghijklmnopqrstuvwxyz" }

function Sync.Since()
    local since = db.since
    for _, dev in pairs(db.imported) do
        for k in pairs(dev.days) do
            if not since or k < since then since = k end
        end
    end
    return since
end

function Sync.Enc(n)
    n = math.floor(n or 0)
    if n <= 0 then return "" end
    local out = ""
    while n > 0 do
        local r = n % 36
        out = Sync.B36:sub(r + 1, r + 1) .. out
        n = (n - r) / 36
    end
    return out
end

-- "" = 0; nil when it isn't a number.
function Sync.Dec(v)
    if v == "" then return 0 end
    if not v:match("^[0-9a-z]+$") or #v > 8 then return nil end
    return tonumber(v, 36)
end

-- "2026-12-12" <-> days since 1970-01-01 (proleptic Gregorian, no clock needed).
function Sync.DayNum(key)
    local y, m, d = key:match("^(%d+)-(%d+)-(%d+)$")
    y, m, d = tonumber(y), tonumber(m), tonumber(d)
    if m <= 2 then y = y - 1 end
    local era = math.floor(y / 400)
    local yoe = y - era * 400
    local doy = math.floor((153 * ((m + 9) % 12) + 2) / 5) + d - 1
    local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
    return era * 146097 + doe - 719468
end

function Sync.DayKey(z)
    z = z + 719468
    local era = math.floor(z / 146097)
    local doe = z - era * 146097
    local yoe = math.floor((doe - math.floor(doe / 1460) + math.floor(doe / 36524) - math.floor(doe / 146096)) / 365)
    local doy = doe - (365 * yoe + math.floor(yoe / 4) - math.floor(yoe / 100))
    local mp = math.floor((5 * doy + 2) / 153)
    local d = doy - math.floor((153 * mp + 2) / 5) + 1
    local m = mp < 10 and mp + 3 or mp - 9
    local y = yoe + era * 400 + (m <= 2 and 1 or 0)
    return string.format("%04d-%02d-%02d", y, m, d)
end

function Sync.Check(body)
    local h = 0
    for i = 1, #body do h = (h * 31 + body:byte(i)) % 1679616 end
    return h
end

-- Letters and digits only, so it can't break the format.
function Sync.Label()
    local name = UnitName and PlainString((UnitName("player"))) or nil
    name = name and name:gsub("[^%w]", ""):sub(1, 20) or ""
    return name ~= "" and name or "WoW"
end

function AddDevice(out, id, label, at, totals, days)
    out[#out + 1] = "D=" .. id .. "," .. label .. "," .. Sync.Enc(at)
    local t = {}
    for _, k in ipairs(KINDS) do
        t[#t + 1] = Sync.Enc(totals[k].done)
        t[#t + 1] = Sync.Enc(totals[k].skipped)
    end
    out[#out + 1] = "T=" .. table.concat(t, ","):gsub(",+$", "")
    local keys = {}
    for k, day in pairs(days) do
        local n = 0
        for _, kind in ipairs(KINDS) do n = n + (day[kind] or 0) end
        if n > 0 then keys[#keys + 1] = k end
    end
    table.sort(keys)
    for _, k in ipairs(keys) do
        local v = {}
        for _, kind in ipairs(KINDS) do v[#v + 1] = Sync.Enc(days[k][kind]) end
        out[#out + 1] = Sync.Enc(Sync.DayNum(k)) .. "=" .. table.concat(v, ","):gsub(",+$", "")
    end
end

function Sync.Export()
    local out = {}
    AddDevice(out, db.deviceId, Sync.Label(), WallClock() or 0, db.totals, db.days)
    local ids = {}
    for id in pairs(db.imported) do ids[#ids + 1] = id end
    table.sort(ids)
    for _, id in ipairs(ids) do
        local dev = db.imported[id]
        AddDevice(out, id, dev.label ~= "" and dev.label or "WoW", dev.at, dev.totals, dev.days)
    end
    local body = table.concat(out, ";")
    return "FF1;" .. body .. ";#" .. Sync.Enc(Sync.Check(body))
end

function SplitValues(val, count)
    local v = {}
    for part in (val .. ","):gmatch("([^,]*),") do
        local n = Sync.Dec(part)
        if not n then return nil end
        v[#v + 1] = n
    end
    if #v > count then return nil end
    for i = #v + 1, count do v[i] = 0 end
    return v
end

-- Reads an export; returns the list of computers in it, or nil and why not.
function Sync.Parse(text)
    if type(text) ~= "string" then return nil, "nothing to import." end
    text = text:gsub("%s+", ""):gsub("`", "")
    if text == "" then return nil, "paste an export first." end
    local body, check = text:match("^FF1;(.-);#([0-9a-z]+)$")
    if not body then
        return nil, "that isn't a Forever Fitness export. Copy all of it, from FF1; to the end."
    end
    if Sync.Check(body) ~= Sync.Dec(check) then
        return nil, "that export is cut off or was changed. Copy all of it again."
    end
    local bad = "that export is damaged. Make a new one on the other computer."
    local devices, cur = {}, nil
    for entry in (body .. ";"):gmatch("([^;]*);") do
        local tag, val = entry:match("^([0-9a-zA-Z]+)=(.*)$")
        if not tag then return nil, bad end
        if tag == "D" then
            local id, label, at = val:match("^([0-9a-z]+),(%w*),([0-9a-z]+)$")
            if not id or #id < 6 or #id > 12 or not Sync.Dec(at) then return nil, bad end
            cur = { id = id, label = label:sub(1, 24), at = Sync.Dec(at), totals = SanitizeTotals(nil), days = {} }
            devices[#devices + 1] = cur
        elseif not cur then
            return nil, bad
        elseif tag == "T" then
            local v = SplitValues(val, #KINDS * 2) -- older exports have fewer: the rest are 0
            if not v then return nil, bad end
            for i, k in ipairs(KINDS) do
                cur.totals[k].done, cur.totals[k].skipped = v[i * 2 - 1], v[i * 2]
            end
        else
            local num, v = Sync.Dec(tag), SplitValues(val, #KINDS)
            if not num or not v then return nil, bad end
            local day = SanitizeDay(nil)
            for i, k in ipairs(KINDS) do day[k] = v[i] end
            cur.days[Sync.DayKey(num)] = day
        end
    end
    if #devices == 0 then return nil, bad end
    return devices
end

-- Takes in an export. Returns a message for the player and whether anything changed.
function Sync.Import(text)
    local devices, err = Sync.Parse(text)
    if not devices then return err, false end
    local lines, changed, count = {}, false, 0
    for _ in pairs(db.imported) do count = count + 1 end
    for _, d in ipairs(devices) do
        local name = d.label ~= "" and d.label or "another computer"
        local reps, active = 0, 0
        for _, day in pairs(d.days) do
            active = active + 1
            for _, k in ipairs(KINDS) do reps = reps + day[k] end
        end
        if d.id == db.deviceId then
            -- This computer's own history, coming back through another one.
            local more = false
            for _, k in ipairs(KINDS) do
                if d.totals[k].done > db.totals[k].done then more = true end
            end
            if more then
                lines[#lines + 1] = "skipped data marked as this computer's own but with more reps than here. " ..
                    "If saved-variable files were copied between computers, they already share history."
            end
        else
            local have = db.imported[d.id]
            if have and have.at >= d.at then
                lines[#lines + 1] = name .. ": already up to date."
            elseif not have and count >= Sync.MAX_DEVICES then
                lines[#lines + 1] = name .. ": skipped (" .. Sync.MAX_DEVICES .. " computers is the limit)."
            else
                local keys = {}
                for k in pairs(d.days) do keys[#keys + 1] = k end
                table.sort(keys)
                for i = 1, #keys - DAYS_KEPT do d.days[keys[i]] = nil end
                db.imported[d.id] = { label = d.label, at = d.at, totals = d.totals, days = d.days }
                if not have then count = count + 1 end
                changed = true
                lines[#lines + 1] = string.format("%s%s: %s days, %s reps (as of %s).", have and "updated " or "added ",
                    name, FormatNumber(active), FormatNumber(reps), NiceDate(DayKey(d.at)) or "?")
            end
        end
    end
    if RefreshOptions then RefreshOptions() end
    return table.concat(lines, " "), changed
end

-- The Share window: Export shows the text to copy, Import takes a paste.
SHARE_HELP = {
    export = "Copy all of this (click in the box, Ctrl+A, Ctrl+C) and paste it anywhere: Discord, a note, an email to yourself. " ..
        "On the other computer: Share progress, Import, paste, Import.",
    import = "Paste an export from your other computer (Ctrl+V), then click Import. Your own history stays as it is: " ..
        "the other computer's is added next to it, by date. Importing the same or an older export again changes nothing.",
}

function Sync.CreateWindow()
    local f = CreateWindow("ForeverFitnessShare", 480, 330, "sharePosition", 40, "Share progress")
    f:SetFrameStrata("FULLSCREEN_DIALOG")
    local function Tab(text, mode, x)
        local b = CreateFlatButton(f, text, 90, 22)
        b:SetPoint("TOPLEFT", f, "TOPLEFT", x, -44)
        b:SetScript("OnClick", function() Sync.Open(mode) end)
        return b
    end
    f.exportTab = Tab("Export", "export", 16)
    f.importTab = Tab("Import", "import", 112)
    f.help = CreateText(f, 11, TEXT_DIM)
    f.help:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -76)
    f.help:SetPoint("RIGHT", f, "RIGHT", -16, 0)
    f.help:SetWordWrap(true)

    local box = CreateFrame("Frame", nil, f)
    box:SetPoint("TOPLEFT", f.help, "BOTTOMLEFT", 0, -10)
    box:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -16, 48)
    AddBackdrop(box, WIDGET_BG, WIDGET_BORDER)
    local scroll = CreateFrame("ScrollFrame", "ForeverFitnessShareScroll", box, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", box, "TOPLEFT", 6, -6)
    scroll:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -26, 6)
    local edit = CreateFrame("EditBox", nil, scroll)
    edit:SetMultiLine(true)
    edit:SetAutoFocus(false)
    edit:SetFont(FONT, 11, "")
    edit:SetTextColor(TEXT_MAIN[1], TEXT_MAIN[2], TEXT_MAIN[3])
    edit:SetWidth(480 - 32 - 32)
    if edit.SetMaxLetters then edit:SetMaxLetters(0) end
    edit:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    -- Export text can't be edited by accident: typing puts it back.
    edit:SetScript("OnTextChanged", function(self, userInput)
        if userInput and f.mode == "export" and self:GetText() ~= f.exportText then
            self:SetText(f.exportText)
            self:HighlightText()
        end
    end)
    edit:SetScript("OnEditFocusGained", function(self)
        if f.mode == "export" then self:HighlightText() end
    end)
    scroll:SetScrollChild(edit)
    box:EnableMouse(true)
    box:SetScript("OnMouseDown", function() edit:SetFocus() end)
    f.edit = edit

    f.status = CreateText(f, 11, TEXT_MAIN)
    f.status:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 16, 18)
    f.status:SetPoint("RIGHT", f, "RIGHT", -210, 0)
    f.status:SetWordWrap(false)

    local action = CreateFlatButton(f, "Import", 96, 24)
    action:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -16, 12)
    action.restColor, action.hoverColor = GOOD, GOOD
    SetTexColor(action.borderTex, GOOD)
    action.label:SetTextColor(GOOD[1], GOOD[2], GOOD[3])
    action:SetScript("OnClick", function()
        Safe(function()
            if f.mode == "export" then
                edit:SetFocus()
                edit:HighlightText()
                f.status:SetText("Selected: now press Ctrl+C to copy.")
                return
            end
            local msg, changed = Sync.Import(edit:GetText())
            Print("import: " .. msg)
            f.status:SetText(changed and "|cff52dc6bImported.|r Details in chat." or msg)
            if changed then edit:SetText("") end
        end)
    end)
    f.actionButton = action
    local clear = CreateFlatButton(f, "Clear", 70, 24)
    clear:SetPoint("RIGHT", action, "LEFT", -8, 0)
    clear:SetScript("OnClick", function() edit:SetText(""); f.status:SetText(""); edit:SetFocus() end)
    f.clearButton = clear
    return f
end

-- mode: "export" or "import".
function Sync.Open(mode)
    if not Sync.window then Sync.window = Sync.CreateWindow() end
    local f = Sync.window
    f.mode = mode == "import" and "import" or "export"
    local help = SHARE_HELP[f.mode]
    -- Skipped and waiting workouts stay on this computer: say so up front.
    local waiting = #pile + #queue
    if f.mode == "export" and waiting > 0 then
        local reps = 0
        for _, e in ipairs(pile) do reps = reps + e.reps end
        for _, e in ipairs(queue) do reps = reps + e.reps end
        help = help .. "\n|cffffb000Heads up: your " .. waiting .. (waiting == 1 and " skipped workout (" or " skipped workouts (") ..
            FormatNumber(reps) .. " reps) won't be in this export. They stay on this computer, so do them here first " ..
            "if you want them done.|r"
    end
    f.help:SetText(help)
    f.status:SetText("")
    -- Room for the text above the box, however many lines it takes.
    f:SetHeight(76 + math.max(32, math.ceil(f.help:GetStringHeight() or 32)) + 10 + 176 + 48)
    local on, off = f.exportTab, f.importTab
    if f.mode == "import" then on, off = off, on end
    on.restColor = ACCENT
    SetTexColor(on.borderTex, ACCENT)
    on.label:SetTextColor(ACCENT[1], ACCENT[2], ACCENT[3])
    off.restColor = PANEL_BORDER
    SetTexColor(off.borderTex, PANEL_BORDER)
    off.label:SetTextColor(TEXT_MAIN[1], TEXT_MAIN[2], TEXT_MAIN[3])
    if f.mode == "export" then
        f.exportText = Sync.Export()
        f.edit:SetText(f.exportText)
        f.actionButton.label:SetText("Select all")
        f.actionButton.tooltip = "Selects the whole export, ready for Ctrl+C."
        f.clearButton:Hide()
        local n = #f.exportText
        f.status:SetText(FormatNumber(n) .. " characters" .. (n > 2000 and " (Discord will send it as a file)" or ""))
    else
        f.edit:SetText("")
        f.actionButton.label:SetText("Import")
        f.actionButton.tooltip = "Adds the pasted progress. Safe to repeat: nothing is counted twice."
        f.clearButton:Show()
    end
    f:Show()
    f.edit:SetFocus()
    if f.mode == "export" then f.edit:HighlightText() end
end
