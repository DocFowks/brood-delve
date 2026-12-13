-- Talent allocation rules (pure). profile.talents = { [node id] = rank }.
local Xp = require("scripts.rpg.xp")

local Talents = {}

local cache = setmetatable({}, { __mode = "k" })
local function index(cfg)
  local idx = cache[cfg]
  if not idx then
    idx = {}
    for _, n in ipairs(cfg.nodes) do idx[n.id] = n end
    cache[cfg] = idx
  end
  return idx
end

function Talents.node(cfg, id) return index(cfg)[id] end

--- Points needed in the tree before buying a node of `row`.
function Talents.required(cfg, node)
  if node.row == 2 then return cfg.row2_points end
  if node.row == "keystone" then return (cfg.keystone_points_by_tree or {})[node.tree] or cfg.keystone_points end
  return 0
end

function Talents.spent(cfg, p, tree)
  local n = 0
  for id, rank in pairs(p.talents) do
    local node = index(cfg)[id]
    if node and (not tree or node.tree == tree) then n = n + rank end
  end
  return n
end

function Talents.available(cfg, rcfg, p)
  return Xp.points_for_level(rcfg, p.level) - Talents.spent(cfg, p)
end

--- Returns true or false, reason: unknown | locked | max | points | prereq | exclusive.
function Talents.can_rank(cfg, rcfg, p, id)
  local node = index(cfg)[id]
  if not node then return false, "unknown" end
  if node.locked then return false, "locked" end
  local rank = p.talents[id] or 0
  if rank >= node.ranks then return false, "max" end
  if Talents.available(cfg, rcfg, p) < 1 then return false, "points" end
  local in_tree = Talents.spent(cfg, p, node.tree)
  if in_tree < Talents.required(cfg, node) then return false, "prereq" end
  if node.row == "keystone" then
    for other, r in pairs(p.talents) do
      local o = index(cfg)[other]
      if r > 0 and o and o.tree == node.tree and o.row == "keystone" and other ~= id then return false, "exclusive" end
    end
  end
  return true
end

function Talents.rank_up(cfg, rcfg, p, id)
  local ok, why = Talents.can_rank(cfg, rcfg, p, id)
  if not ok then return false, why end
  p.talents[id] = (p.talents[id] or 0) + 1
  return true
end

function Talents.respec(p) p.talents = {} end

return Talents
