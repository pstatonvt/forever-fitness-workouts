-- Every file of the addon shares one private table (names defined at the top
-- of any file are visible in all of them; Lua's 200-locals limit doesn't apply).
local addonName, ns = ...
if not getmetatable(ns) then setmetatable(ns, { __index = _G }) end
setfenv(1, ns)

-------------------------------------------------------------------------------
-- Stretching
-- When: static stretches go after exercise, while the muscles are warm (a
-- cool-down), not before it: held cold they don't prevent injury and briefly
-- sap strength. And as a break from sitting: after about an hour of play, stand
-- up and loosen what gaming tightens (neck, chest, hips, wrists).
-- How long: 20-30 seconds a hold, each side (the usual guidance is 10-30 s;
-- longer adds little), gentle tension, never pain, slow breathing.
-------------------------------------------------------------------------------
Stretch = {
    SWITCH = 3,            -- seconds to switch sides or move to the next stretch
    RECENT = 15 * 60,      -- reps done in the last 15 minutes count as "this workout"
    COOLDOWN_REPS = 30,    -- a cool-down after a workout of at least this many reps
    AGAIN = 20 * 60,       -- "Not now" on a break: ask again after this long
    recent = {},           -- { t, kind, reps } of reps done lately
}

STRETCHES = {
    neck = {
        name = "Neck side stretch", secs = 20, sides = true,
        cue = "Sit or stand tall, shoulders relaxed. Tip one ear toward that shoulder (don't lift the shoulder) until you feel a gentle stretch along the side of your neck. For a little more, rest that hand lightly on your head. No rolling or bouncing.",
    },
    chest = {
        name = "Chest opener", secs = 30,
        cue = "Stand tall and clasp your hands behind your back (or hold a towel). Squeeze your shoulder blades together and lift your hands a little until you feel it across the front of your chest and shoulders. Chin level, ribs down.",
    },
    hipFlexor = {
        name = "Hip flexor stretch", secs = 30, sides = true,
        cue = "Kneel on one knee (a cushion helps) with the other foot flat in front, or stand in a short split stance holding a chair. Tuck your tailbone under and shift your hips gently forward until you feel the front of the back hip. Tall chest, no arching.",
    },
    wrists = {
        name = "Wrist stretch", secs = 20, sides = true,
        cue = "Arm out straight, palm up: with the other hand, gently ease your fingers back toward you. Halfway, turn the palm down and gently press the back of the hand toward you. Good for mouse and keyboard hands.",
    },
    triceps = {
        name = "Overhead triceps stretch", secs = 20, sides = true,
        cue = "Reach one arm up, bend the elbow so your hand drops behind your head, and use the other hand to ease the elbow gently back. Stand tall, ribs down, no leaning.",
    },
    quad = {
        name = "Standing quad stretch", secs = 30, sides = true,
        cue = "Hold a chair or wall. Bend one knee and hold the ankle (or a towel looped around it) behind you, knees side by side. Stand tall and squeeze your glute lightly; feel the front of the thigh. Don't yank the heel up.",
    },
    hamstring = {
        name = "Hamstring stretch", secs = 30, sides = true,
        cue = "Put one heel forward, toes up, knee straight but not locked. Hands on the other thigh, hinge forward from the hips with a flat back until you feel the back of the thigh. No rounding, no bouncing.",
    },
    calf = {
        name = "Calf stretch", secs = 30, sides = true,
        cue = "Hands on a wall, one foot back with the heel down and that leg straight, front knee bent. Lean in until you feel the calf. Both feet point forward.",
    },
    cobra = {
        name = "Gentle cobra", secs = 30,
        cue = "Lie face down, hands under your shoulders. Press up gently, hips staying on the floor, only as far as your lower back is comfortable; relax your glutes and breathe. If your back complains, lie on your back and hug your knees to your chest instead.",
    },
}

-- After sitting a while: the spots gaming tightens.
DESK_BREAK = { "neck", "chest", "hipFlexor", "wrists" }

