-- Scripted damage bonuses (per player: the engine's damage modifiers are per force). Exact: the extra
-- damage is removed from the target's health directly (resistances were already applied to the hit
-- it is a share of); a killing extra goes through die() so the kill is credited.
local D = require("scripts.rpg.damage_rules")
local relic_cfg = require("prototypes.config.relics")
local lair_cfg = require("prototypes.config.lair_affixes")
local boons_cfg = require("prototypes.config.boons")
local Profile = require("scripts.rpg.profile")
local Apply = require("scripts.rpg.apply")
local Progress = require("scripts.rpg.progress")
local Powers = require("scripts.rpg.powers")
local Where = require("scripts.rpg.where")

local Damage = { stats = { calls = 0, extra = 0 } }

local function handle(e)
  if Damage.off then return end -- benchmark baseline (/bd-dev-rpg bench)
  local cause = e.cause
  if not (cause and cause.valid) then
    if e.entity.valid and e.entity.type == "character" then cause = nil else return end
  end
  local entity = e.entity
  if not entity.valid then return end
  if entity.type == "character" then
    -- Glass Cannon / relics: the character takes more (or less) damage
    local owner = entity.player
    local o = owner and Profile.peek(owner.index)
    local val = o and Apply.stats(o).val
    local factor = val and ((val.damage_taken or 0) - math.min(val.damage_reduction or 0, relic_cfg.damage_reduction_cap)) or 0
    -- lair affix fragile: the dungeon makes every character take more damage
    local inst = Where.dungeon(entity.surface_index)
    if inst and inst.affix_set and inst.affix_set.fragile then factor = factor + lair_cfg.affixes.fragile.damage_taken end
    if factor ~= 0 and e.final_health > 0 then
      local extra = e.final_damage_amount * factor
      if extra < 0 then entity.health = math.min(entity.max_health, entity.health - extra)
      elseif extra < entity.health then entity.health = entity.health - extra
      else entity.die(e.force, cause) end
    end
    return
  end
  local player, kind = Progress.owner(cause)
  if not player then
    -- Apex Predator: companions take half damage
    local th = entity.type == "unit" and storage.thralls[entity.unit_number]
    if th and e.final_health > 0 then
      local o = Profile.peek(th.owner)
      if o and Apply.stats(o).flags.apex then
        entity.health = math.min(entity.max_health, entity.health + e.final_damage_amount * 0.5)
      end
    end
    return
  end
  if kind == "character" then Powers.break_mask(player) end
  if e.final_health <= 0 or not Where.hostile(player.force, entity.force) then return end
  local p = Profile.peek(player.index)
  if not p then return end
  local st = Apply.stats(p)
  -- shrine boon acid_rounds: the player's turrets add acid damage in dungeons (resistances apply)
  if kind == "turret" and st.flags.turret_acid and Where.dungeon(entity.surface_index) then
    entity.damage(e.final_damage_amount * boons_cfg.turret_acid.share, cause.force, boons_cfg.turret_acid.damage)
    if not entity.valid or entity.health <= 0 then return end
  end
  local b = (kind == "character" and Damage.codex_bonus) and Damage.codex_bonus(player, entity) or 0
  b = b + D.bonus(st.dmg, {
    source = kind, elite = entity.unit_number ~= nil and storage.elites[entity.unit_number] ~= nil,
    explosion = e.damage_type.name == "explosion",
    in_dungeon = kind == "turret" and Where.dungeon(entity.surface_index) ~= nil,
  })
  if b <= 0 then return end
  local extra = e.final_damage_amount * b
  Damage.stats.calls, Damage.stats.extra = Damage.stats.calls + 1, Damage.stats.extra + extra
  if extra < entity.health then entity.health = entity.health - extra
  else entity.die(cause.force, cause) end
end

--- Codex hook (M8, set by scripts.meta.runtime): extra damage fraction of a player against an entity.
Damage.codex_bonus = nil

Damage.on_entity_damaged = D.guarded(handle)
Damage.filters = {
  { filter = "type", type = "character" }, { filter = "type", type = "unit" }, { filter = "type", type = "turret" }, { filter = "type", type = "unit-spawner" },
}

return Damage
