local ADDON_NAME = ...
local ADDON_TITLE = "Forever Fitness"

-- Forever Fitness: real exercise for in-game moments.
--   eat or drink      -> push-ups
--   take a flight     -> crunches
--   turn in a quest   -> squats
--   finish a dungeon  -> bird dogs
--   die               -> dead bugs
--
-- Client notes (Forever, 12.x engine):
--  * COMBAT_LOG_EVENT_UNFILTERED is forbidden on this client: never named here.
--  * Auras can raise errors or be secret in combat, so the food check runs out of
--    combat only (you can't eat in combat anyway) and every read is guarded.
--  * Event arguments (boss results, quest IDs) may be secret: never compared unchecked.

-------------------------------------------------------------------------------
-- Style
-------------------------------------------------------------------------------
local FONT = STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"
local FLAT = "Interface\\Buttons\\WHITE8x8"
local MEDIA = "Interface\\AddOns\\" .. ADDON_NAME .. "\\media\\"

local ACCENT = { 1.00, 0.49, 0.04 }
local DANGER = { 0.85, 0.25, 0.25 }
local GOOD = { 0.32, 0.86, 0.42 }
local PANEL_BG = { 0.06, 0.06, 0.07, 0.97 }
local PANEL_BORDER = { 0, 0, 0, 1 }
local HEADER_BG = { 0.10, 0.10, 0.12, 1 }
local WIDGET_BG = { 0.13, 0.13, 0.15, 1 }
local WIDGET_BORDER = { 0.30, 0.30, 0.32, 1 }
local ROW_BG = { 1, 1, 1, 0.03 }
local TEXT_MAIN = { 0.92, 0.92, 0.92 }
local TEXT_DIM = { 0.58, 0.58, 0.62 }

-------------------------------------------------------------------------------
-- Exercises
-------------------------------------------------------------------------------
local KINDS = { "eat", "flight", "quest", "dungeon", "death" }

local EXERCISES = {
    eat = {
        name = "Push-ups", one = "push-up", when = "Eat or drink",
        icon = "Interface\\Icons\\INV_Misc_Food_15",
        cue = "Hands under shoulders, body straight, chest to the floor. Knees down is fine.",
    },
    flight = {
        name = "Crunches", one = "crunch", when = "Take a flight path",
        icon = "Interface\\Icons\\Ability_Mount_Gryphon_01",
        cue = "On your back, knees bent: curl your shoulders off the floor, then lower slowly.",
    },
    quest = {
        name = "Squats", one = "squat", when = "Turn in a quest",
        icon = "Interface\\Icons\\INV_Scroll_03",
        cue = "Feet shoulder-width apart, sit back until your thighs are level, stand tall.",
    },
    dungeon = {
        name = "Bird dogs", one = "bird dog", when = "Finish a dungeon",
        icon = "Interface\\Icons\\INV_Misc_Bone_HumanSkull_01",
        cue = "On all fours: reach one arm and the opposite leg out, hold, then switch sides.",
    },
    death = {
        name = "Dead bugs", one = "dead bug", when = "Die",
        icon = "Interface\\Icons\\Ability_Rogue_FeignDeath",
        cue = "On your back, arms and knees up: lower one arm and the opposite leg, then switch.",
    },
}

-- Buff names that mean "eating or drinking". Localized names come from the spells
-- themselves (433 Food, 430 Drink); the English names are a fallback.
local FOOD_SPELLS = { 433, 430 }
local FOOD_NAMES_EN = { "Food", "Drink", "Food & Drink", "Refreshment" }

-------------------------------------------------------------------------------
-- Saved variables
-------------------------------------------------------------------------------
-- Account-wide: ForeverFitnessDB
local DEFAULTS = {
    eatCooldown = 5,       -- minutes between push-up prompts (0 = every time)
    dungeonMinutes = 10,   -- time inside that counts as a finished dungeon
    raidsCount = true,
    playSound = true,
    hideInCombat = true,
    chatNote = true,
    showMinimap = true,
    minimapAngle = 200,
}
local BOOLEANS = { "raidsCount", "playSound", "hideInCombat", "chatNote", "showMinimap" }
local LIMITS = { eatCooldown = { 0, 30 }, dungeonMinutes = { 1, 60 } }
local REPS_MIN, REPS_MAX, REPS_DEFAULT = 1, 100, 10
local QUEUE_MAX_REPS = 500
-- Per character: ForeverFitnessCharDB = { paused, totals, run, hinted }

local db, charDB

local function IsNumber(v)
    return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function Clamp(v, lo, hi)
    return math.max(lo, math.min(hi, v))
end

local function SanitizePosition(p)
    if type(p) ~= "table" or type(p[1]) ~= "string" or not IsNumber(p[3]) or not IsNumber(p[4]) then
        return nil
    end
    return { p[1], type(p[2]) == "string" and p[2] or p[1], p[3], p[4] }
end

-- { eat = { done = n, skipped = n }, ... } with whole, non-negative numbers.
local function SanitizeTotals(t)
    if type(t) ~= "table" then t = {} end
    local clean = {}
    for _, kind in ipairs(KINDS) do
        local e = type(t[kind]) == "table" and t[kind] or {}
        clean[kind] = {
            done = IsNumber(e.done) and math.max(0, math.floor(e.done)) or 0,
            skipped = IsNumber(e.skipped) and math.max(0, math.floor(e.skipped)) or 0,
        }
    end
    return clean
end

local function SanitizeDB(d)
    for _, key in ipairs(BOOLEANS) do
        if type(d[key]) ~= "boolean" then d[key] = DEFAULTS[key] end
    end
    for key, r in pairs(LIMITS) do
        d[key] = IsNumber(d[key]) and Clamp(math.floor(d[key] + 0.5), r[1], r[2]) or DEFAULTS[key]
    end
    d.minimapAngle = IsNumber(d.minimapAngle) and (d.minimapAngle % 360) or DEFAULTS.minimapAngle
    local ex = type(d.exercises) == "table" and d.exercises or {}
    local clean = {}
    for _, kind in ipairs(KINDS) do
        local e = type(ex[kind]) == "table" and ex[kind] or {}
        clean[kind] = {
            on = e.on ~= false,
            reps = IsNumber(e.reps) and Clamp(math.floor(e.reps + 0.5), REPS_MIN, REPS_MAX) or REPS_DEFAULT,
        }
    end
    d.exercises = clean
    d.totals = SanitizeTotals(d.totals)
    local today = type(d.today) == "table" and d.today or {}
    d.today = { date = type(today.date) == "string" and today.date:sub(1, 20) or "", totals = SanitizeTotals(today.totals) }
    d.promptPosition = SanitizePosition(d.promptPosition)
    d.optionsPosition = SanitizePosition(d.optionsPosition)
end

local function SanitizeCharDB(c)
    if type(c.paused) ~= "boolean" then c.paused = false end
    if type(c.hinted) ~= "boolean" then c.hinted = nil end
    c.totals = SanitizeTotals(c.totals)
    local r = c.run
    if type(r) ~= "table" or not IsNumber(r.enteredAt) or type(r.kind) ~= "string" then
        c.run = nil
    else
        c.run = {
            id = IsNumber(r.id) and r.id or nil,
            name = type(r.name) == "string" and r.name:sub(1, 80) or "the dungeon",
            kind = (r.kind == "raid") and "raid" or "party",
            enteredAt = r.enteredAt,
            bosses = IsNumber(r.bosses) and math.max(0, math.floor(r.bosses)) or 0,
        }
    end
end

local function LoadSaved()
    if type(ForeverFitnessDB) ~= "table" then ForeverFitnessDB = {} end
    db = ForeverFitnessDB
    SanitizeDB(db)
    if type(ForeverFitnessCharDB) ~= "table" then ForeverFitnessCharDB = {} end
    charDB = ForeverFitnessCharDB
    SanitizeCharDB(charDB)
end

-------------------------------------------------------------------------------
-- Chat and errors
-------------------------------------------------------------------------------
local function Print(msg)
    print("|cffff7d0a" .. ADDON_TITLE .. "|r: " .. msg)
end

local reportedErrors = 0
local function ReportError(err)
    if reportedErrors >= 3 then return end
    reportedErrors = reportedErrors + 1
    Print("error (please report it): " .. tostring(err))
end

local function Safe(fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then ReportError(err) end
    return ok
end

local function FormatNumber(n)
    local s = tostring(math.floor(n))
    local formatted = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
    return (formatted:gsub("^,", ""))
end

-------------------------------------------------------------------------------
-- Reading the client safely
-------------------------------------------------------------------------------
local function IsSecret(v)
    if issecretvalue then
        local ok, s = pcall(issecretvalue, v)
        if ok and s == true then return true end
    end
    if issecrettable then
        local ok, s = pcall(issecrettable, v)
        if ok and s == true then return true end
    end
    return false
end

-- fn(...) as a plain boolean, or nil when absent, raising or secret.
local function SafeBool(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, v = pcall(fn, ...)
    if not ok or IsSecret(v) then return nil end
    return v and true or false
end

local function InCombat()
    return SafeBool(InCombatLockdown) or false
end

local function Now()
    return GetTime and GetTime() or 0
end

-- Wall-clock seconds (survives logouts), or nil when unavailable.
local function WallClock()
    if type(time) ~= "function" then return nil end
    local ok, t = pcall(time)
    return ok and IsNumber(t) and t or nil
end

local function TodayString()
    if type(date) ~= "function" then return "" end
    local ok, s = pcall(date, "%Y-%m-%d")
    return ok and type(s) == "string" and s or ""
end

local function PlainString(v)
    if type(v) ~= "string" or IsSecret(v) then return nil end
    return v
end

local foodNames
local function FoodNames()
    if foodNames then return foodNames end
    foodNames = {}
    for _, n in ipairs(FOOD_NAMES_EN) do foodNames[n] = true end
    for _, id in ipairs(FOOD_SPELLS) do
        local name
        if C_Spell and C_Spell.GetSpellName then
            local ok, n = pcall(C_Spell.GetSpellName, id)
            if ok then name = PlainString(n) end
        end
        if not name and GetSpellInfo then
            local ok, n = pcall(GetSpellInfo, id)
            if ok then name = PlainString(n) end
        end
        if name then foodNames[name] = true end
    end
    return foodNames
end

local function AurasSecret()
    local fn = C_Secrets and C_Secrets.ShouldAurasBeSecret
    return SafeBool(fn) == true
end

-- The name of buff i on the player, or nil (none, unreadable or secret).
local function BuffName(i)
    if C_UnitAuras and C_UnitAuras.GetAuraDataByIndex then
        local ok, aura = pcall(C_UnitAuras.GetAuraDataByIndex, "player", i, "HELPFUL")
        if not ok or aura == nil or IsSecret(aura) then return nil, ok and aura == nil end
        local ok2, name = pcall(function() return aura.name end)
        return ok2 and PlainString(name) or nil, false
    elseif UnitBuff then
        local ok, name = pcall(UnitBuff, "player", i)
        if not ok or name == nil then return nil, ok and name == nil end
        return PlainString(name), false
    end
    return nil, true
end

-- true/false, or nil when it can't be read right now (combat, secret auras).
local function IsEating()
    if InCombat() or AurasSecret() then return nil end
    if not (C_UnitAuras and C_UnitAuras.GetAuraDataByIndex) and not UnitBuff then return nil end
    local names = FoodNames()
    for i = 1, 40 do
        local name, finished = BuffName(i)
        if finished then break end
        if name and names[name] then return true end
    end
    return false
end

local function OnTaxi()
    return SafeBool(UnitOnTaxi, "player")
end

local function DeadOrGhost()
    return SafeBool(UnitIsDeadOrGhost, "player") or false
end

-- name, kind ("party", "raid", "none"...), instanceID
local function InstanceNow()
    if GetInstanceInfo then
        local ok, name, kind, _, _, _, _, _, id = pcall(GetInstanceInfo)
        if ok and not IsSecret(kind) then
            return PlainString(name), PlainString(kind) or "none", (IsNumber(id) and not IsSecret(id)) and id or nil
        end
    end
    if IsInInstance then
        local ok, inside, kind = pcall(IsInInstance)
        if ok and not IsSecret(kind) then
            local zone = GetRealZoneText and PlainString((select(2, pcall(GetRealZoneText)))) or nil
            return zone, inside and PlainString(kind) or "none", nil
        end
    end
    return nil, "none", nil
end

local function QuestTitle(questID)
    if not IsNumber(questID) or IsSecret(questID) then return nil end
    if C_QuestLog and C_QuestLog.GetTitleForQuestID then
        local ok, t = pcall(C_QuestLog.GetTitleForQuestID, questID)
        if ok and PlainString(t) and t ~= "" then return t end
    end
    return nil
end

-------------------------------------------------------------------------------
-- UI helpers (the house style, shared with Healer Alert and Role Lock)
-------------------------------------------------------------------------------
local function SetTexColor(tex, c, a)
    tex:SetColorTexture(c[1], c[2], c[3], a or c[4] or 1)
end

local function AddBackdrop(frame, bgColor, borderColor)
    local border = frame:CreateTexture(nil, "BACKGROUND", nil, -8)
    border:SetAllPoints(frame)
    SetTexColor(border, borderColor)
    local bg = frame:CreateTexture(nil, "BACKGROUND", nil, -7)
    bg:SetPoint("TOPLEFT", frame, "TOPLEFT", 1, -1)
    bg:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -1, 1)
    SetTexColor(bg, bgColor)
    return bg, border
end

local function CreateText(parent, size, color, justify, flags)
    local fs = parent:CreateFontString(nil, "OVERLAY")
    fs:SetFont(FONT, size, flags or "")
    fs:SetTextColor(color[1], color[2], color[3])
    fs:SetJustifyH(justify or "LEFT")
    return fs
end

local function ShowTooltip(owner, text)
    if not text then return end
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    GameTooltip:SetText(text, 1, 1, 1, 1, true)
    GameTooltip:Show()
end

-- A game icon, falling back to the addon's own icon when the file is missing.
local function SetIcon(tex, path)
    local ok, result = pcall(tex.SetTexture, tex, path)
    if not ok or result == false then tex:SetTexture(MEDIA .. "icon") end
    if tex.SetTexCoord then tex:SetTexCoord(0.07, 0.93, 0.07, 0.93) end
end

local function CreateFlatButton(parent, text, w, h)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(w, h)
    b.bgTex, b.borderTex = AddBackdrop(b, WIDGET_BG, PANEL_BORDER)
    b.label = CreateText(b, 11, TEXT_MAIN, "CENTER")
    b.label:SetPoint("CENTER", b, "CENTER", 0, 0)
    b.label:SetText(text)
    b.hoverColor = ACCENT
    b.restColor = PANEL_BORDER
    b:SetScript("OnEnter", function(self)
        if self:IsEnabled() then SetTexColor(self.borderTex, self.hoverColor) end
        ShowTooltip(self, self.tooltip)
    end)
    b:SetScript("OnLeave", function(self)
        SetTexColor(self.borderTex, self.restColor)
        GameTooltip:Hide()
    end)
    b:SetScript("OnMouseDown", function(self)
        if self:IsEnabled() then self.label:SetPoint("CENTER", self, "CENTER", 1, -1) end
    end)
    b:SetScript("OnMouseUp", function(self) self.label:SetPoint("CENTER", self, "CENTER", 0, 0) end)
    return b
end

local function CreateSectionHeader(parent, text, y)
    local fs = CreateText(parent, 10, ACCENT)
    fs:SetPoint("TOPLEFT", parent, "TOPLEFT", 16, y)
    fs:SetText(string.upper(text))
    local line = parent:CreateTexture(nil, "ARTWORK")
    line:SetHeight(1)
    line:SetPoint("LEFT", fs, "RIGHT", 8, 0)
    line:SetPoint("RIGHT", parent, "RIGHT", -16, 0)
    line:SetColorTexture(1, 1, 1, 0.08)
    return fs
end

local function CreateCheckbox(parent, label, getter, setter, tooltip)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(120, 18)
    local box = CreateFrame("Frame", nil, b)
    box:SetSize(14, 14)
    box:SetPoint("LEFT", b, "LEFT", 0, 0)
    local _, border = AddBackdrop(box, WIDGET_BG, WIDGET_BORDER)
    local mark = box:CreateTexture(nil, "ARTWORK")
    mark:SetPoint("TOPLEFT", box, "TOPLEFT", 3, -3)
    mark:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -3, 3)
    SetTexColor(mark, ACCENT)
    local text = CreateText(b, 11, TEXT_MAIN)
    text:SetPoint("LEFT", box, "RIGHT", 8, 0)
    text:SetText(label)
    b.label = text
    b:SetWidth(14 + 8 + math.ceil(text:GetStringWidth()) + 4)

    function b:Refresh() mark:SetShown(getter() and true or false) end
    b:SetScript("OnClick", function(self)
        setter(not getter())
        self:Refresh()
    end)
    b:SetScript("OnEnter", function(self)
        SetTexColor(border, ACCENT)
        ShowTooltip(self, tooltip)
    end)
    b:SetScript("OnLeave", function()
        SetTexColor(border, WIDGET_BORDER)
        GameTooltip:Hide()
    end)
    b:Refresh()
    return b
end

-- [-] 10 [+]; shift-click steps by 5.
local function CreateStepper(parent, minV, maxV, getter, setter, tooltip)
    local holder = CreateFrame("Frame", nil, parent)
    holder:SetSize(70, 20)
    local minus = CreateFlatButton(holder, "-", 20, 20)
    minus:SetPoint("LEFT", holder, "LEFT", 0, 0)
    local plus = CreateFlatButton(holder, "+", 20, 20)
    plus:SetPoint("RIGHT", holder, "RIGHT", 0, 0)
    local value = CreateText(holder, 12, TEXT_MAIN, "CENTER")
    value:SetPoint("CENTER", holder, "CENTER", 0, 0)
    minus.tooltip, plus.tooltip = tooltip, tooltip
    local function Step(dir)
        local step = (IsShiftKeyDown and IsShiftKeyDown()) and 5 or 1
        local v = Clamp(getter() + dir * step, minV, maxV)
        if v ~= getter() then setter(v) end
        holder:Refresh()
    end
    minus:SetScript("OnClick", function() Step(-1) end)
    plus:SetScript("OnClick", function() Step(1) end)
    holder.minus, holder.plus = minus, plus
    function holder:Refresh() value:SetText(tostring(getter())) end
    holder:Refresh()
    return holder
end

local function CreateSlider(parent, label, minV, maxV, step, formatter, getter, setter, tooltip)
    local holder = CreateFrame("Frame", nil, parent)
    holder:SetSize(220, 34)
    holder:EnableMouse(true)
    holder:SetScript("OnEnter", function(self) ShowTooltip(self, tooltip) end)
    holder:SetScript("OnLeave", function() GameTooltip:Hide() end)

    local title = CreateText(holder, 11, TEXT_DIM)
    title:SetPoint("TOPLEFT", holder, "TOPLEFT", 0, 0)
    title:SetText(label)
    local valueText = CreateText(holder, 11, TEXT_MAIN, "RIGHT")
    valueText:SetPoint("TOPRIGHT", holder, "TOPRIGHT", 0, 0)

    local s = CreateFrame("Slider", nil, holder)
    s:SetOrientation("HORIZONTAL")
    s:SetHeight(14)
    s:SetPoint("BOTTOMLEFT", holder, "BOTTOMLEFT", 0, 0)
    s:SetPoint("BOTTOMRIGHT", holder, "BOTTOMRIGHT", 0, 0)
    s:SetHitRectInsets(0, 0, -4, -4)

    local track = s:CreateTexture(nil, "BACKGROUND")
    track:SetHeight(4)
    track:SetPoint("LEFT", s, "LEFT", 0, 0)
    track:SetPoint("RIGHT", s, "RIGHT", 0, 0)
    track:SetColorTexture(0.20, 0.20, 0.22, 1)

    s:SetThumbTexture(FLAT)
    local thumb = s:GetThumbTexture()
    thumb:SetSize(8, 14)
    thumb:SetVertexColor(0.95, 0.95, 0.95, 1)
    thumb:SetDrawLayer("OVERLAY")

    local fill = s:CreateTexture(nil, "ARTWORK")
    fill:SetHeight(4)
    fill:SetPoint("LEFT", track, "LEFT", 0, 0)
    fill:SetPoint("RIGHT", thumb, "CENTER", 0, 0)
    SetTexColor(fill, ACCENT)

    s:SetMinMaxValues(minV, maxV)
    s:SetValueStep(step)
    if s.SetObeyStepOnDrag then s:SetObeyStepOnDrag(true) end

    local function Snap(v)
        return math.floor((v - minV) / step + 0.5) * step + minV
    end

    s:SetScript("OnValueChanged", function(_, v)
        if not IsNumber(v) then return end
        v = Snap(v)
        valueText:SetText(formatter(v))
        if v ~= getter() then setter(v) end
    end)
    s:EnableMouseWheel(true)
    s:SetScript("OnMouseWheel", function(self, delta)
        self:SetValue(math.min(maxV, math.max(minV, self:GetValue() + delta * step)))
    end)
    holder.slider = s

    function holder:Refresh()
        s:SetValue(getter())
        valueText:SetText(formatter(getter()))
    end
    holder:Refresh()
    return holder
end

-- Positions are stored as { point, relativePoint, x, y } against UIParent.
local function ApplyFramePosition(frame, key, point, x, y)
    frame:ClearAllPoints()
    local p = db[key]
    if p then
        frame:SetPoint(p[1], UIParent, p[2], p[3], p[4])
    else
        frame:SetPoint(point, UIParent, point, x, y)
    end
end

local function SaveFramePosition(frame, key)
    local x, y = frame:GetLeft(), frame:GetTop()
    if not x or not y then return end
    local scale = frame:GetEffectiveScale() / UIParent:GetEffectiveScale()
    db[key] = { "TOPLEFT", "BOTTOMLEFT", x * scale, y * scale }
end

-- A dark window with a title bar that drags it; Esc closes it.
local function CreateWindow(name, w, h, positionKey, defaultY, subtitleText)
    local f = CreateFrame("Frame", name, UIParent)
    f:SetSize(w, h)
    f:SetFrameStrata("DIALOG")
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    if f.SetDontSavePosition then f:SetDontSavePosition(true) end
    f:EnableMouse(true)
    f:Hide()
    AddBackdrop(f, PANEL_BG, PANEL_BORDER)
    if UISpecialFrames then table.insert(UISpecialFrames, name) end
    ApplyFramePosition(f, positionKey, "CENTER", 0, defaultY)

    local bar = CreateFrame("Frame", nil, f)
    bar:SetPoint("TOPLEFT", f, "TOPLEFT", 1, -1)
    bar:SetPoint("TOPRIGHT", f, "TOPRIGHT", -1, -1)
    bar:SetHeight(32)
    bar:EnableMouse(true)
    bar:RegisterForDrag("LeftButton")
    bar:SetScript("OnDragStart", function() f:StartMoving() end)
    bar:SetScript("OnDragStop", function()
        f:StopMovingOrSizing()
        SaveFramePosition(f, positionKey)
        ApplyFramePosition(f, positionKey, "CENTER", 0, defaultY)
    end)
    local barBg = bar:CreateTexture(nil, "BACKGROUND")
    barBg:SetAllPoints(bar)
    SetTexColor(barBg, HEADER_BG)
    local line = bar:CreateTexture(nil, "ARTWORK")
    line:SetHeight(1)
    line:SetPoint("BOTTOMLEFT", bar, "BOTTOMLEFT", 0, 0)
    line:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", 0, 0)
    SetTexColor(line, ACCENT, 0.8)

    local logo = bar:CreateTexture(nil, "ARTWORK")
    logo:SetTexture(MEDIA .. "icon")
    logo:SetSize(20, 20)
    logo:SetPoint("LEFT", bar, "LEFT", 8, 0)
    local title = CreateText(bar, 14, ACCENT)
    title:SetPoint("LEFT", logo, "RIGHT", 6, 0)
    title:SetText(ADDON_TITLE)
    if subtitleText then
        local sub = CreateText(bar, 11, TEXT_DIM)
        sub:SetPoint("LEFT", title, "RIGHT", 6, -1)
        sub:SetText(subtitleText)
    end

    local close = CreateFlatButton(bar, "X", 20, 20)
    close:SetPoint("RIGHT", bar, "RIGHT", -6, 0)
    close.hoverColor = DANGER
    close:SetScript("OnClick", function() f:Hide() end)
    f.closeButton = close
    return f
end

local function GetVersion()
    local fn = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
    if not fn then return nil end
    local ok, v = pcall(fn, ADDON_NAME, "Version")
    return ok and type(v) == "string" and v or nil
end

-------------------------------------------------------------------------------
-- Tally
-------------------------------------------------------------------------------
local RefreshOptions -- defined under Options window

local function RollToday()
    local d = TodayString()
    if db.today.date ~= d then
        db.today = { date = d, totals = SanitizeTotals(nil) }
    end
end

local function Record(kind, reps, done)
    RollToday()
    local field = done and "done" or "skipped"
    db.totals[kind][field] = db.totals[kind][field] + reps
    charDB.totals[kind][field] = charDB.totals[kind][field] + reps
    db.today.totals[kind][field] = db.today.totals[kind][field] + reps
    if RefreshOptions then RefreshOptions() end
end

local function TodayDone()
    RollToday()
    local n = 0
    for _, kind in ipairs(KINDS) do n = n + db.today.totals[kind].done end
    return n
end

-------------------------------------------------------------------------------
-- The prompt card and its queue
-------------------------------------------------------------------------------
-- queue entries: { kind, reps, events, reason }
local queue = {}
local card
local cardMoving = false
local pauseUntil = 0 -- no new prompts until (after login and loading screens)

local function PlayPromptSound()
    if not db.playSound or not PlaySound then return end
    local id = (SOUNDKIT and SOUNDKIT.READY_CHECK) or 8960
    pcall(PlaySound, id, "Master")
end

local function RepWord(kind, reps)
    local ex = EXERCISES[kind]
    return reps == 1 and ex.one or string.lower(ex.name)
end

local ShowNext -- defined below
local SetCardMoving -- defined below

local function CreateCard()
    local f = CreateFrame("Frame", "ForeverFitnessPrompt", UIParent)
    f:SetSize(380, 96)
    f:SetFrameStrata("HIGH")
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    if f.SetDontSavePosition then f:SetDontSavePosition(true) end
    f:EnableMouse(true)
    f:Hide()
    AddBackdrop(f, PANEL_BG, ACCENT)
    ApplyFramePosition(f, "promptPosition", "TOP", 0, -150)

    local stripe = f:CreateTexture(nil, "ARTWORK")
    stripe:SetPoint("TOPLEFT", f, "TOPLEFT", 1, -1)
    stripe:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 1, 1)
    stripe:SetWidth(4)
    SetTexColor(stripe, ACCENT)

    local iconFrame = CreateFrame("Frame", nil, f)
    iconFrame:SetSize(50, 50)
    iconFrame:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -14)
    AddBackdrop(iconFrame, PANEL_BORDER, PANEL_BORDER)
    f.icon = iconFrame:CreateTexture(nil, "ARTWORK")
    f.icon:SetPoint("TOPLEFT", iconFrame, "TOPLEFT", 1, -1)
    f.icon:SetPoint("BOTTOMRIGHT", iconFrame, "BOTTOMRIGHT", -1, 1)

    f.title = CreateText(f, 20, ACCENT, "LEFT", "OUTLINE")
    f.title:SetPoint("TOPLEFT", iconFrame, "TOPRIGHT", 12, -2)
    f.reason = CreateText(f, 11, TEXT_MAIN)
    f.reason:SetPoint("TOPLEFT", f.title, "BOTTOMLEFT", 0, -5)
    f.reason:SetPoint("RIGHT", f, "RIGHT", -92, 0)
    f.reason:SetWordWrap(false)
    f.cue = CreateText(f, 10, TEXT_DIM)
    f.cue:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -72)
    f.cue:SetPoint("RIGHT", f, "RIGHT", -92, 0)
    f.cue:SetWordWrap(false)

    f.count = CreateText(f, 10, TEXT_DIM, "RIGHT")
    f.count:SetPoint("TOPRIGHT", f, "TOPRIGHT", -10, -8)

    local done = CreateFlatButton(f, "Done", 70, 26)
    done:SetPoint("TOPRIGHT", f, "TOPRIGHT", -12, -24)
    done.restColor = GOOD
    SetTexColor(done.borderTex, GOOD)
    done.hoverColor = GOOD
    done.label:SetTextColor(GOOD[1], GOOD[2], GOOD[3])
    done.tooltip = "I did them. Adds them to your totals."
    f.doneButton = done
    local skip = CreateFlatButton(f, "Skip", 70, 22)
    skip:SetPoint("TOP", done, "BOTTOM", 0, -6)
    skip.hoverColor = DANGER
    skip.tooltip = "Not this time. Counted as skipped."
    f.skipButton = skip

    -- While it's being moved, either button just finishes the move.
    done:SetScript("OnClick", function()
        if cardMoving then SetCardMoving(false) else Safe(function() f:Answer(true) end) end
    end)
    skip:SetScript("OnClick", function()
        if cardMoving then SetCardMoving(false) else Safe(function() f:Answer(false) end) end
    end)

    -- Hover the card for the full form tip.
    f:SetScript("OnEnter", function(self)
        if not self.kind then return end
        local ex = EXERCISES[self.kind]
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:AddLine(ex.name, ACCENT[1], ACCENT[2], ACCENT[3])
        GameTooltip:AddLine(ex.cue, 1, 1, 1, true)
        GameTooltip:Show()
    end)
    f:SetScript("OnLeave", function() GameTooltip:Hide() end)

    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", function(self) if cardMoving then self:StartMoving() end end)
    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        SaveFramePosition(self, "promptPosition")
        ApplyFramePosition(self, "promptPosition", "TOP", 0, -150)
    end)

    function f:Fill(entry, index, total)
        self.kind = entry.kind
        local ex = EXERCISES[entry.kind]
        SetIcon(self.icon, ex.icon)
        self.title:SetText(entry.reps .. " " .. string.upper(RepWord(entry.kind, entry.reps)))
        self.reason:SetText(entry.reason or ex.when)
        self.cue:SetText(ex.cue)
        self.count:SetText(total > 1 and (index .. " of " .. total) or "")
    end

    function f:Answer(didIt)
        local entry = table.remove(queue, 1)
        self:Hide()
        if not entry then return end
        Record(entry.kind, entry.reps, didIt)
        if didIt and db.chatNote then
            Print(string.format("+%d %s. Today: %s reps. All time: %s %s.", entry.reps,
                RepWord(entry.kind, entry.reps), FormatNumber(TodayDone()),
                FormatNumber(db.totals[entry.kind].done), string.lower(EXERCISES[entry.kind].name)))
        end
        if C_Timer and C_Timer.After then
            C_Timer.After(0.3, function() Safe(ShowNext) end)
        else
            ShowNext()
        end
    end
    return f
