-- Relic generation and rules (pure, shared by tests and game). A relic is a plain table stored in
-- the item's tags: { v, seed, ilvl, base, rarity, affixes = { {id, roll, value} }, malus?, set?, name, rerolls }.
local Rng = require("scripts.core.rng")
local hash = require("scripts.core.hash")
local Format = require("scripts.rpg.format")

local Relic = {}

local index_cache = setmetatable({}, { __mode = "k" })
local function index(cfg)
  local idx = index_cache[cfg]
  if idx then return idx end
  idx = { rarity = {}, base = {}, affix = {}, malus = {}, set = {} }
  for _, r in ipairs(cfg.rarities) do idx.rarity[r.id] = r end
  for _, b in ipairs(cfg.bases) do idx.base[b.id] = b end
  for _, a in ipairs(cfg.affixes) do idx.affix[a.id] = a end
  for _, m in ipairs(cfg.maluses) do idx.malus[m.id] = m end
  for _, s in ipairs(cfg.sets) do idx.set[s.id] = s end
  index_cache[cfg] = idx
  return idx
end

function Relic.rarity(cfg, id) return index(cfg).rarity[id] end
function Relic.base(cfg, id) return index(cfg).base[id] end
function Relic.base_of_item(cfg, item)
  for _, b in ipairs(cfg.bases) do if b.item == item then return b end end
end

function Relic.scale(cfg, ilvl) return 1 + cfg.ilvl_step * (ilvl - 1) end

local function round4(x) return math.floor(x * 10000 + 0.5) / 10000 end

local function affix_value(def, roll, scale)
  local v = (def.min + (def.max - def.min) * roll) * scale
  if def.int then return math.max(1, math.floor(v + 0.5)) end
  return round4(v)
end

