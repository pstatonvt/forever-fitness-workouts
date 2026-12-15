-- Every file of the addon shares one private table (names defined at the top
-- of any file are visible in all of them; Lua's 200-locals limit doesn't apply).
local addonName, ns = ...
if not getmetatable(ns) then setmetatable(ns, { __index = _G }) end
setfenv(1, ns)

-------------------------------------------------------------------------------
-- Options window
-------------------------------------------------------------------------------

function StatusText()
    if charDB.paused then return "|cff8f8f99Paused on this character.|r Nothing new is prompted." end
    local n = #queue
    local snooze = SnoozeLeft()
    if snooze then
        return "|cffffb000Snoozed|r for " .. math.ceil(snooze / 60) .. " more min. Today: " .. TodayProgress() .. " reps" ..
            (#pile > 0 and ("   ·   " .. #pile .. " saved") or "")
    end
    if GoalRest() then
        return "|cff52dc6bGoal reached.|r Resting until midnight. Today: " .. TodayProgress() .. " reps" ..
            (#pile > 0 and ("   ·   " .. #pile .. " skipped") or "")
    end
    return "|cff52dc6bActive.|r Today: " .. TodayProgress() .. " reps" ..
        (n > 0 and ("   ·   " .. n .. " waiting") or "") ..
        (#pile > 0 and ("   ·   " .. #pile .. " skipped") or "")
end

function SetPaused(on)
    charDB.paused = on and true or false
    if UpdateMinimapButton then UpdateMinimapButton() end
    if RefreshOptions then RefreshOptions() end
    Print(charDB.paused and "paused on this character. Type /fitness on to start again."
        or "active on this character. Get moving!")
end

DAY_LABELS = { "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun" }
BAR_MAX = 58 -- pixels for the best day of the week
CAL_WEEKS, CAL_PITCH = 53, 10 -- the year calendar: columns, and pixels per square with its gap
CAL_ALPHA = { 0.28, 0.5, 0.75, 1 } -- the accent, faded to bright, for levels 1-4

function SetCalendarColor(tex, level)
    if level == 0 then
        tex:SetColorTexture(1, 1, 1, 0.06)
    else
        tex:SetColorTexture(ACCENT[1], ACCENT[2], ACCENT[3], CAL_ALPHA[level])
    end
end

-- "Wed Dec 9" from "2026-12-09".
function DayTitle(key)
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
function Swatch(kind)
    local c = KIND_COLORS[kind]
    return string.format("|T%s:9:9:0:0:8:8:0:8:0:8:%d:%d:%d|t", FLAT,
        math.floor(c[1] * 255 + 0.5), math.floor(c[2] * 255 + 0.5), math.floor(c[3] * 255 + 0.5))
end

-- "Wed Dec 9: [] 20 push-ups  [] 10 squats  (30 reps)", or a rest day.
function DayBreakdown(key)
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

function DayTooltip(owner, key, hint)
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

function ResetPromptPosition()
    db.promptPosition = nil
    if card then ApplyFramePosition(card, "promptPosition", "TOP", 0, -150) end
    Print("prompt position reset.")
end

function CreateOptions()
    local version = GetVersion()
    local W = 600
    local f = CreateWindow("ForeverFitnessOptions", W, 560, "optionsPosition", 20,
        "Options" .. (version and ("   v" .. version) or ""))
    local controls = {}
    local function Track(c) controls[#controls + 1] = c; return c end
    local dbParent -- the Settings page, once it exists
    local function DbCheck(label, key, x, y, tooltip, after)
        local cb = CreateCheckbox(dbParent or f, label, function() return db[key] end, function(v)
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
    local ACT_Y = -162 - #KINDS * ROW - 44 -- below the exercise table
    CreateSectionHeader(f, "Activity", ACT_Y)
    local base = ACT_Y - 96 -- bottom of the bars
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
    f.yearButton:SetPoint("TOPRIGHT", f, "TOPRIGHT", -16, ACT_Y + 6)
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
    f.barBase = base
    f.goalLine = week:CreateTexture(nil, "ARTWORK", nil, 2)
    f.goalLine:SetHeight(1)
    f.goalLine:SetColorTexture(1, 1, 1, 0.35)
    f.goalLabel = CreateText(week, 9, TEXT_DIM, "RIGHT")
    f.goalLabel:SetPoint("BOTTOMRIGHT", f.goalLine, "TOPRIGHT", 0, 1)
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
    local GRID_LEFT, GRID_TOP = 16 + 28, ACT_Y - 28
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
    -- Settings: its own page over the Progress one (tabs in the title bar)
    ---------------------------------------------------------------------------
    local sp = CreateFrame("Frame", nil, f)
    sp:SetPoint("TOPLEFT", f, "TOPLEFT", 1, -33)
    sp:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -1, 34)
    sp:SetFrameLevel(f:GetFrameLevel() + 20)
    sp:EnableMouse(true)
    local spBg = sp:CreateTexture(nil, "BACKGROUND")
    spBg:SetAllPoints(sp)
    SetTexColor(spBg, PANEL_BG, 1)
    sp:Hide()
    f.settingsPage = sp
    dbParent = sp
    local function Tab(text, page, x)
        local b = CreateFlatButton(f.closeButton:GetParent(), text, 70, 20)
        b:SetPoint("RIGHT", f.closeButton, "LEFT", x, 0)
        b:SetScript("OnClick", function() f:ShowPage(page) end)
        return b
    end
    f.settingsTab = Tab("Settings", "settings", -8)
    f.progressTab = Tab("Progress", "progress", -86)
    function f:ShowPage(page)
        self.page = page == "settings" and "settings" or "progress"
        sp:SetShown(self.page == "settings")
        for _, t in ipairs({ { self.progressTab, "progress" }, { self.settingsTab, "settings" } }) do
            local on = t[2] == self.page
            t[1].restColor = on and ACCENT or PANEL_BORDER
            SetTexColor(t[1].borderTex, t[1].restColor)
            t[1].label:SetTextColor(on and ACCENT[1] or TEXT_MAIN[1], on and ACCENT[2] or TEXT_MAIN[2], on and ACCENT[3] or TEXT_MAIN[3])
        end
    end
    f:ShowPage("progress")

    CreateSectionHeader(sp, "Prompts", -78)
    local eatCd = CreateSlider(sp, "Push-ups at most every", 0, 30, 1,
        function(v) return v == 0 and "every time" or (v .. " min") end,
        function() return db.eatCooldown end, function(v) db.eatCooldown = v end,
        "Casters drink after nearly every fight. This limits push-up prompts to one per this many minutes.\nSet to 0 for every time you eat or drink.")
    eatCd:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -98)
    eatCd:SetWidth(250)
    Track(eatCd)
    local minutes = CreateSlider(sp, "Other dungeons count after", 1, 60, 1, function(v) return v .. " min" end,
        function() return db.dungeonMinutes end, function(v) db.dungeonMinutes = v end,
        "Classic dungeons count as finished when their last boss dies (any wing's last boss for Scarlet Monastery, Dire Maul and the like). Bird dogs come when you leave.\n\nAny dungeon also counts after 30 minutes inside with a full group of 5, when you leave the dungeon or the group, even if the last boss went unseen.\n\nDungeons the addon doesn't know (and raids) count when you leave alive after killing a boss or staying at least this long.\n\nDying and running back in, or popping out for repairs, doesn't end the run.")
    minutes:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -142)
    minutes:SetWidth(250)
    Track(minutes)
    DbCheck("Raids count as dungeons", "raidsCount", 16, -186,
        "Leaving a raid gives bird dogs too, by the same rule as dungeons.")

    DbCheck("Sound", "playSound", 316, -98, "Play the ready-check sound when a prompt appears.")
    DbCheck("Chat line when done", "chatNote", 316, -120,
        "After you check an exercise off, print your new totals in chat (only you see it).")
    DbCheck("Wait until combat ends", "hideInCombat", 316, -142,
        "Hide the prompt during combat and bring it back, with everything that came up, when the fight is over.")
    DbCheck("Minimap button", "showMinimap", 316, -164,
        "Show the Forever Fitness button on the minimap.\nYou can also type /fitness minimap.",
        function() UpdateMinimapButton() end)
    DbCheck("Save prompts in dungeons", "holdInDungeons", 316, -186,
        "Inside dungeons, raids and battlegrounds, prompts don't pop up: a small notice says what was added to your queue.\nWhen the dungeon's done, a summary lists it all and offers to start the workout.")
    DbCheck("Hourly reminder", "hourlyReminder", 316, -208,
        "Once an hour, if workouts are waiting in your queue, a small notice reminds you. Click it to start.")

    CreateSectionHeader(sp, "Goals and breaks", -240)
    local goal = CreateSlider(sp, "Daily goal", 0, 500, 10,
        function(v) return v == 0 and "off" or (v .. " reps") end,
        function() return db.dailyGoal end, function(v) db.dailyGoal = v; RefreshOptions() end,
        "Reps a day to aim for. The week chart shows it as a line, and a small celebration pops up the first time you reach it each day.\nSet to off for no goal.")
    goal:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -260)
    goal:SetWidth(250)
    Track(goal)
    local breaks = CreateSlider(sp, "Stretch break every", 0, 180, 15,
        function(v) return v == 0 and "never" or (v .. " min") end,
        function() return db.stretchMinutes end, function(v) db.stretchMinutes = v end,
        "After this long playing, a short guided stretch break for what sitting tightens: neck, chest, hips and wrists (about 3 minutes).\nIt waits until you're out of combat and out of dungeons.")
    breaks:SetPoint("TOPLEFT", f, "TOPLEFT", 316, -260)
    breaks:SetWidth(250)
    Track(breaks)
    DbCheck("Cool-down stretch after workouts", "cooldownStretch", 16, -308,
        "After a workout of 30 reps or more, stretches for the muscles you just used, while they're warm (the best time to stretch).")
    DbCheck("Rest after daily goal", "restAfterGoal", 16, -330,
        "Once you reach your daily goal, nothing new pops up for the rest of the day: no prompts, no hourly reminder, no stretch breaks. At midnight (your computer's clock) everything starts again as normal; nothing to turn back on.\nTurn this off to keep getting prompts after your goal. Also: /fitness rest.",
        function() if UpdateMinimapButton then UpdateMinimapButton() end end)
    DbCheck("Fresh start each day", "freshStart", 316, -330,
        "Each new day starts clean: workouts still waiting or in your skipped pile from earlier days are cleared (they count as skipped).\nTurn this off to keep them until you do them.")
    local snooze = CreateFlatButton(sp, "Snooze 1 hour", 120, 22)
    snooze:SetPoint("TOPLEFT", f, "TOPLEFT", 316, -304)
    snooze.tooltip = "Nothing pops up for an hour: prompts are saved to your skipped workouts (not counted as skipped).\nAlso: /fitness snooze 30, /fitness snooze off, or shift-click the minimap button."
    snooze:SetScript("OnClick", function() Safe(function() if SnoozeLeft() then EndSnooze() else Snooze(60) end end) end)
    f.snoozeButton = snooze
    local stretchNow = CreateFlatButton(sp, "Stretch now", 100, 22)
    stretchNow:SetPoint("LEFT", snooze, "RIGHT", 8, 0)
    stretchNow.tooltip = "Start a stretch break right now."
    stretchNow:SetScript("OnClick", function() Safe(Stretch.Show, "break", DESK_BREAK) end)

    CreateSectionHeader(sp, "Prompt and progress", -366)
    local move = CreateFlatButton(sp, "Move prompt", 104, 22)
    move:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -386)
    move.tooltip = "Show the prompt so you can drag it where you want it.\nYou can also drag the prompt itself any time it's up; it remembers where you leave it."
    move:SetScript("OnClick", function() SetCardMoving(not cardMoving) end)
    f.moveButton = move
    local test = CreateFlatButton(sp, "Test prompt", 96, 22)
    test:SetPoint("LEFT", move, "RIGHT", 8, 0)
    test.tooltip = "Show a sample prompt. Checking it off counts like a real one."
    test:SetScript("OnClick", function() SlashCmdList.FOREVERFITNESS("test") end)
    local testWorkout = CreateFlatButton(sp, "Test workout", 100, 22)
    testWorkout:SetPoint("LEFT", test, "RIGHT", 8, 0)
    testWorkout.tooltip = "Show a sample workout with three exercises waiting."
    testWorkout:SetScript("OnClick", function() SlashCmdList.FOREVERFITNESS("test workout") end)
    local resetPos = CreateFlatButton(sp, "Reset position", 112, 22)
    resetPos:SetPoint("LEFT", testWorkout, "RIGHT", 8, 0)
    resetPos.tooltip = "Put the prompt back in its starting place, at the top middle of the screen."
    resetPos:SetScript("OnClick", function() Safe(ResetPromptPosition) end)
    local shareLabel = CreateText(sp, 11, TEXT_DIM)
    shareLabel:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -426)
    shareLabel:SetText("Another computer?")
    local export = CreateFlatButton(sp, "Export progress", 120, 22)
    export:SetPoint("TOPLEFT", f, "TOPLEFT", 130, -422)
    export:SetScript("OnClick", function() Safe(Sync.Open, "export") end)
    f.exportButton = export
    local import = CreateFlatButton(sp, "Import progress", 120, 22)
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

    local reset = CreateFlatButton(sp, "Reset totals", 104, 22)
    reset:SetPoint("TOPRIGHT", f, "TOPRIGHT", -16, -386)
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
        -- The daily goal as a faint line across the bars; the scale makes room for it.
        local goal = db.dailyGoal
        if goal > 0 then
            best = math.max(best, goal)
            self.goalLine:ClearAllPoints()
            self.goalLine:SetPoint("BOTTOMLEFT", self, "TOPLEFT", 16, self.barBase + math.floor(BAR_MAX * goal / best + 0.5))
            self.goalLine:SetPoint("RIGHT", self, "RIGHT", -16, 0)
            self.goalLine:Show()
            self.goalLabel:SetText("goal " .. FormatNumber(goal))
            self.goalLabel:Show()
        else
            self.goalLine:Hide()
            self.goalLabel:Hide()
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
                    fs:SetPoint("BOTTOMLEFT", f, "TOPLEFT", 16 + 28 + col * CAL_PITCH, ACT_Y - 26)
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
        local left = SnoozeLeft()
        self.snoozeButton.label:SetText(left and ("End snooze (" .. math.ceil(left / 60) .. "m)") or "Snooze 1 hour")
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

function ToggleOptions()
    if not options then options = CreateOptions() end
    options:SetShown(not options:IsShown())
end

function OpenOptions()
    if not options then options = CreateOptions() end
    options:Show()
end

function RegisterSettingsPage()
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
        "dead bugs when you die, and jumping jacks when you level up.\n" ..
        "Plus cool-down stretches after workouts and stretch breaks while you play.\n\n" ..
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

function PositionMinimapButton()
    local angle = math.rad(db.minimapAngle)
    local radius = (Minimap:GetWidth() or 140) / 2 + 10
    minimapButton:ClearAllPoints()
    minimapButton:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * radius, math.sin(angle) * radius)
end

function CreateMinimapButton()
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
        if button == "RightButton" then
            SetPaused(not charDB.paused)
        elseif IsShiftKeyDown and IsShiftKeyDown() then
            if SnoozeLeft() then EndSnooze() else Snooze(60) end
        else
            ToggleOptions()
        end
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
        GameTooltip:AddLine("Shift-click: " .. (SnoozeLeft() and "end the snooze" or "snooze for an hour"), 1, 1, 1)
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
