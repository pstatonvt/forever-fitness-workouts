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
        cue = "Hands a little wider than your shoulders, body in one straight line from head to heels: squeeze your stomach and glutes so your hips don't sag or pike. Keep your elbows angled back about 45 degrees, not flared out to the sides, and your neck in line with your back. Lower until your chest nearly touches the floor, then press back up. Too hard? Drop to your knees, or push off a wall or a sturdy counter that won't slide.",
    },
    flight = {
        name = "Crunches", one = "crunch", when = "Take a flight path",
        icon = "Interface\\Icons\\Ability_Mount_Gryphon_01",
        cue = "Lie on your back, knees bent, feet flat, hands crossed on your chest or fingertips lightly behind your ears. Keep your lower back on the floor and a fist's space between your chin and chest. Breathe out and slowly curl just your head and shoulder blades off the floor using your stomach, never pulling on your neck. Pause, then lower with control. No jerking or swinging up.",
    },
    quest = {
        name = "Squats", one = "squat", when = "Turn in a quest",
        icon = "Interface\\Icons\\INV_Scroll_03",
        cue = "Stand with feet about shoulder-width apart, toes turned out slightly, whole foot flat on the floor. Push your hips back and bend your knees as if sitting into a chair, chest up, back straight, knees in line with your toes and not caving inward. Go only as low as you can while keeping your heels down and back straight, up to thighs level with the floor. Press up through your whole foot. Need support? Hold a sturdy chair, or sit down to a chair and stand back up.",
    },
    dungeon = {
        name = "Bird dogs", one = "bird dog", when = "Finish a dungeon",
        icon = "Interface\\Icons\\INV_Misc_Bone_HumanSkull_01",
        cue = "Start on hands and knees, hands under shoulders, knees under hips, back flat; tighten your stomach as if bracing for a poke. Slowly reach one arm forward and the opposite leg straight back, only as high as your body (no higher), keeping your hips level and your lower back from arching. Hold for a breath, bring them back, then switch. Too wobbly? Move just an arm or just a leg. Each side counts as one.",
    },
    death = {
        name = "Dead bugs", one = "dead bug", when = "Die",
        icon = "Interface\\Icons\\Ability_Rogue_FeignDeath",
        cue = "Lie on your back, arms pointing at the ceiling, knees bent at 90 degrees above your hips. Gently flatten your lower back into the floor and keep it there the whole time. Breathe out as you slowly lower one arm behind your head and the opposite leg toward the floor, only as far as your back stays flat, then return and switch. Too hard? Keep the knee bent and just tap your heel to the floor. Each side counts as one.",
    },
}

-- One color per exercise for the day breakdown, stacked in KINDS order (checked
-- for color-blind separation and contrast against the dark panel).
local KIND_COLORS = {
    eat = { 0.200, 0.549, 0.929 },     -- blue
    flight = { 0.906, 0.400, 0.141 },  -- orange
    quest = { 0.000, 0.659, 0.533 },   -- aqua
    dungeon = { 0.824, 0.557, 0.020 }, -- yellow
    death = { 0.886, 0.302, 0.545 },   -- magenta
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
    holdInDungeons = true, -- inside dungeons, raids and battlegrounds, prompts go to the skipped pile
    hourlyReminder = true, -- once an hour, a reminder when workouts are waiting
    activityView = "week", -- "week" bars or the "year" calendar in the window
}
local BOOLEANS = { "raidsCount", "playSound", "hideInCombat", "chatNote", "showMinimap", "holdInDungeons",
    "hourlyReminder" }
local LIMITS = { eatCooldown = { 0, 30 }, dungeonMinutes = { 1, 60 } }
local REPS_MIN, REPS_MAX, REPS_DEFAULT = 1, 100, 10
local QUEUE_MAX_REPS = 500
local DAYS_KEPT = 400 -- days of history (week chart, today, this week)
-- Per character: ForeverFitnessCharDB = { paused, totals, run, hinted, queue, skipped }

local db, charDB
-- Waiting exercises: { kind, reps, events, reason, counted }; saved per character.
-- counted = reps already added to the "skipped" totals (they came from the pile).
local queue = {}
-- The skipped pile: exercises put off for later, same shape. Done later, they move
-- from "skipped" to "done" in the totals.
local pile = {}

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

local function IsDayKey(k)
    return type(k) == "string" and k:match("^%d%d%d%d%-%d%d%-%d%d$") ~= nil
end

-- { eat = n, ... } reps done that day, whole and non-negative.
local function SanitizeDay(t)
    if type(t) ~= "table" then t = {} end
    local clean = {}
    for _, kind in ipairs(KINDS) do
        clean[kind] = IsNumber(t[kind]) and math.max(0, math.floor(t[kind])) or 0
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
    if d.activityView ~= "week" and d.activityView ~= "year" then d.activityView = DEFAULTS.activityView end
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
    -- days["2026-12-11"] = { eat = reps done, ... }
    local days = {}
    if type(d.days) == "table" then
        for k, v in pairs(d.days) do
            if IsDayKey(k) then days[k] = SanitizeDay(v) end
        end
    end
    -- Builds before 1.0.0 kept only "today".
    if type(d.today) == "table" and IsDayKey(d.today.date) and not days[d.today.date] and type(d.today.totals) == "table" then
        local t = SanitizeTotals(d.today.totals)
        local day = SanitizeDay(nil)
        for _, kind in ipairs(KINDS) do day[kind] = t[kind].done end
        days[d.today.date] = day
    end
    d.today = nil
    local keys = {}
    for k in pairs(days) do keys[#keys + 1] = k end
    table.sort(keys)
    for i = 1, #keys - DAYS_KEPT do days[keys[i]] = nil end
    d.days = days
    d.since = IsDayKey(d.since) and d.since or keys[1]
    d.promptPosition = SanitizePosition(d.promptPosition)
    d.optionsPosition = SanitizePosition(d.optionsPosition)
    d.sharePosition = SanitizePosition(d.sharePosition)
    -- This computer's ID, so its exports are told apart from others'.
    if type(d.deviceId) ~= "string" or not d.deviceId:match("^[0-9a-z]+$") or #d.deviceId < 6 or #d.deviceId > 12 then
        local chars, id = "0123456789abcdefghijklmnopqrstuvwxyz", ""
        -- Random, with the clock mixed in in case the random numbers repeat.
        local mix = (type(time) == "function" and time() or 0) + math.floor((GetTime and GetTime() or 0) * 1000)
        for _ = 1, 8 do
            local n = (math.random(0, 35) + mix) % 36 + 1
            mix = math.floor(mix / 7)
            id = id .. chars:sub(n, n)
        end
        d.deviceId = id
    end
    -- imported[id] = { label, at, totals, days }: other computers' progress,
    -- as of their latest export. Kept apart from this computer's own.
    local imported = {}
    if type(d.imported) == "table" then
        for id, dev in pairs(d.imported) do
            if type(id) == "string" and id:match("^[0-9a-z]+$") and id ~= d.deviceId and type(dev) == "table"
                and IsNumber(dev.at) then
                local devDays = {}
                if type(dev.days) == "table" then
                    for k, v in pairs(dev.days) do
                        if IsDayKey(k) then devDays[k] = SanitizeDay(v) end
                    end
                end
                imported[id] = {
                    label = type(dev.label) == "string" and dev.label:sub(1, 24) or "",
                    at = dev.at,
                    totals = SanitizeTotals(dev.totals),
                    days = devDays,
                }
            end
        end
    end
    d.imported = imported
end

-- Waiting exercises survive /reload and logout: valid kinds only, one entry each.
local function SanitizeQueue(list)
    local q, seen = {}, {}
    if type(list) == "table" then
        for _, e in ipairs(list) do
            if type(e) == "table" and EXERCISES[e.kind] and not seen[e.kind] and IsNumber(e.reps) then
                seen[e.kind] = true
                local reps = Clamp(math.floor(e.reps), 1, QUEUE_MAX_REPS)
                q[#q + 1] = {
                    kind = e.kind,
                    reps = reps,
                    events = IsNumber(e.events) and math.max(1, math.floor(e.events)) or 1,
                    reason = type(e.reason) == "string" and e.reason:sub(1, 120) or nil,
                    counted = IsNumber(e.counted) and Clamp(math.floor(e.counted), 0, reps) or 0,
                }
            end
        end
    end
    return q
end

local function SanitizeCharDB(c)
    if type(c.paused) ~= "boolean" then c.paused = false end
    if type(c.hinted) ~= "boolean" then c.hinted = nil end
    c.totals = SanitizeTotals(c.totals)
    c.queue = SanitizeQueue(c.queue)
    c.skipped = SanitizeQueue(c.skipped)
    c.runAdded = SanitizeQueue(c.runAdded) -- saved during this dungeon run, for the summary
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
            finalBoss = type(r.finalBoss) == "string" and r.finalBoss:sub(1, 80) or nil,
            leftAt = IsNumber(r.leftAt) and r.leftAt or nil,
            groupSecs = IsNumber(r.groupSecs) and math.max(0, r.groupSecs) or 0,
            done = r.done == true or nil,
        }
    end
    local l = c.lastRun
    if type(l) ~= "table" or not IsNumber(l.at) then
        c.lastRun = nil
    else
        c.lastRun = { at = l.at, id = IsNumber(l.id) and l.id or nil,
            name = type(l.name) == "string" and l.name:sub(1, 80) or nil }
    end
end

local function LoadSaved()
    if type(ForeverFitnessDB) ~= "table" then ForeverFitnessDB = {} end
    db = ForeverFitnessDB
    SanitizeDB(db)
    if type(ForeverFitnessCharDB) ~= "table" then ForeverFitnessCharDB = {} end
    charDB = ForeverFitnessCharDB
    SanitizeCharDB(charDB)
    queue = charDB.queue
    pile = charDB.skipped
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

-- The full-party rule for dungeons: its numbers and functions.
local Group = { SIZE = 5, MINUTES = 30, REENTER_GRACE = 15 * 60 }

-- People in your group, you included; 0 when you're on your own.
function Group.Size()
    if GetNumGroupMembers then
        local ok, n = pcall(GetNumGroupMembers)
        if ok and IsNumber(n) and not IsSecret(n) then return n end
    end
    if GetNumPartyMembers then -- older clients count the others only
        local ok, n = pcall(GetNumPartyMembers)
        if ok and IsNumber(n) and not IsSecret(n) then return n > 0 and n + 1 or 0 end
    end
    return 0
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
local UpdateMinimapButton -- defined under Minimap button

local DAY = 86400

local function DayKey(t)
    if type(date) ~= "function" then return nil end
    local ok, s = pcall(date, "%Y-%m-%d", t)
    return ok and IsDayKey(s) and s or nil
end

local function TodayKey()
    local now = WallClock()
    return now and DayKey(now) or nil
end

-- Day keys for the last `weeks` calendar weeks, Monday first, ending with this
-- Sunday, and today's position in the list; nil when the clock can't be read.
local function CalendarKeys(weeks)
    local now = WallClock()
    if not now or type(date) ~= "function" or type(time) ~= "function" then return nil end
    local ok, t = pcall(date, "*t", now)
    if not ok or type(t) ~= "table" or not IsNumber(t.wday) then return nil end
    local back = (t.wday + 5) % 7 -- days since Monday (wday 1 = Sunday)
    local ok2, noon = pcall(time, { year = t.year, month = t.month, day = t.day, hour = 12 })
    if not ok2 or not IsNumber(noon) then return nil end
    local first = (weeks - 1) * 7 + back -- days from the first Monday to today
    local keys = {}
    for i = 1, weeks * 7 do keys[i] = DayKey(noon + (i - 1 - first) * DAY) end
    return keys, first + 1
end

-- The 7 day keys of this week, Monday first, and today's position (1-7); nil when unknown.
local function WeekKeys()
    return CalendarKeys(1)
end

-- Reps done on one day; kind nil = every exercise.
-- Includes other computers' imported progress for that date.
local function DayDone(key, kind)
    if not key then return 0 end
    local n = 0
    local day = db.days[key]
    if day then
        if kind then n = day[kind] else for _, k in ipairs(KINDS) do n = n + day[k] end end
    end
    for _, dev in pairs(db.imported) do
        day = dev.days[key]
        if day then
            if kind then n = n + day[kind] else for _, k in ipairs(KINDS) do n = n + day[k] end end
        end
    end
    return n
end

local function TodayDone(kind)
    return DayDone(TodayKey(), kind)
end

local function WeekDone(kind)
    local keys = WeekKeys()
    if not keys then return 0 end
    local n = 0
    for _, key in ipairs(keys) do n = n + DayDone(key, kind) end
    return n
end

