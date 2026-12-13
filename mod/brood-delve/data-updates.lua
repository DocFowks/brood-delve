-- Signature weapons W1: the mod's ammo categories follow the vanilla damage / shooting speed technologies.
-- Only effects are added to existing technologies (no vanilla recipe changes); a missing technology (renamed by
-- another mod) is skipped, the selftest reports it.
local cfg = require("prototypes.config.weapons")

for _, rule in ipairs(cfg.tech_scaling) do
  for n = 1, cfg.max_tech_level do
    local tech = data.raw.technology[rule.prefix .. n]
    if tech and tech.effects then
      local wanted = rule.gun_speed and "gun-speed" or "ammo-damage"
      local modifier
      for _, e in ipairs(tech.effects) do
        if e.type == wanted and e.ammo_category == rule.like then modifier = e.modifier; break end
      end
      if modifier then
        for _, cat in ipairs(rule.cats) do
          tech.effects[#tech.effects + 1] = { type = wanted, ammo_category = cat, modifier = modifier }
        end
      end
    end
  end
end
