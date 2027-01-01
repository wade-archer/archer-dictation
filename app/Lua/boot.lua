-- Starts the dictation program inside the app. What it gives back is what the app's windows can ask of it.

local FOLDER = debug.getinfo(1, "S").source:match("^@(.*/)")
hs = dofile(FOLDER .. "hs.lua")
local dictation = dofile(FOLDER .. "program/init.lua")
dictation.base, dictation.programs = mac.facts.base, mac.facts.programs
mac = nil

return {
  start = function() dictation:start() end, stop = function() dictation:stop() end,
  status = dictation.status, settings = dictation.settings, set = dictation.set,
  words = dictation.words, setWords = dictation.setWords, openHistory = dictation.openHistory,
  corrections = dictation.corrections, teach = dictation.teach, forget = dictation.forget,
}
