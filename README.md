![Forever Fitness Workouts](assets/banner.png)

# Forever Fitness Workouts

Real exercise for in-game moments, made for **WoW Forever**. In game the addon is called **Forever Fitness**. Every time you eat, fly, quest, finish a dungeon, die or level up, a small prompt tells you what to do in real life. It also reminds you to stretch.

| When you... | Do |
|---|---|
| Eat or drink | 10 push-ups |
| Take a flight path | 10 crunches |
| Turn in a quest | 10 squats |
| Finish a dungeon | 10 bird dogs |
| Die | 10 dead bugs |
| Level up | 20 jumping jacks |

## Features

- **A prompt card** with the exercise and why it appeared. A softly pulsing **HOW TO** arrow opens full instructions when you want them; the card grows to fit, so nothing is cut off. Click **Done** when you've done them, or **Skip** to save them for later.
- **Workouts build themselves.** When several things happen at once (a fight, then a quest turn-in, then a death), they collect into one workout list. Check each exercise off (or skip it) in any order, or use **All done** / **Skip all**. Repeats add up: three quests at once is one row of 30 squats.
- **Skipped workouts, done in one go.** Skipping doesn't throw an exercise away: it goes to your skipped workouts, and repeats add up. When you're ready, open the window from the minimap button and click **Start skipped workouts** (or type `/fitness skipped`) to get everything as one workout. Anything you do later moves from skipped to done in your totals. The minimap button shows how many are waiting.
- **Sets and rounds.** No need to do 70 squats in a row. A big exercise shows as sets (70 squats is 7 sets of 10, a set being that exercise's usual prompt size), and **Set** checks off one set and keeps the rest. In a workout, **Round done** does one set of every exercise, circuit style.
- **Take your progress to another computer.** In the minimap window, **Export progress** gives you a short line of text: paste it anywhere (Discord, a note), then **Import progress** on the other computer. Each computer keeps its own history by date and they're added together, so importing again, or importing back the other way, never counts anything twice or overwrites anything. Skipped workouts and per-character totals stay on their own computer.
- **Close for later.** The **X** on a workout closes it without skipping anything: what's left waits in your skipped workouts for later (not counted as skipped).
- **Quiet in dungeons.** Inside dungeons, raids and battlegrounds, prompts don't pop up mid-pull. A small notice that fades by itself says what was added to your queue. When the dungeon is finished, a summary lists everything added during the run (bird dogs included) with a **Start workout** button. You can turn this off in the options.
- **Hourly reminder.** If workouts are still waiting in your queue, a small notice reminds you once an hour (not mid-dungeon or mid-fight). Click it to start. Turn it off in the options or with `/fitness reminder`.
- **Stretching, at the right times.** Static stretches work best when your muscles are warm, so after a workout of 30 reps or more you get a **cool-down** with stretches for the muscles you just used (squats: quads and hamstrings; push-ups: chest and triceps; core work: a gentle cobra; jumping jacks: calves). And after an hour of play (adjustable, or off), a **stretch break** for what sitting tightens: neck, chest, hips and wrists. Each stretch is a 20-30 second hold per side, about 3 minutes in all, and **Start** runs a guided timer with a sound when it's time to switch. Never before a fight or mid-dungeon.
- **Daily goal.** Aim for a number of reps a day (100 by default, or off). The week chart shows it as a line, the window shows today's progress toward it, and you get a small celebration the first time you reach it each day.
- **Fresh start each day.** Workouts you didn't finish (still waiting, or in your skipped pile) don't carry over: the first time you play on a new day, they're cleared and counted as skipped, so every day starts clean. On by default; turn off "Fresh start each day" in Settings to keep them.
- **Rest after your goal.** Once you reach the daily goal, nothing new pops up for the rest of the day: no prompts, no hourly reminder, no stretch breaks. At midnight everything starts again as normal. On by default; turn off "Rest after daily goal" in Settings (or type `/fitness rest`) to keep getting prompts after your goal.
- **Snooze.** Raid night? **Snooze 1 hour** (or shift-click the minimap button, or `/fitness snooze 30`): nothing pops up, and prompts are saved for later without counting as skipped. When it ends, a notice tells you what's waiting.
- **Nothing gets lost.** Exercises still waiting survive a `/reload` or logout and come back when you log in.
- **Waits for combat to end.** Nothing pops up mid-fight; everything that came up during the fight is waiting afterwards.
- **Today, this week and lifetime** totals for every exercise, and your lifetime reps since you started. Hover any number for this character's totals and your skips.
- **Activity chart.** **Week** shows Monday to Sunday as bars: click a day and its bar splits into one color per exercise, with the breakdown underneath. **Year** shows the last 53 weeks as a calendar of small squares, faint for rest days and brighter the more you did, with how many days you worked out this year and this month and your streak. Hover or click any square for that day.
- **Made for casters.** Push-ups come at most once every 5 minutes by default, so drinking after every fight doesn't mean 100 push-ups an hour.
- **Dungeons**: a classic dungeon counts as finished when its last boss dies (any wing's last boss for Scarlet Monastery, Dire Maul, Blackrock Spire and Stratholme), and bird dogs come when you leave. Dying and running back in doesn't end the run, and popping out for repairs keeps it open for an hour. Dungeons the addon doesn't know, and raids (optional), count when you leave alive after killing a boss or spending 10+ minutes inside. As a backstop, any dungeon counts after 30 minutes inside with a full group of 5, as soon as you leave the dungeon or the group, even if the addon never saw the last boss die.
- **Your numbers**: change the reps for each exercise (1-100), or turn any of them off. Every setting is on the window's **Settings** tab.
- **Pause** on a character for a rest day (right-click the minimap button).
- **Put the prompt where you like.** Drag it anywhere, any time; it comes back to the same spot every time, even after a reload. **Reset position** in the window puts it back at the top middle.
- Minimap button (works with button collectors) and an Esc > Options > AddOns page.

## Usage

- `/fitness`: open the options and totals window (also `/foreverfitness`)
- `/fitness stats`: print today, this week and lifetime in chat
- `/fitness on` | `off`: resume or pause on this character
- `/fitness test [eat | flight | quest | dungeon | death | level]`: show a sample prompt
- `/fitness test workout`: show a sample workout with three exercises waiting
- `/fitness skipped`: do all your skipped workouts now, as one workout
- `/fitness clear`: drop every waiting prompt
- `/fitness clear skipped`: let your skipped workouts go (they stay counted as skipped)
- `/fitness minimap`: show or hide the minimap button
- `/fitness reminder`: turn the hourly reminder on or off
- `/fitness rest`: turn "Rest after daily goal" on or off
- `/fitness export` / `/fitness import`: carry your progress to another computer
- `/fitness snooze [minutes | off]`: nothing pops up for a while (default an hour)
- `/fitness stretch`: a stretch break right now
- `/fitness reset`: reset window and prompt positions
- Minimap button: left-click for options, right-click to pause, drag to move it.

Not medical advice: stop if anything hurts, and set the reps to suit you.

## Installation

Get it from [CurseForge](https://www.curseforge.com/wow/addons/forever-fitness-workouts), or download a release zip and unzip it into `World of Warcraft\_forever_\Interface\AddOns` so you have `AddOns\ForeverFitness\ForeverFitness.toc`, then restart the game.

## Feedback

Bugs and ideas are welcome in [Issues](https://github.com/pstatonvt/forever-fitness-workouts/issues) or the CurseForge comments.

## Support

Enjoying it? [Buy me a coffee](https://buymeacoffee.com/pstaton)