end

ShowNext = function()
    if cardMoving then return end
    if not card then card = CreateCard() end
    if #queue == 0 then
        card:Hide()
        return
    end
    if db.hideInCombat and InCombat() then
        card:Hide()
        return
    end
    local wasShown = card:IsShown()
    card:Fill(queue[1], 1, #queue)
    if not wasShown then
        card:Show()
        PlayPromptSound()
    end
end

-- Adds a prompt. Same exercise already waiting: the reps add up on that card.
local function Enqueue(kind, reason, plural)
    local ex = db.exercises[kind]
    local reps = ex.reps
    for _, e in ipairs(queue) do
        if e.kind == kind then
            e.reps = math.min(QUEUE_MAX_REPS, e.reps + reps)
            e.events = e.events + 1
            e.reason = plural and string.format(plural, e.events) or reason
            ShowNext()
            return
        end
    end
    queue[#queue + 1] = { kind = kind, reps = reps, events = 1, reason = reason }
    ShowNext()
end

SetCardMoving = function(on)
    if not card then card = CreateCard() end
    cardMoving = on and true or false
    if cardMoving then
        card:Fill({ kind = "eat", reps = db.exercises.eat.reps, reason = "Drag me where you want me, then click Done." }, 1, 1)
        card:Show()
    else
        card:Hide()
        ShowNext()
    end
    if RefreshOptions then RefreshOptions() end
end

-------------------------------------------------------------------------------
-- Triggers
-------------------------------------------------------------------------------
local lastFired = {}      -- [kind] = GetTime() of the last prompt
local lastEatPrompt       -- GetTime() of the last push-up prompt (for the cooldown)
local wasEating, wasOnTaxi
local seenQuests = {}     -- [questID] = GetTime(), so one turn-in counts once

-- ignoreQuiet: dungeon results are decided during the loading screen itself.
local function Allowed(kind, ignoreQuiet)
    if charDB.paused then return false end
    if not db.exercises[kind].on then return false end
    if not ignoreQuiet and Now() < pauseUntil then return false end
    return true
end

local function Fire(kind, reason, plural, ignoreQuiet)
    if not Allowed(kind, ignoreQuiet) then return false end
    lastFired[kind] = Now()
    Enqueue(kind, reason, plural)
    return true
end

local function OnStartedEating()
    if not Allowed("eat") then return end
    local cd = db.eatCooldown * 60
    if lastEatPrompt and cd > 0 and Now() - lastEatPrompt < cd then return end
    lastEatPrompt = Now()
    Fire("eat", "You sat down to eat or drink.", "You ate or drank %d times.")
end

local function OnFlightStarted()
    Fire("flight", "Your flight took off. You have time!", "%d flights taken.")
end

local function OnQuestTurnedIn(questID)
    local key = (IsNumber(questID) and not IsSecret(questID)) and questID or nil
    if key then
        if seenQuests[key] and Now() - seenQuests[key] < 10 then return end
        seenQuests[key] = Now()
    elseif lastFired.quest and Now() - lastFired.quest < 1 then
        return
    end
    local title = key and QuestTitle(key)
    Fire("quest", title and ("Quest turned in: " .. title) or "You turned in a quest.", "%d quests turned in.")
end

local function OnDied()
    if lastFired.death and Now() - lastFired.death < 10 then return end
    Fire("death", "You died. Lie down for these ones.", "You died %d times.")
end

-- Dungeons ------------------------------------------------------------------
-- A run starts when you zone into a dungeon (or raid, if they count). It counts as
-- finished when you leave alive after killing a boss or spending dungeonMinutes inside.
-- Leaving as a ghost (corpse run) keeps the run going.
local RUN_STALE = 12 * 3600

local function RunMinutes(run)
    local now = WallClock()
    if not now then return 0 end
    return math.max(0, (now - run.enteredAt) / 60)
end

local function RunCounts(run)
    return run.bosses > 0 or RunMinutes(run) >= db.dungeonMinutes
end

local function FinishRun(run)
    charDB.run = nil
    if not RunCounts(run) then return end
    local word = run.kind == "raid" and "Raid" or "Dungeon"
    Fire("dungeon", word .. " finished: " .. run.name, "%d dungeons finished.", true)
end

local function CheckInstance()
    local name, kind, id = InstanceNow()
    local run = charDB.run
    local wall = WallClock()
    if run and wall and wall - run.enteredAt > RUN_STALE then
        charDB.run, run = nil, nil
    end
    local counts = kind == "party" or (kind == "raid" and db.raidsCount)
    if counts then
        if run and (run.id == nil or id == nil or run.id == id) and (run.name == (name or run.name)) then
            return -- still in the same run (reload, corpse run back in)
        end
        if run and not DeadOrGhost() then FinishRun(run) end
        if wall then
            charDB.run = { id = id, name = name or "the dungeon", kind = kind, enteredAt = wall, bosses = 0 }
        end
    elseif run then
        if DeadOrGhost() then return end -- released: the run goes on
        FinishRun(run)
    end
end

local function OnBossKilled()
    if charDB.run then charDB.run.bosses = charDB.run.bosses + 1 end
end

-- Polling: food buffs and the taxi, twice a second ----------------------------
local function Poll()
    local eating = IsEating()
    if eating ~= nil then
        if eating and wasEating == false then OnStartedEating() end
        wasEating = eating
    end
    local taxi = OnTaxi()
    if taxi ~= nil then
        if taxi and wasOnTaxi == false then OnFlightStarted() end
        wasOnTaxi = taxi
    end
end

-- Remember the current state without prompting (login, reload, loading screens).
local function Baseline()
    local eating = IsEating()
    if eating ~= nil then wasEating = eating end
    local taxi = OnTaxi()
    if taxi ~= nil then wasOnTaxi = taxi end
end

-------------------------------------------------------------------------------
-- Options window
-------------------------------------------------------------------------------
local options
local UpdateMinimapButton -- defined under Minimap button

local function StatusText()
    if charDB.paused then return "|cff8f8f99Paused on this character.|r Nothing new is prompted." end
    local n = #queue
    local today = TodayDone()
    return "|cff52dc6bActive.|r Today: " .. FormatNumber(today) .. " reps" ..
        (n > 0 and ("   ·   " .. n .. " waiting") or "")
end

local function SetPaused(on)
    charDB.paused = on and true or false
    if UpdateMinimapButton then UpdateMinimapButton() end
    if RefreshOptions then RefreshOptions() end
    Print(charDB.paused and "paused on this character. Type /fitness on to start again."
        or "active on this character. Get moving!")
end

local function CreateOptions()
    local version = GetVersion()
    local f = CreateWindow("ForeverFitnessOptions", 540, 548, "optionsPosition", 30,
        "Options" .. (version and ("   v" .. version) or ""))
    local controls = {}
    local function Track(c) controls[#controls + 1] = c; return c end
    local function DbCheck(label, key, x, y, tooltip, after)
        local cb = CreateCheckbox(f, label, function() return db[key] end, function(v)
            db[key] = v
            if after then after() end
            RefreshOptions()
        end, tooltip)
        cb:SetPoint("TOPLEFT", f, "TOPLEFT", x, y)
        return Track(cb)
    end

    -- Status line
    local pause = CreateCheckbox(f, "Pause on this character", function() return charDB.paused end,
        function(v) SetPaused(v) end,
        "Stop new prompts on this character (a rest day, or an alt you're just leveling).\nRight-clicking the minimap button does the same.")
    pause:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -46)
    Track(pause)
    f.status = CreateText(f, 11, TEXT_DIM, "RIGHT")
    f.status:SetPoint("TOPRIGHT", f, "TOPRIGHT", -16, -48)

    -- Exercises table
    CreateSectionHeader(f, "Exercises", -78)
    local COL = { name = 16, when = 150, reps = 280, today = 370, total = 450 }
    local function ColHead(text, x, justify, w)
        local fs = CreateText(f, 10, TEXT_DIM, justify)
        fs:SetPoint("TOPLEFT", f, "TOPLEFT", x, -96)
        if w then fs:SetWidth(w) end
        fs:SetText(text)
    end
    ColHead("Exercise", COL.name + 22)
    ColHead("When you", COL.when)
    ColHead("Reps", COL.reps, "CENTER", 70)
    ColHead("Today", COL.today, "RIGHT", 60)
    ColHead("All time", COL.total, "RIGHT", 74)

    f.rows = {}
    for i, kind in ipairs(KINDS) do
        local ex = EXERCISES[kind]
        local y = -112 - (i - 1) * 30
        local row = CreateFrame("Frame", nil, f)
        row:SetPoint("TOPLEFT", f, "TOPLEFT", 10, y)
        row:SetPoint("RIGHT", f, "RIGHT", -10, 0)
        row:SetHeight(26)
        if i % 2 == 1 then
            local bg = row:CreateTexture(nil, "BACKGROUND")
            bg:SetAllPoints(row)
            SetTexColor(bg, ROW_BG)
        end
        local cb = CreateCheckbox(f, ex.name, function() return db.exercises[kind].on end,
            function(v) db.exercises[kind].on = v; RefreshOptions() end,
            "Prompt " .. string.lower(ex.name) .. " when you " .. string.lower(ex.when) .. ".\n\n" .. ex.cue)
        cb:SetPoint("TOPLEFT", f, "TOPLEFT", COL.name, y - 4)
        Track(cb)
        local icon = row:CreateTexture(nil, "ARTWORK")
        icon:SetSize(18, 18)
        icon:SetPoint("LEFT", cb.label, "RIGHT", 6, 0)
        SetIcon(icon, ex.icon)
        local when = CreateText(f, 11, TEXT_DIM)
        when:SetPoint("TOPLEFT", f, "TOPLEFT", COL.when, y - 7)
        when:SetText(string.lower(ex.when))
        local stepper = CreateStepper(f, REPS_MIN, REPS_MAX, function() return db.exercises[kind].reps end,
            function(v) db.exercises[kind].reps = v end,
            "How many " .. string.lower(ex.name) .. " per prompt.\nShift-click to change by 5.")
        stepper:SetPoint("TOPLEFT", f, "TOPLEFT", COL.reps, y - 3)
        Track(stepper)
        local today = CreateText(f, 12, TEXT_MAIN, "RIGHT")
        today:SetPoint("TOPLEFT", f, "TOPLEFT", COL.today, y - 7)
        today:SetWidth(60)
        local total = CreateText(f, 12, ACCENT, "RIGHT")
        total:SetPoint("TOPLEFT", f, "TOPLEFT", COL.total, y - 7)
        total:SetWidth(74)
        -- Hover a row's numbers for this character and skips.
        local hover = CreateFrame("Frame", nil, f)
        hover:SetPoint("TOPLEFT", f, "TOPLEFT", COL.today, y)
        hover:SetSize(COL.total + 74 - COL.today, 26)
        hover:EnableMouse(true)
        hover:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine(ex.name, ACCENT[1], ACCENT[2], ACCENT[3])
            GameTooltip:AddDoubleLine("Today", FormatNumber(db.today.totals[kind].done), 1, 1, 1, 1, 1, 1)
            GameTooltip:AddDoubleLine("This character", FormatNumber(charDB.totals[kind].done), 1, 1, 1, 1, 1, 1)
            GameTooltip:AddDoubleLine("All characters", FormatNumber(db.totals[kind].done), 1, 1, 1, 1, 1, 1)
            GameTooltip:AddDoubleLine("Skipped (all characters)", FormatNumber(db.totals[kind].skipped),
                TEXT_DIM[1], TEXT_DIM[2], TEXT_DIM[3], TEXT_DIM[1], TEXT_DIM[2], TEXT_DIM[3])
            GameTooltip:Show()
        end)
        hover:SetScript("OnLeave", function() GameTooltip:Hide() end)
        f.rows[kind] = { today = today, total = total }
    end

    -- Rules
    CreateSectionHeader(f, "Rules", -270)
    local eatCd = CreateSlider(f, "Push-ups at most every", 0, 30, 1,
        function(v) return v == 0 and "every time" or (v .. " min") end,
        function() return db.eatCooldown end, function(v) db.eatCooldown = v end,
        "Casters drink after nearly every fight. This limits push-up prompts to one per this many minutes.\nSet to 0 for every time you eat or drink.")
    eatCd:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -290)
    Track(eatCd)
    local minutes = CreateSlider(f, "A dungeon counts after", 1, 60, 1, function(v) return v .. " min" end,
        function() return db.dungeonMinutes end, function(v) db.dungeonMinutes = v end,
        "Bird dogs come when you leave a dungeon alive, if you killed a boss there or stayed at least this long.\nDying and running back in doesn't end the run.")
    minutes:SetPoint("TOPLEFT", f, "TOPLEFT", 290, -290)
    Track(minutes)
    DbCheck("Raids count as dungeons", "raidsCount", 16, -336,
        "Leaving a raid gives bird dogs too, by the same rule as dungeons.")
    DbCheck("Wait until combat ends", "hideInCombat", 290, -336,
        "Hide the prompt during combat and bring it back when the fight is over.")

    -- Prompt
    CreateSectionHeader(f, "Prompt", -370)
    DbCheck("Sound", "playSound", 16, -390, "Play the ready-check sound when a prompt appears.")
    DbCheck("Chat line when done", "chatNote", 110, -390,
        "After you click Done, print your new totals in chat (only you see it).")
    DbCheck("Minimap button", "showMinimap", 290, -390,
        "Show the Forever Fitness button on the minimap.\nYou can also type /fitness minimap.",
        function() UpdateMinimapButton() end)

    local move = CreateFlatButton(f, "Move prompt", 104, 22)
    move:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -420)
    move.tooltip = "Show the prompt so you can drag it where you want it."
    move:SetScript("OnClick", function() SetCardMoving(not cardMoving) end)
    f.moveButton = move
    local test = CreateFlatButton(f, "Test prompt", 96, 22)
    test:SetPoint("LEFT", move, "RIGHT", 8, 0)
    test.tooltip = "Show a sample prompt. Done and Skip on it count like a real one."
    test:SetScript("OnClick", function() SlashCmdList.FOREVERFITNESS("test") end)
    local reset = CreateFlatButton(f, "Reset totals", 104, 22)
    reset:SetPoint("TOPRIGHT", f, "TOPRIGHT", -16, -420)
    reset.hoverColor = DANGER
    reset.tooltip = "Set every total back to zero, for all characters.\nClick twice to confirm."
    reset:SetScript("OnClick", function(self)
        if not self.armed then
            self.armed = true
            self.label:SetText("Sure? Click again")
            self:SetWidth(124)
            if C_Timer and C_Timer.After then
                C_Timer.After(4, function()
                    self.armed = nil
                    self.label:SetText("Reset totals")
                    self:SetWidth(104)
                end)
            end
            return
        end
        self.armed = nil
        self.label:SetText("Reset totals")
        self:SetWidth(104)
        db.totals = SanitizeTotals(nil)
        db.today = { date = TodayString(), totals = SanitizeTotals(nil) }
        charDB.totals = SanitizeTotals(nil)
        Print("totals reset to zero.")
        RefreshOptions()
    end)

    f.footer = CreateText(f, 10, TEXT_DIM)
    f.footer:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 16, 40)
    f.footer:SetPoint("RIGHT", f, "RIGHT", -16, 0)
    f.footer:SetText("Hover a row's numbers for this character's totals and skips.\n" ..
        "Not a doctor: stop if anything hurts, and scale the reps to suit you.")
    local cmds = CreateText(f, 10, TEXT_DIM)
    cmds:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 16, 14)
    cmds:SetText("/fitness help for commands")

    function f:Refresh()
        RollToday()
        self.status:SetText(StatusText())
        self.moveButton.label:SetText(cardMoving and "Done" or "Move prompt")
        for _, kind in ipairs(KINDS) do
            local r = self.rows[kind]
            r.today:SetText(FormatNumber(db.today.totals[kind].done))
            r.total:SetText(FormatNumber(db.totals[kind].done))
            local on = db.exercises[kind].on
            r.total:SetAlpha(on and 1 or 0.5)
            r.today:SetAlpha(on and 1 or 0.5)
        end
        for _, c in ipairs(controls) do c:Refresh() end
    end
    f:SetScript("OnShow", function(self) self:Refresh() end)
    f:SetScript("OnHide", function() if cardMoving then SetCardMoving(false) end end)
    return f