-- Workout days: in the last 365 days, this month, and streaks of days in a row
-- (today not done yet doesn't break the current streak).
local function ActivityStats()
    local s = { year = 0, month = 0, streak = 0, best = 0 }
    local keys, today = CalendarKeys(58) -- covers the 400 days kept
    if not keys then return s end
    local month = keys[today] and keys[today]:sub(1, 7)
    local run = 0
    for i = 1, today do
        local active = DayDone(keys[i]) > 0
        if active then
            if i > today - 365 then s.year = s.year + 1 end
            if month and keys[i]:sub(1, 7) == month then s.month = s.month + 1 end
            run = run + 1
            if run > s.best then s.best = run end
        else
            run = 0
        end
    end
    local i = today
    if DayDone(keys[i]) == 0 then i = i - 1 end
    while i >= 1 and DayDone(keys[i]) > 0 do
        s.streak = s.streak + 1
        i = i - 1
    end
    return s
end

-- field: "done" (default) or "skipped"; kind nil = every exercise. This
-- computer plus every imported one.
local function LifetimeDone(kind, field)
    field = field or "done"
    local n = 0
    for _, k in ipairs(KINDS) do
        if not kind or k == kind then
            n = n + db.totals[k][field]
            for _, dev in pairs(db.imported) do n = n + dev.totals[k][field] end
        end
    end
    return n
end

local function Record(kind, reps, done)
    local field = done and "done" or "skipped"
    db.totals[kind][field] = db.totals[kind][field] + reps
    charDB.totals[kind][field] = charDB.totals[kind][field] + reps
    local key = TodayKey()
    if done and key then
        db.days[key] = db.days[key] or SanitizeDay(nil)
        db.days[key][kind] = db.days[key][kind] + reps
        db.since = db.since or key
    end
    if RefreshOptions then RefreshOptions() end
end

-- Reps that were counted as skipped and then done after all.
local function Unskip(kind, reps)
    if reps <= 0 then return end
    db.totals[kind].skipped = math.max(0, db.totals[kind].skipped - reps)
    charDB.totals[kind].skipped = math.max(0, charDB.totals[kind].skipped - reps)
end

-- Adds an exercise to a list (queue or pile), merging with the same exercise.
local function MergeInto(list, kind, reps, events, reason, counted)
    for _, e in ipairs(list) do
        if e.kind == kind then
            local total = e.reps + reps
            e.reps = math.min(QUEUE_MAX_REPS, total)
            e.counted = math.min(e.reps, (e.counted or 0) + counted)
            e.events = e.events + events
            e.reason = reason
            return e
        end
    end
    local e = { kind = kind, reps = math.min(QUEUE_MAX_REPS, reps), events = events, reason = reason }
    e.counted = math.min(e.reps, counted)
    list[#list + 1] = e
    return e
end

local function PileReps()
    local n = 0
    for _, e in ipairs(pile) do n = n + e.reps end
    return n
end

-- "3 exercises, 40 reps"
local function PileSummary()
    local n = #pile
    return n .. (n == 1 and " exercise, " or " exercises, ") .. FormatNumber(PileReps()) .. " reps"
end

-- Puts an exercise on the skipped pile. Reps not yet counted as skipped are
-- counted now, so the "Skipped" total always matches what you put off.
local function AddToPile(entry)
    local fresh = entry.reps - (entry.counted or 0)
    if fresh > 0 then Record(entry.kind, fresh, false) end
    local events = entry.events or 1
    local merged = MergeInto(pile, entry.kind, entry.reps, events, nil, entry.reps)
    merged.reason = merged.events == 1 and (entry.reason or EXERCISES[entry.kind].when)
        or string.format("Saved from earlier: %d prompts.", merged.events)
    if UpdateMinimapButton then UpdateMinimapButton() end
    if RefreshOptions then RefreshOptions() end
end

-- Once a session, after a skip: where skipped exercises go.
local skipHinted = false
local function SkipHint()
    if skipHinted then return end
    skipHinted = true
    Print("saved to your skipped workouts. When you're ready, click the minimap button and Start skipped workouts, or type /fitness skipped.")
end

-- "Dec 11, 2026" from "2026-12-11".
local MONTHS = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" }
local function NiceDate(key)
    local y, m, d = (key or ""):match("^(%d+)-(%d+)-(%d+)$")
    if not y then return nil end
    return (MONTHS[tonumber(m)] or m) .. " " .. tonumber(d) .. ", " .. y
end

-------------------------------------------------------------------------------
-- Sharing progress between computers
-- Each computer keeps its own history by date. An export holds this computer's
-- history plus any it has imported, each under its computer's ID. Importing
-- stores the others next to yours, never on top: a newer export from the same
-- computer replaces its copy, an older or identical one changes nothing, and
-- your own history is never touched. So nothing is counted twice.
--
-- Format (short enough for a chat message, no "|" which WoW treats as code):
--   FF1;D=<id>,<label>,<time>;T=<done,skipped x5>;<day>=<eat,flight,quest,dungeon,death>;...;#<check>
-- Numbers in base 36, zeros left empty, day = days since 1970-01-01.
-------------------------------------------------------------------------------
local Sync = { MAX_DEVICES = 20, B36 = "0123456789abcdefghijklmnopqrstuvwxyz" }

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

local function AddDevice(out, id, label, at, totals, days)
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
        for _, kind in ipairs(KINDS) do n = n + day[kind] end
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

local function SplitValues(val, count)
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
            local v = SplitValues(val, 10)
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
local SHARE_HELP = {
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

-------------------------------------------------------------------------------
-- The prompt card and its queue
-------------------------------------------------------------------------------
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

local READY_TEX = "Interface\\RaidFrame\\ReadyCheck-Ready"
local NOT_READY_TEX = "Interface\\RaidFrame\\ReadyCheck-NotReady"
local SINGLE_W, LIST_W = 420, 470
local LIST_TOP, LIST_BOTTOM, ROW_GAP = 44, 48, 4
local SAFETY_NOTE = "\n|cff9a9a9eStop if you feel sharp pain, dizziness or chest pain.|r"
local CUE_TOP = 84 -- where the instructions start on the single card

-- Height of wrapped text, with a floor for clients that answer 0 before layout.
local function TextHeight(fs, lines)
    local h = fs:GetStringHeight()
    if not IsNumber(h) or h < 1 then h = 12 * (lines or 3) end
    return math.ceil(h)
end

local function QueueReps()
    local n = 0
    for _, e in ipairs(queue) do n = n + e.reps end
    return n
end

local function DoneNote(entry)
    if not db.chatNote then return end
    Print(string.format("+%d %s. Today: %s reps. All time: %s %s.", entry.reps,
        RepWord(entry.kind, entry.reps), FormatNumber(TodayDone()),
        FormatNumber(LifetimeDone(entry.kind)), string.lower(EXERCISES[entry.kind].name)))
end

-- A small square button showing a texture (the ready-check tick or cross).
local function CreateIconButton(parent, texture, color, tooltip)
    local b = CreateFlatButton(parent, "", 26, 26)
    b.hoverColor = color
    b.tooltip = tooltip
    local t = b:CreateTexture(nil, "ARTWORK")
    t:SetSize(16, 16)
    t:SetPoint("CENTER", b, "CENTER", 0, 0)
    t:SetTexture(texture)
    b.tex = t
    return b
end

-- "HOW TO" with a small down arrow that pulses gently while the instructions
-- are folded away. Click to open them; click again to fold them up.
local ARROW_DOWN = "Interface\\Buttons\\Arrow-Down-Up"
local ARROW_UP = "Interface\\Buttons\\Arrow-Up-Up"
local function CreateHowToggle(parent, size, onClick)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(90, size + 8)
    b.label = CreateText(b, size, ACCENT)
    b.label:SetPoint("LEFT", b, "LEFT", 0, 0)
    b.label:SetText("HOW TO")
    b.arrow = b:CreateTexture(nil, "ARTWORK")
    b.arrow:SetSize(size + 4, size + 4)
    b.arrow:SetPoint("LEFT", b.label, "RIGHT", 4, -2)
    b.arrow:SetVertexColor(ACCENT[1], ACCENT[2], ACCENT[3])
    b.pulse = 0
    function b:SetOpen(open)
        self.open = open and true or false
        self.arrow:SetTexture(self.open and ARROW_UP or ARROW_DOWN)
        self.arrow:SetPoint("LEFT", self.label, "RIGHT", 4, self.open and 1 or -2)
        self.tooltip = self.open and "Hide the instructions." or "Show how to do it."
        self.arrow:SetAlpha(self.open and 0.8 or 0.5)
        self.label:SetAlpha(self.open and 1 or 0.75)
    end
    -- A slow fade in and out, only while folded and not hovered.
    b:SetScript("OnUpdate", function(self, elapsed)
        if self.open or self.hover then return end
        self.pulse = (self.pulse + (elapsed or 0)) % 2
        self.arrow:SetAlpha(0.3 + 0.55 * (0.5 - 0.5 * math.cos(self.pulse * math.pi)))
    end)
    b:SetScript("OnEnter", function(self)
        self.hover = true
        self.arrow:SetAlpha(1)
        self.label:SetAlpha(1)
        ShowTooltip(self, self.tooltip)
    end)
    b:SetScript("OnLeave", function(self)
        self.hover = false
        self:SetOpen(self.open)
        GameTooltip:Hide()
    end)
    b:SetScript("OnClick", function(self) Safe(function() onClick(self) end) end)
    b:SetOpen(false)
    return b
end

local function StyleGoodButton(b)
    b.restColor = GOOD
    b.hoverColor = GOOD
    SetTexColor(b.borderTex, GOOD)
    b.label:SetTextColor(GOOD[1], GOOD[2], GOOD[3])
end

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

    ---------------------------------------------------------------------------
    -- Single view: one exercise, big
    ---------------------------------------------------------------------------
    local single = CreateFrame("Frame", nil, f)
    single:SetAllPoints(f)
    f.singleView = single

    local iconFrame = CreateFrame("Frame", nil, single)
    iconFrame:SetSize(50, 50)
    iconFrame:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -14)
    AddBackdrop(iconFrame, PANEL_BORDER, PANEL_BORDER)
    f.icon = iconFrame:CreateTexture(nil, "ARTWORK")
    f.icon:SetPoint("TOPLEFT", iconFrame, "TOPLEFT", 1, -1)
    f.icon:SetPoint("BOTTOMRIGHT", iconFrame, "BOTTOMRIGHT", -1, 1)

    f.title = CreateText(single, 20, ACCENT, "LEFT", "OUTLINE")
    f.title:SetPoint("TOPLEFT", iconFrame, "TOPRIGHT", 12, -2)
    f.reason = CreateText(single, 11, TEXT_MAIN)
    f.reason:SetPoint("TOPLEFT", f.title, "BOTTOMLEFT", 0, -5)
    f.reason:SetPoint("RIGHT", f, "RIGHT", -92, 0)
    f.reason:SetWordWrap(false)
    local cueLine = single:CreateTexture(nil, "ARTWORK")
    cueLine:SetHeight(1)
    cueLine:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -CUE_TOP + 8)
    cueLine:SetPoint("TOPRIGHT", f, "TOPRIGHT", -14, -CUE_TOP + 8)
    cueLine:SetColorTexture(1, 1, 1, 0.08)
    -- Which exercises have their instructions open. Folded by default;
    -- forgotten once the card is answered and empty.
    f.howOpen = {}
    f.cueHead = CreateHowToggle(single, 10, function()
        local kind = queue[1] and queue[1].kind
        if not kind or f.workout then return end
        f.howOpen[kind] = not f.howOpen[kind]
        f:Refill()
    end)
    f.cueHead:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -CUE_TOP + 4)
    f.cue = CreateText(single, 12, TEXT_MAIN)
    f.cue:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -CUE_TOP - 16)
    f.cue:SetWidth(SINGLE_W - 32)
    f.cue:SetWordWrap(true)
    if f.cue.SetJustifyV then f.cue:SetJustifyV("TOP") end

    local done = CreateFlatButton(single, "Done", 70, 26)
    done:SetPoint("TOPRIGHT", f, "TOPRIGHT", -12, -24)
    StyleGoodButton(done)
    done.tooltip = "I did them. Adds them to your totals."
    f.doneButton = done
    local skip = CreateFlatButton(single, "Skip", 70, 22)
    skip:SetPoint("TOP", done, "BOTTOM", 0, -6)
    skip.hoverColor = DANGER
    skip.tooltip = "Not now. Saved to your skipped workouts to do later\n(counted as skipped until you do them)."
    f.skipButton = skip

    local oneSet = CreateFlatButton(single, "Set", 40, 26)
    oneSet:SetPoint("RIGHT", done, "LEFT", -6, 0)
    StyleGoodButton(oneSet)
    oneSet:SetScript("OnClick", function()
        if cardMoving then SetCardMoving(false) else Safe(function() f:DoSet(1) end) end
    end)
    oneSet:Hide()
    f.setButton = oneSet

    -- While it's being moved, either button just finishes the move.
    done:SetScript("OnClick", function()
        if cardMoving then SetCardMoving(false) else Safe(function() f:Answer(1, true) end) end
    end)
    skip:SetScript("OnClick", function()
        if cardMoving then SetCardMoving(false) else Safe(function() f:Answer(1, false) end) end
    end)

    ---------------------------------------------------------------------------
    -- Workout view: everything waiting, done in any order
    ---------------------------------------------------------------------------
    local list = CreateFrame("Frame", nil, f)
    list:SetAllPoints(f)
    list:Hide()
    f.listView = list

    f.listTitle = CreateText(list, 18, ACCENT, "LEFT", "OUTLINE")
    f.listTitle:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -12)
    f.listTitle:SetText("WORKOUT")
    f.listSub = CreateText(list, 11, TEXT_DIM, "RIGHT")
    f.listSub:SetPoint("TOPRIGHT", f, "TOPRIGHT", -42, -16)
    local close = CreateFlatButton(list, "X", 20, 20)
    close:SetPoint("TOPRIGHT", f, "TOPRIGHT", -12, -12)
    close.hoverColor = DANGER
    close.tooltip = "Close for now. What's left waits for later (not counted as skipped):\nStart skipped workouts in the minimap window, or /fitness skipped."
    close:SetScript("OnClick", function() Safe(function() f:CloseList() end) end)
    f.closeButton = close

    f.rows = {}
    for i = 1, #KINDS do -- the queue holds at most one entry per exercise
        local row = CreateFrame("Frame", nil, list)
        row:SetWidth(LIST_W - 16)
        row:EnableMouse(true)
        -- Dragging a row moves the whole prompt.
        row:RegisterForDrag("LeftButton")
        row:SetScript("OnDragStart", function() f:StartMoving() end)
        row:SetScript("OnDragStop", function() f:GetScript("OnDragStop")(f) end)
        local bg = row:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints(row)
        SetTexColor(bg, ROW_BG)
        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.icon:SetSize(28, 28)
        row.icon:SetPoint("TOPLEFT", row, "TOPLEFT", 6, -6)
        row.name = CreateText(row, 13, TEXT_MAIN, "LEFT", "OUTLINE")
        row.name:SetPoint("TOPLEFT", row, "TOPLEFT", 42, -6)
        row.reason = CreateText(row, 10, TEXT_DIM)
        row.reason:SetPoint("LEFT", row.name, "RIGHT", 8, 0)
        row.reason:SetWordWrap(false)
        row.how = CreateHowToggle(row, 9, function()
            local entry = queue[row.index]
            if not entry then return end
            f.howOpen[entry.kind] = not f.howOpen[entry.kind]
            f:Refill()
        end)
        row.how:SetPoint("TOPLEFT", row, "TOPLEFT", 42, -21)
        row.cue = CreateText(row, 11, { 0.80, 0.80, 0.82 })
        row.cue:SetPoint("TOPLEFT", row, "TOPLEFT", 42, -40)
        row.cue:SetWidth(LIST_W - 16 - 42 - 68)
        row.cue:SetWordWrap(true)
        if row.cue.SetJustifyV then row.cue:SetJustifyV("TOP") end
        row.skip = CreateIconButton(row, NOT_READY_TEX, DANGER, "Not now: save it to your skipped workouts for later.")
        row.skip:SetPoint("TOPRIGHT", row, "TOPRIGHT", -4, -6)
        row.done = CreateIconButton(row, READY_TEX, GOOD, "Done! Check it off.")
        row.done:SetPoint("RIGHT", row.skip, "LEFT", -4, 0)
        StyleGoodButton(row.done)
        row.done:SetScript("OnClick", function() Safe(function() f:Answer(row.index, true) end) end)
        row.skip:SetScript("OnClick", function() Safe(function() f:Answer(row.index, false) end) end)
        -- One set at a time, for big piles: 70 squats as 7 sets of 10.
        row.set = CreateFlatButton(row, "Set", 40, 26)
        row.set:SetPoint("RIGHT", row.done, "LEFT", -4, 0)
        StyleGoodButton(row.set)
        row.set:SetScript("OnClick", function() Safe(function() f:DoSet(row.index) end) end)
        f.rows[i] = row
    end

    local allDone = CreateFlatButton(list, "All done", 90, 24)
    allDone:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 16, 12)
    StyleGoodButton(allDone)
    allDone.tooltip = "I did the whole workout. Checks off everything."
    allDone:SetScript("OnClick", function() Safe(function() f:AnswerAll(true) end) end)
    f.allDoneButton = allDone
    local skipAll = CreateFlatButton(list, "Skip all", 80, 24)
    skipAll:SetPoint("LEFT", allDone, "RIGHT", 8, 0)
    skipAll.hoverColor = DANGER
    skipAll.tooltip = "Not now. Everything left goes to your skipped workouts for later."
    skipAll:SetScript("OnClick", function() Safe(function() f:AnswerAll(false) end) end)
    f.skipAllButton = skipAll
    local round = CreateFlatButton(list, "Round done", 96, 24)
    round:SetPoint("LEFT", skipAll, "RIGHT", 8, 0)
    StyleGoodButton(round)
    round.tooltip = "Did one set of each exercise. Checks those off and keeps the rest for the next round.\nA set is each exercise's usual prompt size (set under Exercises)."
    round:SetScript("OnClick", function() Safe(function() f:DoRound() end) end)
    f.roundButton = round
    local hint = CreateText(list, 10, TEXT_DIM, "RIGHT")
    hint:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -14, 19)
    hint:SetText("Do them in any order.")
    f.listHint = hint

    ---------------------------------------------------------------------------
    f:RegisterForDrag("LeftButton")
    -- Drag it anywhere, any time (grab it away from the buttons). Where you
    -- leave it is saved and it comes back there every time.
    f:SetScript("OnDragStart", function(self) self:StartMoving() end)
    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        SaveFramePosition(self, "promptPosition")
        ApplyFramePosition(self, "promptPosition", "TOP", 0, -150)
    end)

    function f:FillSingle(entry)
        self.workout = false
        self.listView:Hide()
        self.singleView:Show()
        local ex = EXERCISES[entry.kind]
        SetIcon(self.icon, ex.icon)
        self.title:SetText(entry.reps .. " " .. string.upper(RepWord(entry.kind, entry.reps)))
        local setReps = self.SetReps(entry.kind)
        local sets = math.ceil(entry.reps / setReps)
        if sets > 1 and not cardMoving then
            self.reason:SetText(sets .. " sets of " .. setReps .. "  ·  " .. (entry.reason or ex.when))
            self.reason:SetPoint("RIGHT", self, "RIGHT", -138, 0)
            self.setButton.tooltip = "Did one set: checks off " .. setReps .. " " .. RepWord(entry.kind, setReps) ..
                " and keeps the other " .. (entry.reps - setReps) .. " for later."
            self.setButton:Show()
        else
            self.reason:SetText(entry.reason or ex.when)
            self.reason:SetPoint("RIGHT", self, "RIGHT", -92, 0)
            self.setButton:Hide()
        end
        self.cue:SetText(ex.cue .. SAFETY_NOTE)
        local open = self.howOpen[entry.kind] and true or false
        self.cueHead:SetOpen(open)
        if open then
            -- Grow to fit the whole instructions: no cut-off text, no scrolling.
            self.cue:Show()
            self:SetSize(SINGLE_W, CUE_TOP + 16 + TextHeight(self.cue, 4) + 14)
        else
            self.cue:Hide()
            self:SetSize(SINGLE_W, CUE_TOP + 22)
        end
    end

    function f:FillList()
        self.workout = true
        self.singleView:Hide()
        self.listView:Show()
        local n = #queue
        self.listSub:SetText(n .. (n == 1 and " exercise" or " exercises") .. "  ·  " .. QueueReps() .. " reps")
        local y = LIST_TOP
        for i, row in ipairs(self.rows) do
            local entry = queue[i]
            row.index = i
            if entry then
                local ex = EXERCISES[entry.kind]
                SetIcon(row.icon, ex.icon)
                row.name:SetText(entry.reps .. " " .. string.upper(RepWord(entry.kind, entry.reps)))
                local setReps = self.SetReps(entry.kind)
                local sets = math.ceil(entry.reps / setReps)
                row.reason:ClearAllPoints()
                row.reason:SetPoint("LEFT", row.name, "RIGHT", 8, 0)
                if sets > 1 then
                    row.reason:SetPoint("RIGHT", row, "RIGHT", -114, 0)
                    row.reason:SetText(sets .. " sets of " .. setReps .. "  ·  " .. (entry.reason or ex.when))
                    row.set.tooltip = "Did one set: checks off " .. setReps .. " " .. RepWord(entry.kind, setReps) ..
                        " and keeps the other " .. (entry.reps - setReps) .. " for later."
                    row.set:Show()
                else
                    row.reason:SetPoint("RIGHT", row, "RIGHT", -70, 0)
                    row.reason:SetText(entry.reason or ex.when)
                    row.set:Hide()
                end
                row.cue:SetText(ex.cue .. SAFETY_NOTE)
                local open = self.howOpen[entry.kind] and true or false
                row.how:SetOpen(open)
                local h = 40
                if open then
                    row.cue:Show()
                    h = 40 + TextHeight(row.cue, 4) + 8
                else
                    row.cue:Hide()
                end
                row:SetHeight(h)
                row:ClearAllPoints()
                row:SetPoint("TOPLEFT", self, "TOPLEFT", 8, -y)
                y = y + h + ROW_GAP
                row:Show()
            else
                row:Hide()
            end
        end
        local rounds = self:RoundsLeft()
        if rounds > 1 then
            self.roundButton:Show()
            self.listHint:SetText(rounds .. " rounds to go")
        else
            self.roundButton:Hide()
            self.listHint:SetText("Do them in any order.")
        end
        self:SetSize(LIST_W, y - ROW_GAP + LIST_BOTTOM)
    end

    -- A set is the exercise's usual prompt size.
    function f.SetReps(kind)
        local reps = db.exercises[kind] and db.exercises[kind].reps
        return (IsNumber(reps) and reps >= 1) and math.floor(reps) or 10
    end

    function f:RoundsLeft()
        local most = 0
        for _, e in ipairs(queue) do most = math.max(most, math.ceil(e.reps / self.SetReps(e.kind))) end
        return most
    end

    -- Checks off one set of queue[index]; returns the reps done. The last set
    -- takes the exercise off the list.
    function f:TakeSet(index)
        local entry = queue[index]
        if not entry then return 0 end
        local set = math.min(entry.reps, self.SetReps(entry.kind))
        local unskip = math.min(entry.counted or 0, set)
        Record(entry.kind, set, true)
        Unskip(entry.kind, unskip)
        entry.counted = (entry.counted or 0) - unskip
        entry.reps = entry.reps - set
        if entry.reps <= 0 then table.remove(queue, index) end
        return set
    end

    function f:AfterSets()
        if #queue == 0 then
            self.workout = false
            self.howOpen = {}
            self:Hide()
        else
            self:Refill()
        end
        if RefreshOptions then RefreshOptions() end
    end

    function f:DoSet(index)
        local entry = queue[index]
        if not entry then return end
        local kind = entry.kind
        local set = self:TakeSet(index)
        if db.chatNote then
            local left = (queue[index] and queue[index].kind == kind) and queue[index].reps or 0
            Print(string.format("+%d %s.%s Today: %s reps.", set, RepWord(kind, set),
                left > 0 and (" " .. left .. " to go.") or "", FormatNumber(TodayDone())))
        end
        self:AfterSets()
    end

    function f:DoRound()
        local reps = 0
        for i = #queue, 1, -1 do reps = reps + self:TakeSet(i) end
        if db.chatNote and reps > 0 then
            local left = self:RoundsLeft()
            Print(string.format("round done: +%d reps.%s Today: %s reps.", reps,
                left > 0 and (" " .. left .. (left == 1 and " round" or " rounds") .. " to go.") or " Workout finished!",
                FormatNumber(TodayDone())))
        end
        self:AfterSets()
    end

    -- X: close for now. What's left goes back to the skipped workouts, not
    -- counted as skipped (that only happens if you skip or clear them).
    function f:CloseList()
        local n = #queue
        while #queue > 0 do
            local e = table.remove(queue, 1)
            MergeInto(pile, e.kind, e.reps, e.events, e.reason, e.counted or 0)
        end
        self.workout = false
        self.howOpen = {}
        self:Hide()
        if n > 0 then
            Print("closed. " .. PileSummary() .. " waiting for later: Start skipped workouts in the minimap window, or /fitness skipped.")
        end
        if UpdateMinimapButton then UpdateMinimapButton() end
        if RefreshOptions then RefreshOptions() end
    end

    -- Two or more waiting: the workout list. It stays a list until it's empty,
    -- so the last exercise doesn't jump back to the big card.
    function f:Refill()
        if #queue >= 2 or (self.workout and self:IsShown() and #queue >= 1) then
            self:FillList()
        else
            self:FillSingle(queue[1])
        end
    end

    function f:Answer(index, didIt)
        local entry = table.remove(queue, index or 1)
        if not entry then return end
        if didIt then
            Record(entry.kind, entry.reps, true)
            Unskip(entry.kind, entry.counted or 0)
            DoneNote(entry)
        else
            AddToPile(entry)
            SkipHint()
        end
        if #queue == 0 then
            self.workout = false
            self.howOpen = {}
            self:Hide()
        else
            self:Refill()
        end
        if RefreshOptions then RefreshOptions() end
    end

    function f:AnswerAll(didIt)
        local reps, count = 0, #queue
        while #queue > 0 do
            local entry = table.remove(queue, 1)
            if didIt then
                Record(entry.kind, entry.reps, true)
                Unskip(entry.kind, entry.counted or 0)
            else
                AddToPile(entry)
            end
            reps = reps + entry.reps
        end
        if not didIt and count > 0 then SkipHint() end
        self.workout = false
        self.howOpen = {}
        self:Hide()
        if didIt and db.chatNote and count > 0 then
            Print(string.format("workout done: %d exercises, +%d reps. Today: %s reps.",
                count, reps, FormatNumber(TodayDone())))
        end
        if RefreshOptions then RefreshOptions() end
    end
    return f
