-- Lair preview window: lair facts, Heat pressures, record and party (M8), the "Descend" button (M2).
local LR = require("scripts.lair.lifecycle_rules")
local P = require("scripts.lair.params")
local Registry = require("scripts.lair.registry")
local Instance = require("scripts.dungeon.instance")
local Rooms = require("scripts.dungeon.rooms")
local LA = require("scripts.dungeon.gen.lair_affixes")
local lair_cfg = require("prototypes.config.lair_affixes")
local Aftermath = require("scripts.rewards.aftermath")
local hcfg = require("prototypes.config.heat")
local Heat = require("scripts.meta.heat")

local Preview = {}
local NAME = "bd_lair_preview"

local function row(t, key, value)
  t.add({ type = "label", caption = { "bd.lair-field-" .. key } }).style.font = "default-semibold"
  t.add({ type = "label", caption = value })
end

function Preview.close(player)
  local frame = player.gui.screen[NAME]
  if frame then frame.destroy() end
end

function Preview.open(player, lair)
  Preview.close(player)
  local frame = player.gui.screen.add({ type = "frame", name = NAME, direction = "vertical",
    caption = { "bd.lair-preview-title", lair.id }, tags = { bd_lair = lair.id } })
  frame.auto_center = true
  local t = frame.add({ type = "table", column_count = 2 })
  t.style.horizontal_spacing = 16
  row(t, "theme", { "bd-theme." .. lair.theme })
  row(t, "tier", tostring(lair.tier))
  row(t, "state", { "bd-lair-state." .. lair.state })
  if LR.is_active(lair.state) then
    row(t, "growth", { "bd.lair-growth-value", tostring(math.floor(lair.absorbed)),
      tostring(math.floor(LR.threshold(lair.tier, P.growth()))) })
  end
  local open = Instance.open_for_lair(lair.id)
  local next_run = open and open.run_n or (lair.run_count or 0) + 1
  -- lair affixes of the run to come (or of the open one): icons, name and effect in the tooltip
  local p = storage.players[player.index]
  local pressures = Heat.clean(hcfg, p and p.pressures)
  local affixes = open and open.affixes
    or Heat.affixes(hcfg, lair_cfg, Rooms.roll_affixes(lair, next_run, lair.tier, Rooms.deep_delver(player)), pressures)
  t.add({ type = "label", caption = { "bd.lair-field-affixes" } }).style.font = "default-semibold"
  local icons = t.add({ type = "flow", name = "bd_lair_affixes", direction = "horizontal" })
  if #affixes == 0 then icons.add({ type = "label", caption = { "bd.lair-affixes-none" } }) end
  for _, id in ipairs(affixes) do
    local s = icons.add({ type = "sprite", sprite = "bd-lair-affix-" .. id, resize_to_sprite = false,
      tooltip = { "", "[font=default-semibold]", { "bd-lair-affix." .. id }, "[/font]\n", { "bd-lair-affix-desc." .. id } } })
    s.style.size = 32
    s.style.stretch_image_to_widget_size = true
  end
  local heat = open and (open.heat or 0) or Heat.total(hcfg, pressures)
  if #affixes > 0 or heat > 0 then
    local r, x = LA.mults(lair_cfg, affixes)
    local hr, hx = Heat.mults(hcfg, heat)
    row(t, "rewards", { "bd.lair-rewards-value", ("%.2f"):format(r * hr), ("%.2f"):format(x * hx) })
  end
  local rec = storage.hall[lair.id]
  row(t, "record", rec and { "bd-meta.record-value", tostring(rec.heat), table.concat(rec.names or {}, ", ") }
    or { "bd-meta.record-none" })
  local can = LR.is_active(lair.state) or lair.state == "dormant"
  if can then
    local party = open and {} or Instance.party(player, lair)
    local names = {}
    for _, m in ipairs(party) do names[#names + 1] = m.name end
    if not open then
      row(t, "party", { "bd-meta.party-value", tostring(#party), table.concat(names, ", ") })
      -- Heat: pressures for the next run (frozen when the instance is created)
      local hf = frame.add({ type = "frame", name = "bd_heat", direction = "vertical", style = "inside_shallow_frame_with_padding" })
      hf.add({ type = "label", name = "bd_heat_total", caption = { "bd-meta.heat-title", tostring(heat) } }).style.font = "default-bold"
      local grid = hf.add({ type = "table", name = "bd_heat_grid", column_count = 3 })
      grid.style.horizontal_spacing = 12
      local on = {}
      for _, id in ipairs(pressures) do on[id] = true end
      for _, pr in ipairs(hcfg.pressures) do
        grid.add({ type = "checkbox", name = "bd_heat_" .. pr.id, state = on[pr.id] or false,
          caption = { "", { "bd-heat." .. pr.id }, " (", tostring(pr.cost), ")" },
          tooltip = { "bd-heat-desc." .. pr.id }, tags = { bd_lair = lair.id, bd_pressure = pr.id } })
      end
    end
  end
  local info = frame.add({ type = "label", caption = { open and "bd.lair-descend-join" or "bd.lair-descend-next",
    tostring(next_run) } })
  info.style.single_line = false
  local warn = frame.add({ type = "label", caption = { "bd.dungeon-build-warning" } })
  warn.style.single_line = false
  warn.style.maximal_width = 320
  warn.style.font_color = { 1, 0.75, 0.3 }
  local flow = frame.add({ type = "flow", direction = "horizontal" })
  flow.add({ type = "button", name = "bd_lair_close", caption = { "gui.close" } })
  flow.add({ type = "empty-widget" }).style.horizontally_stretchable = true
  if lair.state == "cleared" then
    -- M7: claim (Ichor outpost) or purge (loot, nests, evolution, force bonuses)
    flow.add({ type = "button", name = "bd_lair_claim", caption = { "bd-aftermath.claim" },
      tooltip = { "bd-aftermath.claim-tooltip", tostring(settings.global["bd-outpost-starve-minutes"].value) },
      tags = { bd_lair = lair.id } })
    flow.add({ type = "button", name = "bd_lair_purge", caption = { "bd-aftermath.purge" }, style = "red_confirm_button",
      tooltip = { "bd-aftermath.purge-tooltip" }, tags = { bd_lair = lair.id } })
  else
    flow.add({ type = "button", name = "bd_lair_descend", caption = { "bd.lair-descend" }, enabled = can,
      tooltip = can and { "bd.lair-descend-tooltip" } or { "bd.dungeon-cleared" }, style = "confirm_button",
      tags = { bd_lair = lair.id } })
  end
  player.opened = frame
end

function Preview.on_gui_click(e)
  local el = e.element
  if not el.valid then return end
  if el.name == "bd_lair_close" then
    Preview.close(game.get_player(e.player_index))
  elseif el.name == "bd_lair_claim" or el.name == "bd_lair_purge" then
    local player = game.get_player(e.player_index)
    local lair = Registry.get(el.tags.bd_lair)
    Preview.close(player)
    if not (lair and lair.entity and lair.entity.valid and player.character and player.can_reach_entity(lair.entity)) then
      player.print({ "bd.lair-out-of-reach" })
      return
    end
    if el.name == "bd_lair_claim" then Aftermath.claim(player.force, player.name, lair)
    else Aftermath.purge(player.force, player.name, lair) end
  elseif el.name == "bd_lair_descend" then
    local player = game.get_player(e.player_index)
    -- per-user setting bd-confirm-heat: with Heat pressures, the first click asks for a second one
    local p = storage.players[player.index]
    local heat = Heat.total(hcfg, p and p.pressures)
    if heat > 0 and not Instance.open_for_lair(el.tags.bd_lair) and not el.tags.bd_confirmed
      and player.mod_settings["bd-confirm-heat"].value then
      local tags = el.tags
      tags.bd_confirmed = true
      el.tags = tags
      el.caption = { "bd-meta.confirm-heat", tostring(heat) }
      return
    end
    local lair = Registry.get(el.tags.bd_lair)
    Preview.close(player)
    if not lair then return end
    if not (lair.entity and lair.entity.valid and player.character and player.can_reach_entity(lair.entity)) then
      player.print({ "bd.lair-out-of-reach" })
      return
    end
    Instance.enter(player, lair)
  end
end

--- A Heat pressure checkbox: the player's pressures change, the window is rebuilt.
function Preview.on_gui_checked_state_changed(e)
  local el = e.element
  if not (el.valid and el.tags and el.tags.bd_pressure) then return end
  local player = game.get_player(e.player_index)
  local p = storage.players[player.index]
  if not p then return end
  local set = {}
  for _, id in ipairs(p.pressures or {}) do set[id] = true end
  set[el.tags.bd_pressure] = el.state or nil
  local out = {}
  for _, pr in ipairs(hcfg.pressures) do if set[pr.id] then out[#out + 1] = pr.id end end
  p.pressures = out
  local lair = Registry.get(el.tags.bd_lair)
  if lair then Preview.open(player, lair) end
end

function Preview.on_gui_closed(e)
  if e.element and e.element.valid and e.element.name == NAME then e.element.destroy() end
end

return Preview
