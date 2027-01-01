# Breaks one fix at a time in a copy of the program, and checks that a scenario notices.
# A break nobody notices means that fix could be lost without anyone finding out.
# Each stops at the first scenario that fails. Which one that was is kept in noticed.json, only to
# try it first next time: if it passes, all the others still run.
#   python3 breaks.py <runlua> <scratch folder>
import json, os, shutil, subprocess, sys
from concurrent.futures import ThreadPoolExecutor
RUNLUA, SCRATCH = sys.argv[1], sys.argv[2]
P = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
KNOWN = P + "/tests/noticed.json"
known = json.load(open(KNOWN)) if os.path.exists(KNOWN) else {}
M=[
 ("changing the key loses what you're saying","init.lua","    if live then finish() end                -- letting","    -- letting"),
 ("browsers aren't asked what's on the page","init.lua","  obj._ask = hs.timer.doAfter(0.05, paste.ask) ","  -- "),
 ("a timer kept where the wake-up watcher was","init.lua","  obj._ask = hs.timer","  obj._wake = hs.timer"),
 ("the old name for Accessibility on macOS 27","init.lua",".major >= 27",".major >= 99"),
 ("a timer nobody keeps","init.lua","  obj._warm = hs.timer.doAfter(seconds, warm)","  hs.timer.doAfter(seconds, warm)"),
 ("waking up twice leaves a timer behind","init.lua","  if obj._warm then obj._warm:stop() end\n",""),
 ("a mic still opening is given up on too soon","mic.lua","h == ready and h.open and START_WAIT","h == ready and START_WAIT"),
 ("nowhere to type, in a page that is the box","paste.lua"," or role == \"AXWebArea\" and el:isAttributeSettable(\"AXValue\") == true",""),
 ("a page is believed straight away","paste.lua","c.box.role == \"AXWebArea\" and not known[c.box.pid]","false"),
 ("doesn't look again for the box","paste.lua","  if not typable and not c.sent and c.start ~= \"\" then\n","  if false then\n"),
 ("no waiting line: a press during transcribing is ignored","init.lua","local function begin(at)\n","local function begin(at)\n  if line[1] then return end\n"),
 ("no key check by the helper","init.lua","  if down == key.down or not works then return end\n","  if true then return end\n"),
 ("trust macOS's idea of the key instead","init.lua","  local t = now()\n  if live and not key.down then\n","  local t = now()\n  if live and not live.handsfree and not hs.eventtap.checkKeyboardModifiers().fn then released(t) end\n  if live and not key.down then\n"),
 ("commands not resent","mic.lua","  for _, c in ipairs(h.waiting) do table.insert(all, c.text) end\n","  table.insert(all, h.waiting[#h.waiting].text)\n"),
 ("late presses not made up for","init.lua","  local late = math.max(0, now() - at)\n","  local late = 0\n"),
 ("reaches back into the last recording","init.lua","math.min(BEFORE, at - lastEnd)","BEFORE"),
 ("a noisy room counts as talking","init.lua","math.max(QUIET_DB, live.room + ABOVE_ROOM)","QUIET_DB"),
 ("Esc doesn't say how long ago","init.lua","mic.cancel(rec.id, now() - at)","mic.cancel(rec.id, 0)"),
 ("a crash isn't recovered from","init.lua","    recover()\n    return false","    return false"),
 ("a failed recording is thrown away","init.lua","  if rec ~= failed then os.remove(rec.path) end","  os.remove(rec.path)"),
 ("unfinished recordings not repaired","init.lua","  local seconds = repair(rec.path)\n","  local seconds = 0\n"),
 ("a press heard twice","init.lua","  if key.down and math.abs(at - key.at) < 0.5 then return end ","  "),
 ("engine never warmed up","scribe.lua","function S.warm()\n","function S.warm()\n  do return end\n"),
 ("hands-free ends on press, not release","init.lua","  if live and live.handsfree then return end ","  if live and live.handsfree then return finish() end "),
 ("hands-free never ends by itself","init.lua","quiet > (live.spoke and PAUSE or NOTHING)","quiet > 1e9"),
 ("any key cancels, however late","init.lua","at - key.at < SHORTCUT","true"),
 ("our own cmd+V not recognised","init.lua","== paste.MARK then","== -1 then"),
 ("no time limit on the engine","scribe.lua","local LIMIT    = 30","local LIMIT    = 1e9"),
 ("no second try","scribe.lua","    if not text then\n      return listen(","    if not text then\n      do return done(nil) end\n      return listen("),
 ("clipboard given back after 0.6 s regardless","paste.lua","local NO_BOX, SLOW = 1.5, 3","local NO_BOX, SLOW = 0.6, 0.6"),
 ("clipboard given back even if you copied","paste.lua","  if hs.pasteboard.changeCount() ~= ours then return end","  if false then return end"),
 ("several files not kept","paste.lua","  if #items > 1 then ","  if false then "),
 ("faults not caught","init.lua","  local ok, err = pcall(function()\n    hud.set(show)","  local ok, err = true, (function()\n    hud.set(show)"),
 ("made-up phrases typed","scribe.lua","      if not yes then return done(\"\") end\n","      "),
 ("a mic that goes silent isn't noticed","init.lua","  mic.watch()\n",""),
 ("clicks count as talking","init.lua","local LASTING    = 3 ","local LASTING    = 1 "),
 ("a stray tap while typing isn't noticed","init.lua","at - live.at < STRAY","false"),
 ("any key after a tap cancels it","init.lua"," and isTyping(e) then"," then"),
 ("never says Still working","hud.lua","t > 4 then","false then"),
 ("no words without the speech check","scribe.lua","finish(not (madeUp(text) and rec.peak < FAINT_DB), \"couldn't tell\")","finish(false, \"couldn't tell\")"),
 ("word list echo typed","scribe.lua","      if not echo then return done(text) end\n","      do return done(text) end\n"),
 ("stuck mic helper not replaced","mic.lua","local START_WAIT, OPEN_WAIT, SAVE_WAIT = 1.5, 5, 3","local START_WAIT, OPEN_WAIT, SAVE_WAIT = 1e9, 1e9, 1e9"),
 ("the mic is never asked for","init.lua","  if micAllowed(true) then return ready() end","  if micAllowed() then return ready() end"),
 ("doesn't open again once Accessibility is allowed","init.lua","    if not openAgain() then listen() end","    listen()"),
 ("opens again and again","init.lua","  if os.time() - (settings.openedAgain or 0) < 600 then return false end\n",""),
 ("the mic being allowed isn't noticed","init.lua","    if micAllowed() then ready()\n","    if false then ready()\n"),
 ("the mic switched on in Settings isn't noticed","init.lua","function(yes) micOK = yes end","function(yes) end"),
 ("fn note every time","init.lua","    settings.toldFn = true ","    settings.toldFn = nil "),
 ("fn note never goes","init.lua","if asking == \"fn\" and not fnTaken then stopAsking() end","if false then stopAsking() end"),
 ("fn checked for ever","init.lua","asking == \"fn\" and guide.showing() and","asking == \"fn\" and"),
 ("long recordings done in one go","scribe.lua","    if pieces then long(","    if false then long("),
 ("long silences left in","split.lua","local SILENCE = math.floor(2 * RATE)","local SILENCE = math.huge"),
 ("cut in the middle of a sentence","split.lua","  if cut then return cut end\n","  cut = nil\n"),
 ("quiet talking taken for silence","split.lua","local ABOVE   = 6 ","local ABOVE   = 26 "),
 ("pieces left behind","scribe.lua","      os.remove(path)\n      if not text","      if not text"),
 ("a failed piece is skipped","scribe.lua","      if not text then return done(nil) end\n      if text ~= \"\"","      text = text or \"\"\n      if text ~= \"\""),
 ("readings stop when you let go","init.lua","  local rec = find(id)\n  if rec then table.insert(rec.levels, db) end","  local rec = live and live.id == id and live\n  if rec then table.insert(rec.levels, db) end"),
 ("waits behind a stuck warm-up","scribe.lua","local PATIENCE = 12 ","local PATIENCE = 1e9 "),
 ("warm-up cut short","scribe.lua","local WARMING  = 180 ","local WARMING  = 30 "),
 ("keyboards without a V","paste.lua","hs.keycodes.map[\"v\"] or 9","hs.keycodes.map[\"v\"]"),
 ("a failed paste blocks the next","paste.lua"," then c.timer:start() else finish(false) end"," then c.timer:start() end"),
 ("clipboard history apps keep your words","paste.lua",", [\"org.nspasteboard.TransientType\"] = \"\" })"," })"),
 ("a dead mic isn't mentioned","init.lua","rec.peak < DEAD_DB and rec.seconds > 1","false"),
 ("soft voices refused","init.lua","local QUIET_DB   = -58","local QUIET_DB   = -48"),
 ("faint noise typed as words","scribe.lua"," or #words(text) <= FEW or rec.peak < FAINT_DB"," or #words(text) <= FEW"),
 ("a helper waiting for a mic taken for stuck","mic.lua","  if not (h.open or h.idle) then","  if not h.open then"),
 ("a waiting helper asked to record","mic.lua","ready and not ready.idle and ready or","ready or"),
 # in the app, where its windows ask for these
 ("app: the explanation shows up in your words","init.lua","  if text:sub(1, #WORDS_HEADER) == WORDS_HEADER then","  if false then",1),
 ("app: a forgotten correction stays","learn.lua","    if not w or w:lower() ~= wrong:lower() then keep","    if true then keep",1),
 ("app: settings aren't kept","init.lua","  choose[what](value)\n  saveSettings()\n","  choose[what](value)\n",1),
 ("app: the note about fn on top of the setup window","init.lua","    if OWN_APP or not fnTaken","    if not fnTaken",1),
 ("app: the menu offers the files","init.lua","  if OWN_APP then\n    add({ title = \"My words","  if false then\n    add({ title = \"My words",1),
 ("app: any correction is taken","learn.lua","  if letters(wrong) == \"\" or right == \"\" or wrong == right","  if letters(wrong) == \"\" or right == \"\"",1),
 ("pill uses Hammerspoon's own fade","hud.lua","  if alpha == 0 and not want then\n    canvas:hide()\n","  if not want then\n    canvas:hide(0.25)\n"),
]
def one(i):
    name,f,a,b,*app=M[i]
    d=f"{SCRATCH}/break {i}"; shutil.copytree(P+"/spoon",d+"/spoon"); shutil.copytree(P+"/tests",d+"/tests")
    q=f"{d}/spoon/ArcherDictation.spoon/{f}"; s=open(q).read()
    if s.count(a)!=1: return name,f"->  the line it undoes is {s.count(a)} times in {f}, not once. Changed on purpose? Then update its entry in breaks.py"
    open(q,"w").write(s.replace(a,b)); os.makedirs(d+"/home")
    r=subprocess.run([RUNLUA,d+"/tests/run.lua",d+"/tests",d+"/home","","until-one-fails",known.get(name,"")],capture_output=True,text=True,timeout=200,env={**os.environ,**({"AS_APP":"1"} if app else {})})
    fails=[l[6:] for l in r.stdout.splitlines() if l.startswith("FAIL")]
    return name,fails if r.stdout.strip() else "CRASH "+r.stderr[-300:]
missed=0
with ThreadPoolExecutor(6) as ex:
    for name,res in ex.map(one,range(len(M))):
        if isinstance(res,list) and res: known[name]=res[0]; continue
        missed+=1; print("MISSED  "+name+("  ->  nothing failed" if isinstance(res,list) else "  "+res))
json.dump(known,open(KNOWN,"w"),indent=1,ensure_ascii=False)
print(f"{len(M)-missed} of {len(M)} deliberate breaks noticed"); sys.exit(missed>0)