end

ShowNext = function()
    if cardMoving then return end
    if not card then card = CreateCard() end
    if #queue == 0 then
        card.workout = false
        card:Hide()
        return
    end
    if db.hideInCombat and InCombat() then
        card:Hide()
        return
    end
    local wasShown = card:IsShown()
    card:Refill()
    if not wasShown then
        card:Show()
        PlayPromptSound()
    end
    if RefreshOptions then RefreshOptions() end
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

-- Moves the whole skipped pile into the workout, to do in one go.
local function StartSkipped()
    if #pile == 0 then
        Print("no skipped workouts. Nice!")
        return false
    end
    if cardMoving then SetCardMoving(false) end
    local n, reps = #pile, PileReps()
    while #pile > 0 do
        local e = table.remove(pile, 1)
        MergeInto(queue, e.kind, e.reps, e.events, e.reason, e.counted or e.reps)
    end
    ShowNext()
    -- Always the workout list, even for one exercise. (Hidden in combat: it
    -- comes back after the fight.)
    if card and #queue > 0 and card:IsShown() then card:FillList() end
    if db.hideInCombat and InCombat() then
        Print(string.format("%d skipped exercises (%s reps) will show after this fight.", n, FormatNumber(reps)))
    end
    if UpdateMinimapButton then UpdateMinimapButton() end
    if RefreshOptions then RefreshOptions() end
    return true
