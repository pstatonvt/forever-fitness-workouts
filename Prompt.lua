-- Every file of the addon shares one private table (names defined at the top
-- of any file are visible in all of them; Lua's 200-locals limit doesn't apply).
local addonName, ns = ...
if not getmetatable(ns) then setmetatable(ns, { __index = _G }) end
setfenv(1, ns)

-------------------------------------------------------------------------------
-- The prompt card and its queue
-------------------------------------------------------------------------------
cardMoving = false
pauseUntil = 0 -- no new prompts until (after login and loading screens)

function PlayPromptSound()
    if not db.playSound or not PlaySound then return end
    local id = (SOUNDKIT and SOUNDKIT.READY_CHECK) or 8960
    pcall(PlaySound, id, "Master")
end

function RepWord(kind, reps)
    local ex = EXERCISES[kind]
    return reps == 1 and ex.one or string.lower(ex.name)
end

-- defined below  (ShowNext)
-- defined below  (SetCardMoving)

READY_TEX = "Interface\\RaidFrame\\ReadyCheck-Ready"
NOT_READY_TEX = "Interface\\RaidFrame\\ReadyCheck-NotReady"
SINGLE_W, LIST_W = 420, 470
LIST_TOP, LIST_BOTTOM, ROW_GAP = 44, 48, 4
SAFETY_NOTE = "\n|cff9a9a9eStop if you feel sharp pain, dizziness or chest pain.|r"
CUE_TOP = 84 -- where the instructions start on the single card

-- Height of wrapped text, with a floor for clients that answer 0 before layout.
function TextHeight(fs, lines)
    local h = fs:GetStringHeight()
    if not IsNumber(h) or h < 1 then h = 12 * (lines or 3) end
    return math.ceil(h)
end

function QueueReps()
    local n = 0
    for _, e in ipairs(queue) do n = n + e.reps end
    return n
end

function DoneNote(entry)
    if not db.chatNote then return end
    Print(string.format("+%d %s. Today: %s reps. All time: %s %s.", entry.reps,
        RepWord(entry.kind, entry.reps), FormatNumber(TodayDone()),
        FormatNumber(LifetimeDone(entry.kind)), string.lower(EXERCISES[entry.kind].name)))
end

-- A small square button showing a texture (the ready-check tick or cross).
function CreateIconButton(parent, texture, color, tooltip)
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
ARROW_DOWN = "Interface\\Buttons\\Arrow-Down-Up"
ARROW_UP = "Interface\\Buttons\\Arrow-Up-Up"
function CreateHowToggle(parent, size, onClick)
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

function StyleGoodButton(b)
    b.restColor = GOOD
    b.hoverColor = GOOD
    SetTexColor(b.borderTex, GOOD)
    b.label:SetTextColor(GOOD[1], GOOD[2], GOOD[3])
end

function CreateCard()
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
            if Stretch then Stretch.AfterWorkout() end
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
            if didIt and Stretch then Stretch.AfterWorkout() end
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
        if didIt and count > 0 and Stretch then Stretch.AfterWorkout() end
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
function Enqueue(kind, reason, plural)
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
function StartSkipped()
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
function ClearSkipped()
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