local function rarity_weights(cfg, tier)
  local t = (math.max(1, math.min(10, tier)) - 1) / 9
  local list = {}
  for _, r in ipairs(cfg.rarities) do list[#list + 1] = { id = r.id, w = r.w1 + (r.w10 - r.w1) * t } end
  return list
end

local function name(cfg, rng)
  local syl = cfg.name_syllables
  local a = syl[rng:int(1, #syl)] .. syl[rng:int(1, #syl)]
  local b = syl[rng:int(1, #syl)]
  return a:sub(1, 1):upper() .. a:sub(2) .. "-" .. b:sub(1, 1):upper() .. b:sub(2)
end

--- Picks a new affix for `r` (excluding ids in `taken`, respecting the prefix/suffix limit, or of
--- `kind` when given). Returns { id, roll, value } or nil.
local function pick_affix(cfg, rng, r, taken, counts, half, kind, scale)
  local cands = {}
  for _, a in ipairs(cfg.affixes) do
    if not taken[a.id] and (kind and a.kind == kind or (not kind and counts[a.kind] < half)) then
      cands[#cands + 1] = { def = a, w = 10 + 10 * ((a.bias or {})[r.base] or 0) }
    end
  end
  if #cands == 0 then return nil end
  local def = rng:weighted(cands, "w").def
  local roll = round4(rng:float())
  return { id = def.id, roll = roll, value = affix_value(def, roll, scale) }
end

--- p = { seed, tier, base?, rarity? }. Returns the relic table.
function Relic.roll(cfg, p)
  local rng = Rng.new(hash.combine(p.seed, "relic-roll")) -- mixed: nearby seeds give unrelated relics
  local base = p.base or cfg.bases[rng:int(1, #cfg.bases)].id
  local rar = p.rarity and Relic.rarity(cfg, p.rarity) or Relic.rarity(cfg, rng:weighted(rarity_weights(cfg, p.tier), "w").id)
  local ilvl = math.max(1, p.tier)
  local r = { v = cfg.schema, seed = p.seed, ilvl = ilvl, base = base, rarity = rar.id, affixes = {}, rerolls = 0 }
  local scale = Relic.scale(cfg, ilvl) * (rar.mult or 1)
  local taken, counts, half = {}, { prefix = 0, suffix = 0 }, math.ceil(rar.affixes / 2)
  for _ = 1, rar.affixes do
    local a = pick_affix(cfg, rng, r, taken, counts, half, nil, scale)
    if not a then break end
    taken[a.id] = true
    counts[index(cfg).affix[a.id].kind] = counts[index(cfg).affix[a.id].kind] + 1
    r.affixes[#r.affixes + 1] = a
  end
  if rar.malus then
    local m = cfg.maluses[rng:int(1, #cfg.maluses)]
    local roll = round4(rng:float())
    r.malus = { id = m.id, roll = roll, value = round4((m.min + (m.max - m.min) * roll) * Relic.scale(cfg, ilvl)) }
  end
  if rar.set_chance and rng:float() < rar.set_chance then r.set = cfg.sets[rng:int(1, #cfg.sets)].id end
  r.name = name(cfg, rng)
  return r
end

--- A drop roll: the relic, or nil when the chance (capped to 1) fails. p = { seed, tier, chance }.
function Relic.drop(cfg, p)
  local rng = Rng.new(hash.combine(p.seed, "relic-drop"))
  if rng:float() >= math.min(1, p.chance) then return nil end
  return Relic.roll(cfg, { seed = hash.combine(p.seed, "relic"), tier = p.tier })
end

-- Effects ------------------------------------------------------------------------------------

local function implicit_value(cfg, r)
  local imp = Relic.base(cfg, r.base).implicit
  local v = imp.v * Relic.scale(cfg, r.ilvl)
  if imp.int then return math.floor(v + 0.5) end
  return round4(v)
end

--- Effects of one relic (implicit, affixes, malus), each with its value `v`.
function Relic.effects(cfg, r)
  local idx, out = index(cfg), {}
  local imp = Relic.base(cfg, r.base).implicit
  out[#out + 1] = { type = imp.type, mod = imp.mod, key = imp.key, v = implicit_value(cfg, r) }
  local list = { table.unpack(r.affixes) }
  if r.malus then list[#list + 1] = r.malus end
  for _, a in ipairs(list) do
    local def = idx.affix[a.id] or idx.malus[a.id]
    if def then
      for _, e in ipairs(def.effects) do out[#out + 1] = { type = e.type, mod = e.mod, key = e.key, v = a.value } end
    end
  end
  return out
end

--- Sets worn: { {id, pieces} } sorted by id (only sets with 2 pieces or more).
function Relic.active_sets(cfg, relics)
  local n = {}
  for _, r in ipairs(relics) do if r.set then n[r.set] = (n[r.set] or 0) + 1 end end
  local out = {}
  for _, s in ipairs(cfg.sets) do
    if (n[s.id] or 0) >= 2 then out[#out + 1] = { id = s.id, pieces = n[s.id] } end
  end
  return out
end

function Relic.set_effects(cfg, relics)
  local out = {}
  for _, a in ipairs(Relic.active_sets(cfg, relics)) do
    local s = index(cfg).set[a.id]
    for _, tier in ipairs({ 2, 4 }) do
      if a.pieces >= tier then
        for _, e in ipairs(s[tier]) do out[#out + 1] = { type = e.type, mod = e.mod, key = e.key, v = e.v } end
      end
    end
  end
  return out
end

-- Forge ----------------------------------------------------------------------------------------

local function copy(t)
  if type(t) ~= "table" then return t end
  local out = {}
  for k, v in pairs(t) do out[k] = copy(v) end
  return out
end

--- Replaces affix `i` with another affix of the same kind that the relic does not have.
--- Returns a new relic table (the original is untouched), or nil when no other affix fits.
function Relic.reroll(cfg, r, i, seed)
  local old = r.affixes[i]
  if not old then return nil end
  local kind = index(cfg).affix[old.id].kind
  local taken = {}
  for _, a in ipairs(r.affixes) do taken[a.id] = true end
  local rng = Rng.new(seed)
  local scale = Relic.scale(cfg, r.ilvl) * (Relic.rarity(cfg, r.rarity).mult or 1)
  local a = pick_affix(cfg, rng, r, taken, nil, nil, kind, scale)
  if not a then return nil end
  local n = copy(r)
  n.affixes[i] = a
  n.rerolls = r.rerolls + 1
  return n
end

function Relic.salvage_value(cfg, r)
  return math.floor(Relic.rarity(cfg, r.rarity).salvage * (1 + cfg.dust_value_step * (r.ilvl - 1)))
end

function Relic.reroll_cost(cfg, r)
  return math.ceil(Relic.rarity(cfg, r.rarity).reroll * (1 + cfg.reroll_step * (r.ilvl - 1))) * 2 ^ r.rerolls
end

-- Description (LocalisedString, each line its own concatenation: <= 20 parameters per level) ----

local function color(c) return string.format("[color=%.2f,%.2f,%.2f]", c[1], c[2], c[3]) end

local function effect_line(key, def, value)
  local e = def.effects[1]
  return { key, Format.effect(e, value) }
end

--- "(2) +10 % ..." line of a set tier: one parameter per valued effect of the tier.
function Relic.set_line(cfg, id, tier)
  local line = { "bd-set.bonus" .. tier .. "-" .. id }
  for _, e in ipairs(index(cfg).set[id][tier]) do
    if e.type ~= "flag" then line[#line + 1] = Format.effect(e, e.v) end
  end
  return line
end

function Relic.describe(cfg, r)
  local idx = index(cfg)
  local rar = Relic.rarity(cfg, r.rarity)
  local imp = Relic.base(cfg, r.base).implicit
  local head = { "", color(rar.color), { "bd-rarity." .. r.rarity }, "[/color] · ", { "bd-relic-base." .. r.base },
                 " · ", { "bd-relic.ilvl", tostring(r.ilvl) } }
  local implicit = { "bd-relic-implicit." .. r.base, Format.effect(imp, implicit_value(cfg, r)) }
  local affixes = { "" }
  for i, a in ipairs(r.affixes) do
    if i > 1 then affixes[#affixes + 1] = "\n" end
    affixes[#affixes + 1] = effect_line("bd-affix." .. a.id, idx.affix[a.id], a.value)
  end
  local out = { "", head, "\n", implicit, "\n", affixes }
  if r.malus then
    out[#out + 1] = "\n"
    out[#out + 1] = { "", "[color=1,0.3,0.3]", effect_line("bd-affix." .. r.malus.id, idx.malus[r.malus.id], r.malus.value), "[/color]" }
  end
  if r.set then
    out[#out + 1] = "\n"
    out[#out + 1] = { "", "[color=0.45,0.9,0.45]", { "bd-set.name-" .. r.set }, "[/color]\n",
                      Relic.set_line(cfg, r.set, 2), "\n", Relic.set_line(cfg, r.set, 4) }
  end
  out[#out + 1] = "\n"
  out[#out + 1] = { "bd-relic.salvage", tostring(Relic.salvage_value(cfg, r)) }
  return out
end

return Relic