end

-- Forgets the skipped pile. Those reps stay (or now are) counted as skipped.
local function ClearSkipped()
    local n = #pile
    for i = n, 1, -1 do
        local e = pile[i]
        -- Closed for later (not yet counted): letting them go counts them now.
        local fresh = e.reps - (e.counted or e.reps)
        if fresh > 0 then Record(e.kind, fresh, false) end
        pile[i] = nil
    end
    if UpdateMinimapButton then UpdateMinimapButton() end
    if RefreshOptions then RefreshOptions() end
    return n
end

SetCardMoving = function(on)
    if not card then card = CreateCard() end
    cardMoving = on and true or false
    if cardMoving then
        card:FillSingle({ kind = "eat", reps = db.exercises.eat.reps, reason = "Drag me where you want me, then click Done." })
        card:Show()
    else
        card:Hide()
        ShowNext()
    end
    if RefreshOptions then RefreshOptions() end
end

-------------------------------------------------------------------------------
-- Notices: a small pop-up that fades by itself, and the run summary
-------------------------------------------------------------------------------
local Notice = { HOLD = 3.5, FADE = 1 } -- the toast, summary, pending summary and their functions

function Notice.CreateToast()
    local f = CreateFrame("Button", "ForeverFitnessToast", UIParent)
    f:SetSize(320, 40)
    f:SetFrameStrata("HIGH")
    f:SetClampedToScreen(true)
    f:Hide()
    AddBackdrop(f, PANEL_BG, ACCENT)
    local stripe = f:CreateTexture(nil, "ARTWORK")
    stripe:SetPoint("TOPLEFT", f, "TOPLEFT", 1, -1)
    stripe:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 1, 1)
    stripe:SetWidth(4)
    SetTexColor(stripe, ACCENT)
    local iconFrame = CreateFrame("Frame", nil, f)
    iconFrame:SetSize(28, 28)
    iconFrame:SetPoint("LEFT", f, "LEFT", 12, 0)
    AddBackdrop(iconFrame, PANEL_BORDER, PANEL_BORDER)
    f.icon = iconFrame:CreateTexture(nil, "ARTWORK")
    f.icon:SetPoint("TOPLEFT", iconFrame, "TOPLEFT", 1, -1)
    f.icon:SetPoint("BOTTOMRIGHT", iconFrame, "BOTTOMRIGHT", -1, 1)
    f.text = CreateText(f, 12, TEXT_MAIN)
    f.text:SetPoint("LEFT", iconFrame, "RIGHT", 10, 6)
    f.text:SetPoint("RIGHT", f, "RIGHT", -12, 0)
    f.text:SetWordWrap(false)
    f.sub = CreateText(f, 10, TEXT_DIM)
    f.sub:SetPoint("TOPLEFT", f.text, "BOTTOMLEFT", 0, -3)
    f.sub:SetPoint("RIGHT", f, "RIGHT", -12, 0)
    f.sub:SetWordWrap(false)
    f:SetScript("OnUpdate", function(self, dt)
        self.age = (self.age or 0) + dt
        if self.age >= Notice.HOLD + Notice.FADE then
            self:Hide()
        elseif self.age > Notice.HOLD then
            self:SetAlpha(1 - (self.age - Notice.HOLD) / Notice.FADE)
        end
    end)
    f:SetScript("OnClick", function(self)
        self:Hide()
        if self.onClick then Safe(self.onClick) end
    end)
    return f
end

-- Shows a notice where the prompt sits. onClick: what a click does (nil: the
-- notice ignores the mouse, so it never gets in the way).
function Notice.Toast(icon, text, sub, onClick, hold)
    if not Notice.toast then Notice.toast = Notice.CreateToast() end
    ApplyFramePosition(Notice.toast, "promptPosition", "TOP", 0, -150)
    SetIcon(Notice.toast.icon, icon)
    Notice.toast.text:SetText(text)
    Notice.toast.sub:SetText(sub or "")
    Notice.toast.onClick = onClick
    Notice.toast:EnableMouse(onClick ~= nil)
    Notice.toast.age = Notice.HOLD - (hold or Notice.HOLD)
    Notice.toast:SetAlpha(1)
    Notice.toast:Show()
end

-- "10 push-ups"
function Notice.Reps(kind, reps)
    return FormatNumber(reps) .. " " .. RepWord(kind, reps)
end


function Notice.CreateSummary()
    local f = CreateFrame("Frame", "ForeverFitnessSummary", UIParent)
    f:SetSize(360, 150)
    f:SetFrameStrata("HIGH")
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    if f.SetDontSavePosition then f:SetDontSavePosition(true) end
    f:EnableMouse(true)
    f:Hide()
    AddBackdrop(f, PANEL_BG, ACCENT)
    if UISpecialFrames then table.insert(UISpecialFrames, "ForeverFitnessSummary") end
    local stripe = f:CreateTexture(nil, "ARTWORK")
    stripe:SetPoint("TOPLEFT", f, "TOPLEFT", 1, -1)
    stripe:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 1, 1)
    stripe:SetWidth(4)
    SetTexColor(stripe, ACCENT)
    local iconFrame = CreateFrame("Frame", nil, f)
    iconFrame:SetSize(40, 40)
    iconFrame:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -14)
    AddBackdrop(iconFrame, PANEL_BORDER, PANEL_BORDER)
    local icon = iconFrame:CreateTexture(nil, "ARTWORK")
    icon:SetPoint("TOPLEFT", iconFrame, "TOPLEFT", 1, -1)
    icon:SetPoint("BOTTOMRIGHT", iconFrame, "BOTTOMRIGHT", -1, 1)
    SetIcon(icon, EXERCISES.dungeon.icon)
    f.title = CreateText(f, 16, ACCENT, "LEFT", "OUTLINE")
    f.title:SetPoint("TOPLEFT", iconFrame, "TOPRIGHT", 12, -2)
    f.subtitle = CreateText(f, 11, TEXT_DIM)
    f.subtitle:SetPoint("TOPLEFT", f.title, "BOTTOMLEFT", 0, -5)
    f.subtitle:SetPoint("RIGHT", f, "RIGHT", -14, 0)
    f.subtitle:SetWordWrap(false)
    f.lines = {}
    for i = 1, #KINDS + 1 do
        local line = CreateText(f, 12, TEXT_MAIN)
        line:SetPoint("TOPLEFT", f, "TOPLEFT", 30, -66 - (i - 1) * 18)
        line:SetPoint("RIGHT", f, "RIGHT", -14, 0)
        line:SetWordWrap(false)
        f.lines[i] = line
    end
    local start = CreateFlatButton(f, "Start workout", 120, 26)
    start:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -12, 12)
    StyleGoodButton(start)
    start.tooltip = "Open your queue and do everything now, as one workout."
    start:SetScript("OnClick", function()
        f:Hide()
        Safe(StartSkipped)
    end)
    f.startButton = start
    local later = CreateFlatButton(f, "Later", 70, 26)
    later:SetPoint("RIGHT", start, "LEFT", -8, 0)
    later.tooltip = "Keep them in your queue for later: click the minimap button, or type /fitness skipped."
    later:SetScript("OnClick", function()
        f:Hide()
        Print("saved for later: " .. PileSummary() .. ". Click the minimap button and Start skipped workouts, or type /fitness skipped.")
    end)
    f.laterButton = later
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", function(self) self:StartMoving() end)
    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        SaveFramePosition(self, "promptPosition")
        ApplyFramePosition(self, "promptPosition", "TOP", 0, -150)
        if card then ApplyFramePosition(card, "promptPosition", "TOP", 0, -150) end
    end)
    return f
end

-- added: { {kind, reps, events}, ... } from this run. Lists them, plus anything
-- already waiting from before, and offers to start the workout.
function Notice.Summary(title, subtitle, added)
    if #pile == 0 then return end
    if db.hideInCombat and InCombat() then
        Notice.pending = { title, subtitle, added }
        return
    end
    Notice.pending = nil
    if not Notice.summary then Notice.summary = Notice.CreateSummary() end
    local f = Notice.summary
    ApplyFramePosition(f, "promptPosition", "TOP", 0, -150)
    f.title:SetText(title)
    f.subtitle:SetText(subtitle)
    local n, fromRun = 0, 0
    for _, kind in ipairs(KINDS) do
        for _, e in ipairs(added) do
            if e.kind == kind then
                n = n + 1
                fromRun = fromRun + e.reps
                local c = KIND_COLORS[kind]
                local times = e.events > 1 and ("  |cff9a9a9e(" .. e.events .. " times)|r") or ""
                f.lines[n]:SetText(string.format("|cff%02x%02x%02x+|r %s%s",
                    c[1] * 255, c[2] * 255, c[3] * 255, Notice.Reps(kind, e.reps), times))
            end
        end
    end
    local before = PileReps() - fromRun
    if before > 0 then
        n = n + 1
        f.lines[n]:SetText("|cff9a9a9ePlus " .. FormatNumber(before) .. " reps waiting from before.|r")
    end
    for i = n + 1, #f.lines do f.lines[i]:SetText("") end
    f:SetHeight(66 + math.max(1, n) * 18 + 50)
    f:Show()
    PlayPromptSound()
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

-- Inside a dungeon, raid, battleground or arena (with the setting on), prompts
-- skip the popup and go straight to the skipped pile, to do all at the end.
local function HoldHere()
    if not db.holdInDungeons then return false end
    local _, kind = InstanceNow()
    return kind ~= nil and kind ~= "none"
end

local heldThisVisit = 0 -- prompts saved for later since entering
local wasHeld = false

local function HoldNote()
    if heldThisVisit > 0 then return end
    Print("in a dungeon, so prompts are saved to your skipped workouts. Do them all when you're out.")
end

local function Fire(kind, reason, plural, ignoreQuiet)
    if not Allowed(kind, ignoreQuiet) then return false end
    lastFired[kind] = Now()
    if HoldHere() then
        HoldNote()
        heldThisVisit = heldThisVisit + 1
        local reps = db.exercises[kind].reps
        AddToPile({ kind = kind, reps = reps, events = 1, reason = reason, counted = 0 })
        MergeInto(charDB.runAdded, kind, reps, 1, reason, 0)
        Notice.Toast(EXERCISES[kind].icon, "Added " .. Notice.Reps(kind, reps) .. " to your queue", reason)
        return true
    end
    Enqueue(kind, reason, plural)
    return true
end

