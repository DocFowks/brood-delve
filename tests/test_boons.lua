local T = require("lib.t")
local cfg = require("prototypes.config.boons")
local B = require("scripts.dungeon.gen.boons")
local Stats = require("scripts.rpg.stats")
local tcfg = require("prototypes.config.talents")

T.suite("boons")

T.it("25 boons, unique ids, known rarities and trees, talent-format effects", function()
  T.eq(#cfg.boons, 25)
  local ids, trees = {}, {}
  for _, t in ipairs(tcfg.trees) do trees[t] = true end
  for _, b in ipairs(cfg.boons) do
    T.truthy(not ids[b.id], "duplicate " .. b.id); ids[b.id] = true
    T.truthy(cfg.rarity[b.rarity], b.id .. " rarity")
    T.truthy(trees[b.tree], b.id .. " tree")
    T.truthy(#b.effects > 0, b.id .. " effects")
    for _, e in ipairs(b.effects) do
      T.truthy(e.type == "mod" or e.type == "dmg" or e.type == "val" or e.type == "flag", b.id)
    end
  end
end)

T.it("offer: n distinct boons, deterministic, depends on room and player", function()
  local a = B.offer(cfg, { seed = 99, room = 4, player = 1, n = 3 })
  T.eq(#a, 3)
  T.truthy(a[1] ~= a[2] and a[2] ~= a[3] and a[1] ~= a[3])
  T.deep(a, B.offer(cfg, { seed = 99, room = 4, player = 1, n = 3 }))
  local differs = 0
  for pl = 2, 20 do
    if table.concat(B.offer(cfg, { seed = 99, room = 4, player = pl, n = 3 }), ",") ~= table.concat(a, ",") then differs = differs + 1 end
  end
  T.truthy(differs >= 15)
  T.eq(#B.offer(cfg, { seed = 1, room = 1, player = 1, n = B.count(cfg, true) }), 4)
end)

T.it("rarity and synergy weights show in the draws", function()
  local n, epic, vg = 0, 0, 0
  for seed = 1, 400 do
    for _, id in ipairs(B.offer(cfg, { seed = seed, room = 1, player = 1, n = 3, trees = { vanguard = 5 } })) do
      n = n + 1
      local b = B.get(cfg, id)
      if b.rarity == "epic" then epic = epic + 1 end
      if b.tree == "vanguard" then vg = vg + 1 end
    end
  end
  T.truthy(epic / n < 0.2, "epic share " .. epic / n)
  local plain = 0
  for seed = 1, 400 do
    for _, id in ipairs(B.offer(cfg, { seed = seed, room = 1, player = 1, n = 3 })) do
      if B.get(cfg, id).tree == "vanguard" then plain = plain + 1 end
    end
  end
  T.truthy(vg > plain * 1.15, ("synergy %d vs %d"):format(vg, plain))
end)

T.it("effects go through Stats.total like relic effects", function()
  local st = Stats.total(tcfg, {}, {}, B.effects(cfg, { "keen_edge", "titan", "acid_rounds" }))
  T.truthy(math.abs(st.dmg.all - 0.20) < 1e-9)
  T.eq(st.mods.character_health_bonus, 300)
  T.truthy(st.flags.turret_acid)
end)
