"""Feature tests for Forever Fitness, on the wow-addon skill's fake WoW client.

Run (lupa on PYTHONPATH):
  python tests/test_foreverfitness.py

Passing means the code paths behave against a fake API in Lua 5.1. It does not
prove the addon works in the real client.
"""
import os
import sys

from lupa import lua51

HARNESS = os.path.join(os.path.expanduser("~"), ".claude", "skills", "wow-addon", "scripts", "wow_harness.lua")
TOC = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "ForeverFitness.toc").replace("\\", "/")
failures = []


def check(name, cond):
    print(("PASS " if cond else "FAIL ") + name)
    if not cond:
        failures.append(name)


def lua_list(t):
    return [t[i] for i in range(1, len(t) + 1)] if t is not None else []


SCENARIO = """{ spells = { [433] = { name = "Food" }, [430] = { name = "Drink" } } }"""

# APIs this addon uses that the generic harness doesn't have.
STUBS = """
BUFFS = {}
C_UnitAuras = { GetAuraDataByIndex = function(unit, i, filter)
    if IN_COMBAT then error("aura read in combat") end
    local n = BUFFS[i]; if n then return { name = n } end
end }
INST = { name = nil, kind = "none", id = nil }
GetInstanceInfo = function()
    if INST.kind == "none" then return "Elwynn Forest", "none", 0, "", 5, 0, false, 0 end
    return INST.name, INST.kind, 1, "Normal", 5, 0, false, INST.id
end
function Zone(name, kind, id) INST = { name = name, kind = kind, id = id }; Fire("PLAYER_ENTERING_WORLD", false, false) end
QUESTS = { [100] = "The Collector", [101] = "Wolves Across the Border" }
C_QuestLog = { GetTitleForQuestID = function(id) return QUESTS[id] end }
date = function(fmt, t) return os.date(fmt, t or time()) end
function DayKeyNow() return os.date("%Y-%m-%d", time()) end
"""


def session(saved_lua="", rest=False):
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    scenario = lua.execute("return " + SCENARIO)
    lua.eval("function(h, t, s) local f = assert(loadfile(h)); f(t, s) end")(HARNESS, TOC, scenario)
    lua.execute(STUBS)
    if saved_lua:
        lua.execute(saved_lua)
    g = lua.globals()
    g.Login()
    g.Tick(40)  # past the 3 s login quiet time
    if not rest:  # most sections count well past the default goal of 100 reps
        g.ForeverFitnessDB.restAfterGoal = False
    return lua, g


def chat(g):
    return lua_list(g.Chat())


def errors(g):
    return lua_list(g.ERRORS)


def card(g):
    return g.ForeverFitnessPrompt


def card_shown(g):
    c = card(g)
    return c is not None and c.IsShown(c)


def card_title(g):
    c = card(g)
    return c.title._text if c is not None else None


def answer(g, done=True):
    c = card(g)
    g.Click(c.doneButton if done else c.skipButton)
    g.Tick(5)


all_errors = []

# ---------------------------------------------------------------------------
# 1. Junk saved settings are repaired.
JUNK = """
ForeverFitnessDB = { eatCooldown = "x", dungeonMinutes = 9999, playSound = "yes", minimapAngle = 0/0,
  exercises = { eat = { on = "no", reps = -4 }, flight = { on = false, reps = 1e9 }, quest = 7 },
  totals = { eat = { done = -5, skipped = "a" }, death = { done = 12.7 } }, today = 3, promptPosition = { 1, 2 } }
ForeverFitnessCharDB = { paused = 1, run = { enteredAt = "x" }, totals = "junk" }
"""
lua, g = session(JUNK)
db, cdb = g.ForeverFitnessDB, g.ForeverFitnessCharDB
check("loads with junk settings, no errors", not errors(g))
check("cooldown back to default", db.eatCooldown == 5)
check("dungeon minutes clamped", db.dungeonMinutes == 60)
check("reps clamped low and high", db.exercises.eat.reps == 1 and db.exercises.flight.reps == 100)
check("junk 'on' means on, false stays off", db.exercises.eat.on is True and db.exercises.flight.on is False)
check("missing exercise gets defaults", db.exercises.quest.reps == 10 and db.exercises.quest.on is True)
check("totals cleaned", db.totals.eat.done == 0 and db.totals.death.done == 12)
check("bad run dropped, paused repaired", cdb.run is None and cdb.paused is False)
all_errors += errors(g)

# ---------------------------------------------------------------------------
# 2. Eating: push-ups once, cooldown, food + drink together counts once.
lua, g = session()
db = g.ForeverFitnessDB
lua.execute('BUFFS = { "Well Fed" }')
g.Tick(10)
check("Well Fed alone: no prompt", not card_shown(g))
lua.execute('BUFFS = { "Food", "Drink" }')
g.Tick(10)
check("eating shows the push-up prompt", card_shown(g) and card_title(g) == "10 PUSH-UPS")
lua.execute('BUFFS = {}')
g.Tick(10)
answer(g, True)
check("Done counts 10 push-ups", db.totals.eat.done == 10 and g.ForeverFitnessCharDB.totals.eat.done == 10)
check("Done prints totals", any("+10 push-ups" in line for line in chat(g)))
check("today counted in the day history", db.days[g.DayKeyNow()].eat == 10)
lua.execute('BUFFS = { "Drink" }')
g.Tick(10)
check("drinking again within 5 min: no prompt", not card_shown(g))
lua.execute('BUFFS = {}')
g.Tick(3000)  # 5 minutes
lua.execute('BUFFS = { "Drink" }')
g.Tick(10)
check("after the cooldown: prompt again", card_shown(g))
answer(g, False)
check("Skip counts as skipped", db.totals.eat.skipped == 10 and db.totals.eat.done == 10)
lua.execute('BUFFS = {}')
g.Tick(10)

# ---------------------------------------------------------------------------
# 3. Flights: crunches at takeoff, not again mid-flight.
g.SetTaxi(True)
g.Tick(10)
check("flight shows crunches", card_shown(g) and card_title(g) == "10 CRUNCHES")
g.Tick(300)
answer(g)
check("no second prompt during the same flight", not card_shown(g))
g.SetTaxi(False)
g.Tick(10)
check("crunches counted", db.totals.flight.done == 10)

# ---------------------------------------------------------------------------
# 4. Quests: squats, title shown, same quest counts once, several add up.
g.Fire("QUEST_TURNED_IN", 100, 500, 100)
g.Fire("QUEST_TURNED_IN", 100, 500, 100)
g.Tick(2)
check("quest shows squats with its title", card_title(g) == "10 SQUATS" and "The Collector" in card(g).reason._text)
g.Fire("QUEST_TURNED_IN", 101, 500, 100)
g.Tick(2)
check("second quest adds up on the same card", card_title(g) == "20 SQUATS" and "2 quests" in card(g).reason._text)
answer(g)
check("squats counted", db.totals.quest.done == 20)
g.Tick(20)
g.Fire("QUEST_TURNED_IN", lua.eval("Secret()"), 0, 0)
g.Tick(2)
check("secret quest ID still prompts", card_title(g) == "10 SQUATS")
answer(g)

# ---------------------------------------------------------------------------
# 5. Death: dead bugs, once.
g.Die()
g.Fire("PLAYER_DEAD")
g.Tick(2)
check("death shows dead bugs once", card_title(g) == "10 DEAD BUGS")
answer(g)
g.Revive()
g.Tick(2)
check("dead bugs counted", db.totals.death.done == 10)

