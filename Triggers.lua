-- Every file of the addon shares one private table (names defined at the top
-- of any file are visible in all of them; Lua's 200-locals limit doesn't apply).
local addonName, ns = ...
if not getmetatable(ns) then setmetatable(ns, { __index = _G }) end
setfenv(1, ns)

-------------------------------------------------------------------------------
-- Triggers
-------------------------------------------------------------------------------
lastFired = {}      -- [kind] = GetTime() of the last prompt
-- GetTime() of the last push-up prompt (for the cooldown)  (lastEatPrompt)
seenQuests = {}     -- [questID] = GetTime(), so one turn-in counts once

-- ignoreQuiet: dungeon results are decided during the loading screen itself.
function Allowed(kind, ignoreQuiet)
    if charDB.paused then return false end
    if not db.exercises[kind].on then return false end
    if GoalRest() then return false end -- today's goal is done
    if not ignoreQuiet and Now() < pauseUntil then return false end
    return true
end

-- Inside a dungeon, raid, battleground or arena (with the setting on), prompts
-- skip the popup and go straight to the skipped pile, to do all at the end.
function HoldHere()
    if not db.holdInDungeons then return false end
    local _, kind = InstanceNow()
    return kind ~= nil and kind ~= "none"
end

heldThisVisit = 0 -- prompts saved for later since entering
wasHeld = false

function HoldNote()
    if heldThisVisit > 0 then return end
    Print("in a dungeon, so prompts are saved to your skipped workouts. Do them all when you're out.")
end

function Fire(kind, reason, plural, ignoreQuiet)
    CheckNewDay() -- yesterday's leftovers go first, so a prompt right after midnight isn't swept up with them
    if not Allowed(kind, ignoreQuiet) then return false end
    lastFired[kind] = Now()
    if SnoozeLeft() then
        -- Snoozed: quietly saved for later, not counted as skipped.
        MergeInto(pile, kind, db.exercises[kind].reps, 1, reason, 0)
        if UpdateMinimapButton then UpdateMinimapButton() end
        if RefreshOptions then RefreshOptions() end
        return true
    end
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
function UpdateHold()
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

function OnStartedEating()
    if not Allowed("eat") then return end
    local cd = db.eatCooldown * 60
    if lastEatPrompt and cd > 0 and Now() - lastEatPrompt < cd then return end
    lastEatPrompt = Now()
    Fire("eat", "You sat down to eat or drink.", "You ate or drank %d times.")
end

function OnFlightStarted()
    Fire("flight", "Your flight took off. You have time!", "%d flights taken.")
end

function OnQuestTurnedIn(questID)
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

function OnLevelUp(level)
    level = (IsNumber(level) and not IsSecret(level)) and level or nil
    Fire("level", level and ("Level " .. level .. "! Celebrate.") or "You leveled up! Celebrate.", "%d levels gained.")
end

function OnDied()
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
RUN_STALE = 12 * 3600
RUN_RESUME = 3600 -- a run left before its last boss stays open this long

FINAL_BOSSES = { -- by instance (map) ID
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
DUNGEON_IDS = {
    ["Ragefire Chasm"] = 389, ["Wailing Caverns"] = 43, ["The Deadmines"] = 36, ["Deadmines"] = 36,
    ["Shadowfang Keep"] = 33, ["Blackfathom Deeps"] = 48, ["The Stockade"] = 34, ["Stormwind Stockade"] = 34,
    ["Gnomeregan"] = 90, ["Razorfen Kraul"] = 47, ["Scarlet Monastery"] = 189, ["Razorfen Downs"] = 129,
    ["Uldaman"] = 70, ["Zul'Farrak"] = 209, ["Maraudon"] = 349, ["The Temple of Atal'Hakkar"] = 109,
    ["Sunken Temple"] = 109, ["Blackrock Depths"] = 230, ["Blackrock Spire"] = 229,
    ["Dire Maul"] = 429, ["Scholomance"] = 289, ["Stratholme"] = 329,
}

-- The last bosses of the run's dungeon, as a set; nil for dungeons not on the list.
function FinalBosses(run)
    if run.kind ~= "party" then return nil end
    local list = FINAL_BOSSES[run.id or -1] or FINAL_BOSSES[DUNGEON_IDS[run.name or ""] or -1]
    if not list then return nil end
    local set = {}
    for _, n in ipairs(list) do set[n] = true end
    return set
end

function RunMinutes(run)
    local now = WallClock()
    if not now then return 0 end
    return math.max(0, (now - run.enteredAt) / 60)
end

-- Long enough inside with a full party.
function Group.Done(run)
    return run.kind == "party" and (run.groupSecs or 0) >= Group.MINUTES * 60
end

function RunCounts(run)
    if run.done then return false end -- counted already, before a quick trip out
    if Group.Done(run) then return true end
    if FinalBosses(run) then return run.finalBoss ~= nil end
    return run.bosses > 0 or RunMinutes(run) >= db.dungeonMinutes
end

-- The last boss is down: the run counts, bird dogs when you leave.
function OnFinalBoss(name)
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
BOSS_UNITS = { "target", "focus", "mouseover", "boss1", "boss2", "boss3", "boss4", "boss5",
    "party1target", "party2target", "party3target", "party4target" }
for i = 1, 40 do BOSS_UNITS[#BOSS_UNITS + 1] = "nameplate" .. i end

function DeadUnitName(unit)
    if not (UnitExists and UnitIsDead and UnitName) then return nil end
    local ok, exists = pcall(UnitExists, unit)
    if not ok or IsSecret(exists) or not exists then return nil end
    local ok2, dead = pcall(UnitIsDead, unit)
    if not ok2 or IsSecret(dead) or not dead then return nil end
    local ok3, name = pcall(UnitName, unit)
    return ok3 and PlainString(name) or nil
end

function ScanForFinalBoss()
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

function FinishRun(run)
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

function CheckInstance()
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

function OnBossKilled(name)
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
    if not db.hourlyReminder or charDB.paused or GoalRest() or #pile + #queue == 0
        or (card and card:IsShown()) or (Notice.summary and Notice.summary:IsShown()) then
        Notice.nextAt = t + Notice.EVERY -- nothing to remind about, or it's already on screen
        return
    end
    if HoldHere() or InCombat() or cardMoving or SnoozeLeft() then return end -- as soon as you're out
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
function Poll()
    Group.Tick()
    CheckSnooze()
    CheckNewDay()
    Notice.CheckReminder()
    Stretch.Tick()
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
function Baseline()
    local eating = IsEating()
    if eating ~= nil then wasEating = eating end
    local taxi = OnTaxi()
    if taxi ~= nil then wasOnTaxi = taxi end
end