end

RefreshOptions = function()
    if options and options:IsShown() then options:Refresh() end
end

local function ToggleOptions()
    if not options then options = CreateOptions() end
    options:SetShown(not options:IsShown())
end

local function OpenOptions()
    if not options then options = CreateOptions() end
    options:Show()
end

local function RegisterSettingsPage()
    local panel = CreateFrame("Frame")
    panel.name = ADDON_TITLE
    local title = CreateText(panel, 16, ACCENT)
    title:SetPoint("TOPLEFT", panel, "TOPLEFT", 16, -16)
    title:SetText(ADDON_TITLE)
    local desc = CreateText(panel, 12, TEXT_MAIN)
    desc:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -10)
    desc:SetText("Real exercise for in-game moments:\n" ..
        "push-ups when you eat or drink, crunches when you take a flight,\n" ..
        "squats when you turn in a quest, bird dogs when you finish a dungeon,\n" ..
        "and dead bugs when you die.\n\n" ..
        "All settings and your totals are in the Forever Fitness window. You can also type /fitness.")
    local open = CreateFlatButton(panel, "Open Options", 120, 24)
    open:SetPoint("TOPLEFT", desc, "BOTTOMLEFT", 0, -14)
    open:SetScript("OnClick", function()
        if not InCombat() and HideUIPanel then
            if SettingsPanel and SettingsPanel:IsShown() then
                pcall(HideUIPanel, SettingsPanel)
            elseif InterfaceOptionsFrame and InterfaceOptionsFrame:IsShown() then
                pcall(HideUIPanel, InterfaceOptionsFrame)
            end
        end
        OpenOptions()
    end)
    if Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory then
        Settings.RegisterAddOnCategory(Settings.RegisterCanvasLayoutCategory(panel, ADDON_TITLE))
    elseif InterfaceOptions_AddCategory then
        InterfaceOptions_AddCategory(panel)
    end