# ---------------------------------------------------------------------------
# 6. Dungeons: bird dogs on leaving after a boss or enough time; corpse runs don't end it.
cdb = g.ForeverFitnessCharDB
db.holdInDungeons = False  # the finish rules, with the prompt popping up directly (section 13: the summary)
g.Zone("The Deadmines", "party", 36)
check("run started", cdb.run is not None and cdb.run.name == "The Deadmines")
g.Tick(600)  # 1 minute
g.Zone(None, "none", None)
g.Tick(40)
check("left after 1 min, no boss: no bird dogs, run kept open", not card_shown(g) and cdb.run.leftAt is not None
      and not any("before the last boss" in l for l in chat(g)))  # too short to mention

g.Zone("The Deadmines", "party", 36)
g.Fire("ENCOUNTER_END", 1, "Rhahk'Zor", 1, 5, 1)
g.Die()
g.Fire("PLAYER_DEAD")
g.Tick(40)
answer(g)  # dead bugs
g.Zone(None, "none", None)  # released: ghost outside
g.Tick(40)
check("ghost outside keeps the run", cdb.run is not None and not card_shown(g))
g.Zone("The Deadmines", "party", 36)  # run back in as a ghost, rez inside
g.Revive()
check("back in: same run", cdb.run is not None and cdb.run.bosses == 1)
g.Fire("ENCOUNTER_END", 2, "Sneed", 1, 5, 0)  # a wipe
check("failed encounter not counted", cdb.run.bosses == 1)
lua.execute("NOW = NOW + 5 * 60")
g.Zone(None, "none", None)
g.Tick(40)
check("classic dungeon: a boss isn't enough, run stays open", not card_shown(g) and cdb.run is not None
      and cdb.run.leftAt is not None and any("before the last boss (Edwin VanCleef)" in l for l in chat(g)))
g.Tick(3000)  # out for repairs
g.Zone("The Deadmines", "party", 36)
check("back in: the run goes on", cdb.run is not None and cdb.run.leftAt is None and cdb.run.bosses == 1)
g.Fire("ENCOUNTER_END", 3, "Edwin VanCleef", 1, 5, 1)
check("last boss kill noticed", cdb.run.finalBoss == "Edwin VanCleef" and any("counts as finished" in l for l in chat(g)))
g.Tick(20)
check("no bird dogs until you leave", not card_shown(g))
g.Zone(None, "none", None)
g.Tick(40)
check("left after the last boss: bird dogs", card_title(g) == "10 BIRD DOGS" and "The Deadmines" in card(g).reason._text)
answer(g)
check("bird dogs counted", db.totals.dungeon.done == 10)

# Without the boss-fight event: the last boss's corpse on a unit we can read.
lua.execute("""
SEEN = {}
local realExists, realName, realDead = UnitExists, UnitName, UnitIsDead
UnitExists = function(u) return SEEN[u] ~= nil or realExists(u) end
UnitName = function(u) if SEEN[u] then return SEEN[u].name end return realName(u) end
UnitIsDead = function(u) if SEEN[u] then return SEEN[u].dead end return realDead(u) end
""")
g.Zone("Wailing Caverns", "party", 43)
g.Tick(40)
lua.execute('SEEN = { nameplate7 = { name = "Mutanus the Devourer", dead = false } }')
g.Tick(10)
check("last boss alive on a nameplate: not yet", cdb.run.finalBoss is None)
lua.execute('SEEN = { party2target = { name = "Mutanus the Devourer", dead = true } }')
g.Tick(10)
check("last boss's corpse seen: run finished", cdb.run.finalBoss == "Mutanus the Devourer")
lua.execute('SEEN = {}')
g.Zone(None, "none", None)
g.Tick(40)
check("bird dogs for Wailing Caverns", card_title(g) == "10 BIRD DOGS" and "Wailing Caverns" in card(g).reason._text)
answer(g)

# Left early and never back: the run lapses, no bird dogs.
g.Zone("Shadowfang Keep", "party", 33)
lua.execute("NOW = NOW + 20 * 60")
g.Zone(None, "none", None)
g.Tick(40)
lua.execute("NOW = NOW + 2 * 3600")
g.Zone("Elwynn Forest", "none", None)
g.Tick(40)
check("left before the last boss, not back in an hour: run dropped", cdb.run is None and not card_shown(g))

# Scarlet Monastery: any wing's last boss counts.
g.Zone("Scarlet Monastery", "party", 189)
g.Tick(40)
g.Fire("ENCOUNTER_END", 4, "Arcanist Doan", 1, 5, 1)
g.Zone(None, "none", None)
g.Tick(40)
check("one wing's last boss finishes Scarlet Monastery", card_title(g) == "10 BIRD DOGS")
answer(g)
check("bird dogs counted (three runs)", db.totals.dungeon.done == 30)

g.Zone("Molten Core", "raid", 409)
g.Tick(40)
lua.execute("NOW = NOW + 11 * 60")
g.Zone(None, "none", None)
g.Tick(40)
check("raid counts after 11 min (raids keep the old rule)", card_title(g) == "10 BIRD DOGS" and "Raid finished" in card(g).reason._text)
answer(g)
db.raidsCount = False
g.Zone("Molten Core", "raid", 409)
check("raids off: no run", cdb.run is None)
g.Zone(None, "none", None)

# A reload inside keeps the run (saved per character).
g.Zone("Zephras Depths", "party", 9001)  # not on the list: the time rule
saved = g.SaveVariables()
all_errors += errors(g)
lua2, g2 = session(saved)
lua2.execute('INST = { name = "Zephras Depths", kind = "party", id = 9001 }')
g2.Fire("PLAYER_ENTERING_WORLD", False, True)
check("run survives a reload", g2.ForeverFitnessCharDB.run is not None and g2.ForeverFitnessCharDB.run.name == "Zephras Depths")
check("totals survive a reload", g2.ForeverFitnessDB.totals.eat.done == 10 and g2.ForeverFitnessDB.totals.dungeon.done == 40)
lua2.execute("NOW = NOW + 30 * 60")
g2.Zone(None, "none", None)
g2.Tick(40)
check("unlisted dungeon, 30 min, after a reload: bird dogs", card_title(g2) == "10 BIRD DOGS")
answer(g2)
all_errors += errors(g2)

# ---------------------------------------------------------------------------
# 7. Combat: prompts wait, auras never read in combat; pause; queue order.
lua, g = session()
db = g.ForeverFitnessDB
g.EnterCombat()
lua.execute('BUFFS = { "Food" }')
g.Fire("QUEST_TURNED_IN", 100, 0, 0)
g.Tick(20)
check("in combat: prompt waits", not card_shown(g))
g.LeaveCombat()
g.Tick(20)
check("after combat: prompt shows", card_shown(g))
c = card(g)
check("two waiting: the workout list shows both", c.workout is True and c.listView.IsShown(c.listView)
      and c.rows[1].name._text == "10 SQUATS" and c.rows[2].name._text == "10 PUSH-UPS")
check("workout header counts reps", "2 exercises" in c.listSub._text and "20 reps" in c.listSub._text)
check("rows start with the how-to folded", not c.rows[2].cue.IsShown(c.rows[2].cue)
      and c.rows[2].how.open is False and c.rows[2]._h == 40)
g.Click(c.rows[2].how)
check("row arrow opens the full how-to", c.rows[2].cue.IsShown(c.rows[2].cue)
      and c.rows[2].cue._text.startswith("Hands a little wider") and c.rows[2]._h > 40
      and not c.rows[1].cue.IsShown(c.rows[1].cue))
