-- Signature weapons W1: guns, ammo, projectiles, beam, recipes, technologies. Mechanics run in
-- scripts/combat/weapons.lua through `script` trigger effects. Spec: docs/specs/2026-12-13-W1-weapons-spec.md.
-- Assets not yet delivered (config `delivered`) fall back to tinted vanilla icons and vanilla sounds.
local cfg = require("prototypes.config.weapons")
local G = "__brood-delve__/graphics/"
local S = "__brood-delve__/sound/sfx/"
local D = cfg.delivered

local protos = {
  { type = "item-subgroup", name = cfg.subgroup, group = "combat", order = "z[brood-delve]-b" },
}
-- ammo categories show the icon of the vanilla category they look like (bonus GUI)
local CAT_ICON = { chimera = "bullet", arc = "electric", shard = "bullet", glaive = "rocket" }
for key, cat in pairs(cfg.categories) do
  local like = data.raw["ammo-category"][CAT_ICON[key]]
  protos[#protos + 1] = { type = "ammo-category", name = cat, subgroup = "ammo-category",
                          icons = { { icon = like.icon, icon_size = like.icon_size or 64, tint = cfg.fallback_icons[cfg[key].gun].tint } } }
end

local function icon_fields(t, name)
  if D.icons[name] then
    t.icon, t.icon_size, t.icons = G .. "icons/" .. name:gsub("^bd%-", "") .. ".png", 64, nil
    return
  end
  local f = cfg.fallback_icons[name]
  local src = (f.gun and data.raw.gun[f.gun]) or (f.ammo and data.raw.ammo[f.ammo]) or (f.capsule and data.raw.capsule[f.capsule])
    or data.raw.item[f.item]
  if not src then error("[brood-delve] weapons: no fallback icon source for " .. name) end
  t.icon = nil
  t.icons = { { icon = src.icon, icon_size = src.icon_size or 64, tint = f.tint } }
end

local function gun_sound(key)
  local s = cfg.gun_sounds[key]
  return { filename = D.sounds[s.id] and (S .. "weapon-" .. s.id .. ".ogg") or s.fallback, volume = 0.6 }
end

