local T = require("lib.t")
local Events = require("scripts.core.events")

local function fake_script()
  local s = { events = {}, filters = {}, nth = {}, init = nil, load = nil, config = nil, calls = 0 }
  function s.on_event(id, handler, filters)
    s.calls = s.calls + 1
    s.events[id] = handler
    s.filters[id] = filters
  end
  function s.on_nth_tick(n, handler) s.nth[n] = handler end
  function s.on_init(f) s.init = f end
  function s.on_load(f) s.load = f end
  function s.on_configuration_changed(f) s.config = f end
  return s
end

T.suite("events")

T.it("calls every handler of an event in registration order", function()
  local ev, s, log = Events.new(), fake_script(), {}
  ev:on(1, function(e) log[#log + 1] = "a" .. e.n end)
  ev:on(1, function(e) log[#log + 1] = "b" .. e.n end)
  ev:bind(s)
  s.events[1]({ n = 1 })
  T.same(log, { "a1", "b1" })
  T.eq(s.calls, 1)
end)

T.it("accepts custom-input names as events", function()
  local ev, s, hit = Events.new(), fake_script(), false
  ev:on("bd-interact", function() hit = true end)
  ev:bind(s)
  s.events["bd-interact"]({})
  T.truthy(hit)
end)

T.it("merges filters, and drops them if one handler wants everything", function()
  local ev, s = Events.new(), fake_script()
  ev:on(5, function() end, { { filter = "type", type = "unit" } })
  ev:on(5, function() end, { { filter = "type", type = "turret" } })
  ev:on(6, function() end, { { filter = "type", type = "unit" } })
  ev:on(6, function() end)
  ev:bind(s)
  T.eq(#s.filters[5], 2)
  T.eq(s.filters[5][2].type, "turret")
  T.eq(s.filters[6], nil)
end)

T.it("dispatches nth_tick and lifecycle handlers", function()
  local ev, s, log = Events.new(), fake_script(), {}
  ev:on_nth_tick(60, function() log[#log + 1] = "t1" end)
  ev:on_nth_tick(60, function() log[#log + 1] = "t2" end)
  ev:on_init(function() log[#log + 1] = "init" end)
  ev:on_load(function() log[#log + 1] = "load" end)
  ev:on_configuration_changed(function(d) log[#log + 1] = "cfg" .. d.x end)
  ev:bind(s)
  s.nth[60]({ tick = 60 }); s.init(); s.load(); s.config({ x = 1 })
  T.same(log, { "t1", "t2", "init", "load", "cfg1" })
end)

T.it("forbids registration after bind and double bind", function()
  local ev, s = Events.new(), fake_script()
  ev:bind(s)
  T.raises(function() ev:on(1, function() end) end, "bind")
  T.raises(function() ev:bind(s) end, "bind")
end)

T.it("rejects invalid arguments explicitly", function()
  local ev = Events.new()
  T.raises(function() ev:on(nil, function() end) end, "event")
  T.raises(function() ev:on(1, "nope") end, "handler")
  T.raises(function() ev:on_nth_tick(0, function() end) end, "tick")
end)