-- After a workout: the muscles just used.
COOLDOWN_FOR = {
    eat = { "chest", "triceps" },          -- push-ups
    quest = { "quad", "hamstring" },       -- squats
    flight = { "cobra" },                  -- crunches
    dungeon = { "cobra" },                 -- bird dogs
    death = { "cobra" },                   -- dead bugs
    level = { "calf", "quad" },            -- jumping jacks
}
Stretch.MAX_COOLDOWN = 3

-- Reps counted done: remembered for a few minutes to shape the cool-down.
function Stretch.Note(kind, reps)
    local now = Now()
    local r = Stretch.recent
    r[#r + 1] = { t = now, kind = kind, reps = reps }
    while r[1] and now - r[1].t > Stretch.RECENT do table.remove(r, 1) end
end

function Stretch.CanShow()
    if charDB.paused or SnoozeLeft() or InCombat() or HoldHere() or cardMoving then return false end
    if card and card:IsShown() then return false end
    if Notice.summary and Notice.summary:IsShown() then return false end
    if Stretch.frame and Stretch.frame:IsShown() then return false end
    return true
end

-- Stretches for what was just done, the most reps first, at most three.
function Stretch.CooldownFor(recent)
    local byKind = {}
    for _, e in ipairs(recent) do byKind[e.kind] = (byKind[e.kind] or 0) + e.reps end
    local kinds = {}
    for kind in pairs(byKind) do kinds[#kinds + 1] = kind end
    table.sort(kinds, function(a, b)
        if byKind[a] ~= byKind[b] then return byKind[a] > byKind[b] end
        return a < b
    end)
    local list, seen = {}, {}
    for _, kind in ipairs(kinds) do
        for _, key in ipairs(COOLDOWN_FOR[kind] or {}) do
            if not seen[key] and #list < Stretch.MAX_COOLDOWN then
                seen[key] = true
                list[#list + 1] = key
            end
        end
    end
    return list
end

-- The workout list just emptied: a real workout earns a cool-down.
function Stretch.AfterWorkout()
    if not db.cooldownStretch or charDB.paused then return end
    local since = Stretch.lastAt or -math.huge
    local recent, reps = {}, 0
    for _, e in ipairs(Stretch.recent) do
        if e.t > since then
            recent[#recent + 1] = e
            reps = reps + e.reps
        end
    end
    if reps < Stretch.COOLDOWN_REPS then return end
    local list = Stretch.CooldownFor(recent)
    if #list == 0 then return end
    Stretch.pending = { mode = "cooldown", list = list }
    -- Give the prompt a moment to close first.
    if C_Timer and C_Timer.After then
        C_Timer.After(1, function() Safe(Stretch.Tick) end)
    else
        Stretch.Tick()
    end
end

-- Twice a second: a waiting cool-down, or time for a stretch break.
function Stretch.Tick()
    local now = Now()
    if not Stretch.lastAt then Stretch.lastAt = now end -- the clock starts at login
    if not Stretch.pending and db.stretchMinutes > 0 and now - Stretch.lastAt >= db.stretchMinutes * 60 then
        if GoalRest() then
            Stretch.lastAt = now -- resting for today; the clock starts over
        else
            Stretch.pending = { mode = "break", list = DESK_BREAK }
        end
    end
    if Stretch.pending and Stretch.CanShow() then
        local p = Stretch.pending
        Stretch.pending = nil
        Stretch.Show(p.mode, p.list)
    end
end

local MODES = {
    cooldown = { title = "COOL-DOWN",
        sub = "Your muscles are warm: the best time to stretch. Hold each one, breathe slowly, gentle pull, never pain." },
    ["break"] = { title = "STRETCH BREAK",
        sub = "You've been at it a while. Stand up and loosen up: hold each one, breathe slowly, gentle pull, never pain." },
}

local function HoldText(s)
    return s.secs .. " s" .. (s.sides and " each side" or "")
end

function Stretch.CreateFrame()
    local W = 440
    local f = CreateFrame("Frame", "ForeverFitnessStretch", UIParent)
    f:SetSize(W, 300)
    f:SetFrameStrata("HIGH")
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    if f.SetDontSavePosition then f:SetDontSavePosition(true) end
    f:EnableMouse(true)
    f:Hide()
    AddBackdrop(f, PANEL_BG, ACCENT)
    if UISpecialFrames then table.insert(UISpecialFrames, "ForeverFitnessStretch") end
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
    SetIcon(icon, "Interface\\Icons\\Spell_Nature_Rejuvenation")
    f.title = CreateText(f, 16, ACCENT, "LEFT", "OUTLINE")
    f.title:SetPoint("TOPLEFT", iconFrame, "TOPRIGHT", 12, -2)
    f.sub = CreateText(f, 11, TEXT_DIM)
    f.sub:SetPoint("TOPLEFT", f.title, "BOTTOMLEFT", 0, -5)
    f.sub:SetWidth(W - 84 - 14)
    f.sub:SetWordWrap(true)

    f.rows = {}
    for i = 1, math.max(#DESK_BREAK, Stretch.MAX_COOLDOWN) do
        local row = {}
        row.name = CreateText(f, 12, TEXT_MAIN, "LEFT", "OUTLINE")
        row.hold = CreateText(f, 11, TEXT_DIM, "RIGHT")
        row.cue = CreateText(f, 10, { 0.80, 0.80, 0.82 })
        row.cue:SetWidth(W - 32 - 12)
        row.cue:SetWordWrap(true)
        if row.cue.SetJustifyV then row.cue:SetJustifyV("TOP") end
        f.rows[i] = row
    end

    f.clock = CreateText(f, 22, ACCENT, "LEFT", "OUTLINE")
    f.clock:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 16, 14)
    f.step = CreateText(f, 11, TEXT_MAIN)
    f.step:SetPoint("LEFT", f.clock, "RIGHT", 10, 0)
    f.step:SetPoint("RIGHT", f, "RIGHT", -250, 0)
    f.step:SetWordWrap(false)

    local start = CreateFlatButton(f, "Start", 70, 26)
    start:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -170, 12)
    start.restColor, start.hoverColor = GOOD, GOOD
    SetTexColor(start.borderTex, GOOD)
    start.label:SetTextColor(GOOD[1], GOOD[2], GOOD[3])
    start.tooltip = "A timer walks you through each stretch and side, with a sound when it's time to switch."
    start:SetScript("OnClick", function() Safe(function() f:StartTimer() end) end)
    f.startButton = start
    local done = CreateFlatButton(f, "Done", 70, 26)
    done:SetPoint("LEFT", start, "RIGHT", 8, 0)
    done.tooltip = "I stretched. Counts the stretch break."
    done:SetScript("OnClick", function() Safe(function() f:Finish(true) end) end)
    f.doneButton = done
    local later = CreateFlatButton(f, "Not now", 76, 26)
    later:SetPoint("LEFT", done, "RIGHT", 8, 0)
    later.hoverColor = DANGER
    later.tooltip = "Skip it this time. A stretch break asks again in 20 minutes."
    later:SetScript("OnClick", function() Safe(function() f:Finish(false) end) end)
    f.laterButton = later

    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", function(self) self:StartMoving() end)
    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        SaveFramePosition(self, "stretchPosition")
        ApplyFramePosition(self, "stretchPosition", "TOP", 0, -150)
    end)

    function f:Fill(mode, list)
        self.mode, self.list = mode, list
        self.steps, self.stepIndex, self.left = nil, nil, nil
        self:SetScript("OnUpdate", nil)
        local m = MODES[mode]
        self.title:SetText(m.title)
        self.sub:SetText(m.sub)
        local y = 14 + 40 + math.max(0, TextHeight(self.sub, 2) - 22) + 16
        local total = 0
        for i, row in ipairs(self.rows) do
            local s = STRETCHES[list[i] or ""]
            if s then
                row.name:ClearAllPoints()
                row.name:SetPoint("TOPLEFT", self, "TOPLEFT", 16, -y)
                row.name:SetText(s.name)
                row.name:SetTextColor(TEXT_MAIN[1], TEXT_MAIN[2], TEXT_MAIN[3])
                row.hold:ClearAllPoints()
                row.hold:SetPoint("TOPRIGHT", self, "TOPRIGHT", -16, -y - 1)
                row.hold:SetText(HoldText(s))
                row.cue:ClearAllPoints()
                row.cue:SetPoint("TOPLEFT", self, "TOPLEFT", 28, -y - 17)
                row.cue:SetText(s.cue)
                y = y + 17 + TextHeight(row.cue, 3) + 10
                total = total + s.secs * (s.sides and 2 or 1)
                row.name:Show(); row.hold:Show(); row.cue:Show()
            else
                row.name:Hide(); row.hold:Hide(); row.cue:Hide()
            end
        end
        self.clock:SetText(string.format("%d:%02d", math.floor(total / 60), total % 60))
        self.step:SetText("about " .. math.max(1, math.floor(total / 60 + 0.5)) .. " min in all")
        self.startButton.label:SetText("Start")
        self.startButton:Show()
        self:SetHeight(y + 50)
    end

    -- The guided timer: each stretch (and side) in turn, a short pause between.
    function f:StartTimer()
        local steps = {}
        for i, key in ipairs(self.list) do
            local s = STRETCHES[key]
            if i > 1 then steps[#steps + 1] = { row = i, text = "Next: " .. s.name, secs = Stretch.SWITCH, pause = true } end
            if s.sides then
                steps[#steps + 1] = { row = i, text = s.name .. ": one side", secs = s.secs }
                steps[#steps + 1] = { row = i, text = "Switch sides", secs = Stretch.SWITCH, pause = true }
                steps[#steps + 1] = { row = i, text = s.name .. ": other side", secs = s.secs }
            else
                steps[#steps + 1] = { row = i, text = s.name, secs = s.secs }
            end
        end
        self.steps = steps
        self.startButton:Hide()
        self:GoTo(1)
        self:SetScript("OnUpdate", function(me, dt)
            if not me.left then return end
            me.left = me.left - dt
            if me.left <= 0 then
                me:GoTo(me.stepIndex + 1)
            else
                me.clock:SetText(string.format("0:%02d", math.ceil(me.left)))
            end
        end)
    end

    function f:GoTo(i)
        local step = self.steps[i]
        if not step then
            self:SetScript("OnUpdate", nil)
            self.left = nil
            self.clock:SetText("Done!")
            self.step:SetText("Nice. Counted.")
            Stretch.Count()
            if C_Timer and C_Timer.After then
                C_Timer.After(3, function() if self.stepIndex and not self.left then self:Hide() end end)
            end
            return
        end
        self.stepIndex, self.left = i, step.secs
        for r, row in ipairs(self.rows) do
            local c = (r == step.row) and ACCENT or TEXT_MAIN
            row.name:SetTextColor(c[1], c[2], c[3])
        end
        self.step:SetText(step.text)
        self.clock:SetText(string.format("0:%02d", step.secs))
        if db.playSound and PlaySound and i > 1 then
            pcall(PlaySound, (SOUNDKIT and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON) or 856, "Master")
        end
    end

    function f:Finish(didIt)
        local finishedByTimer = self.steps and not self.left and self.stepIndex
        self:SetScript("OnUpdate", nil)
        self.left = nil
        self:Hide()
        if didIt then
            if not finishedByTimer then Stretch.Count() end
        elseif self.mode == "break" and db.stretchMinutes > 0 then
            -- Ask again in a little while rather than a whole interval later.
            Stretch.lastAt = Now() - math.max(0, db.stretchMinutes * 60 - Stretch.AGAIN)
        end
    end
    return f
end

function Stretch.Count()
    db.stretchDone = db.stretchDone + 1
    Stretch.lastAt = Now()
    if db.chatNote then Print("stretch done. " .. db.stretchDone .. " so far. Your body thanks you.") end
    if RefreshOptions then RefreshOptions() end
end

function Stretch.Show(mode, list)
    if not Stretch.frame then Stretch.frame = Stretch.CreateFrame() end
    local f = Stretch.frame
    Stretch.lastAt = Now() -- the next break counts from here
    ApplyFramePosition(f, "stretchPosition", "TOP", 0, -150)
    f:Fill(mode, list)
    f:Show()
    PlayPromptSound()
end

-- Combat: put it away; it comes back afterward.
function Stretch.OnCombat()
    local f = Stretch.frame
    if not f or not f:IsShown() then return end
    f:SetScript("OnUpdate", nil)
    f.left = nil
    f:Hide()
    Stretch.pending = { mode = f.mode, list = f.list }
end
