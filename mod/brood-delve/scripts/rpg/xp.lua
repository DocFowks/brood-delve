-- Experience and levels (pure). profile = { level, xp, ... } (xp = progress inside the current level).
local Xp = {}

function Xp.new_profile() return { level = 1, xp = 0, talents = {} } end

function Xp.to_next(cfg, level) return math.floor(cfg.xp.x0 * level ^ cfg.xp.exp) end

--- Xp for killing an entity with `max_health` (before the global multiplier).
function Xp.kill(cfg, max_health, elite)
  return cfg.xp.k_kill * max_health ^ cfg.xp.kill_exp * (elite and cfg.xp.elite_mult or 1)
end

--- Talent points earned once `level` is reached.
function Xp.points_for_level(cfg, level)
  return (level - 1) + math.floor(level / cfg.xp.bonus_point_every)
end

--- Adds xp, crossing as many levels as it pays for. Returns the number of levels gained.
function Xp.add(cfg, p, amount, cap)
  if p.level >= cap then p.xp = 0; return 0 end
  p.xp = p.xp + amount
  local gained = 0
  while p.level < cap and p.xp >= Xp.to_next(cfg, p.level) do
    p.xp = p.xp - Xp.to_next(cfg, p.level)
    p.level = p.level + 1
    gained = gained + 1
  end
  if p.level >= cap then p.xp = 0 end
  return gained
end

return Xp