g.Click(c.rows[2].how)
check("row arrow folds it again", not c.rows[2].cue.IsShown(c.rows[2].cue) and c.rows[2]._h == 40)
g.Click(c.rows[2].done)  # out of order: push-ups first
check("check off out of order", db.totals.eat.done == 10 and db.totals.quest.done == 0)
check("list stays a list for the last one", c.workout is True and c.rows[1].name._text == "10 SQUATS" and not c.rows[2].IsShown(c.rows[2]))
g.Click(c.rows[1].skip)
check("skip from the list", db.totals.quest.skipped == 10 and not card_shown(g))
lua.execute('BUFFS = {}')
g.Tick(10)

g.RunSlash("/fitness off")
check("pause on", g.ForeverFitnessCharDB.paused is True)
g.Fire("QUEST_TURNED_IN", 101, 0, 0)
g.Tick(5)
check("paused: no prompt", not card_shown(g))
g.RunSlash("/fitness on")
db.exercises.quest.on = False
g.Fire("QUEST_TURNED_IN", 102, 0, 0)
g.Tick(5)
check("exercise turned off: no prompt", not card_shown(g))
db.exercises.quest.on = True
db.exercises.quest.reps = 25
g.Fire("QUEST_TURNED_IN", 103, 0, 0)
g.Tick(5)
check("custom reps used", card_title(g) == "25 SQUATS")
g.RunSlash("/fitness clear")
check("clear drops waiting prompts", not card_shown(g))

# Workout: All done / Skip all, and the queue survives a reload.
g.RunSlash("/fitness test workout")
g.Tick(2)
c = card(g)
check("test workout: three rows", c.workout is True and c.rows[3].IsShown(c.rows[3]))
check("card grows with the rows", c._h > 3 * 42)
q_before = db.totals.quest.done
g.Click(c.allDoneButton)
check("All done checks off everything", not card_shown(g) and db.totals.quest.done == q_before + 25
      and any("workout done: 3 exercises" in line for line in chat(g)))
g.RunSlash("/fitness test workout")
g.Tick(2)
d_skip = db.totals.death.skipped
g.Click(card(g).skipAllButton)
check("Skip all", not card_shown(g) and db.totals.death.skipped == d_skip + 10)
g.RunSlash("/fitness test workout")
g.Tick(2)
saved = g.SaveVariables()
all_errors += errors(g)
lua3, g3 = session(saved)
g3.Fire("PLAYER_ENTERING_WORLD", False, True)
g3.Tick(60)
c3 = g3.ForeverFitnessPrompt
check("waiting workout comes back after /reload", c3 is not None and c3.IsShown(c3) and c3.workout is True
      and len(lua_list(g3.ForeverFitnessCharDB.queue)) == 3)
check("reload says what's waiting", any("still waiting" in line for line in chat(g3)))
all_errors += errors(g3)
g.RunSlash("/fitness clear")

# The single card shows the whole how-to and sizes to it.
g.RunSlash("/fitness test dungeon")
g.Tick(2)
c = card(g)
check("single card: how-to folded away", not c.cue.IsShown(c.cue) and c.cueHead.open is False)
short_h = c._h
a1 = c.cueHead.arrow._alpha
g.Tick(5)
a2 = c.cueHead.arrow._alpha
check("folded arrow pulses", a1 is not None and a2 is not None and a1 != a2 and 0.25 <= a2 <= 0.9)
g.Click(c.cueHead)
check("arrow opens the full instructions", "each side counts as one." in c.cue._text.lower() and "Stop if you feel" in c.cue._text
      and c.cue.IsShown(c.cue) and c.cueHead.open is True and c._h > short_h)
g.Click(c.cueHead)
check("arrow folds them again", not c.cue.IsShown(c.cue) and c._h == short_h)
g.Click(c.cueHead)
answer(g)
g.RunSlash("/fitness test dungeon")
g.Tick(2)
check("next prompt starts folded again", not card(g).cue.IsShown(card(g).cue))
answer(g)

# ---------------------------------------------------------------------------
# 8. Options window: opens, controls work, totals shown, day rolls over.
g.RunSlash("/fitness test death")
g.Tick(2)
answer(g)
g.RunSlash("/fitness")
opts = g.ForeverFitnessOptions
check("options open", opts is not None and opts.IsShown(opts))
death_life = str(int(db.totals.death.done))
check("death lifetime shown", opts.rows.death.life._text == death_life and death_life != "0")
check("death this week shown", opts.rows.death.week._text == death_life)
check("all-exercises lifetime row", opts.totalRow.life._text not in (None, "", "0"))
keys = lua.eval("function() local n = 0; for _, b in ipairs(ForeverFitnessOptions.bars) do if b.count._text ~= '' then n = n + 1 end end; return n end")()
check("week chart has 7 days with past and today filled in", len(lua_list(opts.bars)) == 7 and keys >= 1)
before = db.playSound
check("options open on the Progress tab", opts.page == "progress" and not opts.settingsPage.IsShown(opts.settingsPage))
g.Click(g.FindButton("Settings"))
check("Settings tab shows the settings page", opts.page == "settings" and opts.settingsPage.IsShown(opts.settingsPage))
g.Click(g.FindButton("Sound"))
check("Sound checkbox toggles", db.playSound != before)
g.Click(g.FindButton("Progress"))
g.Click(g.FindButton("Pause on this character"))
check("pause checkbox", g.ForeverFitnessCharDB.paused is True)
g.Click(g.FindButton("Pause on this character"))
reps_before = db.exercises.eat.reps
plus = [o for o in lua_list(g.FindAll(lua.eval("function(o) return o._kind == 'Button' and rawget(o, 'label') and o.label._text == '+' end")))]
g.Click(plus[0])
check("stepper raises push-up reps", db.exercises.eat.reps == reps_before + 1)
g.Click(g.FindButton("Settings"))
g.Click(g.FindButton("Move prompt"))
check("move mode shows the prompt", card_shown(g))
g.Click(g.FindButton("Done"))
check("move mode ends", not card_shown(g))
week_before = opts.rows.death.week._text
lua.execute("NOW = NOW + 86400")
opts.Refresh(opts)
check("next day: today resets, lifetime stays", opts.rows.death.today._text == "0" and opts.rows.death.life._text == death_life)
lua.execute("NOW = NOW + 8 * 86400")
opts.Refresh(opts)
check("next week: week resets, lifetime stays", opts.rows.death.week._text == "0" and opts.rows.death.life._text == death_life)
check("lifetime summary has a since date", "since" in opts.weekSummary._text)
g.Click(g.FindButton("Reset totals"))
g.Click(g.FindButton("Sure? Click again"))
check("reset totals (two clicks)", db.totals.death.done == 0 and opts.totalRow.life._text == "0")
g.RunSlash("/fitness stats")
g.RunSlash("/fitness minimap")
g.RunSlash("/fitness reset")
g.RunSlash("/fitness nonsense")
check("help on unknown command", any("/fitness stats" in line for line in chat(g)))
all_errors += errors(g)

# ---------------------------------------------------------------------------
# 9. Skipped workouts: Skip saves for later, Start skipped batches them.
def pile(g):
    return {e.kind: (e.reps, e.counted) for e in lua_list(g.ForeverFitnessCharDB.skipped)}


lua, g = session()
db = g.ForeverFitnessDB
g.RunSlash("/fitness test eat")
g.Tick(2)
answer(g, False)
check("Skip saves to the pile and counts as skipped", pile(g) == {"eat": (10, 10)} and db.totals.eat.skipped == 10)
check("first skip says where it went", any("/fitness skipped" in line for line in chat(g)))
badge = g.ForeverFitnessMinimapButton.badge
check("minimap badge counts the pile", badge._text == "1")
g.RunSlash("/fitness test quest")
g.Tick(2)
answer(g, False)
g.RunSlash("/fitness test eat")
g.Tick(2)
answer(g, False)
check("same exercise adds up in the pile", pile(g) == {"eat": (20, 20), "quest": (10, 10)} and badge._text == "2")
check("only one skip hint per session", sum("/fitness skipped" in line for line in chat(g)) == 1)