local function gun(w, key, base, order, extra)
  local g = table.deepcopy(data.raw.gun[base])
  g.name, g.localised_name, g.localised_description = w.gun, nil, nil
  g.subgroup, g.order = cfg.subgroup, "a[gun]-" .. order
  icon_fields(g, w.gun)
  local ap = g.attack_parameters
  ap.ammo_category, ap.ammo_categories = cfg.categories[key], nil
  ap.cooldown, ap.range = w.cooldown, w.range
  ap.sound = gun_sound(key)
  for k, v in pairs(extra or {}) do ap[k] = v end
  protos[#protos + 1] = g
end

local function ammo(w, key, order, ammo_type, base)
  local a = table.deepcopy(data.raw.ammo[base or "firearm-magazine"])
  a.name, a.localised_name, a.localised_description = w.ammo, nil, nil
  a.subgroup, a.order = cfg.subgroup, "b[ammo]-" .. order
  a.ammo_category = cfg.categories[key]
  a.magazine_size = w.magazine
  a.ammo_type = ammo_type
  icon_fields(a, w.ammo)
  protos[#protos + 1] = a
end

local function script_effect(id) return { type = "script", effect_id = id } end

local function bullet(effects)
  return {
    target_type = "entity",
    action = { type = "direct", action_delivery = { type = "instant",
      source_effects = { { type = "create-explosion", entity_name = "explosion-gunshot" } },
      target_effects = effects } },
  }
end

local hit_spark = { type = "create-entity", entity_name = "explosion-hit", offsets = { { 0, 1 } },
                    offset_deviation = { { -0.5, -0.5 }, { 0.5, 0.5 } } }

-- A. Chimera rifle ---------------------------------------------------------------------------------
local C = cfg.chimera
gun(C, "chimera", "submachine-gun", "a[chimera]")
ammo(C, "chimera", "a[chimera]", bullet({ hit_spark, script_effect(C.effect) }), "piercing-rounds-magazine")

-- B. Arc caster ------------------------------------------------------------------------------------
local A = cfg.arc
gun(A, "arc", "submachine-gun", "b[arc]")
protos[#protos].attack_parameters.shell_particle = nil
ammo(A, "arc", "b[arc]", bullet({ script_effect(A.effect) }))
do
  local beam = table.deepcopy(data.raw.beam["electric-beam-no-sound"])
  beam.name = A.beam
  beam.action = nil
  beam.hidden = true
  beam.damage_interval = 1000
  local function tint(t)
    if type(t) ~= "table" then return end
    if t.filename then t.tint = A.beam_tint end
    for _, v in pairs(t) do if type(v) == "table" then tint(v) end end
  end
  tint(beam.graphics_set)
  protos[#protos + 1] = beam
end

-- D. Shard gun -------------------------------------------------------------------------------------
local H = cfg.shard
gun(H, "shard", "submachine-gun", "c[shard]")
ammo(H, "shard", "c[shard]", bullet({ hit_spark, { type = "damage", damage = { amount = H.bullet, type = "physical" } },
  script_effect(H.effect) }))
if D.shard_stack then
  protos[#protos + 1] = { type = "sprite", name = "bd-shard-stack", filename = G .. "gui/shard-stack.png", size = 64,
                          flags = { "gui-icon" } }
end

-- G. Chitin glaive ---------------------------------------------------------------------------------
local W = cfg.glaive
gun(W, "glaive", "rocket-launcher", "d[glaive]")
ammo(W, "glaive", "d[glaive]", {
  target_type = "direction",
  clamp_position = true,
  action = { type = "direct", action_delivery = { type = "projectile", projectile = W.out_projectile,
    starting_speed = W.out_speed, max_range = W.range, source_effects = { script_effect(W.throw_effect) } } },
}, "rocket")
do
  local grenade = data.raw.projectile.grenade
  local function animation()
    if D.glaive_sprite then
      return util.sprite_load(G .. "entity/glaive/glaive", { scale = 0.5, frame_count = 16, animation_speed = 0.5 })
    end
    local a = table.deepcopy(grenade.animation)
    a.tint = W.tint
    return a
  end
  -- visual only: no collision (a projectile stops at the first entity it does not kill); hits are scripted
  local function projectile(name, final_effect)
    return {
      type = "projectile", name = name, hidden = true, flags = { "not-on-map" },
      acceleration = 0, direction_only = true, hit_collision_mask = { layers = {} },
      final_action = { type = "direct", action_delivery = { type = "instant", target_effects = { script_effect(final_effect) } } },
      animation = animation(),
      shadow = table.deepcopy(grenade.shadow),
    }
  end
  protos[#protos + 1] = projectile(W.out_projectile, W.turn_effect)
  protos[#protos + 1] = projectile(W.back_projectile, W.catch_effect)
end

-- Event sounds (played by script) -------------------------------------------------------------------
for _, s in pairs(cfg.event_sounds) do
  if D.sounds[s.id] then
    protos[#protos + 1] = { type = "sound", name = "bd-sfx-weapon-" .. s.id, category = "game-effect",
                            filename = S .. "weapon-" .. s.id .. ".ogg", volume = 1 }
  end
end

-- Recipes ------------------------------------------------------------------------------------------
local portable = {}
for _, r in ipairs(cfg.recipes) do
  local ingredients = {}
  for _, i in ipairs(r.ingredients) do ingredients[#ingredients + 1] = { type = "item", name = i[1], amount = i[2] } end
  protos[#protos + 1] = { type = "recipe", name = r.name, enabled = false, energy_required = r.time,
    ingredients = ingredients, results = { { type = "item", name = r.name, amount = r.count or 1 } } }
  if r.portable then
    local name = "bd-portable-" .. r.name
    portable[r.name] = name
    protos[#protos + 1] = { type = "recipe", name = name, enabled = false, energy_required = r.time,
      categories = { "bd-portable" }, hide_from_player_crafting = true,
      ingredients = table.deepcopy(ingredients), results = { { type = "item", name = r.name, amount = r.count or 1 } } }
  end
end

-- Technologies -------------------------------------------------------------------------------------
local P = { a = "automation-science-pack", l = "logistic-science-pack", m = "military-science-pack",
            c = "chemical-science-pack", p = "production-science-pack" }
for _, t in ipairs(cfg.techs) do
  local effects = {}
  for _, r in ipairs(t.recipes) do
    effects[#effects + 1] = { type = "unlock-recipe", recipe = r }
    if portable[r] then effects[#effects + 1] = { type = "unlock-recipe", recipe = portable[r] } end
  end
  local ingredients = {}
  for _, k in ipairs(t.packs) do ingredients[#ingredients + 1] = { P[k], 1 } end
  local tech = { type = "technology", name = t.name, prerequisites = t.prerequisites, effects = effects,
                 unit = { count = t.count, time = 30, ingredients = ingredients } }
  if D.tech[t.name] then
    tech.icon, tech.icon_size = G .. "technology/" .. t.icon .. ".png", 256
  else
    local v = data.raw.technology[t.fallback_icon]
    tech.icons = v.icons and table.deepcopy(v.icons) or { { icon = v.icon, icon_size = v.icon_size or 256 } }
  end
  protos[#protos + 1] = tech
end

data:extend(protos)
