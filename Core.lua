-- Every file of the addon shares one private table (names defined at the top
-- of any file are visible in all of them; Lua's 200-locals limit doesn't apply).
local addonName, ns = ...
if not getmetatable(ns) then setmetatable(ns, { __index = _G }) end
setfenv(1, ns)

ADDON_NAME = addonName
ADDON_TITLE = "Forever Fitness"

-- Forever Fitness: real exercise for in-game moments.
--   eat or drink      -> push-ups
--   take a flight     -> crunches
--   turn in a quest   -> squats
--   finish a dungeon  -> bird dogs
--   die               -> dead bugs
--   level up          -> jumping jacks
--
-- Client notes (Forever, 12.x engine):
--  * COMBAT_LOG_EVENT_UNFILTERED is forbidden on this client: never named here.
--  * Auras can raise errors or be secret in combat, so the food check runs out of
--    combat only (you can't eat in combat anyway) and every read is guarded.
--  * Event arguments (boss results, quest IDs) may be secret: never compared unchecked.

-------------------------------------------------------------------------------
-- Style
-------------------------------------------------------------------------------
FONT = STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"
FLAT = "Interface\\Buttons\\WHITE8x8"
MEDIA = "Interface\\AddOns\\" .. ADDON_NAME .. "\\media\\"

ACCENT = { 1.00, 0.49, 0.04 }
DANGER = { 0.85, 0.25, 0.25 }
GOOD = { 0.32, 0.86, 0.42 }
PANEL_BG = { 0.06, 0.06, 0.07, 0.97 }
PANEL_BORDER = { 0, 0, 0, 1 }
HEADER_BG = { 0.10, 0.10, 0.12, 1 }
WIDGET_BG = { 0.13, 0.13, 0.15, 1 }
WIDGET_BORDER = { 0.30, 0.30, 0.32, 1 }
ROW_BG = { 1, 1, 1, 0.03 }
TEXT_MAIN = { 0.92, 0.92, 0.92 }
TEXT_DIM = { 0.58, 0.58, 0.62 }

-------------------------------------------------------------------------------
-- Exercises
-------------------------------------------------------------------------------
KINDS = { "eat", "flight", "quest", "dungeon", "death", "level" }

EXERCISES = {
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
    level = {
        name = "Jumping jacks", one = "jumping jack", when = "Level up", reps = 20,
        icon = "Interface\\Icons\\Ability_Rogue_Sprint",
        cue = "Stand tall, feet together, arms by your sides. Jump your feet out a little wider than your shoulders while your arms swing out and up overhead, then jump back to the start. Land softly on the balls of your feet with knees slightly bent. Easier on the joints: step one foot out at a time instead of jumping (step jacks), arms the same. A celebration: keep it light and springy.",
    },
}

-- One color per exercise for the day breakdown, stacked in KINDS order (checked
-- for color-blind separation and contrast against the dark panel).
KIND_COLORS = {
    eat = { 0.200, 0.549, 0.929 },     -- blue
    flight = { 0.906, 0.400, 0.141 },  -- orange
    quest = { 0.000, 0.659, 0.533 },   -- aqua
    dungeon = { 0.824, 0.557, 0.020 }, -- yellow
    death = { 0.886, 0.302, 0.545 },   -- magenta
    level = { 0.039, 0.675, 0.137 },   -- green
}

-- Buff names that mean "eating or drinking". Localized names come from the spells
-- themselves (433 Food, 430 Drink); the English names are a fallback.
FOOD_SPELLS = { 433, 430 }
FOOD_NAMES_EN = { "Food", "Drink", "Food & Drink", "Refreshment" }

-------------------------------------------------------------------------------
-- Saved variables
-------------------------------------------------------------------------------
-- Account-wide: ForeverFitnessDB
DEFAULTS = {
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
    dailyGoal = 100,       -- reps a day to aim for (0 = no goal)
    restAfterGoal = true,  -- once today's goal is met, no more prompts, reminders or stretch breaks today
    freshStart = true,     -- a new day clears workouts left waiting or skipped from earlier days
    stretchMinutes = 60,   -- a stretch break after this long playing (0 = never)
    cooldownStretch = true, -- after a real workout, offer a cool-down stretch
    activityView = "week", -- "week" bars or the "year" calendar in the window
}
BOOLEANS = { "raidsCount", "playSound", "hideInCombat", "chatNote", "showMinimap", "holdInDungeons",
    "hourlyReminder", "cooldownStretch", "restAfterGoal", "freshStart" }
LIMITS = { eatCooldown = { 0, 30 }, dungeonMinutes = { 1, 60 }, dailyGoal = { 0, 1000 }, stretchMinutes = { 0, 180 } }
REPS_MIN, REPS_MAX, REPS_DEFAULT = 1, 100, 10
QUEUE_MAX_REPS = 500
DAYS_KEPT = 400 -- days of history (week chart, today, this week)
-- Per character: ForeverFitnessCharDB = { paused, totals, run, hinted, queue, skipped }

-- Waiting exercises: { kind, reps, events, reason, counted }; saved per character.
-- counted = reps already added to the "skipped" totals (they came from the pile).
queue = {}
-- The skipped pile: exercises put off for later, same shape. Done later, they move
-- from "skipped" to "done" in the totals.
pile = {}

function IsNumber(v)
    return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

function Clamp(v, lo, hi)
    return math.max(lo, math.min(hi, v))
end

function SanitizePosition(p)
    if type(p) ~= "table" or type(p[1]) ~= "string" or not IsNumber(p[3]) or not IsNumber(p[4]) then
        return nil
    end
    return { p[1], type(p[2]) == "string" and p[2] or p[1], p[3], p[4] }
end

-- { eat = { done = n, skipped = n }, ... } with whole, non-negative numbers.
function SanitizeTotals(t)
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

function IsDayKey(k)
    return type(k) == "string" and k:match("^%d%d%d%d%-%d%d%-%d%d$") ~= nil
end

-- { eat = n, ... } reps done that day, whole and non-negative.
function SanitizeDay(t)
    if type(t) ~= "table" then t = {} end
    local clean = {}
    for _, kind in ipairs(KINDS) do
        clean[kind] = IsNumber(t[kind]) and math.max(0, math.floor(t[kind])) or 0
    end
    return clean
end

function SanitizeDB(d)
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
            reps = IsNumber(e.reps) and Clamp(math.floor(e.reps + 0.5), REPS_MIN, REPS_MAX)
                or EXERCISES[kind].reps or REPS_DEFAULT,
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
    d.stretchPosition = SanitizePosition(d.stretchPosition)
    d.goalDay = IsDayKey(d.goalDay) and d.goalDay or nil -- the last day the goal was reached
    d.stretchDone = IsNumber(d.stretchDone) and math.max(0, math.floor(d.stretchDone)) or 0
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
function SanitizeQueue(list)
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

function SanitizeCharDB(c)
    if type(c.paused) ~= "boolean" then c.paused = false end
    if type(c.hinted) ~= "boolean" then c.hinted = nil end
    c.totals = SanitizeTotals(c.totals)
    c.queue = SanitizeQueue(c.queue)
    c.skipped = SanitizeQueue(c.skipped)
    c.runAdded = SanitizeQueue(c.runAdded) -- saved during this dungeon run, for the summary
    c.snoozeUntil = IsNumber(c.snoozeUntil) and c.snoozeUntil or nil -- wall-clock time
    c.listDay = IsDayKey(c.listDay) and c.listDay or nil -- the day the waiting and skipped lists belong to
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

function LoadSaved()
    if type(_G.ForeverFitnessDB) ~= "table" then _G.ForeverFitnessDB = {} end
    db = ForeverFitnessDB
    SanitizeDB(db)
    if type(_G.ForeverFitnessCharDB) ~= "table" then _G.ForeverFitnessCharDB = {} end
    charDB = ForeverFitnessCharDB
    SanitizeCharDB(charDB)
    queue = charDB.queue
    pile = charDB.skipped
end

-------------------------------------------------------------------------------
-- Chat and errors
-------------------------------------------------------------------------------
function Print(msg)
    print("|cffff7d0a" .. ADDON_TITLE .. "|r: " .. msg)
end

reportedErrors = 0
function ReportError(err)
    if reportedErrors >= 3 then return end
    reportedErrors = reportedErrors + 1
    Print("error (please report it): " .. tostring(err))
end

function Safe(fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then ReportError(err) end
    return ok
end

function FormatNumber(n)
    local s = tostring(math.floor(n))
    local formatted = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
    return (formatted:gsub("^,", ""))
end

-------------------------------------------------------------------------------
-- Reading the client safely
-------------------------------------------------------------------------------
function IsSecret(v)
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
function SafeBool(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, v = pcall(fn, ...)
    if not ok or IsSecret(v) then return nil end
    return v and true or false
end

function InCombat()
    return SafeBool(InCombatLockdown) or false
end

function Now()
    return GetTime and GetTime() or 0
end

-- Wall-clock seconds (survives logouts), or nil when unavailable.
function WallClock()
    if type(time) ~= "function" then return nil end
    local ok, t = pcall(time)
    return ok and IsNumber(t) and t or nil
end

function TodayString()
    if type(date) ~= "function" then return "" end
    local ok, s = pcall(date, "%Y-%m-%d")
    return ok and type(s) == "string" and s or ""
end

function PlainString(v)
    if type(v) ~= "string" or IsSecret(v) then return nil end
    return v
end

function FoodNames()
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

function AurasSecret()
    local fn = C_Secrets and C_Secrets.ShouldAurasBeSecret
    return SafeBool(fn) == true
end

-- The name of buff i on the player, or nil (none, unreadable or secret).
function BuffName(i)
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
function IsEating()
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

function OnTaxi()
    return SafeBool(UnitOnTaxi, "player")
end

function DeadOrGhost()
    return SafeBool(UnitIsDeadOrGhost, "player") or false
end

-- name, kind ("party", "raid", "none"...), instanceID
function InstanceNow()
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
Group = { SIZE = 5, MINUTES = 30, REENTER_GRACE = 15 * 60 }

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

function QuestTitle(questID)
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
function SetTexColor(tex, c, a)
    tex:SetColorTexture(c[1], c[2], c[3], a or c[4] or 1)
end

function AddBackdrop(frame, bgColor, borderColor)
    local border = frame:CreateTexture(nil, "BACKGROUND", nil, -8)
    border:SetAllPoints(frame)
    SetTexColor(border, borderColor)
    local bg = frame:CreateTexture(nil, "BACKGROUND", nil, -7)
    bg:SetPoint("TOPLEFT", frame, "TOPLEFT", 1, -1)
    bg:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -1, 1)
    SetTexColor(bg, bgColor)
    return bg, border
end

function CreateText(parent, size, color, justify, flags)
    local fs = parent:CreateFontString(nil, "OVERLAY")
    fs:SetFont(FONT, size, flags or "")
    fs:SetTextColor(color[1], color[2], color[3])
    fs:SetJustifyH(justify or "LEFT")
    return fs
end

function ShowTooltip(owner, text)
    if not text then return end
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    GameTooltip:SetText(text, 1, 1, 1, 1, true)
    GameTooltip:Show()
end

-- A game icon, falling back to the addon's own icon when the file is missing.
function SetIcon(tex, path)
    local ok, result = pcall(tex.SetTexture, tex, path)
    if not ok or result == false then tex:SetTexture(MEDIA .. "icon") end
    if tex.SetTexCoord then tex:SetTexCoord(0.07, 0.93, 0.07, 0.93) end
end

function CreateFlatButton(parent, text, w, h)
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

function CreateSectionHeader(parent, text, y)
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

function CreateCheckbox(parent, label, getter, setter, tooltip)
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
function CreateStepper(parent, minV, maxV, getter, setter, tooltip)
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

function CreateSlider(parent, label, minV, maxV, step, formatter, getter, setter, tooltip)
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
function ApplyFramePosition(frame, key, point, x, y)
    frame:ClearAllPoints()
    local p = db[key]
    if p then
        frame:SetPoint(p[1], UIParent, p[2], p[3], p[4])
    else
        frame:SetPoint(point, UIParent, point, x, y)
    end
end

function SaveFramePosition(frame, key)
    local x, y = frame:GetLeft(), frame:GetTop()
    if not x or not y then return end
    local scale = frame:GetEffectiveScale() / UIParent:GetEffectiveScale()
    db[key] = { "TOPLEFT", "BOTTOMLEFT", x * scale, y * scale }
end

-- A dark window with a title bar that drags it; Esc closes it.
function CreateWindow(name, w, h, positionKey, defaultY, subtitleText)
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

function GetVersion()
    local fn = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
    if not fn then return nil end
    local ok, v = pcall(fn, ADDON_NAME, "Version")
    return ok and type(v) == "string" and v or nil
end

-------------------------------------------------------------------------------
-- Tally
-------------------------------------------------------------------------------
-- defined under Options window  (RefreshOptions)
-- defined under Minimap button  (UpdateMinimapButton)

DAY = 86400

function DayKey(t)
    if type(date) ~= "function" then return nil end
    local ok, s = pcall(date, "%Y-%m-%d", t)
    return ok and IsDayKey(s) and s or nil
end

function TodayKey()
    local now = WallClock()
    return now and DayKey(now) or nil
end

-- Day keys for the last `weeks` calendar weeks, Monday first, ending with this
-- Sunday, and today's position in the list; nil when the clock can't be read.
function CalendarKeys(weeks)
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
function WeekKeys()
    return CalendarKeys(1)
end

-- Reps done on one day; kind nil = every exercise.
-- Includes other computers' imported progress for that date.
function DayDone(key, kind)
    if not key then return 0 end
    local n = 0
    local day = db.days[key]
    if day then
        if kind then n = day[kind] or 0 else for _, k in ipairs(KINDS) do n = n + (day[k] or 0) end end
    end
    for _, dev in pairs(db.imported) do
        day = dev.days[key]
        if day then
            if kind then n = n + (day[kind] or 0) else for _, k in ipairs(KINDS) do n = n + (day[k] or 0) end end
        end
    end
    return n
end

function TodayDone(kind)
    return DayDone(TodayKey(), kind)
end

function WeekDone(kind)
    local keys = WeekKeys()
    if not keys then return 0 end
    local n = 0
    for _, key in ipairs(keys) do n = n + DayDone(key, kind) end
    return n
end

-- Workout days: in the last 365 days, this month, and streaks of days in a row
-- (today not done yet doesn't break the current streak).
function ActivityStats()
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
function LifetimeDone(kind, field)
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

function Record(kind, reps, done)
    local field = done and "done" or "skipped"
    db.totals[kind][field] = db.totals[kind][field] + reps
    charDB.totals[kind][field] = charDB.totals[kind][field] + reps
    local key = TodayKey()
    if done and key then
        db.days[key] = db.days[key] or SanitizeDay(nil)
        db.days[key][kind] = db.days[key][kind] + reps
        db.since = db.since or key
    end
    if done then
        if Stretch then Stretch.Note(kind, reps) end
        if CheckGoal then CheckGoal() end
    end
    if RefreshOptions then RefreshOptions() end
end

-- Reps that were counted as skipped and then done after all.
function Unskip(kind, reps)
    if reps <= 0 then return end
    db.totals[kind].skipped = math.max(0, db.totals[kind].skipped - reps)
    charDB.totals[kind].skipped = math.max(0, charDB.totals[kind].skipped - reps)
end

-- Adds an exercise to a list (queue or pile), merging with the same exercise.
function MergeInto(list, kind, reps, events, reason, counted)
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

function PileReps()
    local n = 0
    for _, e in ipairs(pile) do n = n + e.reps end
    return n
end

-- "3 exercises, 40 reps"
function PileSummary()
    local n = #pile
    return n .. (n == 1 and " exercise, " or " exercises, ") .. FormatNumber(PileReps()) .. " reps"
end

-- Puts an exercise on the skipped pile. Reps not yet counted as skipped are
-- counted now, so the "Skipped" total always matches what you put off.
function AddToPile(entry)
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
skipHinted = false
function SkipHint()
    if skipHinted then return end
    skipHinted = true
    Print("saved to your skipped workouts. When you're ready, click the minimap button and Start skipped workouts, or type /fitness skipped.")
end

-- "Dec 11, 2026" from "2026-12-11".
MONTHS = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" }
function NiceDate(key)
    local y, m, d = (key or ""):match("^(%d+)-(%d+)-(%d+)$")
    if not y then return nil end
    return (MONTHS[tonumber(m)] or m) .. " " .. tonumber(d) .. ", " .. y
end