g.RunSlash("/fitness")
opts = g.ForeverFitnessOptions
check("window shows the pile", "2 exercises, 30 reps" in opts.skippedText._text
      and opts.startSkippedButton.IsEnabled(opts.startSkippedButton))
g.Click(opts.startSkippedButton)
g.Tick(2)
c = card(g)
check("Start skipped workouts: one workout list", card_shown(g) and c.workout is True
      and c.rows[1].IsShown(c.rows[1]) and c.rows[2].IsShown(c.rows[2]) and not pile(g) and badge._text == "")
check("button greys out when the pile is empty", not opts.startSkippedButton.IsEnabled(opts.startSkippedButton)
      and "Nothing skipped" in opts.skippedText._text)
eat_row = 1 if c.rows[1].name._text == "20 PUSH-UPS" else 2
g.Click(c.rows[eat_row].done)
check("done later: skipped moves to done", db.totals.eat.done == 20 and db.totals.eat.skipped == 0
      and g.ForeverFitnessCharDB.totals.eat.skipped == 0)
g.Click(c.rows[1].skip)
check("skipped again: back in the pile, not counted twice", pile(g) == {"quest": (10, 10)}
      and db.totals.quest.skipped == 10 and not card_shown(g))
g.RunSlash("/fitness skipped")
g.Tick(2)
check("one skipped exercise still shows as a workout", card_shown(g) and card(g).workout is True)
g.Click(card(g).allDoneButton)
check("All done clears the skips", db.totals.quest.done == 10 and db.totals.quest.skipped == 0 and not pile(g))
g.RunSlash("/fitness skipped")
check("nothing skipped: says so", any("no skipped workouts" in line for line in chat(g)))

g.RunSlash("/fitness test death")
g.Tick(2)
answer(g, False)
g.Click(g.FindButton("Clear"))
check("Clear needs a second click", pile(g) == {"death": (10, 10)})
g.Click(g.FindButton("Sure?"))
check("Clear lets them go, still counted as skipped", not pile(g) and db.totals.death.skipped == 10)

# Dungeons: prompts go straight to the pile, said once, summed up on the way out.
g.RunSlash("/fitness test flight")
g.Tick(2)
check("a prompt is up before zoning in", card_shown(g))
g.Zone("The Deadmines", "party", 36)
g.Tick(40)  # past the loading-screen quiet time
check("zoning in moves it to the pile", not card_shown(g) and pile(g) == {"flight": (10, 10)})
g.Fire("QUEST_TURNED_IN", 100, 0, 0)
g.Die()
g.Fire("PLAYER_DEAD")
g.Tick(40)
check("in a dungeon: no popup, saved to the pile", not card_shown(g)
      and pile(g) == {"flight": (10, 10), "quest": (10, 10), "death": (10, 10)})
check("dungeon note said once", sum("in a dungeon" in line for line in chat(g)) == 1)
t = g.ForeverFitnessToast
check("each one shows an 'added to your queue' notice", t is not None and t.IsShown(t)
      and t.text._text == "Added 10 dead bugs to your queue")
g.Tick(60)
check("the notice fades by itself", not t.IsShown(t))
g.Revive()
g.Fire("ENCOUNTER_END", 3, "Edwin VanCleef", 1, 5, 1)
g.Zone(None, "none", None)
g.Tick(40)
sm = g.ForeverFitnessSummary
lines = [sm.lines[i]._text for i in range(1, 7)]
check("leaving: summary instead of a bird dogs popup", not card_shown(g) and sm.IsShown(sm)
      and sm.title._text == "DUNGEON FINISHED" and "The Deadmines" in sm.subtitle._text)
check("summary lists what was added during the run, bird dogs too",
      any("10 squats" in l for l in lines) and any("10 dead bugs" in l for l in lines)
      and any("10 bird dogs" in l for l in lines) and not any("crunches" in l for l in lines))
check("summary mentions what was waiting from before", any("Plus 10 reps waiting from before" in l for l in lines))
g.Click(sm.laterButton)
check("Later: kept for later, said in chat", not sm.IsShown(sm) and "dungeon" in pile(g)
      and any("saved for later: 4 exercises, 40 reps" in line for line in chat(g)))

db.holdInDungeons = False
g.Zone("The Deadmines", "party", 36)
g.Tick(40)
g.Fire("QUEST_TURNED_IN", 101, 0, 0)
g.Tick(5)
check("setting off: prompts show inside", card_title(g) == "10 SQUATS")
answer(g)
g.Zone(None, "none", None)
db.holdInDungeons = True
g.Tick(40)

saved = g.SaveVariables()
all_errors += errors(g)
lua4, g4 = session(saved)
g4.Fire("PLAYER_ENTERING_WORLD", True, False)
g4.Tick(80)
check("pile survives logout", pile(g4) == {"flight": (10, 10), "quest": (10, 10), "death": (10, 10), "dungeon": (10, 10)})
check("login reminds you of the pile", any("in your skipped workouts" in line for line in chat(g4)))
g4.RunSlash("/fitness skipped")
g4.Tick(2)
g4.Click(g4.ForeverFitnessPrompt.allDoneButton)
check("done after a reload: skips cleared", g4.ForeverFitnessDB.totals.death.skipped == 10
      and g4.ForeverFitnessDB.totals.flight.skipped == 0 and not pile(g4))
all_errors += errors(g4)

lua5, g5 = session('ForeverFitnessCharDB = { skipped = { { kind = "eat", reps = 9999, counted = -3 }, { kind = "nope", reps = 5 }, "x" } }')
check("junk pile repaired", pile(g5) == {"eat": (500, 0)})
all_errors += errors(g5)

# ---------------------------------------------------------------------------
# 10. Activity: click a day to split it by exercise; the year calendar.
lua, g = session('ForeverFitnessDB = { activityView = "sideways" }')
db = g.ForeverFitnessDB
check("junk view setting repaired", db.activityView == "week")
for cmd in ("/fitness test eat", "/fitness test death"):
    g.RunSlash(cmd)
    g.Tick(2)
    answer(g)
# Earlier days: a streak of 3, a quieter day, a bigger day, and one last week.
lua.execute("""
local function Key(back) return os.date("%Y-%m-%d", time() - back * 86400) end
ForeverFitnessDB.days[Key(1)] = { eat = 5, flight = 0, quest = 0, dungeon = 0, death = 0 }
ForeverFitnessDB.days[Key(2)] = { eat = 0, flight = 0, quest = 40, dungeon = 10, death = 0 }
ForeverFitnessDB.days[Key(9)] = { eat = 0, flight = 10, quest = 0, dungeon = 0, death = 0 }
""")
g.RunSlash("/fitness")
opts = g.ForeverFitnessOptions
today = g.DayKeyNow()
bars = lua_list(opts.bars)
tb = [b for b in bars if b.hit.key == today][0]
check("week view by default, today's bar clickable", opts.weekView.IsShown(opts.weekView) and tb is not None)
g.Click(tb.hit)
check("click a day: it's selected", opts.selectedKey == today and tb.hl.IsShown(tb.hl))
check("selected bar splits into exercise colors", tb.segs.eat.IsShown(tb.segs.eat) and tb.segs.death.IsShown(tb.segs.death)
      and not tb.segs.quest.IsShown(tb.segs.quest))
