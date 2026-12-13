-- Central event dispatcher. Factorio keeps a single handler per event per mod:
-- modules register here, and bind() hands one aggregated handler per event to `script`.
-- All registrations must happen at file load time (identical in on_init and on_load paths).
local Events = {}
Events.__index = Events

function Events.new()
  return setmetatable({
    handlers = {}, filters = {}, unfiltered = {}, order = {},
    nth = {}, nth_order = {},
    init = {}, load = {}, config = {},
    bound = false,
  }, Events)
end

local function check_open(self)
  if self.bound then error("[brood-delve] events: registration after bind()", 3) end
end

local function check_handler(handler)
  if type(handler) ~= "function" then error("[brood-delve] events: handler must be a function", 3) end
end

--- Registers a handler for an event id (defines.events.*) or a custom-input/custom-event name.
function Events:on(event, handler, filters)
  check_open(self)
  if event == nil then error("[brood-delve] events: event id is nil (typo in defines.events?)", 2) end
  check_handler(handler)
  if not self.handlers[event] then
    self.handlers[event] = {}
    self.order[#self.order + 1] = event
  end
  local list = self.handlers[event]
  list[#list + 1] = handler
  if filters then
    local merged = self.filters[event] or {}
    for _, f in ipairs(filters) do merged[#merged + 1] = f end
    self.filters[event] = merged
  else
    self.unfiltered[event] = true
  end
end

function Events:on_nth_tick(n, handler)
  check_open(self)
  if type(n) ~= "number" or n < 1 or n ~= math.floor(n) then
    error("[brood-delve] events: nth tick must be a positive integer", 2)
  end
  check_handler(handler)
  if not self.nth[n] then
    self.nth[n] = {}
    self.nth_order[#self.nth_order + 1] = n
  end
  local list = self.nth[n]
  list[#list + 1] = handler
end

function Events:on_init(handler) check_open(self); check_handler(handler); self.init[#self.init + 1] = handler end
function Events:on_load(handler) check_open(self); check_handler(handler); self.load[#self.load + 1] = handler end
function Events:on_configuration_changed(handler)
  check_open(self); check_handler(handler); self.config[#self.config + 1] = handler
end

local function fan_out(list)
  return function(e)
    for i = 1, #list do list[i](e) end
  end
end

--- Registers everything with the Factorio `script` object. Call exactly once, at the end of control.lua.
function Events:bind(script)
  if self.bound then error("[brood-delve] events: bind() called twice", 2) end
  self.bound = true
  for _, event in ipairs(self.order) do
    local filters = (not self.unfiltered[event]) and self.filters[event] or nil
    if filters then
      script.on_event(event, fan_out(self.handlers[event]), filters)
    else
      script.on_event(event, fan_out(self.handlers[event]))
    end
  end
  for _, n in ipairs(self.nth_order) do
    script.on_nth_tick(n, fan_out(self.nth[n]))
  end
  if #self.init > 0 then script.on_init(fan_out(self.init)) end
  if #self.load > 0 then script.on_load(fan_out(self.load)) end
  if #self.config > 0 then script.on_configuration_changed(fan_out(self.config)) end
end

return Events