end

-------------------------------------------------------------------------------
-- Minimap button
-------------------------------------------------------------------------------
local minimapButton

local function PositionMinimapButton()
    local angle = math.rad(db.minimapAngle)
    local radius = (Minimap:GetWidth() or 140) / 2 + 10
    minimapButton:ClearAllPoints()
    minimapButton:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * radius, math.sin(angle) * radius)
end

local function CreateMinimapButton()
    if not Minimap or minimapButton then return end
    local b = CreateFrame("Button", "ForeverFitnessMinimapButton", Minimap)
    b:SetSize(31, 31)
    b:SetFrameStrata("MEDIUM")
    b:SetFrameLevel(8)
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b:RegisterForDrag("LeftButton")
    b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
    local bg = b:CreateTexture(nil, "BACKGROUND")
    bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
    bg:SetSize(20, 20)
    bg:SetPoint("TOPLEFT", b, "TOPLEFT", 7, -5)
    local icon = b:CreateTexture(nil, "ARTWORK")
    icon:SetTexture(MEDIA .. "icon")
    icon:SetSize(18, 18)
    icon:SetPoint("TOPLEFT", b, "TOPLEFT", 7, -6)
    b.icon = icon -- button collectors (Keyring, MBB...) read .icon
    local border = b:CreateTexture(nil, "OVERLAY")
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
    border:SetSize(53, 53)
    border:SetPoint("TOPLEFT", b, "TOPLEFT", 0, 0)

    b:SetScript("OnClick", function(_, button)
        if button == "RightButton" then SetPaused(not charDB.paused) else ToggleOptions() end
    end)
    b:SetScript("OnDragStart", function(self)
        self:SetScript("OnUpdate", function()
            local mx, my = Minimap:GetCenter()
            local cx, cy = GetCursorPosition()
            local scale = Minimap:GetEffectiveScale()
            if mx and cx then
                db.minimapAngle = math.deg(math.atan2(cy / scale - my, cx / scale - mx)) % 360
                PositionMinimapButton()
            end
        end)
    end)
    b:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
    b:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:AddLine(ADDON_TITLE, ACCENT[1], ACCENT[2], ACCENT[3])
        GameTooltip:AddLine(StatusText(), 1, 1, 1, true)
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Left-click: options and totals", 1, 1, 1)
        GameTooltip:AddLine("Right-click: " .. (charDB.paused and "resume" or "pause") .. " on this character", 1, 1, 1)
        GameTooltip:AddLine("Drag: move this button", TEXT_DIM[1], TEXT_DIM[2], TEXT_DIM[3])
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    minimapButton = b
end

