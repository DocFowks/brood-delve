-- Console command registry. Help texts are localised: {"bd.command-help-<name>"}.
-- Handlers receive ctx = { event, parameter, player (nil for server console), reply(msg) }.
local Commands = {}
Commands.__index = Commands

function Commands.new()
  return setmetatable({ defs = {}, order = {}, bound = false }, Commands)
end

function Commands:register(name, handler, opts)
  if self.bound then error("[brood-delve] commands: registration after bind()", 2) end
  if self.defs[name] then error("[brood-delve] commands: duplicate command '" .. name .. "'", 2) end
  if type(handler) ~= "function" then error("[brood-delve] commands: handler must be a function", 2) end
  self.defs[name] = { handler = handler, admin = opts and opts.admin or false }
  self.order[#self.order + 1] = name
end

--- @param api LuaCommandProcessor (the `commands` global)
--- @param get_game function returning `game` (not available while control.lua loads)
function Commands:bind(api, get_game)
  self.bound = true
  for _, name in ipairs(self.order) do
    local def = self.defs[name]
    api.add_command(name, { "bd.command-help-" .. name }, function(event)
      local game = get_game()
      local player = event.player_index and game.get_player(event.player_index) or nil
      local function reply(msg)
        if player then
          player.print(msg)
        else
          if rcon then rcon.print(msg) end -- only reaches a client when the command came through RCON
          (log or print)(type(msg) == "table" and serpent and serpent.line(msg) or tostring(msg))
        end
      end
      if def.admin and player and not player.admin then
        reply({ "bd.command-denied" })
        return
      end
      def.handler({ event = event, parameter = event.parameter, player = player, reply = reply })
    end)
  end
end

return Commands