-- Going in: anything waiting goes to the pile too, so no card sits on screen
-- through the run. Coming out: say what's saved.
local function UpdateHold()
    local held = HoldHere()
    if held and not wasHeld then
        heldThisVisit = 0
        if not charDB.run then charDB.runAdded = {} end -- a battleground, or raids that don't count
        if #queue > 0 and not cardMoving then
            HoldNote()
            while #queue > 0 do
                AddToPile(table.remove(queue, 1))
                heldThisVisit = heldThisVisit + 1
            end
            ShowNext()
        end
    elseif wasHeld and not held and not charDB.run then
        -- Out, and the run is over (or there wasn't one): what was saved inside.
        local added = charDB.runAdded
        charDB.runAdded = {}
        heldThisVisit = 0
        if #added > 0 then Notice.Summary("WORKOUTS SAVED", "Added while you were inside.", added) end
    elseif wasHeld and not held and heldThisVisit > 0 and #pile > 0 then
        -- Out mid-run (repairs, a corpse run): just a chat line, the run goes on.
        local text = string.format("out of the dungeon: %s saved in your skipped workouts. " ..
            "Ready? Click the minimap button and Start skipped workouts, or type /fitness skipped.", PileSummary())
        if C_Timer and C_Timer.After then
            C_Timer.After(2, function() Print(text) end)
        else
            Print(text)
        end
        heldThisVisit = 0
    end
    wasHeld = held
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
-- A run starts when you zone into a dungeon (or raid, if they count).
--  * Classic dungeons count as finished when their last boss dies (any wing's
--    last boss for dungeons with wings). Bird dogs come when you leave alive.
--    Leaving before that (repairs, a hearth) keeps the run open for an hour.
--  * Other dungeons (Forever's own) and raids: leave alive after killing a boss
--    or spending dungeonMinutes inside.
--  * Any dungeon, as a backstop: Group.MINUTES inside with a full party of 5,
--    then leaving the dungeon or the group counts, last boss seen or not.
--    Coming back to the same dungeon soon after doesn't count it twice.
-- Leaving as a ghost (corpse run) keeps the run going.
-- The combat log is off limits on this client, so a last-boss kill is seen in
-- two ways: the boss-fight event, or the boss's corpse on any unit we can read
-- (target, mouseover, focus, boss frames, party targets, nameplates).
local RUN_STALE = 12 * 3600
local RUN_RESUME = 3600 -- a run left before its last boss stays open this long

local FINAL_BOSSES = { -- by instance (map) ID
    [389] = { "Taragaman the Hungerer", "Bazzalan" },           -- Ragefire Chasm
    [43] = { "Mutanus the Devourer" },                          -- Wailing Caverns
    [36] = { "Edwin VanCleef" },                                -- The Deadmines
    [33] = { "Archmage Arugal" },                               -- Shadowfang Keep
    [48] = { "Aku'mai" },                                       -- Blackfathom Deeps
    [34] = { "Bazil Thredd" },                                  -- The Stockade
    [90] = { "Mekgineer Thermaplugg" },                         -- Gnomeregan
    [47] = { "Charlga Razorflank" },                            -- Razorfen Kraul
    [189] = { "Bloodmage Thalnos", "Arcanist Doan", "Herod",    -- Scarlet Monastery wings
        "High Inquisitor Whitemane", "Scarlet Commander Mograine" },
    [129] = { "Amnennar the Coldbringer" },                     -- Razorfen Downs
    [70] = { "Archaedas" },                                     -- Uldaman
    [209] = { "Chief Ukorz Sandscalp" },                        -- Zul'Farrak
    [349] = { "Princess Theradras" },                           -- Maraudon
    [109] = { "Shade of Eranikus" },                            -- Sunken Temple
    [230] = { "Emperor Dagran Thaurissan" },                    -- Blackrock Depths
    [229] = { "Overlord Wyrmthalak", "General Drakkisath" },    -- Lower / Upper Blackrock Spire
    [429] = { "Alzzin the Wildshaper", "Prince Tortheldrin",    -- Dire Maul East / West / North
        "King Gordok" },
    [289] = { "Darkmaster Gandling" },                          -- Scholomance
    [329] = { "Baron Rivendare", "Balnazzar" },                 -- Stratholme dead / live side
}
-- For clients that don't give the instance ID.
local DUNGEON_IDS = {
    ["Ragefire Chasm"] = 389, ["Wailing Caverns"] = 43, ["The Deadmines"] = 36, ["Deadmines"] = 36,
    ["Shadowfang Keep"] = 33, ["Blackfathom Deeps"] = 48, ["The Stockade"] = 34, ["Stormwind Stockade"] = 34,
    ["Gnomeregan"] = 90, ["Razorfen Kraul"] = 47, ["Scarlet Monastery"] = 189, ["Razorfen Downs"] = 129,
    ["Uldaman"] = 70, ["Zul'Farrak"] = 209, ["Maraudon"] = 349, ["The Temple of Atal'Hakkar"] = 109,
    ["Sunken Temple"] = 109, ["Blackrock Depths"] = 230, ["Blackrock Spire"] = 229,
    ["Dire Maul"] = 429, ["Scholomance"] = 289, ["Stratholme"] = 329,
}

-- The last bosses of the run's dungeon, as a set; nil for dungeons not on the list.
local function FinalBosses(run)
    if run.kind ~= "party" then return nil end
    local list = FINAL_BOSSES[run.id or -1] or FINAL_BOSSES[DUNGEON_IDS[run.name or ""] or -1]
    if not list then return nil end
    local set = {}
    for _, n in ipairs(list) do set[n] = true end
    return set
end

local function RunMinutes(run)
    local now = WallClock()
    if not now then return 0 end
    return math.max(0, (now - run.enteredAt) / 60)
end

-- Long enough inside with a full party.
function Group.Done(run)
    return run.kind == "party" and (run.groupSecs or 0) >= Group.MINUTES * 60
end

local function RunCounts(run)
    if run.done then return false end -- counted already, before a quick trip out
    if Group.Done(run) then return true end
    if FinalBosses(run) then return run.finalBoss ~= nil end
    return run.bosses > 0 or RunMinutes(run) >= db.dungeonMinutes
end

-- The last boss is down: the run counts, bird dogs when you leave.
local function OnFinalBoss(name)
    local run = charDB.run
    if not run or run.finalBoss or run.leftAt then return end
    local finals = FinalBosses(run)
    if not finals or not finals[name] then return end
    run.finalBoss = name
    if not charDB.paused and db.exercises.dungeon.on then
        Print(name .. " is down: " .. run.name .. " counts as finished. Bird dogs when you leave.")
    end
end

-- Looks for a dead last boss on every unit we can read, twice a second, only
-- inside a listed dungeon until it's found.
local BOSS_UNITS = { "target", "focus", "mouseover", "boss1", "boss2", "boss3", "boss4", "boss5",
    "party1target", "party2target", "party3target", "party4target" }
for i = 1, 40 do BOSS_UNITS[#BOSS_UNITS + 1] = "nameplate" .. i end

local function DeadUnitName(unit)
    if not (UnitExists and UnitIsDead and UnitName) then return nil end
    local ok, exists = pcall(UnitExists, unit)
    if not ok or IsSecret(exists) or not exists then return nil end
    local ok2, dead = pcall(UnitIsDead, unit)
    if not ok2 or IsSecret(dead) or not dead then return nil end
    local ok3, name = pcall(UnitName, unit)
    return ok3 and PlainString(name) or nil
end

local function ScanForFinalBoss()
    local run = charDB.run
    if not run or run.finalBoss or run.leftAt then return end
    local finals = FinalBosses(run)
    if not finals then return end
    for _, unit in ipairs(BOSS_UNITS) do
        local name = DeadUnitName(unit)
        if name and finals[name] then
            OnFinalBoss(name)
            return
        end
    end
end

local function FinishRun(run)
    charDB.run = nil
    if not RunCounts(run) then return false end
    local wall = WallClock()
    if wall and run.kind == "party" then
        charDB.lastRun = { id = run.id, name = run.name, at = wall }
    end
    local word = run.kind == "raid" and "Raid" or "Dungeon"
    local reason = word .. " finished: " .. run.name
    if not db.holdInDungeons then
        Fire("dungeon", reason, "%d dungeons finished.", true)
        return true
    end
    -- Bird dogs join everything saved during the run, and one summary offers
    -- the whole workout.
    if Allowed("dungeon", true) then
        lastFired.dungeon = Now()
        local reps = db.exercises.dungeon.reps
        AddToPile({ kind = "dungeon", reps = reps, events = 1, reason = reason, counted = 0 })
        MergeInto(charDB.runAdded, "dungeon", reps, 1, reason, 0)
    end
    local added = charDB.runAdded
    charDB.runAdded = {}
    heldThisVisit = 0
    if #added > 0 then Notice.Summary(string.upper(word) .. " FINISHED", run.name .. ": added to your queue during the run", added) end
    return true
end

local function CheckInstance()
    local name, kind, id = InstanceNow()
    local run = charDB.run
    local wall = WallClock()
    if run and wall and wall - run.enteredAt > RUN_STALE then
        charDB.run, run = nil, nil
    end
    if run and run.leftAt and wall and wall - run.leftAt > RUN_RESUME then
        charDB.run, run = nil, nil -- left before the last boss and didn't come back
    end
    local counts = kind == "party" or (kind == "raid" and db.raidsCount)
    if counts then
        if run and (run.id == nil or id == nil or run.id == id) and (run.name == (name or run.name)) then
            run.leftAt = nil
            return -- still in the same run (reload, corpse run back in, back from repairs)
        end
        if run and not DeadOrGhost() then FinishRun(run) end
        if wall then
            local last = charDB.lastRun
            local again = kind == "party" and last and wall - last.at < Group.REENTER_GRACE and
                (last.id == nil or id == nil or last.id == id) and last.name == (name or "the dungeon")
            charDB.run = { id = id, name = name or "the dungeon", kind = kind, enteredAt = wall, bosses = 0,
                groupSecs = 0, done = again or nil }
            charDB.runAdded = {}
        end
    elseif run then
        if DeadOrGhost() then return end -- released: the run goes on
        if run.leftAt then return end -- already out, waiting for you to come back
        local finals = FinalBosses(run)
        if finals and not run.finalBoss and not Group.Done(run) and not run.done then
            -- Out before the last boss: maybe just repairs. Keep the run open.
            run.leftAt = wall or 0
            if RunMinutes(run) >= 2 and db.exercises.dungeon.on and not charDB.paused then
                local names = {}
                for n in pairs(finals) do names[#names + 1] = n end
                table.sort(names)
                Print("left " .. run.name .. " before the last boss (" .. table.concat(names, " or ") ..
                    "). Back within an hour and the run goes on; bird dogs come when that boss is down.")
            end
            return
        end
        FinishRun(run)
    end
end

-- Minutes in a full party add up while you're in the run (not while logged
-- out or outside on a repair trip).
function Group.Tick()
    local t = Now()
    local dt = Group.lastTick and (t - Group.lastTick) or 0
    Group.lastTick = t
    local run = charDB.run
    if not run or run.leftAt or run.kind ~= "party" or run.done then return end
    if dt <= 0 or dt > 5 then return end
    if Group.Size() >= Group.SIZE then run.groupSecs = (run.groupSecs or 0) + dt end
end

-- You left the group (or it broke up) inside the run: done, if it was long enough.
function Group.CheckLeft()
    local run = charDB.run
    if not run or run.leftAt or run.kind ~= "party" or run.done then return end
    if Group.Size() > 0 or not Group.Done(run) then return end
    if FinishRun(run) and db.exercises.dungeon.on and not charDB.paused then
        Print("left the group after " .. math.floor(run.groupSecs / 60) .. " minutes in " .. run.name ..
            ": counts as finished.")
    end
end

local function OnBossKilled(name)
    if not charDB.run then return end
    charDB.run.bosses = charDB.run.bosses + 1
    if PlainString(name) then OnFinalBoss(name) end
end

-- Once an hour: workouts still waiting? A reminder you can click to start.
Notice.EVERY = 3600
function Notice.CheckReminder()
    local t = Now()
    if not Notice.nextAt then Notice.nextAt = t + Notice.EVERY end
    if t < Notice.nextAt then return end
    if not db.hourlyReminder or charDB.paused or #pile + #queue == 0
        or (card and card:IsShown()) or (Notice.summary and Notice.summary:IsShown()) then
        Notice.nextAt = t + Notice.EVERY -- nothing to remind about, or it's already on screen
        return
    end
    if HoldHere() or InCombat() or cardMoving then return end -- as soon as you're out
    Notice.nextAt = t + Notice.EVERY
    local first = pile[1] or queue[1]
    local n = #pile + #queue
    local reps = PileReps()
    for _, e in ipairs(queue) do reps = reps + e.reps end
    Notice.Toast(EXERCISES[first.kind].icon,
        string.format("%d %s waiting: %s reps", n, n == 1 and "workout" or "workouts", FormatNumber(reps)),
        "Click to start now, or /fitness skipped later.", function()
            if #pile > 0 then StartSkipped() else ShowNext() end
        end, 12)
    Print("reminder: " .. n .. (n == 1 and " workout is" or " workouts are") ..
        " waiting in your queue. Click the minimap button and Start skipped workouts, or type /fitness skipped.")
end

-- Polling: food buffs and the taxi, twice a second ----------------------------
local function Poll()
    Group.Tick()
    Notice.CheckReminder()
    if charDB.run and not charDB.run.finalBoss and not charDB.run.leftAt then ScanForFinalBoss() end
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

local function StatusText()
    if charDB.paused then return "|cff8f8f99Paused on this character.|r Nothing new is prompted." end
    local n = #queue
    return "|cff52dc6bActive.|r Today: " .. FormatNumber(TodayDone()) .. " reps" ..
        (n > 0 and ("   ·   " .. n .. " waiting") or "") ..
        (#pile > 0 and ("   ·   " .. #pile .. " skipped") or "")
end

local function SetPaused(on)
    charDB.paused = on and true or false
    if UpdateMinimapButton then UpdateMinimapButton() end
    if RefreshOptions then RefreshOptions() end
    Print(charDB.paused and "paused on this character. Type /fitness on to start again."
        or "active on this character. Get moving!")
end

local DAY_LABELS = { "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun" }
local BAR_MAX = 58 -- pixels for the best day of the week
local CAL_WEEKS, CAL_PITCH = 53, 10 -- the year calendar: columns, and pixels per square with its gap
local CAL_ALPHA = { 0.28, 0.5, 0.75, 1 } -- the accent, faded to bright, for levels 1-4

local function SetCalendarColor(tex, level)
    if level == 0 then
        tex:SetColorTexture(1, 1, 1, 0.06)
    else
        tex:SetColorTexture(ACCENT[1], ACCENT[2], ACCENT[3], CAL_ALPHA[level])
    end
end

-- "Wed Dec 9" from "2026-12-09".
local function DayTitle(key)
    local y, m, d = (key or ""):match("^(%d+)-(%d+)-(%d+)$")
    if not y then return "" end
    local weekday = ""
    if type(time) == "function" and type(date) == "function" then
        local ok, t = pcall(time, { year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 12 })
        if ok and IsNumber(t) then
            local ok2, w = pcall(date, "*t", t)
            if ok2 and type(w) == "table" and IsNumber(w.wday) then
                weekday = DAY_LABELS[(w.wday + 5) % 7 + 1] .. " "
            end
        end
    end
    return weekday .. (MONTHS[tonumber(m)] or m) .. " " .. tonumber(d)
end

-- A small square in the exercise's color, for chat-style text.
local function Swatch(kind)
    local c = KIND_COLORS[kind]
    return string.format("|T%s:9:9:0:0:8:8:0:8:0:8:%d:%d:%d|t", FLAT,
        math.floor(c[1] * 255 + 0.5), math.floor(c[2] * 255 + 0.5), math.floor(c[3] * 255 + 0.5))
end

-- "Wed Dec 9: [] 20 push-ups  [] 10 squats  (30 reps)", or a rest day.
local function DayBreakdown(key)
    local total = DayDone(key)
    if total == 0 then
        return "|cffffffff" .. DayTitle(key) .. ":|r rest day. Click it again to go back."
    end
    local parts = {}
    for _, kind in ipairs(KINDS) do
        local n = DayDone(key, kind)
        if n > 0 then parts[#parts + 1] = Swatch(kind) .. " |cffffffff" .. FormatNumber(n) .. "|r " .. RepWord(kind, n) end
    end
    return "|cffffffff" .. DayTitle(key) .. ":|r  " .. table.concat(parts, "   ") ..
        "   (" .. FormatNumber(total) .. " reps)"
end

local function DayTooltip(owner, key, hint)
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    GameTooltip:AddLine(DayTitle(key) .. (key == TodayKey() and " (today)" or ""), ACCENT[1], ACCENT[2], ACCENT[3])
    local total = DayDone(key)
    if total == 0 then
        GameTooltip:AddLine("Rest day", TEXT_DIM[1], TEXT_DIM[2], TEXT_DIM[3])
    else
        for _, kind in ipairs(KINDS) do
            local n = DayDone(key, kind)
            if n > 0 then
                GameTooltip:AddDoubleLine(Swatch(kind) .. " " .. EXERCISES[kind].name, FormatNumber(n), 1, 1, 1, 1, 1, 1)
            end
        end
        GameTooltip:AddDoubleLine("All exercises", FormatNumber(total) .. " reps", 1, 1, 1, 1, 1, 1)
    end
    if hint then GameTooltip:AddLine(hint, TEXT_DIM[1], TEXT_DIM[2], TEXT_DIM[3]) end
    GameTooltip:Show()
end

local function ResetPromptPosition()
    db.promptPosition = nil
    if card then ApplyFramePosition(card, "promptPosition", "TOP", 0, -150) end
    Print("prompt position reset.")
end

local function CreateOptions()
    local version = GetVersion()
    local W = 600
    local f = CreateWindow("ForeverFitnessOptions", W, 720, "optionsPosition", 20,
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

    ---------------------------------------------------------------------------
    -- Skipped workouts: everything put off, done in one go
    ---------------------------------------------------------------------------
    CreateSectionHeader(f, "Skipped workouts", -78)
    local startSkipped = CreateFlatButton(f, "Start skipped workouts", 170, 24)
    startSkipped:SetPoint("TOPRIGHT", f, "TOPRIGHT", -84, -94)
    StyleGoodButton(startSkipped)
    startSkipped.tooltip = "Ready to move? Brings up every skipped exercise as one workout.\nCheck them off in any order; done ones move from skipped to done in your totals."
    startSkipped:SetScript("OnClick", function() Safe(StartSkipped) end)
    f.startSkippedButton = startSkipped
    local clearSkipped = CreateFlatButton(f, "Clear", 60, 24)
    clearSkipped:SetPoint("LEFT", startSkipped, "RIGHT", 8, 0)
    clearSkipped.hoverColor = DANGER
    clearSkipped.tooltip = "Let them go. They stay counted as skipped.\nClick twice to confirm."
    local function DisarmClear()
        clearSkipped.armed = nil
        clearSkipped.label:SetText("Clear")
    end
    clearSkipped:SetScript("OnClick", function(self)
        if #pile == 0 then return end
        if not self.armed then
            self.armed = true
            self.label:SetText("Sure?")
            if C_Timer and C_Timer.After then C_Timer.After(4, DisarmClear) end
            return
        end
        DisarmClear()
        local n = ClearSkipped()
        Print(n .. " skipped exercise(s) cleared.")
    end)
    f.clearSkippedButton = clearSkipped
    f.skippedText = CreateText(f, 12, TEXT_MAIN)
    f.skippedText:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -100)
    f.skippedText:SetPoint("RIGHT", startSkipped, "LEFT", -12, 0)
    f.skippedText:SetWordWrap(false)
    -- Hover the line for what's in the pile.
    local skippedHover = CreateFrame("Frame", nil, f)
    skippedHover:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -94)
    skippedHover:SetPoint("BOTTOMRIGHT", startSkipped, "BOTTOMLEFT", -12, 0)
    skippedHover:EnableMouse(true)
    skippedHover:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine("Skipped workouts", ACCENT[1], ACCENT[2], ACCENT[3])
        if #pile == 0 then
            GameTooltip:AddLine("Nothing waiting.", 1, 1, 1)
        end
        for _, e in ipairs(pile) do
            GameTooltip:AddDoubleLine(EXERCISES[e.kind].name, FormatNumber(e.reps), 1, 1, 1, 1, 1, 1)
        end
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Skip a prompt and it waits here. In dungeons, prompts come here on their own.",
            TEXT_DIM[1], TEXT_DIM[2], TEXT_DIM[3], true)
        GameTooltip:Show()
    end)
    skippedHover:SetScript("OnLeave", function() GameTooltip:Hide() end)

    ---------------------------------------------------------------------------
    -- Exercises: on/off, reps, and today / this week / lifetime
    ---------------------------------------------------------------------------
    CreateSectionHeader(f, "Exercises", -128)
    local COL = { name = 16, when = 150, reps = 266, today = 350, week = 414, life = 494 }
    local NUM_W = { today = 56, week = 70, life = 90 }
    local function ColHead(text, x, justify, w)
        local fs = CreateText(f, 10, TEXT_DIM, justify)
        fs:SetPoint("TOPLEFT", f, "TOPLEFT", x, -146)
        if w then fs:SetWidth(w) end
        fs:SetText(text)
    end
    ColHead("Exercise", COL.name + 22)
    ColHead("When you", COL.when)
    ColHead("Reps", COL.reps, "CENTER", 70)
    ColHead("Today", COL.today, "RIGHT", NUM_W.today)
    ColHead("This week", COL.week, "RIGHT", NUM_W.week)
    ColHead("Lifetime", COL.life, "RIGHT", NUM_W.life)

    local function NumberCell(x, w, y, size, color)
        local fs = CreateText(f, size, color, "RIGHT")
        fs:SetPoint("TOPLEFT", f, "TOPLEFT", x, y)
        fs:SetWidth(w)
        return fs
    end

    f.rows = {}
    local ROW = 28
    for i, kind in ipairs(KINDS) do
        local ex = EXERCISES[kind]
        local y = -162 - (i - 1) * ROW
        if i % 2 == 1 then
            local bg = f:CreateTexture(nil, "BACKGROUND", nil, -6)
            bg:SetPoint("TOPLEFT", f, "TOPLEFT", 10, y)
            bg:SetPoint("RIGHT", f, "RIGHT", -10, 0)
            bg:SetHeight(ROW - 2)
            SetTexColor(bg, ROW_BG)
        end
        local cb = CreateCheckbox(f, ex.name, function() return db.exercises[kind].on end,
            function(v) db.exercises[kind].on = v; RefreshOptions() end,
            "Prompt " .. string.lower(ex.name) .. " when you " .. string.lower(ex.when) .. ".\n\n" .. ex.cue)
        cb:SetPoint("TOPLEFT", f, "TOPLEFT", COL.name, y - 4)
        Track(cb)
        local icon = f:CreateTexture(nil, "ARTWORK")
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
        local r = {
            today = NumberCell(COL.today, NUM_W.today, y - 7, 12, TEXT_MAIN),
            week = NumberCell(COL.week, NUM_W.week, y - 7, 12, TEXT_MAIN),
            life = NumberCell(COL.life, NUM_W.life, y - 7, 12, ACCENT),
        }
        -- Hover the numbers for this character and skips.
        local hover = CreateFrame("Frame", nil, f)
        hover:SetPoint("TOPLEFT", f, "TOPLEFT", COL.today, y)
        hover:SetSize(COL.life + NUM_W.life - COL.today, ROW - 2)
        hover:EnableMouse(true)
        hover:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine(ex.name, ACCENT[1], ACCENT[2], ACCENT[3])
            GameTooltip:AddDoubleLine("Today", FormatNumber(TodayDone(kind)), 1, 1, 1, 1, 1, 1)
            GameTooltip:AddDoubleLine("This week", FormatNumber(WeekDone(kind)), 1, 1, 1, 1, 1, 1)
            GameTooltip:AddDoubleLine("Lifetime, this character", FormatNumber(charDB.totals[kind].done), 1, 1, 1, 1, 1, 1)
            GameTooltip:AddDoubleLine("Lifetime, all characters", FormatNumber(LifetimeDone(kind)), 1, 1, 1, 1, 1, 1)
            GameTooltip:AddDoubleLine("Skipped, lifetime", FormatNumber(LifetimeDone(kind, "skipped")),
                TEXT_DIM[1], TEXT_DIM[2], TEXT_DIM[3], TEXT_DIM[1], TEXT_DIM[2], TEXT_DIM[3])
            GameTooltip:Show()
        end)
        hover:SetScript("OnLeave", function() GameTooltip:Hide() end)
        f.rows[kind] = r
    end

    -- Totals row
    local totalY = -162 - #KINDS * ROW - 2
    local sep = f:CreateTexture(nil, "ARTWORK")
    sep:SetHeight(1)
    sep:SetPoint("TOPLEFT", f, "TOPLEFT", COL.today, totalY + 2)
    sep:SetPoint("RIGHT", f, "RIGHT", -16, 0)
    sep:SetColorTexture(1, 1, 1, 0.15)
    local allLabel = CreateText(f, 11, TEXT_DIM, "RIGHT")
    allLabel:SetPoint("TOPRIGHT", f, "TOPLEFT", COL.today - 12, totalY - 6)
    allLabel:SetText("All exercises")
    f.totalRow = {
        today = NumberCell(COL.today, NUM_W.today, totalY - 6, 13, TEXT_MAIN),
        week = NumberCell(COL.week, NUM_W.week, totalY - 6, 13, TEXT_MAIN),
        life = NumberCell(COL.life, NUM_W.life, totalY - 6, 13, ACCENT),
    }

    ---------------------------------------------------------------------------
    -- Activity: this week as bars (click a day to split it by exercise), or the
    -- last year as a calendar, one square per day, brighter for more reps.
    ---------------------------------------------------------------------------
    CreateSectionHeader(f, "Activity", -346)
    local base = -442 -- bottom of the bars
    local function ViewButton(text, view)
        local b = CreateFlatButton(f, text, 48, 18)
        b.view = view
        b:SetScript("OnClick", function()
            db.activityView = view
            RefreshOptions()
        end)
        return b
    end
    f.yearButton = ViewButton("Year", "year")
    f.yearButton:SetPoint("TOPRIGHT", f, "TOPRIGHT", -16, -340)
    f.yearButton.tooltip = "The last year as a calendar: one square per day, brighter for more reps.\nClick a day to see it by exercise."
    f.weekButton = ViewButton("Week", "week")
    f.weekButton:SetPoint("RIGHT", f.yearButton, "LEFT", -4, 0)
    f.weekButton.tooltip = "This week, Monday to Sunday.\nClick a day to see it by exercise."

    -- A clicked day (either view) is split by exercise on the line under the chart.
    function f:SelectDay(key)
        self.selectedKey = (self.selectedKey ~= key) and key or nil
        self:Refresh()
    end

    -- Week view ---------------------------------------------------------------
    local week = CreateFrame("Frame", nil, f)
    week:SetAllPoints(f)
    f.weekView = week
    local colW = (W - 32) / 7
    f.bars = {}
    for i = 1, 7 do
        local cx = 16 + (i - 0.5) * colW
        local hl = week:CreateTexture(nil, "BACKGROUND", nil, -5)
        hl:SetSize(colW - 8, BAR_MAX + 36)
        hl:SetPoint("BOTTOM", f, "TOPLEFT", cx, base - 18)
        hl:SetColorTexture(1, 1, 1, 0.05)
        hl:Hide()
        local bar = week:CreateTexture(nil, "ARTWORK")
        bar:SetWidth(36)
        bar:SetPoint("BOTTOM", f, "TOPLEFT", cx, base)
        local track = week:CreateTexture(nil, "BACKGROUND", nil, -4)
        track:SetSize(36, BAR_MAX)
        track:SetPoint("BOTTOM", f, "TOPLEFT", cx, base)
        track:SetColorTexture(1, 1, 1, 0.03)
        local segs = {}
        for _, kind in ipairs(KINDS) do
            local t = week:CreateTexture(nil, "ARTWORK")
            t:SetWidth(36)
            SetTexColor(t, KIND_COLORS[kind])
            t:Hide()
            segs[kind] = t
        end
        local count = CreateText(week, 11, TEXT_MAIN, "CENTER")
        count:SetPoint("BOTTOM", bar, "TOP", 0, 3)
        local label = CreateText(week, 10, TEXT_DIM, "CENTER")
        label:SetPoint("TOP", f, "TOPLEFT", cx, base - 4)
        label:SetText(DAY_LABELS[i])
        local hit = CreateFrame("Button", nil, week)
        hit:SetSize(colW - 4, BAR_MAX + 36)
        hit:SetPoint("BOTTOM", f, "TOPLEFT", cx, base - 18)
        hit:SetScript("OnClick", function(self) if self.key then f:SelectDay(self.key) end end)
        hit:SetScript("OnEnter", function(self)
            if self.key then DayTooltip(self, self.key, "Click to split it by exercise.") end
        end)
        hit:SetScript("OnLeave", function() GameTooltip:Hide() end)
        f.bars[i] = { bar = bar, count = count, label = label, segs = segs, hl = hl, hit = hit, cx = cx }
    end

    -- Year view ---------------------------------------------------------------
    local year = CreateFrame("Frame", nil, f)
    year:SetAllPoints(f)
    year:Hide()
    f.yearView = year
    local GRID_LEFT, GRID_TOP = 16 + 28, -374
    for row, text in pairs({ [1] = "Mon", [3] = "Wed", [5] = "Fri" }) do
        local fs = CreateText(year, 9, TEXT_DIM)
        fs:SetPoint("TOPLEFT", f, "TOPLEFT", 16, GRID_TOP - (row - 1) * CAL_PITCH)
        fs:SetText(text)
    end
    f.calSel = year:CreateTexture(nil, "BACKGROUND", nil, -3)
    f.calSel:SetSize(CAL_PITCH + 2, CAL_PITCH + 2)
    f.calSel:SetColorTexture(1, 1, 1, 0.9)
    f.calSel:Hide()
    f.cells, f.monthLabels = {}, {}
    -- The squares are made the first time the calendar is shown.
    function f:BuildCalendar()
        if #self.cells > 0 then return end
        for i = 1, CAL_WEEKS * 7 do
            local col, row = math.floor((i - 1) / 7), (i - 1) % 7
            local cell = CreateFrame("Button", nil, year)
            cell:SetSize(CAL_PITCH, CAL_PITCH) -- the gap is part of the hit area
            cell:SetPoint("TOPLEFT", f, "TOPLEFT", GRID_LEFT + col * CAL_PITCH, GRID_TOP - row * CAL_PITCH)
            cell.tex = cell:CreateTexture(nil, "ARTWORK")
            cell.tex:SetPoint("TOPLEFT", cell, "TOPLEFT", 1, -1)
            cell.tex:SetPoint("BOTTOMRIGHT", cell, "BOTTOMRIGHT", -1, 1)
            cell:SetScript("OnClick", function(self) if self.key then f:SelectDay(self.key) end end)
            cell:SetScript("OnEnter", function(self)
                if self.key then DayTooltip(self, self.key, "Click to split it by exercise.") end
            end)
            cell:SetScript("OnLeave", function() GameTooltip:Hide() end)
            self.cells[i] = cell
        end
    end
    -- Less [] [] [] [] [] More
    local legend = CreateFrame("Frame", nil, year)
    legend:SetAllPoints(f)
    f.legend = legend
    local more = CreateText(legend, 9, TEXT_DIM)
    more:SetPoint("TOPRIGHT", f, "TOPRIGHT", -16, base - 25)
    more:SetText("More")
    local prev = more
    for level = 4, 0, -1 do
        local sq = legend:CreateTexture(nil, "ARTWORK")
        sq:SetSize(CAL_PITCH - 2, CAL_PITCH - 2)
        sq:SetPoint("RIGHT", prev, "LEFT", level == 4 and -4 or -2, 0)
        SetCalendarColor(sq, level)
        prev = sq
    end
    local less = CreateText(legend, 9, TEXT_DIM)
    less:SetPoint("RIGHT", prev, "LEFT", -4, 0)
    less:SetText("Less")
    f.legendLess = less

    -- The line under the chart: totals, or the clicked day by exercise.
    f.weekSummary = CreateText(f, 11, TEXT_DIM)
    f.weekSummary:SetPoint("TOPLEFT", f, "TOPLEFT", 16, base - 24)
    f.weekSummary:SetPoint("RIGHT", f, "RIGHT", -16, 0)
    f.weekSummary:SetWordWrap(false)

    ---------------------------------------------------------------------------
    -- Settings: rules on the left, the prompt on the right
    ---------------------------------------------------------------------------
    CreateSectionHeader(f, "Settings", -490)
    local eatCd = CreateSlider(f, "Push-ups at most every", 0, 30, 1,
        function(v) return v == 0 and "every time" or (v .. " min") end,
        function() return db.eatCooldown end, function(v) db.eatCooldown = v end,
        "Casters drink after nearly every fight. This limits push-up prompts to one per this many minutes.\nSet to 0 for every time you eat or drink.")
    eatCd:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -510)
    eatCd:SetWidth(250)
    Track(eatCd)
    local minutes = CreateSlider(f, "Other dungeons count after", 1, 60, 1, function(v) return v .. " min" end,
        function() return db.dungeonMinutes end, function(v) db.dungeonMinutes = v end,
        "Classic dungeons count as finished when their last boss dies (any wing's last boss for Scarlet Monastery, Dire Maul and the like). Bird dogs come when you leave.\n\nAny dungeon also counts after 30 minutes inside with a full group of 5, when you leave the dungeon or the group, even if the last boss went unseen.\n\nDungeons the addon doesn't know (and raids) count when you leave alive after killing a boss or staying at least this long.\n\nDying and running back in, or popping out for repairs, doesn't end the run.")
    minutes:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -554)
    minutes:SetWidth(250)
    Track(minutes)
    DbCheck("Raids count as dungeons", "raidsCount", 16, -598,
        "Leaving a raid gives bird dogs too, by the same rule as dungeons.")

    DbCheck("Sound", "playSound", 316, -510, "Play the ready-check sound when a prompt appears.")
    DbCheck("Chat line when done", "chatNote", 316, -532,
        "After you check an exercise off, print your new totals in chat (only you see it).")
    DbCheck("Wait until combat ends", "hideInCombat", 316, -554,
        "Hide the prompt during combat and bring it back, with everything that came up, when the fight is over.")
    DbCheck("Minimap button", "showMinimap", 316, -576,
        "Show the Forever Fitness button on the minimap.\nYou can also type /fitness minimap.",
        function() UpdateMinimapButton() end)
    DbCheck("Save prompts in dungeons", "holdInDungeons", 316, -598,
        "Inside dungeons, raids and battlegrounds, prompts don't pop up: a small notice says what was added to your queue.\nWhen the dungeon's done, a summary lists it all and offers to start the workout.")
    DbCheck("Hourly reminder", "hourlyReminder", 192, -598,
        "Once an hour, if workouts are waiting in your queue, a small notice reminds you. Click it to start.")

    local move = CreateFlatButton(f, "Move prompt", 104, 22)
    move:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -630)
    move.tooltip = "Show the prompt so you can drag it where you want it.\nYou can also drag the prompt itself any time it's up; it remembers where you leave it."
    move:SetScript("OnClick", function() SetCardMoving(not cardMoving) end)
    f.moveButton = move
    local test = CreateFlatButton(f, "Test prompt", 96, 22)
    test:SetPoint("LEFT", move, "RIGHT", 8, 0)
    test.tooltip = "Show a sample prompt. Checking it off counts like a real one."
    test:SetScript("OnClick", function() SlashCmdList.FOREVERFITNESS("test") end)
    local testWorkout = CreateFlatButton(f, "Test workout", 100, 22)
    testWorkout:SetPoint("LEFT", test, "RIGHT", 8, 0)
    testWorkout.tooltip = "Show a sample workout with three exercises waiting."
    testWorkout:SetScript("OnClick", function() SlashCmdList.FOREVERFITNESS("test workout") end)
    local resetPos = CreateFlatButton(f, "Reset position", 112, 22)
    resetPos:SetPoint("LEFT", testWorkout, "RIGHT", 8, 0)
    resetPos.tooltip = "Put the prompt back in its starting place, at the top middle of the screen."
    resetPos:SetScript("OnClick", function() Safe(ResetPromptPosition) end)
    local shareLabel = CreateText(f, 11, TEXT_DIM)
    shareLabel:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -666)
    shareLabel:SetText("Another computer?")
    local export = CreateFlatButton(f, "Export progress", 120, 22)
    export:SetPoint("TOPLEFT", f, "TOPLEFT", 130, -662)
    export:SetScript("OnClick", function() Safe(Sync.Open, "export") end)
    f.exportButton = export
    local import = CreateFlatButton(f, "Import progress", 120, 22)
    import:SetPoint("LEFT", export, "RIGHT", 8, 0)
    import:SetScript("OnClick", function() Safe(Sync.Open, "import") end)
    f.importButton = import
    local function ShareTip(self, first)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(first, 1, 1, 1, 1, true)
        GameTooltip:AddLine("Carry your progress to another computer as text you can paste anywhere (Discord, a note). " ..
            "Each computer's history is kept by date and added together, so nothing is counted twice.",
            TEXT_DIM[1], TEXT_DIM[2], TEXT_DIM[3], true)
        local any = false
        for _, dev in pairs(db.imported) do
            if not any then GameTooltip:AddLine(" "); GameTooltip:AddLine("Included from other computers:", 1, 1, 1) end
            any = true
            GameTooltip:AddDoubleLine(dev.label ~= "" and dev.label or "Another computer",
                "as of " .. (NiceDate(DayKey(dev.at)) or "?"), 0.9, 0.9, 0.9, 0.6, 0.6, 0.6)
        end
        GameTooltip:Show()
    end
    export:SetScript("OnEnter", function(self) SetTexColor(self.borderTex, ACCENT); ShareTip(self, "Export progress") end)
    import:SetScript("OnEnter", function(self) SetTexColor(self.borderTex, ACCENT); ShareTip(self, "Import progress") end)

    local reset = CreateFlatButton(f, "Reset totals", 104, 22)
    reset:SetPoint("TOPRIGHT", f, "TOPRIGHT", -16, -630)
    reset.hoverColor = DANGER
    reset.tooltip = "Set every total and the activity history back to zero, for all characters\n(imported progress from other computers too).\nClick twice to confirm."
    local function Disarm()
        reset.armed = nil
        reset.label:SetText("Reset totals")
        reset:SetWidth(104)
    end
    reset:SetScript("OnClick", function(self)
        if not self.armed then
            self.armed = true
            self.label:SetText("Sure? Click again")
            self:SetWidth(124)
            if C_Timer and C_Timer.After then C_Timer.After(4, Disarm) end
            return
        end
        Disarm()
        db.totals = SanitizeTotals(nil)
        db.days = {}
        db.since = nil
        db.imported = {}
        charDB.totals = SanitizeTotals(nil)
        Print("totals reset to zero.")
        RefreshOptions()
    end)

    local footer = CreateText(f, 10, TEXT_DIM)
    footer:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 16, 14)
    footer:SetPoint("RIGHT", f, "RIGHT", -16, 0)
    footer:SetText("/fitness help for commands   ·   Not medical advice: stop if anything hurts, and pick reps that suit you.")

    function f:FillWeek()
        local keys, todayIndex = WeekKeys()
        local best = 0
        for i = 1, 7 do
            local n = keys and DayDone(keys[i]) or 0
            if n > best then best = n end
        end
        for i, b in ipairs(self.bars) do
            local key = keys and keys[i]
            local n = key and DayDone(key) or 0
            local future = todayIndex and i > todayIndex
            local selected = key ~= nil and key == self.selectedKey
            b.hit.key = (not future) and key or nil
            b.hl:SetShown(selected)
            local h = (best > 0 and n > 0) and math.max(3, math.floor(BAR_MAX * n / best + 0.5)) or 2
            b.bar:SetHeight(h)
            if i == todayIndex then
                SetTexColor(b.bar, ACCENT)
                b.label:SetTextColor(ACCENT[1], ACCENT[2], ACCENT[3])
            else
                b.bar:SetColorTexture(ACCENT[1], ACCENT[2], ACCENT[3], future and 0.12 or 0.55)
                b.label:SetTextColor(TEXT_DIM[1], TEXT_DIM[2], TEXT_DIM[3])
            end
            if selected then b.label:SetTextColor(1, 1, 1) end
            -- The clicked day: the bar splits into one colored piece per exercise,
            -- bottom to top in the table's order, with a 2px gap between pieces.
            for _, kind in ipairs(KINDS) do b.segs[kind]:Hide() end
            if selected and n > 0 then
                b.bar:SetColorTexture(0, 0, 0, 0)
                local used = {}
                for _, kind in ipairs(KINDS) do
                    if DayDone(key, kind) > 0 then used[#used + 1] = kind end
                end
                local gap = (h >= #used * 3) and 2 or 0
                local room = h - gap * (#used - 1)
                local y = 0
                for j, kind in ipairs(used) do
                    local sh = math.max(1, math.floor(room * DayDone(key, kind) / n + 0.5))
                    if j == #used then sh = math.max(1, h - y) end -- the top piece takes the rounding
                    local seg = b.segs[kind]
                    seg:SetHeight(sh)
                    seg:ClearAllPoints()
                    seg:SetPoint("BOTTOM", f, "TOPLEFT", b.cx, base + y)
                    seg:Show()
                    y = y + sh + gap
                end
            end
            b.count:SetText((n > 0) and FormatNumber(n) or (future and "" or "0"))
        end
    end

    function f:FillCalendar()
        self:BuildCalendar()
        local keys, todayIndex = CalendarKeys(CAL_WEEKS)
        -- Brightness by quartile of your own active days, like a contribution chart.
        local values = {}
        if keys then
            for i = 1, todayIndex do
                local n = DayDone(keys[i])
                if n > 0 then values[#values + 1] = n end
            end
        end
        table.sort(values)
        local function Level(n)
            if n <= 0 then return 0 end
            local k = #values
            if k < 4 then return math.max(1, math.ceil(4 * n / values[k])) end
            if n <= values[math.ceil(k * 0.25)] then return 1 end
            if n <= values[math.ceil(k * 0.5)] then return 2 end
            if n <= values[math.ceil(k * 0.75)] then return 3 end
            return 4
        end
        self.calSel:Hide()
        for i, cell in ipairs(self.cells) do
            local key = keys and keys[i]
            if key and i <= todayIndex then
                cell.key = key
                SetCalendarColor(cell.tex, Level(DayDone(key)))
                cell:Show()
                if key == self.selectedKey then
                    self.calSel:ClearAllPoints()
                    self.calSel:SetPoint("CENTER", cell, "CENTER", 0, 0)
                    self.calSel:Show()
                end
            else
                cell.key = nil
                cell:Hide()
            end
        end
        -- Month names over the first week of each month, never crowded.
        for _, fs in ipairs(self.monthLabels) do fs:Hide() end
        local used, lastCol, lastMonth = 0, -10, nil
        for col = 0, CAL_WEEKS - 1 do
            local key = keys and keys[col * 7 + 1]
            local m = key and tonumber(key:sub(6, 7))
            if m and m ~= lastMonth then
                if lastMonth and col - lastCol >= 3 then
                    used = used + 1
                    local fs = self.monthLabels[used]
                    if not fs then
                        fs = CreateText(self.yearView, 9, TEXT_DIM)
                        self.monthLabels[used] = fs
                    end
                    fs:ClearAllPoints()
                    fs:SetPoint("BOTTOMLEFT", f, "TOPLEFT", 16 + 28 + col * CAL_PITCH, -372)
                    fs:SetText(MONTHS[m])
                    fs:Show()
                    lastCol = col
                end
                lastMonth = m
            end
        end
    end

    function f:Refresh()
        self.status:SetText(StatusText())
        local hasPile = #pile > 0
        self.skippedText:SetText(hasPile and ("|cffff7d0a" .. PileSummary() .. "|r saved for later.")
            or "|cff8f8f99Nothing skipped. Skip a prompt and it waits here.|r")
        self.startSkippedButton:SetEnabled(hasPile)
        self.startSkippedButton:SetAlpha(hasPile and 1 or 0.45)
        self.clearSkippedButton:SetEnabled(hasPile)
        self.clearSkippedButton:SetAlpha(hasPile and 1 or 0.45)
        self.moveButton.label:SetText(cardMoving and "Done" or "Move prompt")
        for _, kind in ipairs(KINDS) do
            local r = self.rows[kind]
            r.today:SetText(FormatNumber(TodayDone(kind)))
            r.week:SetText(FormatNumber(WeekDone(kind)))
            r.life:SetText(FormatNumber(LifetimeDone(kind)))
            local a = db.exercises[kind].on and 1 or 0.5
            r.today:SetAlpha(a); r.week:SetAlpha(a); r.life:SetAlpha(a)
        end
        self.totalRow.today:SetText(FormatNumber(TodayDone()))
        self.totalRow.week:SetText(FormatNumber(WeekDone()))
        self.totalRow.life:SetText(FormatNumber(LifetimeDone()))

        local yearView = db.activityView == "year"
        self.weekView:SetShown(not yearView)
        self.yearView:SetShown(yearView)
        for _, b in ipairs({ self.weekButton, self.yearButton }) do
            local on = (b.view == "year") == yearView
            local c = on and ACCENT or TEXT_DIM
            b.label:SetTextColor(c[1], c[2], c[3])
        end
        if yearView then self:FillCalendar() else self:FillWeek() end
        -- The legend makes room when a clicked day needs the whole line.
        local showLegend = yearView and not self.selectedKey
        self.legend:SetShown(showLegend)
        self.weekSummary:SetPoint("RIGHT", f, "RIGHT", showLegend and -130 or -16, 0)
        if self.selectedKey then
            self.weekSummary:SetText(DayBreakdown(self.selectedKey))
        elseif yearView then
            local a = ActivityStats()
            self.weekSummary:SetText(string.format(
                "Worked out |cffffffff%d %s|r in the last year  ·  %d this month  ·  Streak: |cffffffff%d|r (best %d)",
                a.year, a.year == 1 and "day" or "days", a.month, a.streak, a.best))
        else
            local skipped = 0
            skipped = LifetimeDone(nil, "skipped")
            self.weekSummary:SetText(string.format("This week: |cffffffff%s reps|r   ·   Lifetime: |cffff7d0a%s reps|r%s   ·   Skipped: %s",
                FormatNumber(WeekDone()), FormatNumber(LifetimeDone()),
                Sync.Since() and (" since " .. NiceDate(Sync.Since())) or "", FormatNumber(skipped)))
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
    -- How many skipped exercises are waiting, in the corner.
    b.badge = b:CreateFontString(nil, "OVERLAY")
    b.badge:SetFont(FONT, 10, "OUTLINE")
    b.badge:SetTextColor(ACCENT[1], ACCENT[2], ACCENT[3])
    b.badge:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", -4, 5)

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
        if #pile > 0 then
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine("Skipped workouts: " .. PileSummary(), ACCENT[1], ACCENT[2], ACCENT[3])
            for _, e in ipairs(pile) do
                GameTooltip:AddDoubleLine("  " .. EXERCISES[e.kind].name, FormatNumber(e.reps), 1, 1, 1, 1, 1, 1)
            end
            GameTooltip:AddLine("Open the window and click Start skipped workouts.", TEXT_DIM[1], TEXT_DIM[2], TEXT_DIM[3], true)
        end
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
    minimapButton.badge:SetText(#pile > 0 and tostring(#pile) or "")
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
    Print("your reps (today / this week / lifetime, all characters):")
    for _, kind in ipairs(KINDS) do
        print(string.format("  %s: %s / %s / %s", EXERCISES[kind].name,
            FormatNumber(TodayDone(kind)), FormatNumber(WeekDone(kind)), FormatNumber(LifetimeDone(kind))))
    end
    print(string.format("  All: %s / %s / %s%s", FormatNumber(TodayDone()), FormatNumber(WeekDone()),
        FormatNumber(LifetimeDone()), Sync.Since() and ("   (since " .. NiceDate(Sync.Since()) .. ")") or ""))
end

local function PrintHelp()
    Print("commands:")
    print("  /fitness - open the options and totals window")
    print("  /fitness stats - print your totals in chat")
    print("  /fitness on | off - resume or pause on this character")
    print("  /fitness test [eat | flight | quest | dungeon | death] - show a sample prompt")
    print("  /fitness test workout - show a sample workout (several exercises waiting)")
    print("  /fitness skipped - do all your skipped workouts now, as one workout")
    print("  /fitness clear - drop every waiting prompt (not counted)")
    print("  /fitness clear skipped - let your skipped workouts go (they stay counted as skipped)")
    print("  /fitness minimap - show or hide the minimap button")
    print("  /fitness reminder - turn the hourly reminder on or off")
    print("  /fitness export | import - carry your progress to another computer")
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
    elseif cmd == "test" and (arg == "workout" or arg == "queue") then
        Enqueue("quest", "Test: you turned in a quest.", "Test: %d quests turned in.")
        Enqueue("eat", "Test: you sat down to eat.", "Test: you ate %d times.")
        Enqueue("death", "Test: you died.", "Test: you died %d times.")
    elseif cmd == "test" then
        local kind = TEST_ALIASES[arg] or KINDS[math.random(#KINDS)]
        Enqueue(kind, "Test: " .. string.lower(EXERCISES[kind].when), "Test: %d waiting.")
    elseif cmd == "skipped" or cmd == "catchup" or cmd == "ready" or cmd == "start" then
        StartSkipped()
    elseif cmd == "clear" and arg == "skipped" then
        local n = ClearSkipped()
        Print(n == 0 and "no skipped workouts to clear." or (n .. " skipped exercise(s) cleared."))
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
    elseif cmd == "export" or cmd == "share" then
        Sync.Open("export")
    elseif cmd == "import" then
        Sync.Open("import")
    elseif cmd == "reminder" or cmd == "reminders" then
        db.hourlyReminder = not db.hourlyReminder
        RefreshOptions()
        Print(db.hourlyReminder and "hourly reminder on." or "hourly reminder off.")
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
    hasQuestTurnedIn = TryRegister("QUEST_TURNED_IN")
    if not hasQuestTurnedIn and type(ERR_QUEST_COMPLETE_S) == "string" then
        QUEST_DONE_PATTERN = "^" .. ERR_QUEST_COMPLETE_S:gsub("([%(%)%.%+%-%*%?%[%]%^%$])", "%%%1"):gsub("%%s", "(.+)") .. "$"
        TryRegister("CHAT_MSG_SYSTEM")
    end
    for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "PLAYER_DEAD", "PLAYER_ALIVE",
        "PLAYER_UNGHOST", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "ENCOUNTER_END", "BOSS_KILL",
        "GROUP_ROSTER_UPDATE" }) do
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
    PLAYER_ENTERING_WORLD = function(isLogin, isReload)
        pauseUntil = Now() + 3
        Baseline()
        CheckInstance()
        UpdateHold()
        if isLogin and #pile > 0 and C_Timer and C_Timer.After then
            C_Timer.After(6, function()
                if #pile == 0 then return end
                Print("you have " .. PileSummary() .. " in your skipped workouts. /fitness skipped when you're ready.")
            end)
        end
        -- Exercises still waiting from before a /reload or logout come back.
        if (isLogin or isReload) and #queue > 0 and C_Timer and C_Timer.After then
            C_Timer.After(4, function()
                if #queue == 0 then return end
                Print(#queue .. (#queue == 1 and " exercise is" or " exercises are") .. " still waiting from last time.")
                Safe(ShowNext)
            end)
        end
        if not charDB.hinted then
            charDB.hinted = true
            if C_Timer and C_Timer.After then
                C_Timer.After(5, function()
                    Print("ready! Eat, fly, quest, run dungeons... and move. Type /fitness for options and totals.")
                end)
            end
        end
    end,
    ZONE_CHANGED_NEW_AREA = function()
        CheckInstance()
        UpdateHold()
    end,
    PLAYER_DEAD = function() OnDied() end,
    GROUP_ROSTER_UPDATE = function()
        -- Wait a moment: the roster can read empty for an instant while it changes.
        if C_Timer and C_Timer.After then
            C_Timer.After(2, function() Safe(Group.CheckLeft) end)
        else
            Group.CheckLeft()
        end
    end,
    PLAYER_ALIVE = function() CheckInstance() end,
    PLAYER_UNGHOST = function() CheckInstance() end,
    QUEST_TURNED_IN = function(questID) OnQuestTurnedIn(questID) end,
    CHAT_MSG_SYSTEM = function(text)
        if hasQuestTurnedIn or not QUEST_DONE_PATTERN then return end
        text = PlainString(text)
        if text and text:match(QUEST_DONE_PATTERN) then OnQuestTurnedIn(nil) end
    end,
    ENCOUNTER_END = function(_, encounterName, _, _, success)
        if IsSecret(success) then return end
        if success == 1 or success == true then OnBossKilled(encounterName) end
    end,
    BOSS_KILL = function(_, encounterName) OnBossKilled(encounterName) end,
    PLAYER_REGEN_DISABLED = function()
        if db.hideInCombat and card and card:IsShown() and not cardMoving then card:Hide() end
    end,
    PLAYER_REGEN_ENABLED = function()
        if Notice.pending then
            local p = Notice.pending
            Notice.Summary(p[1], p[2], p[3])
        end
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