UpdateMinimapButton = function()
    if not minimapButton then return end
    local icon = minimapButton.icon
    if icon.SetDesaturated then icon:SetDesaturated(charDB.paused) end
    icon:SetAlpha(charDB.paused and 0.6 or 1)
    if db.showMinimap then
        PositionMinimapButton()
        minimapButton:Show()
    else
        minimapButton:Hide()
    end
end

-------------------------------------------------------------------------------
-- Slash commands
-------------------------------------------------------------------------------
local initialized = false

local TEST_ALIASES = {
    eat = "eat", food = "eat", drink = "eat", pushups = "eat", ["push-ups"] = "eat",
    flight = "flight", fly = "flight", taxi = "flight", crunches = "flight",
    quest = "quest", squats = "quest",
    dungeon = "dungeon", raid = "dungeon", birddogs = "dungeon",
    death = "death", die = "death", deadbugs = "death",
}

local function PrintStats()
    RollToday()
    Print("your totals (today / this character / all characters):")
    for _, kind in ipairs(KINDS) do
        print(string.format("  %s: %s / %s / %s", EXERCISES[kind].name,
            FormatNumber(db.today.totals[kind].done), FormatNumber(charDB.totals[kind].done),
            FormatNumber(db.totals[kind].done)))
    end
end