-- A new day: workouts left waiting or skipped from earlier days are cleared, so
-- every day starts clean. They count as skipped, the same as clearing them by hand.
-- Not mid-fight or mid-dungeon: it happens as soon as you're out.
function CheckNewDay()
    local today = TodayKey()
    if not today or charDB.listDay == today then return end
    if not charDB.listDay then -- first time with this version: nothing is known to be old
        charDB.listDay = today
        return
    end
    if db.freshStart and #queue + #pile > 0 then
        if InCombat() or charDB.run or HoldHere() then return end
        local n, reps = #queue + #pile, PileReps()
        for _, e in ipairs(queue) do reps = reps + e.reps end
        for i = #queue, 1, -1 do
            local e = queue[i]
            local fresh = e.reps - (e.counted or 0)
            if fresh > 0 then Record(e.kind, fresh, false) end
            queue[i] = nil
        end
        ClearSkipped()
        if cardMoving then SetCardMoving(false) else ShowNext() end
        Print(string.format("new day, fresh start: cleared %d unfinished %s (%s reps) from before today.",
            n, n == 1 and "workout" or "workouts", FormatNumber(reps)))
    end
    charDB.listDay = today
    if UpdateMinimapButton then UpdateMinimapButton() end
    if RefreshOptions then RefreshOptions() end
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
Notice = { HOLD = 3.5, FADE = 1 } -- the toast, summary, pending summary and their functions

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
-- Daily goal
-------------------------------------------------------------------------------
-- Called after every rep counted: the first time today's total reaches the
-- goal, a small celebration.
function CheckGoal()
    local goal = db.dailyGoal
    local key = TodayKey()
    if goal <= 0 or not key or db.goalDay == key then return end
    local today = TodayDone()
    if today < goal then return end
    db.goalDay = key
    local stats = ActivityStats()
    local streak = stats and stats.streak or 0
    local rest = db.restAfterGoal
    local sub = streak > 1 and (streak .. " days in a row. Keep it going.") or "Nice work today."
    if rest then sub = "Resting until midnight. Click to keep going." end
    Notice.Toast(MEDIA .. "icon", "Daily goal reached: " .. FormatNumber(today) .. " reps!", sub,
        rest and function() OpenOptions(); options:ShowPage("settings") end or nil, rest and 10 or 6)
    PlayPromptSound()
    Print("daily goal reached: " .. FormatNumber(today) .. " of " .. FormatNumber(goal) .. " reps today." ..
        (streak > 1 and (" " .. streak .. "-day streak.") or "") ..
        (rest and " That's it for today: nothing pops up until midnight, then prompts start again as normal. To keep going now, type /fitness rest." or ""))
end

-- Goal met today and "Rest after daily goal" on: nothing new pops up until tomorrow.
function GoalRest()
    return db.restAfterGoal and db.dailyGoal > 0 and TodayDone() >= db.dailyGoal
end

-- "40 / 100" when there's a goal, else "40".
function TodayProgress()
    local today = FormatNumber(TodayDone())
    if db.dailyGoal > 0 then return today .. " / " .. FormatNumber(db.dailyGoal) end
    return today
end

-------------------------------------------------------------------------------
-- Snooze: prompts go quietly to the skipped workouts for a while
-------------------------------------------------------------------------------
function SnoozeLeft()
    local until_ = charDB.snoozeUntil
    local wall = WallClock()
    if not until_ or not wall or wall >= until_ then return nil end
    return until_ - wall
end

function Snooze(minutes)
    local wall = WallClock()
    if not wall then return end
    minutes = Clamp(math.floor(minutes or 60), 5, 480)
    charDB.snoozeUntil = wall + minutes * 60
    -- Whatever is on screen waits too, not counted as skipped.
    if card and card:IsShown() and not cardMoving then
        card:CloseList()
    end
    Print(string.format("snoozed for %s: prompts are saved for later, nothing pops up. " ..
        "/fitness snooze off to end it early.", minutes >= 60 and (minutes / 60 == 1 and "1 hour"
        or (string.format("%g", minutes / 60) .. " hours")) or (minutes .. " minutes")))
    if UpdateMinimapButton then UpdateMinimapButton() end
    if RefreshOptions then RefreshOptions() end
end

function EndSnooze(quiet)
    if not charDB.snoozeUntil then return end
    charDB.snoozeUntil = nil
    local waiting = #pile
    if not quiet then
        if waiting > 0 then
            Notice.Toast(MEDIA .. "icon", "Snooze over: " .. PileSummary() .. " waiting",
                "Click to start now, or /fitness skipped later.", function() StartSkipped() end, 12)
        end
        Print("snooze over." .. (waiting > 0 and (" " .. PileSummary() .. " in your skipped workouts.") or ""))
    end
    if UpdateMinimapButton then UpdateMinimapButton() end
    if RefreshOptions then RefreshOptions() end
end

-- From the poll: the snooze ran out.
function CheckSnooze()
    if charDB.snoozeUntil and not SnoozeLeft() then EndSnooze() end
end