check("pieces add up to the bar", tb.segs.eat._h + tb.segs.death._h + 2 == tb.bar._h)
line = opts.weekSummary._text
check("line under the chart splits the day", "10|r push-ups" in line and "10|r dead bugs" in line and "(20 reps)" in line)
g.Click(tb.hit)
check("click again: back to the week totals", opts.selectedKey is None and "This week:" in opts.weekSummary._text
      and not tb.segs.eat.IsShown(tb.segs.eat))

g.Click(opts.yearButton)
check("Year button: calendar shown, saved", db.activityView == "year" and opts.yearView.IsShown(opts.yearView)
      and not opts.weekView.IsShown(opts.weekView))
cells = lua_list(opts.cells)
check("53 weeks of squares", len(cells) == 53 * 7)
shown = [c for c in cells if c.IsShown(c)]
check("no squares for days still to come", 0 < len(shown) <= 53 * 7 and cells[len(shown) - 1].key == today)
by_key = {c.key: c for c in shown}
alpha = lambda k: by_key[k].tex._color[4]
k1 = lua.eval('os.date("%Y-%m-%d", time() - 86400)')
k2 = lua.eval('os.date("%Y-%m-%d", time() - 2 * 86400)')
k5 = lua.eval('os.date("%Y-%m-%d", time() - 5 * 86400)')
check("rest day is the faint square", by_key[k5].tex._color[1] == 1 and alpha(k5) < 0.1)
check("brighter for more reps", alpha(k1) < alpha(today) < alpha(k2))
s_line = opts.weekSummary._text
check("calendar counts workout days and the streak", "4 days" in s_line and "Streak: |cffffffff3|r (best 3)" in s_line)
check("legend shown", opts.legend.IsShown(opts.legend))
g.Click(by_key[k2])
check("click a square: split by exercise", "40|r squats" in opts.weekSummary._text and "10|r bird dogs" in opts.weekSummary._text
      and opts.calSel.IsShown(opts.calSel) and not opts.legend.IsShown(opts.legend))
g.Click(by_key[k5])
check("rest day says so", "rest day" in opts.weekSummary._text)
g.Click(opts.weekButton)
check("back to the week view", db.activityView == "week" and opts.weekView.IsShown(opts.weekView))
all_errors += errors(g)

# ---------------------------------------------------------------------------
# 11. The prompt drags any time, remembers where it goes, and resets.
lua, g = session()
db = g.ForeverFitnessDB
g.RunSlash("/fitness test eat")
g.Tick(2)
c = card(g)
check("starts at the top middle", db.promptPosition is None and c._points[1][1] == "TOP")
g.Drag(c)
check("drag the prompt (no move mode): position saved", db.promptPosition is not None
      and db.promptPosition[1] == "TOPLEFT" and c._points[1][1] == "TOPLEFT")
answer(g)
g.RunSlash("/fitness test workout")
g.Tick(2)
check("next prompt shows where you left it", card(g)._points[1][1] == "TOPLEFT")
db.promptPosition = None
g.Drag(card(g).rows[1])
check("dragging a workout row moves the prompt too", db.promptPosition is not None)
g.Click(card(g).allDoneButton)
saved = g.SaveVariables()
all_errors += errors(g)
lua6, g6 = session(saved)
g6.RunSlash("/fitness test quest")
g6.Tick(2)
c6 = g6.ForeverFitnessPrompt
check("remembered after a reload", g6.ForeverFitnessDB.promptPosition is not None and c6._points[1][1] == "TOPLEFT")
g6.RunSlash("/fitness")
g6.Click(g6.FindButton("Settings"))
g6.Click(g6.FindButton("Reset position"))
check("Reset position button: back to the top middle", g6.ForeverFitnessDB.promptPosition is None
      and c6._points[1][1] == "TOP" and any("prompt position reset" in l for l in chat(g6)))
all_errors += errors(g6)

# ---------------------------------------------------------------------------
# 12. A full party for 30+ minutes: leaving the dungeon or the group counts.
lua7, g7 = session()
db7, cdb7 = g7.ForeverFitnessDB, g7.ForeverFitnessCharDB
db7.holdInDungeons = False
g7.JoinGroup(5)
g7.Zone("The Deadmines", "party", 36)
g7.Tick(40)
g7.Tick(1860, 1)  # 31 minutes with a full party, VanCleef never seen
check("full-party minutes add up", cdb7.run.groupSecs >= 1800)
g7.Zone(None, "none", None)
g7.Tick(40)
check("last boss unseen, 31 min in a full party, left: bird dogs",
      card_title(g7) == "10 BIRD DOGS" and "The Deadmines" in card(g7).reason._text)
answer(g7)
g7.Zone("The Deadmines", "party", 36)  # forgot something, straight back in
check("back in right after: same run, already counted", cdb7.run.done is True)
g7.Tick(600, 1)
g7.Zone(None, "none", None)
g7.Tick(40)
check("leaving again: no second bird dogs", not card_shown(g7) and db7.totals.dungeon.done == 10)

g7.Zone("Shadowfang Keep", "party", 33)
g7.Tick(40)
g7.Tick(1830, 1)
g7.LeaveGroup()
g7.Tick(40)
check("left the group inside after 30 min: bird dogs", card_title(g7) == "10 BIRD DOGS"
      and cdb7.run is None and any("left the group after 30 minutes in Shadowfang Keep" in l for l in chat(g7)))
answer(g7)
g7.Zone(None, "none", None)
g7.Tick(40)
check("then leaving the dungeon: nothing more", not card_shown(g7) and db7.totals.dungeon.done == 20)

g7.JoinGroup(4)
g7.Zone("Razorfen Kraul", "party", 47)
g7.Tick(40)
g7.Tick(2400, 1)  # 40 minutes, only 4 in the group
g7.Zone(None, "none", None)
g7.Tick(40)
check("party of 4 doesn't count toward the group rule", not card_shown(g7) and cdb7.run.leftAt is not None)
lua7.execute("NOW = NOW + 2 * 3600")
g7.Zone("Elwynn Forest", "none", None)
g7.Tick(40)

g7.JoinGroup(5)
g7.Zone("Gnomeregan", "party", 90)
g7.Tick(40)
g7.Tick(1200, 1)  # 20 minutes
g7.LeaveGroup()
g7.Tick(40)
check("left the group after 20 min: not yet", not card_shown(g7) and cdb7.run is not None)
g7.JoinGroup(5)
g7.Tick(40)
saved = g7.SaveVariables()
all_errors += errors(g7)
lua8, g8 = session(saved)
lua8.execute('INST = { name = "Gnomeregan", kind = "party", id = 90 }; GROUP.size = 5')
g8.Fire("PLAYER_ENTERING_WORLD", False, True)
check("full-party minutes survive a reload", g8.ForeverFitnessCharDB.run.groupSecs >= 1200)
g8.Tick(700, 1)
g8.Zone(None, "none", None)
g8.Tick(40)
check("20 + 11 minutes across a reload: bird dogs", card_title(g8) == "10 BIRD DOGS")
answer(g8)
all_errors += errors(g8)

# Holding prompts in dungeons: leaving the group inside saves it to the pile.
lua9, g9 = session()
g9.JoinGroup(5)
g9.Zone("Zephras Depths", "party", 9001)
g9.Tick(40)
g9.Tick(1830, 1)
g9.LeaveGroup()
g9.Tick(40)
pile9 = lua_list(g9.ForeverFitnessCharDB.skipped)
check("held in dungeons: finished run goes to skipped workouts", not card_shown(g9)
      and any(e.kind == "dungeon" for e in pile9))
all_errors += errors(g9)