local function PrintHelp()
    Print("commands:")
    print("  /fitness - open the options and totals window")
    print("  /fitness stats - print your totals in chat")
    print("  /fitness on | off - resume or pause on this character")
    print("  /fitness test [eat | flight | quest | dungeon | death] - show a sample prompt")
    print("  /fitness clear - drop every waiting prompt (not counted)")
    print("  /fitness minimap - show or hide the minimap button")
    print("  /fitness reset - reset window and prompt positions")
end

SLASH_FOREVERFITNESS1 = "/fitness"
SLASH_FOREVERFITNESS2 = "/foreverfitness"
SlashCmdList.FOREVERFITNESS = function(msg)
    if not initialized then
        Print("still loading, try again in a moment.")
        return
    end
    local line = string.lower((msg or ""):match("^%s*(.-)%s*$"))
    local cmd, arg = line:match("^(%S*)%s*(.-)$")
    if cmd == "" then
        ToggleOptions()
    elseif cmd == "options" or cmd == "config" or cmd == "settings" then
        OpenOptions()
    elseif cmd == "stats" or cmd == "totals" then
        PrintStats()
    elseif cmd == "on" or cmd == "resume" then
        SetPaused(false)
    elseif cmd == "off" or cmd == "pause" then
        SetPaused(true)
    elseif cmd == "test" then
        local kind = TEST_ALIASES[arg] or KINDS[math.random(#KINDS)]
        Enqueue(kind, "Test: " .. string.lower(EXERCISES[kind].when), "Test: %d waiting.")
    elseif cmd == "clear" then
        local n = #queue
        for i = n, 1, -1 do queue[i] = nil end
        ShowNext()
        RefreshOptions()
        Print(n == 0 and "nothing was waiting." or (n .. " waiting prompt(s) cleared."))
    elseif cmd == "minimap" then
        db.showMinimap = not db.showMinimap
        UpdateMinimapButton()
        RefreshOptions()
        Print(db.showMinimap and "minimap button shown." or "minimap button hidden. Type /fitness minimap to bring it back.")
    elseif cmd == "reset" then
        db.optionsPosition, db.promptPosition = nil, nil
        if options then ApplyFramePosition(options, "optionsPosition", "CENTER", 0, 30) end
        if card then ApplyFramePosition(card, "promptPosition", "TOP", 0, -150) end
        Print("window and prompt positions reset.")
    else
        PrintHelp()
    end
end

-------------------------------------------------------------------------------
-- Events
-------------------------------------------------------------------------------
local eventFrame = CreateFrame("Frame")
local hasQuestTurnedIn = false
local QUEST_DONE_PATTERN -- "(.+) completed." from ERR_QUEST_COMPLETE_S, for clients without QUEST_TURNED_IN

local function TryRegister(event)
    return (pcall(eventFrame.RegisterEvent, eventFrame, event))
end

local function Initialize()
    LoadSaved()
    RollToday()
    hasQuestTurnedIn = TryRegister("QUEST_TURNED_IN")
    if not hasQuestTurnedIn and type(ERR_QUEST_COMPLETE_S) == "string" then
        QUEST_DONE_PATTERN = "^" .. ERR_QUEST_COMPLETE_S:gsub("([%(%)%.%+%-%*%?%[%]%^%$])", "%%%1"):gsub("%%s", "(.+)") .. "$"
        TryRegister("CHAT_MSG_SYSTEM")
    end
    for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "PLAYER_DEAD", "PLAYER_ALIVE",
        "PLAYER_UNGHOST", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "ENCOUNTER_END", "BOSS_KILL" }) do
        TryRegister(e)
    end
    Safe(RegisterSettingsPage)
    Safe(CreateMinimapButton)
    Safe(UpdateMinimapButton)
    pauseUntil = Now() + 3
    Baseline()
    initialized = true
