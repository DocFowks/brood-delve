local T = require("lib.t")
local Storage = require("scripts.core.storage")

T.suite("storage")

T.it("init on an empty table creates the full current schema", function()
  local st = {}
  Storage.init(st)
  T.eq(st.version, Storage.current_version())
  for _, key in ipairs({ "players", "lairs", "instances", "jobs", "hive", "next_id" }) do
    T.truthy(st[key] ~= nil, "missing " .. key)
  end
end)

T.it("migrate on a fresh table equals init", function()
  local a, b = {}, {}
  Storage.init(a)
  Storage.migrate(b)
  T.eq(b.version, a.version)
  T.eq(type(b.players), "table")
end)

T.it("migrate is idempotent and keeps existing data", function()
  local st = {}
  Storage.migrate(st)
  st.players[1] = { xp = 42 }
  local applied = Storage.migrate(st)
  T.eq(applied, 0)
  T.eq(st.players[1].xp, 42)
end)

T.it("migrate only runs pending migrations", function()
  local log = {}
  local migrations = {
    function(st) log[#log + 1] = 1; st.a = true end,
    function(st) log[#log + 1] = 2; st.b = true end,
  }
  local st = { version = 1 }
  local applied = Storage.migrate(st, migrations)
  T.eq(applied, 1)
  T.same(log, { 2 })
  T.eq(st.version, 2)
end)

T.it("v2 -> v3 keeps lairs and adds dungeon instance state", function()
  local st = {}
  Storage.migrate(st, { require("scripts.core.migrations")[1], require("scripts.core.migrations")[2] })
  T.eq(st.version, 2)
  st.lairs[1] = { id = 1, tier = 3, theme = "acid_wastes", state = "awake" }
  st.next_id.lair = 2
  local M = require("scripts.core.migrations")
  local applied = Storage.migrate(st, { M[1], M[2], M[3] })
  T.eq(applied, 1)
  T.eq(st.version, 3)
  T.eq(st.lairs[1].tier, 3)
  T.eq(st.lairs[1].run_count, 0)
  T.same(st.instances, {})
  T.same(st.instance_by_surface, {})
  T.same(st.instance_stats, { created = 0, deleted = 0 })
  T.eq(st.next_id.instance, 1)
  T.eq(st.next_id.lair, 2)
end)

T.it("v3 -> v4 adds pending teleports and keeps instances", function()
  local M = require("scripts.core.migrations")
  local st = {}
  Storage.migrate(st, { M[1], M[2], M[3] })
  st.instances[4] = { id = 4, state = "ready" }
  local applied = Storage.migrate(st, { M[1], M[2], M[3], M[4] })
  T.eq(applied, 1)
  T.eq(st.version, 4)
  T.same(st.transfers, {})
  T.eq(st.instances[4].state, "ready")
end)

T.it("v4 -> v5 adds echo caches and population tracking", function()
  local M = require("scripts.core.migrations")
  local st = {}
  Storage.migrate(st, { M[1], M[2], M[3], M[4] })
  st.instances[2] = { id = 2, state = "ready" }
  T.eq(Storage.migrate(st, { M[1], M[2], M[3], M[4], M[5] }), 1)
  T.eq(st.version, 5)
  T.same(st.echo_caches, {})
  T.same(st.pop_regs, {})
  T.same(st.elites, {})
  T.eq(st.instances[2].state, "ready")
end)

T.it("v5 -> v6 adds rpg profiles to existing players and companions", function()
  local M = require("scripts.core.migrations")
  local st = {}
  Storage.migrate(st, { M[1], M[2], M[3], M[4], M[5] })
  st.players[3] = { return_point = { x = 1, y = 2, surface_index = 1 } }
  T.eq(Storage.migrate(st, { M[1], M[2], M[3], M[4], M[5], M[6] }), 1)
  T.eq(st.version, 6)
  T.eq(st.players[3].level, 1)
  T.eq(st.players[3].xp, 0)
  T.same(st.players[3].talents, {})
  T.eq(st.players[3].return_point.x, 1)
  T.same(st.thralls, {})
end)

T.it("v6 -> v7 adds the relic fields", function()
  local M = require("scripts.core.migrations")
  local st = {}
  Storage.migrate(st, { M[1], M[2], M[3], M[4], M[5], M[6] })
  st.players[2] = { level = 4 }
  T.eq(Storage.migrate(st, { M[1], M[2], M[3], M[4], M[5], M[6], M[7] }), 1)
  T.eq(st.version, 7)
  T.eq(st.players[2].level, 4)
  T.same(st.relic_drops, {})
end)

T.it("v7 -> v8 adds the M6a fields", function()
  local M = require("scripts.core.migrations")
  local st = {}
  Storage.migrate(st, { M[1], M[2], M[3], M[4], M[5], M[6], M[7] })
  T.eq(Storage.migrate(st, { M[1], M[2], M[3], M[4], M[5], M[6], M[7], M[8] }), 1)
  T.eq(st.version, 8)
  T.same(st.dev, {}); T.same(st.echoed, {}); T.same(st.trapsense, {}); T.same(st.wrecks, {})
end)

T.it("v8 -> v9 adds the M6b fields", function()
  local M = require("scripts.core.migrations")
  local st = {}
  Storage.migrate(st, { M[1], M[2], M[3], M[4], M[5], M[6], M[7], M[8] })
  T.eq(Storage.migrate(st, { M[1], M[2], M[3], M[4], M[5], M[6], M[7], M[8], M[9] }), 1)
  T.eq(st.version, 9)
  T.same(st.boss_units, {}); T.same(st.boss_kills, {})
end)

T.it("v9 -> v10 gives every player an empty boon list", function()
  local M = require("scripts.core.migrations")
  local st = {}
  Storage.migrate(st, { M[1], M[2], M[3], M[4], M[5], M[6], M[7], M[8], M[9] })
  st.players[3] = { level = 2 }
  T.eq(Storage.migrate(st, { M[1], M[2], M[3], M[4], M[5], M[6], M[7], M[8], M[9], M[10] }), 1)
  T.eq(st.version, 10)
  T.same(st.players[3].boons, {})
end)

T.it("refuses downgrades and non-contiguous migration lists", function()
  T.raises(function() Storage.migrate({ version = 999 }) end, "downgrade")
  T.raises(function() Storage.migrate({}, { [1] = function() end, [3] = function() end }) end, "contiguous")
end)

T.it("v11 -> v12 adds the Hall, Incursions and the hive tally", function()
  local M = require("scripts.core.migrations")
  local st = {}
  local list = {}
  for i = 1, 11 do list[i] = M[i] end
  Storage.migrate(st, list)
  st.hive = nil
  list[12] = M[12]
  T.eq(Storage.migrate(st, list), 1)
  T.eq(st.version, 12)
  T.same(st.hall, {}); T.same(st.incursions, {}); T.same(st.hive.adaptation, {})
end)