# ---------------------------------------------------------------------------
# 13. The dungeon summary's Start button, and the hourly reminder.
lua10, g10 = session()
db10, cdb10 = g10.ForeverFitnessDB, g10.ForeverFitnessCharDB
g10.JoinGroup(5)
g10.Zone("Zephras Depths", "party", 9001)
g10.Tick(40)
g10.Fire("QUEST_TURNED_IN", 100, 0, 0)
g10.Fire("QUEST_TURNED_IN", 101, 0, 0)
g10.Tick(5)
check("two turn-ins inside: one line, 2 times", len(lua_list(cdb10.runAdded)) == 1 and cdb10.runAdded[1].events == 2)
g10.Tick(1830, 1)
g10.LeaveGroup()
g10.Tick(40)
sm10 = g10.ForeverFitnessSummary
check("left the group after 30 min: summary right away", sm10 is not None and sm10.IsShown(sm10)
      and any("20 squats" in (sm10.lines[i]._text or "") and "2 times" in (sm10.lines[i]._text or "") for i in range(1, 7)))
g10.Click(sm10.startButton)
g10.Tick(2)
check("Start workout: the whole queue opens", card_shown(g10) and not g10.ForeverFitnessCharDB.skipped[1]
      and len(lua_list(g10.ForeverFitnessPrompt.rows)) >= 2)
g10.Click(g10.ForeverFitnessPrompt.allDoneButton)
g10.Zone(None, "none", None)
g10.Tick(40)
check("then leaving: no second summary", not sm10.IsShown(sm10))

# Reminder: nothing waiting, nothing said.
g10.Tick(3700, 1)
check("nothing waiting: no reminder", not any("reminder:" in l for l in chat(g10)))
g10.RunSlash("/fitness test eat")
g10.Tick(2)
answer(g10, False)  # skipped: in the queue for later
t10 = g10.ForeverFitnessToast
waited = 0
while not (t10 is not None and t10.IsShown(t10)) and waited < 3700:
    g10.Tick(10, 1)
    waited += 10
    t10 = g10.ForeverFitnessToast
check("reminder comes within the hour, not right away", 0 < waited <= 3610)
check("an hour later: reminder notice and chat line", t10.IsShown(t10) and "1 workout waiting" in t10.text._text
      and sum("reminder:" in l for l in chat(g10)) == 1)
g10.Click(t10)
g10.Tick(2)
check("clicking the reminder starts the workout", card_shown(g10) and not t10.IsShown(t10))
g10.Click(g10.ForeverFitnessPrompt.allDoneButton)
g10.RunSlash("/fitness test eat")
g10.Tick(2)
answer(g10, False)
g10.Zone("The Deadmines", "party", 36)
g10.Tick(40)
g10.Tick(3610, 1)
check("no reminder inside a dungeon", sum("reminder:" in l for l in chat(g10)) == 1)
g10.RunSlash("/fitness reminder")
check("/fitness reminder turns it off", db10.hourlyReminder is False)
g10.Zone(None, "none", None)
g10.Tick(40)
g10.Tick(3610, 1)
check("off: no reminder", sum("reminder:" in l for l in chat(g10)) == 1)
all_errors += errors(g10)

# ---------------------------------------------------------------------------
# 14. Big workouts in sets and rounds; X closes for later.
lua11, g11 = session()
db11, cdb11 = g11.ForeverFitnessDB, g11.ForeverFitnessCharDB
for q in range(200, 207):  # 7 quests: 70 squats
    g11.Fire("QUEST_TURNED_IN", q, 0, 0)
g11.Tick(2)
c11 = card(g11)
check("70 squats: single card offers a Set button", card_title(g11) == "70 SQUATS"
      and c11.setButton.IsShown(c11.setButton) and "7 sets of 10" in c11.reason._text)
g11.Click(c11.setButton)
g11.Tick(2)
check("one set: 10 counted, 60 left on the card", db11.totals.quest.done == 10 and card_title(g11) == "60 SQUATS"
      and any("+10 squats. 60 to go." in l for l in chat(g11)))
g11.RunSlash("/fitness test death")
g11.Tick(2)
check("10 dead bugs: no Set button on that row (one set)", not c11.rows[2].set.IsShown(c11.rows[2].set)
      and c11.rows[1].set.IsShown(c11.rows[1].set))
check("workout list: rounds to go", c11.roundButton.IsShown(c11.roundButton) and c11.listHint._text == "6 rounds to go")
g11.Click(c11.roundButton)
g11.Tick(2)
check("round done: one set of each, dead bugs finished", db11.totals.quest.done == 20 and db11.totals.death.done == 10
      and len(lua_list(cdb11.queue)) == 1 and cdb11.queue[1].reps == 50
      and any("round done: +20 reps. 5 rounds to go." in l for l in chat(g11)))
g11.Click(c11.rows[1].set)
g11.Tick(2)
check("row Set: 40 left", cdb11.queue[1].reps == 40)
g11.Click(c11.closeButton)
g11.Tick(2)
check("X closes: window gone, the rest waits in skipped workouts, not counted as skipped",
      not card_shown(g11) and len(lua_list(cdb11.queue)) == 0 and cdb11.skipped[1].reps == 40
      and db11.totals.quest.skipped == 0 and any("closed." in l for l in chat(g11)))
g11.RunSlash("/fitness skipped")
g11.Tick(2)
check("back later: Start skipped workouts brings them back", card_shown(g11) and cdb11.queue[1].reps == 40)
g11.Click(c11.allDoneButton)
check("all done after closing: 70 squats in all, none skipped",
      db11.totals.quest.done == 70 and db11.totals.quest.skipped == 0)
for q in range(300, 302):
    g11.Fire("QUEST_TURNED_IN", q, 0, 0)
g11.Tick(2)
g11.RunSlash("/fitness test death")
g11.Tick(2)
g11.Click(c11.closeButton)
g11.RunSlash("/fitness clear skipped")
check("clearing closed-for-later workouts counts them as skipped then",
      db11.totals.quest.skipped == 20 and db11.totals.death.skipped == 10)
all_errors += errors(g11)

# ---------------------------------------------------------------------------
# 15. Export / import between computers: by date, added together, never twice.
def stats_all(g):
    g.RunSlash("/fitness stats")
    line = [l for l in chat(g) if l.strip().startswith("All:")][-1]
    return [int(x.replace(",", "")) for x in line.split("All:")[1].split("(")[0].split("/")]

def export_text(g):
    g.RunSlash("/fitness export")
    w = g.ForeverFitnessShare
    return w.edit.GetText(w.edit)

def do_import(g, text):
    g.RunSlash("/fitness import")
    w = g.ForeverFitnessShare
    w.edit.SetText(w.edit, text)
    g.Click(w.actionButton)
    return [l for l in chat(g) if "import:" in l][-1]

luaA, gA = session()   # the PC
luaB, gB = session()   # the laptop
gB.ForeverFitnessDB.deviceId = "laptop01"
check("each computer has an ID", gA.ForeverFitnessDB.deviceId != gB.ForeverFitnessDB.deviceId
      and len(gA.ForeverFitnessDB.deviceId) == 8)
dA = gA.ForeverFitnessDB
dA.days["2024-02-29"] = luaA.eval("{ eat = 20, flight = 0, quest = 30, dungeon = 0, death = 10 }")
dA.days["2000-03-01"] = luaA.eval("{ eat = 0, flight = 5, quest = 0, dungeon = 0, death = 0 }")
for q in range(400, 404):
    gA.Fire("QUEST_TURNED_IN", q, 0, 0)
gA.Tick(2)
gA.Click(card(gA).doneButton)
exA = export_text(gA)
check("export: one line, FF1 ... #check, no pipes", exA.startswith("FF1;") and ";#" in exA and "|" not in exA
      and "\n" not in exA)
