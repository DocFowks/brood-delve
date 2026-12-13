local T = require("lib.t")
local cfg = require("prototypes.config.talents")
local rcfg = require("prototypes.config.rpg")
local Talents = require("scripts.rpg.talents")

T.suite("talents")

local function prof(level) return { level = level, xp = 0, talents = {} } end

T.it("every node is valid and ids are unique", function()
  local seen = {}
  for _, n in ipairs(cfg.nodes) do
    T.truthy(not seen[n.id], "duplicate " .. n.id); seen[n.id] = true
    T.truthy(n.ranks >= 1 and n.icon and n.tree, n.id)
  end
  T.eq(#cfg.nodes, 28)
end)

T.it("needs points, respects max rank", function()
  local p = prof(1)
  local ok, why = Talents.rank_up(cfg, rcfg, p, "firepower")
  T.truthy(not ok); T.eq(why, "points")
  p.level = 10
  for _ = 1, 5 do T.truthy(Talents.rank_up(cfg, rcfg, p, "firepower")) end
  ok, why = Talents.rank_up(cfg, rcfg, p, "firepower")
  T.truthy(not ok); T.eq(why, "max")
  T.eq(Talents.available(cfg, rcfg, p), 5)
end)

T.it("row 2 needs points in the tree", function()
  local p = prof(20)
  local ok, why = Talents.rank_up(cfg, rcfg, p, "bloodlust")
  T.truthy(not ok); T.eq(why, "prereq")
  Talents.rank_up(cfg, rcfg, p, "fleetfoot")
  Talents.rank_up(cfg, rcfg, p, "fleetfoot")
  Talents.rank_up(cfg, rcfg, p, "fleetfoot")
  T.truthy(not Talents.rank_up(cfg, rcfg, p, "bloodlust"), "points in another tree do not count")
  for _ = 1, 3 do Talents.rank_up(cfg, rcfg, p, "grit") end
  T.truthy(Talents.rank_up(cfg, rcfg, p, "bloodlust"))
end)

T.it("keystones: 10 points in the tree, one per tree", function()
  local p = prof(30)
  for _ = 1, 5 do Talents.rank_up(cfg, rcfg, p, "firepower") end
  for _ = 1, 4 do Talents.rank_up(cfg, rcfg, p, "grit") end
  local ok, why = Talents.rank_up(cfg, rcfg, p, "juggernaut")
  T.truthy(not ok); T.eq(why, "prereq")
  Talents.rank_up(cfg, rcfg, p, "grit")
  T.truthy(Talents.rank_up(cfg, rcfg, p, "juggernaut"))
  ok, why = Talents.rank_up(cfg, rcfg, p, "glass_cannon")
  T.truthy(not ok); T.eq(why, "exclusive")
end)

T.it("every tree can reach its keystone with the nodes open in this milestone", function()
  for _, tree in ipairs(cfg.trees) do
    local open, key = 0, nil
    for _, n in ipairs(cfg.nodes) do
      if n.tree == tree and not n.locked then
        if n.row == "keystone" then key = n else open = open + n.ranks end
      end
    end
    T.truthy(key, tree .. " has an open keystone")
    T.truthy(open >= Talents.required(cfg, key), tree .. " keystone reachable")
  end
end)

T.it("xenologist keystone needs keystone_points ranks in its tree (M7: every node open)", function()
  local p = prof(30)
  for _ = 1, 3 do T.truthy(Talents.rank_up(cfg, rcfg, p, "pheromone_mask")) end
  for _ = 1, 3 do T.truthy(Talents.rank_up(cfg, rcfg, p, "charm")) end
  for _ = 1, 3 do T.truthy(Talents.rank_up(cfg, rcfg, p, "harvest")) end
  T.eq(select(2, Talents.rank_up(cfg, rcfg, p, "apex_predator")), "prereq")
  T.truthy(Talents.rank_up(cfg, rcfg, p, "mutagenesis"))
  T.truthy(Talents.rank_up(cfg, rcfg, p, "apex_predator"))
end)

T.it("locked nodes cannot be bought", function()
  local p = prof(60)
  local saved = cfg.by_id and cfg.by_id.hive_speaker
  local node
  for _, n in ipairs(cfg.nodes) do if n.id == "hive_speaker" then node = n end end
  node.locked = "M99"
  local ok, why = Talents.rank_up(cfg, rcfg, p, "hive_speaker")
  node.locked = nil
  T.truthy(not ok); T.eq(why, "locked")
  local _ = saved
  T.eq(select(2, Talents.rank_up(cfg, rcfg, p, "nope")), "unknown")
end)

T.it("respec gives every point back", function()
  local p = prof(15)
  for _ = 1, 5 do Talents.rank_up(cfg, rcfg, p, "fleetfoot") end
  Talents.rank_up(cfg, rcfg, p, "cartographer")
  T.eq(Talents.available(cfg, rcfg, p), 15 - 6)
  Talents.respec(p)
  T.eq(Talents.available(cfg, rcfg, p), 15)
  T.eq(next(p.talents), nil)
end)
