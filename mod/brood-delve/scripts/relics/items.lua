-- Relic items at runtime: the relic table lives in the item's tags (cfg.tag); the label carries the
-- generated proper name in the rarity color, custom_description the localised text.
local cfg = require("prototypes.config.relics")
local Relic = require("scripts.relics.gen")

local Items = {}

function Items.read(stack)
  if not (stack and stack.valid_for_read and stack.is_item_with_tags) then return nil end
  local t = stack.get_tag(cfg.tag)
  return type(t) == "table" and t or nil
end

function Items.write(stack, r)
  stack.set_tag(cfg.tag, r)
  stack.label = r.name
  local c = Relic.rarity(cfg, r.rarity).color
  stack.label_color = { c[1], c[2], c[3], 1 }
  stack.custom_description = Relic.describe(cfg, r)
end

--- Builds a relic item in a temporary inventory, hands its stack to `put(stack)`, then frees it.
function Items.with_new(r, put)
  local tmp = game.create_inventory(1)
  tmp.insert({ name = Relic.base(cfg, r.base).item, count = 1 })
  Items.write(tmp[1], r)
  local ok, err = pcall(put, tmp[1])
  tmp.destroy()
  if not ok then error(err, 0) end
end

return Items