check("export is short", len(exA) < 200)
check("export window shows the length", "characters" in gA.ForeverFitnessShare.status._text)
check("nothing skipped: no warning", "won't be in this export" not in gA.ForeverFitnessShare.help._text)
gA.RunSlash("/fitness test flight")
gA.Tick(2)
answer(gA, False)  # skipped
export_text(gA)
check("skipped workouts: export warns they aren't included",
      "your 1 skipped workout (10 reps) won't be in this export" in gA.ForeverFitnessShare.help._text)
gA.RunSlash("/fitness import")
check("import tab: no skipped warning", "won't be in this export" not in gA.ForeverFitnessShare.help._text)
gA.RunSlash("/fitness clear skipped")

gB.RunSlash("/fitness test eat")
gB.Tick(2)
answer(gB)
before = stats_all(gB)
msg = do_import(gB, exA)
after = stats_all(gB)
# Lifetime totals come from each computer's totals (the two older days were added straight to history).
check("import adds the other computer: " + msg, "added" in msg and "3 days, 105 reps" in msg and after[2] == before[2] + 40)
check("same date on both computers adds up", after[0] == 10 + 40)
imp = gB.ForeverFitnessDB.imported[dA.deviceId]
check("dates kept exactly (leap day, 2000)", imp.days["2024-02-29"].quest == 30 and imp.days["2000-03-01"].flight == 5)
check("own history untouched", gB.ForeverFitnessDB.totals.eat.done == 10 and gB.ForeverFitnessDB.days["2024-02-29"] is None)

msg2 = do_import(gB, exA)
check("same export again: nothing counted twice", "already up to date" in msg2 and stats_all(gB) == after)

luaA.execute("NOW = NOW + 3600")
gA.RunSlash("/fitness test death")
gA.Tick(2)
answer(gA)
exA2 = export_text(gA)
msg3 = do_import(gB, exA2)
check("newer export replaces the old copy", "updated" in msg3 and stats_all(gB)[2] == after[2] + 10)
msg4 = do_import(gB, exA)
check("older export after a newer one: ignored", "already up to date" in msg4 and stats_all(gB)[2] == after[2] + 10)

exB = export_text(gB)
check("laptop's export carries the PC's copy too", exB.count("D=") == 2)
msg5 = do_import(gA, exB)
totA = stats_all(gA)
check("back on the PC: laptop added, PC's own copy ignored (no double count)",
      "added" in msg5 and totA[2] == 40 + 10 + 10 and not dA.imported[dA.deviceId])

discord = "```\n" + " ".join(exB[i:i + 50] for i in range(0, len(exB), 50)) + "\n```"
check("pasted with Discord code fences and line breaks: still reads", "already up to date" in do_import(gA, discord))
check("cut off: refused, nothing changed", "cut off" in do_import(gA, exB[:40] + exB[60:]) and stats_all(gA) == totA)
check("not an export: refused", "isn't a Forever Fitness export" in do_import(gA, "hello there"))
tampered = exB.replace("T=", "T=zz", 1)
check("edited numbers: refused by the check code", "cut off or was changed" in do_import(gA, tampered))

savedA = gA.SaveVariables()
all_errors += errors(gA) + errors(gB)
luaC, gC = session(savedA)
check("imported progress survives a reload", stats_all(gC) == totA)
gC.RunSlash("/fitness")
gC.Click(gC.FindButton("Settings"))
r = gC.FindButton("Reset totals")
gC.Click(r)
gC.Click(r)
check("Reset totals clears imported progress too", stats_all(gC)[2] == 0 and not lua_list(gC.ForeverFitnessDB.imported))
all_errors += errors(gC)

# ---------------------------------------------------------------------------
# 16. The addon's files share a private table: nothing leaks into the globals.
luaL, gL = session()
check("only the saved variables and slash names are global",
      gL.db is None and gL.queue is None and gL.KINDS is None and gL.Sync is None
      and gL.ForeverFitnessDB is not None and gL.SLASH_FOREVERFITNESS1 == "/fitness")
all_errors += errors(gL)

# ---------------------------------------------------------------------------
# 17. 1.6.0: level up, daily goal, snooze, stretching.
lua12, g12 = session()
db12, cdb12 = g12.ForeverFitnessDB, g12.ForeverFitnessCharDB
g12.Fire("PLAYER_LEVEL_UP", 12)
g12.Tick(2)
check("level up: 20 jumping jacks", card_title(g12) == "20 JUMPING JACKS" and "Level 12" in card(g12).reason._text)
db12.dailyGoal = 30
answer(g12)
check("20 of 30: no goal yet", db12.goalDay is None)
g12.RunSlash("/fitness test eat")
g12.Tick(2)
answer(g12)
t12 = g12.ForeverFitnessToast
check("goal reached: celebration notice once", db12.goalDay == g12.DayKeyNow() and t12.IsShown(t12)
      and "Daily goal reached: 30 reps" in t12.text._text and sum("daily goal reached" in l for l in chat(g12)) == 1)
g12.RunSlash("/fitness test eat")
g12.Tick(2)
answer(g12)
check("more reps the same day: no second celebration", sum("daily goal reached" in l for l in chat(g12)) == 1)
g12.RunSlash("/fitness")
o12 = g12.ForeverFitnessOptions
check("week chart shows the goal line", o12.goalLine.IsShown(o12.goalLine) and o12.goalLabel._text == "goal 30")
check("status shows progress toward the goal", "40 / 30" in o12.status._text)
o12.Hide(o12)
db12.restAfterGoal = False  # the rest of this section wants prompts after the goal

# Snooze
g12.RunSlash("/fitness snooze 30")
g12.Fire("QUEST_TURNED_IN", 600, 0, 0)
g12.Tick(2)
check("snoozed: no prompt, saved for later uncounted", not card_shown(g12) and cdb12.skipped[1].kind == "quest"
      and db12.totals.quest.skipped == 0)
g12.RunSlash("/fitness")
check("status says snoozed", "Snoozed" in o12.status._text)
o12.Hide(o12)
lua12.execute("NOW = NOW + 31 * 60")
g12.Tick(2)
check("snooze runs out: notice and chat", cdb12.snoozeUntil is None and "Snooze over" in t12.text._text
      and any("snooze over" in l for l in chat(g12)))
g12.Click(t12)
g12.Tick(2)
g12.Click(card(g12).allDoneButton if card(g12).workout else card(g12).doneButton)
g12.RunSlash("/fitness snooze")
check("/fitness snooze: an hour", cdb12.snoozeUntil is not None)
g12.RunSlash("/fitness snooze off")
check("/fitness snooze off ends it", cdb12.snoozeUntil is None)
all_errors += errors(g12)

# Cool-down after a real workout: stretches for the muscles used.
lua13, g13 = session()
db13 = g13.ForeverFitnessDB
for q in range(500, 504):  # 40 squats
    g13.Fire("QUEST_TURNED_IN", q, 0, 0)
g13.Tick(2)
g13.RunSlash("/fitness test eat")
g13.Tick(2)
g13.Click(card(g13).allDoneButton)
g13.Tick(15)
sf = g13.ForeverFitnessStretch
names = [sf.rows[i].name._text for i in range(1, 4) if sf.rows[i].name.IsShown(sf.rows[i].name)]
check("workout done: cool-down for squats first, then push-ups", sf is not None and sf.IsShown(sf)
      and sf.title._text == "COOL-DOWN" and names == ["Standing quad stretch", "Hamstring stretch", "Chest opener"])
