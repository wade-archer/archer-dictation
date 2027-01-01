-- For tests that take real time: test("name", function() … wait(0.5) … return "what went wrong" or nothing end)
local K, list = { bad = 0, good = 0 }, {}
function K.test(name, fn) list[#list + 1] = { name = name, fn = fn } end
function K.go(timer, done)
  local function resumeAfter(co, s) local t; t = timer(s, function() K.step(co) end, false, true); t:start() end
  function wait(s) coroutine.yield(s) end
  function waitFor(fn, most) local n = 0; while not fn() do if n > (most or 5) then return false end; wait(0.02); n = n + 0.02 end return true end
  local i = 0
  local function nextTest()
    i = i + 1
    local t = list[i]
    if not t then print(string.format("\n%d right, %d wrong", K.good, K.bad)); return done() end
    local co = coroutine.create(function()
      local ok, problem = xpcall(t.fn, debug.traceback)
      if not ok then problem = "TEST ERROR " .. tostring(problem) end
      if problem then K.bad = K.bad + 1; print("FAIL  " .. t.name .. "\n        " .. problem) else K.good = K.good + 1; print("ok    " .. t.name) end
    end)
    K.step = function(c)
      local ok, s = coroutine.resume(c)
      if not ok then print("FAIL  " .. t.name .. "\n        " .. tostring(s)); K.bad = K.bad + 1; return nextTest() end
      if coroutine.status(c) == "dead" then nextTest() else resumeAfter(c, s) end
    end
    K.step(co)
  end
  nextTest()
end
return K
