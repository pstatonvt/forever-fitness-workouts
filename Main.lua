-- Every file of the addon shares one private table (names defined at the top
-- of any file are visible in all of them; Lua's 200-locals limit doesn't apply).
local addonName, ns = ...
if not getmetatable(ns) then setmetatable(ns, { __index = _G }) end
setfenv(1, ns)

-------------------------------------------------------------------------------
-- Slash commands
-------------------------------------------------------------------------------
initialized = false

TEST_ALIASES = {
    eat = "eat", food = "eat", drink = "eat", pushups = "eat", ["push-ups"] = "eat",
    flight = "flight", fly = "flight", taxi = "flight", crunches = "flight",
    quest = "quest", squats = "quest",
    dungeon = "dungeon", raid = "dungeon", birddogs = "dungeon",
    death = "death", die = "death", deadbugs = "death",
    level = "level", levelup = "level", jacks = "level", jumpingjacks = "level",
}

function PrintStats()
    Print("your reps (today / this week / lifetime, all characters):")
    for _, kind in ipairs(KINDS) do
        print(string.format("  %s: %s / %s / %s", EXERCISES[kind].name,
            FormatNumber(TodayDone(kind)), FormatNumber(WeekDone(kind)), FormatNumber(LifetimeDone(kind))))
    end
    print(string.format("  All: %s / %s / %s%s", FormatNumber(TodayDone()), FormatNumber(WeekDone()),
        FormatNumber(LifetimeDone()), Sync.Since() and ("   (since " .. NiceDate(Sync.Since()) .. ")") or ""))
    print(string.format("  Daily goal: %s.   Stretches done: %s.",
        db.dailyGoal > 0 and (TodayProgress() .. " reps today") or "off", FormatNumber(db.stretchDone)))
end

function PrintHelp()
    Print("commands:")
    print("  /fitness - open the options and totals window")
    print("  /fitness stats - print your totals in chat")
    print("  /fitness on | off - resume or pause on this character")
    print("  /fitness test [eat | flight | quest | dungeon | death | level] - show a sample prompt")
    print("  /fitness test workout - show a sample workout (several exercises waiting)")
    print("  /fitness skipped - do all your skipped workouts now, as one workout")
    print("  /fitness clear - drop every waiting prompt (not counted)")
    print("  /fitness clear skipped - let your skipped workouts go (they stay counted as skipped)")
    print("  /fitness minimap - show or hide the minimap button")
    print("  /fitness reminder - turn the hourly reminder on or off")
    print("  /fitness rest - turn on or off: no prompts after you reach your daily goal")
    print("  /fitness export | import - carry your progress to another computer")
    print("  /fitness snooze [minutes | off] - nothing pops up for a while (default 60 min)")
    print("  /fitness stretch - a stretch break now")
    print("  /fitness reset - reset window and prompt positions")
end

_G.SLASH_FOREVERFITNESS1 = "/fitness"
_G.SLASH_FOREVERFITNESS2 = "/foreverfitness"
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
    elseif cmd == "snooze" then
        if arg == "off" or arg == "end" or arg == "stop" then
            if SnoozeLeft() then EndSnooze() else Print("not snoozed.") end
        else
            Snooze(tonumber(arg) or 60)
        end
    elseif cmd == "stretch" then
        Stretch.Show("break", DESK_BREAK)
    elseif cmd == "export" or cmd == "share" then
        Sync.Open("export")
    elseif cmd == "import" then
        Sync.Open("import")
    elseif cmd == "rest" or cmd == "keepgoing" then
        db.restAfterGoal = not db.restAfterGoal
        RefreshOptions()
        if UpdateMinimapButton then UpdateMinimapButton() end
        Print(db.restAfterGoal and "rest after daily goal on: once you reach your goal, nothing pops up until tomorrow."
            or "rest after daily goal off: prompts keep coming after your goal. Keep going!")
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
eventFrame = CreateFrame("Frame")
hasQuestTurnedIn = false
-- "(.+) completed." from ERR_QUEST_COMPLETE_S, for clients without QUEST_TURNED_IN  (QUEST_DONE_PATTERN)

function TryRegister(event)
    return (pcall(eventFrame.RegisterEvent, eventFrame, event))
end

function Initialize()
    LoadSaved()
    hasQuestTurnedIn = TryRegister("QUEST_TURNED_IN")
    if not hasQuestTurnedIn and type(ERR_QUEST_COMPLETE_S) == "string" then
        QUEST_DONE_PATTERN = "^" .. ERR_QUEST_COMPLETE_S:gsub("([%(%)%.%+%-%*%?%[%]%^%$])", "%%%1"):gsub("%%s", "(.+)") .. "$"
        TryRegister("CHAT_MSG_SYSTEM")
    end
    for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "PLAYER_DEAD", "PLAYER_LEVEL_UP", "PLAYER_ALIVE",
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

handlers = {
    PLAYER_ENTERING_WORLD = function(isLogin, isReload)
        pauseUntil = Now() + 3
        Baseline()
        CheckInstance()
        UpdateHold()
        CheckNewDay()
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
    PLAYER_LEVEL_UP = function(level) OnLevelUp(level) end,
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
        Stretch.OnCombat()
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

elapsed = 0
eventFrame:SetScript("OnUpdate", function(_, dt)
    if not initialized then return end
    elapsed = elapsed + dt
    if elapsed < 0.5 then return end
    elapsed = 0
    Safe(Poll)
end)
