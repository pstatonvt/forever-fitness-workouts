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
TODAY = "2026-12-11"
date = function(fmt) return TODAY end
"""


def session(saved_lua=""):
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    scenario = lua.execute("return " + SCENARIO)
    lua.eval("function(h, t, s) local f = assert(loadfile(h)); f(t, s) end")(HARNESS, TOC, scenario)
    lua.execute(STUBS)
    if saved_lua:
        lua.execute(saved_lua)
    g = lua.globals()
    g.Login()
    g.Tick(40)  # past the 3 s login quiet time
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
check("today counted", db.today.totals.eat.done == 10)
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
g.Zone("The Deadmines", "party", 36)
check("run started", cdb.run is not None and cdb.run.name == "The Deadmines")
g.Tick(600)  # 1 minute
g.Zone(None, "none", None)
g.Tick(40)
check("left after 1 min, no boss: no bird dogs", not card_shown(g) and cdb.run is None)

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
g.Zone(None, "none", None)
g.Tick(40)
check("left alive after a boss: bird dogs", card_title(g) == "10 BIRD DOGS" and "The Deadmines" in card(g).reason._text)
answer(g)
check("bird dogs counted", db.totals.dungeon.done == 10)

g.Zone("Molten Core", "raid", 409)
g.Tick(40)
lua.execute("NOW = NOW + 11 * 60")
g.Zone(None, "none", None)
g.Tick(40)
check("raid counts after 11 min (default rule)", card_title(g) == "10 BIRD DOGS" and "Raid finished" in card(g).reason._text)
answer(g)
db.raidsCount = False
g.Zone("Molten Core", "raid", 409)
check("raids off: no run", cdb.run is None)
g.Zone(None, "none", None)

# A reload inside keeps the run (saved per character).
g.Zone("Wailing Caverns", "party", 43)
saved = g.SaveVariables()
all_errors += errors(g)
lua2, g2 = session(saved)
lua2.execute('INST = { name = "Wailing Caverns", kind = "party", id = 43 }')
g2.Fire("PLAYER_ENTERING_WORLD", False, True)
check("run survives a reload", g2.ForeverFitnessCharDB.run is not None and g2.ForeverFitnessCharDB.run.name == "Wailing Caverns")
check("totals survive a reload", g2.ForeverFitnessDB.totals.eat.done == 10 and g2.ForeverFitnessDB.totals.dungeon.done == 20)
lua2.execute("NOW = NOW + 30 * 60")
g2.Zone(None, "none", None)
g2.Tick(40)
check("finished after reload: bird dogs", card_title(g2) == "10 BIRD DOGS")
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
check("after combat: prompt shows", card_shown(g) and card_title(g) == "10 SQUATS")
check("food seen after combat queues push-ups too", "1 of 2" in (card(g).count._text or ""))
answer(g)
check("next prompt follows", card_title(g) == "10 PUSH-UPS")
answer(g)
check("queue empties", not card_shown(g))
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

# ---------------------------------------------------------------------------
# 8. Options window: opens, controls work, totals shown, day rolls over.
g.RunSlash("/fitness test death")
g.Tick(2)
answer(g)
g.RunSlash("/fitness")
opts = g.ForeverFitnessOptions
check("options open", opts is not None and opts.IsShown(opts))
check("death total shown", opts.rows.death.total._text == "10")
before = db.playSound
g.Click(g.FindButton("Sound"))
check("Sound checkbox toggles", db.playSound != before)
g.Click(g.FindButton("Pause on this character"))
check("pause checkbox", g.ForeverFitnessCharDB.paused is True)
g.Click(g.FindButton("Pause on this character"))
reps_before = db.exercises.eat.reps
plus = [o for o in lua_list(g.FindAll(lua.eval("function(o) return o._kind == 'Button' and rawget(o, 'label') and o.label._text == '+' end")))]
g.Click(plus[0])
check("stepper raises push-up reps", db.exercises.eat.reps == reps_before + 1)
g.Click(g.FindButton("Move prompt"))
check("move mode shows the prompt", card_shown(g))
g.Click(g.FindButton("Done"))
check("move mode ends", not card_shown(g))
lua.execute('TODAY = "2026-12-12"')
opts.Refresh(opts)
check("new day: today resets, all-time stays", opts.rows.death.today._text == "0" and opts.rows.death.total._text == "10")
g.Click(g.FindButton("Reset totals"))
g.Click(g.FindButton("Sure? Click again"))
check("reset totals (two clicks)", db.totals.death.done == 0)
g.RunSlash("/fitness stats")
g.RunSlash("/fitness minimap")
g.RunSlash("/fitness reset")
g.RunSlash("/fitness nonsense")
check("help on unknown command", any("/fitness stats" in line for line in chat(g)))
all_errors += errors(g)

# ---------------------------------------------------------------------------
check("no errors at all", not all_errors)
for e in all_errors:
    print("  " + e)
print("\n%d failure(s)" % len(failures))
sys.exit(1 if failures else 0)