end

local handlers = {
    PLAYER_ENTERING_WORLD = function()
        pauseUntil = Now() + 3
        Baseline()
        CheckInstance()
        if not charDB.hinted then
            charDB.hinted = true
            if C_Timer and C_Timer.After then
                C_Timer.After(5, function()
                    Print("ready! Eat, fly, quest, run dungeons... and move. Type /fitness for options and totals.")
                end)
            end
        end
    end,
    ZONE_CHANGED_NEW_AREA = function() CheckInstance() end,
    PLAYER_DEAD = function() OnDied() end,
    PLAYER_ALIVE = function() CheckInstance() end,
    PLAYER_UNGHOST = function() CheckInstance() end,
    QUEST_TURNED_IN = function(questID) OnQuestTurnedIn(questID) end,
    CHAT_MSG_SYSTEM = function(text)
        if hasQuestTurnedIn or not QUEST_DONE_PATTERN then return end
        text = PlainString(text)
        if text and text:match(QUEST_DONE_PATTERN) then OnQuestTurnedIn(nil) end
    end,
    ENCOUNTER_END = function(_, _, _, _, success)
        if IsSecret(success) then return end
        if success == 1 or success == true then OnBossKilled() end
    end,
    BOSS_KILL = function() OnBossKilled() end,
    PLAYER_REGEN_DISABLED = function()
        if db.hideInCombat and card and card:IsShown() and not cardMoving then card:Hide() end
    end,
    PLAYER_REGEN_ENABLED = function()
        if C_Timer and C_Timer.After then
            C_Timer.After(1, function() Safe(ShowNext) end)
        else
            ShowNext()
        end
    end,
}

eventFrame:RegisterEvent("PLAYER_LOGIN")
eventFrame:SetScript("OnEvent", function(_, event, ...)
    if event == "PLAYER_LOGIN" then
        local ok, err = pcall(Initialize)
        if not ok then Print("failed to load: " .. tostring(err)) end
        return
    end
    if not initialized then return end
    local handler = handlers[event]
    if handler then Safe(handler, ...) end
end)

local elapsed = 0
eventFrame:SetScript("OnUpdate", function(_, dt)
    if not initialized then return end
    elapsed = elapsed + dt
    if elapsed < 0.5 then return end
    elapsed = 0
    Safe(Poll)
end)