g13.Click(sf.startButton)
check("timer starts on the first stretch, one side", "one side" in sf.step._text and sf.clock._text == "0:30")
g13.Tick(400, 1)
check("timer walks through it all and counts it", db13.stretchDone == 1 and sf.clock._text == "Done!")
g13.Tick(50)
check("then closes itself", not sf.IsShown(sf))
g13.RunSlash("/fitness test death")
g13.Tick(2)
answer(g13)
g13.Tick(15)
check("10 reps isn't a workout: no cool-down", not sf.IsShown(sf))

# Stretch break after an hour of play; waits out combat; Not now asks again in 20 min.
db13.stretchMinutes = 60
g13.Tick(3700, 1)
check("an hour in: stretch break", sf.IsShown(sf) and sf.title._text == "STRETCH BREAK"
      and sf.rows[4].name._text == "Wrist stretch")
g13.Click(sf.laterButton)
g13.Tick(600, 1)
check("Not now: quiet for a bit", not sf.IsShown(sf))
g13.EnterCombat()
g13.Tick(700, 1)
check("in combat: the break waits", not sf.IsShown(sf))
g13.LeaveCombat()
g13.Tick(10, 1)
check("after the fight: there it is (20 min after Not now)", sf.IsShown(sf))
g13.Click(sf.doneButton)
check("Done counts it", db13.stretchDone == 2 and not sf.IsShown(sf))
g13.RunSlash("/fitness stretch")
check("/fitness stretch: a break now", sf.IsShown(sf))
sf.Hide(sf)
all_errors += errors(g13)

# Exports from before jumping jacks (5 exercises) still import.
def b36(n):
    d = "0123456789abcdefghijklmnopqrstuvwxyz"
    out = ""
    while n > 0:
        out = d[n % 36] + out
        n //= 36
    return out
body = "D=oldpc001,Old," + b36(1700000000) + ";T=a,,a,,a,,a,,a;" + b36(20000) + "=a,a,a,a,a"
h = 0
for ch in body.encode():
    h = (h * 31 + ch) % 1679616
old_export = "FF1;" + body + ";#" + b36(h)
g13.RunSlash("/fitness import")
w13 = g13.ForeverFitnessShare
w13.edit.SetText(w13.edit, old_export)
g13.Click(w13.actionButton)
imp13 = db13.imported.oldpc001
check("an export from 1.5.0 (five exercises) imports", imp13 is not None and imp13.totals.death.done == 10
      and imp13.totals.level.done == 0)
all_errors += errors(g13)

# ---------------------------------------------------------------------------
# 19. 1.7.0: rest after the daily goal.
lua14, g14 = session(rest=True)
db14, cdb14 = g14.ForeverFitnessDB, g14.ForeverFitnessCharDB
check("rest after goal is on by default", db14.restAfterGoal is True)
db14.dailyGoal = 10
db14.stretchMinutes = 15
g14.Fire("PLAYER_LEVEL_UP", 12)
g14.Tick(2)
answer(g14, done=False)  # one in the skipped pile, so the hourly reminder has something to say
g14.RunSlash("/fitness test eat")
g14.Tick(2)
answer(g14)
t14 = g14.ForeverFitnessToast
check("goal reached: the notice says resting until midnight", "midnight" in t14.sub._text)
check("goal reached: chat says it starts again as normal", any("start again as normal" in l for l in chat(g14)))
g14.Fire("QUEST_TURNED_IN", 600, 0, 0)
g14.Tick(2)
check("after the goal: no prompt and nothing saved", not card_shown(g14) and len(lua_list(cdb14.skipped)) == 1)
g14.RunSlash("/fitness")
o14 = g14.ForeverFitnessOptions
check("status says resting until midnight", "Resting until midnight" in o14.status._text)
o14.Hide(o14)
lua14.execute("NOW = NOW + 2 * 3600")
g14.Tick(4)
check("after the goal: no hourly reminder and no stretch break",
      not any("reminder:" in l for l in chat(g14)) and not (g14.ForeverFitnessStretch and g14.ForeverFitnessStretch.IsShown(g14.ForeverFitnessStretch)))
# Tomorrow: back to normal, with nothing to turn on.
lua14.execute("NOW = NOW + 24 * 3600")
g14.Tick(4)
g14.Fire("QUEST_TURNED_IN", 601, 0, 0)
g14.Tick(2)
check("next day: prompts start again as normal", card_shown(g14) and db14.restAfterGoal is True)
g14.Tick(2)
answer(g14)
# Turned off: prompts keep coming after the goal.
g14.RunSlash("/fitness rest")
check("/fitness rest turns it off", db14.restAfterGoal is False and any("Keep going" in l for l in chat(g14)))
g14.Fire("QUEST_TURNED_IN", 602, 0, 0)
g14.Tick(2)
check("setting off: prompts keep coming after the goal", card_shown(g14))
answer(g14)
all_errors += errors(g14)

# ---------------------------------------------------------------------------
# 20. 1.8.0: a new day starts clean.
lua15, g15 = session()
db15, cdb15 = g15.ForeverFitnessDB, g15.ForeverFitnessCharDB
check("fresh start is on by default", db15.freshStart is True and cdb15.listDay == g15.DayKeyNow())
g15.Fire("PLAYER_LEVEL_UP", 12)
g15.Tick(2)
answer(g15, done=False)  # 20 jumping jacks to the skipped pile
g15.RunSlash("/fitness test eat")
g15.Tick(2)
check("one waiting, one skipped", card_shown(g15) and len(lua_list(cdb15.skipped)) == 1)
skipped_before = db15.totals.eat.skipped
lua15.execute("NOW = NOW + 3600")
g15.Tick(2)
check("same day: nothing cleared", card_shown(g15) and len(lua_list(cdb15.skipped)) == 1)
g15.EnterCombat()
lua15.execute("NOW = NOW + 24 * 3600")
g15.Tick(2)
check("new day in a fight: waits until it's over", len(lua_list(cdb15.queue)) == 1)
g15.LeaveCombat()
g15.Tick(2)
check("new day: waiting and skipped workouts cleared", len(lua_list(cdb15.queue)) == 0
      and len(lua_list(cdb15.skipped)) == 0 and not card_shown(g15))
check("cleared ones count as skipped", db15.totals.eat.skipped == skipped_before + 10)
check("chat says fresh start", any("fresh start: cleared 2 unfinished workouts (30 reps)" in l for l in chat(g15)))
check("the day's list is now today", cdb15.listDay == g15.DayKeyNow())
g15.Fire("QUEST_TURNED_IN", 700, 0, 0)
g15.Tick(2)
check("new prompts that day work as normal", card_shown(g15))
answer(g15, done=False)
saved15 = g15.SaveVariables()
all_errors += errors(g15)

# Logging in on a later day clears them too, before anything pops up.
lua16, g16 = session(saved15 + "\nForeverFitnessCharDB.listDay = '2020-01-01'")
check("login on a new day: skipped pile cleared", len(lua_list(g16.ForeverFitnessCharDB.skipped)) == 0
      and not any("in your skipped workouts" in l for l in chat(g16)))
all_errors += errors(g16)

# Upgrading: no day on record yet, so nothing is cleared.
lua17, g17 = session(saved15 + "\nForeverFitnessCharDB.listDay = nil")
check("first login after updating: nothing cleared", len(lua_list(g17.ForeverFitnessCharDB.skipped)) == 1)
# Setting off: they stay.
g17.ForeverFitnessDB.freshStart = False
lua17.execute("NOW = NOW + 24 * 3600")
g17.Tick(2)
check("setting off: skipped workouts stay", len(lua_list(g17.ForeverFitnessCharDB.skipped)) == 1)
all_errors += errors(g17)

# ---------------------------------------------------------------------------
check("no errors at all", not all_errors)
for e in all_errors:
    print("  " + e)
print("\n%d failure(s)" % len(failures))
sys.exit(1 if failures else 0)
