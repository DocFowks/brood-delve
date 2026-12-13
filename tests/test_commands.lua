local T = require("lib.t")
local Commands = require("scripts.core.commands")

local function fakes(players)
  local api = { added = {} }
  function api.add_command(name, help, fn) api.added[name] = { help = help, fn = fn } end
  local game = { players = players, printed = {} }
  function game.get_player(i) return players[i] end
  return api, game
end

local function player(admin)
  local p = { admin = admin, out = {} }
  function p.print(msg) p.out[#p.out + 1] = msg end
  return p
end

T.suite("commands")

T.it("registers commands with localised help and runs them", function()
  local api, game = fakes({ [1] = player(false) })
  local reg, got = Commands.new(), nil
  reg:register("bd-version", function(ctx) got = ctx.parameter; ctx.reply("v") end)
  reg:bind(api, function() return game end)
  T.eq(api.added["bd-version"].help[1], "bd.command-help-bd-version")
  api.added["bd-version"].fn({ name = "bd-version", player_index = 1, parameter = "x" })
  T.eq(got, "x")
  T.eq(game.players[1].out[1], "v")
end)

T.it("denies admin commands to non-admins, allows admins and the server", function()
  local api, game = fakes({ [1] = player(false), [2] = player(true) })
  local reg, runs = Commands.new(), 0
  reg:register("bd-state", function() runs = runs + 1 end, { admin = true })
  reg:bind(api, function() return game end)
  local fn = api.added["bd-state"].fn
  fn({ player_index = 1 })
  T.eq(runs, 0)
  T.eq(game.players[1].out[1][1], "bd.command-denied")
  fn({ player_index = 2 })
  fn({ player_index = nil })
  T.eq(runs, 2)
end)

T.it("rejects duplicate names and late registration", function()
  local api, game = fakes({})
  local reg = Commands.new()
  reg:register("bd-a", function() end)
  T.raises(function() reg:register("bd-a", function() end) end, "duplicate")
  reg:bind(api, function() return game end)
  T.raises(function() reg:register("bd-b", function() end) end, "bind")
end)
