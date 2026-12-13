-- Delver window (SHIFT + D, shortcut bar, /bd-delver): Profile, Disciplines, Relics, Codex and Hall of Delves tabs. Rebuilt on
-- every change: no gameplay state lives in the GUI.
local tcfg = require("prototypes.config.talents")
local rcfg = require("prototypes.config.rpg")
local Xp = require("scripts.rpg.xp")
local Talents = require("scripts.rpg.talents")
local Profile = require("scripts.rpg.profile")
local Apply = require("scripts.rpg.apply")
local A = require("scripts.rpg.abilities")
local Format = require("scripts.rpg.format")
local relic_cfg = require("prototypes.config.relics")
local Relic = require("scripts.relics.gen")
local Items = require("scripts.relics.items")
local Equip = require("scripts.relics.equip")
local ccfg = require("prototypes.config.codex")
local lair_cfg = require("prototypes.config.lair_affixes")
local bcfg = require("prototypes.config.bosses")
local dcfg = require("prototypes.config.dungeon")
local Codex = require("scripts.meta.codex")

local Delver = {}
local NAME, CLOSE, RESPEC = "bd_delver", "bd_delver_close", "bd_delver_respec"
local SHORTCUT = "bd-toggle-delver"
local ROWS = { 1, 2, "keystone" }

-- Node texts --------------------------------------------------------------------------------

local fmt, signed = Format.number, Format.signed

--- One localised parameter per effect (percent, seconds or plain number; arrays joined by "/").
function Delver.node_params(node)
  local out = {}
  for _, e in ipairs(node.effects) do
    if e.type ~= "flag" then
      local list = type(e.v) == "table" and e.v or { e.v }
      local parts = {}
      for i, v in ipairs(list) do parts[i] = Format.effect(e, v) end
      out[#out + 1] = table.concat(parts, "/")
    end
  end
  return out
end

local function node_tooltip(node, rank, ok, why)
  local desc = { "bd-talent.desc-" .. node.id }
  for _, v in ipairs(Delver.node_params(node)) do desc[#desc + 1] = v end
  local status
  if node.locked then status = { "bd-gui.node-locked", node.locked }
  elseif ok then status = { "bd-gui.node-click" }
  elseif why == "max" then status = { "bd-gui.node-max" }
  elseif why == "prereq" then
    status = { "bd-gui.node-prereq", tostring(Talents.required(tcfg, node)) }
  elseif why == "exclusive" then status = { "bd-gui.node-exclusive" }
  else status = { "bd-gui.node-points" } end
  local kind = node.row == "keystone" and { "bd-gui.node-keystone" } or ""
  return { "", "[font=default-bold]", { "bd-talent.name-" .. node.id }, "[/font] ", kind,
           " (" .. rank .. "/" .. node.ranks .. ")\n", desc, "\n", status }
end

-- Tabs ----------------------------------------------------------------------------------------

local function stat_row(t, key, value)
  t.add({ type = "label", caption = { "bd-gui.stat-" .. key } })
  t.add({ type = "label", caption = value })
end

local function profile_tab(pane, player, p)
  local tab = pane.add({ type = "tab", caption = { "bd-gui.tab-profile" } })
  local body = pane.add({ type = "flow", direction = "vertical" })
  pane.add_tab(tab, body)
  local cap = settings.global["bd-level-cap"].value
  local need = Xp.to_next(rcfg, p.level)
  body.add({ type = "label", style = "caption_label",
    caption = { "bd-gui.level", tostring(p.level), tostring(Talents.available(tcfg, rcfg, p)) } })
  local bar = body.add({ type = "progressbar", value = p.level >= cap and 1 or p.xp / need })
  bar.style.horizontally_stretchable = true
  body.add({ type = "label", caption = p.level >= cap and { "bd-gui.level-cap" }
    or { "bd-gui.xp", tostring(math.floor(p.xp)), tostring(need) } })
  local st = Apply.stats(p)
  local t = body.add({ type = "table", column_count = 2 })
  local mods = st.mods
  stat_row(t, "health", "+" .. fmt(mods.character_health_bonus or 0))
  stat_row(t, "speed", signed((mods.character_running_speed_modifier or 0) * 100) .. " %")
  stat_row(t, "crafting", signed((mods.character_crafting_speed_modifier or 0) * 100) .. " %")
  stat_row(t, "reach", "+" .. fmt(mods.character_reach_distance_bonus or 0))
  stat_row(t, "inventory", "+" .. fmt(mods.character_inventory_slots_bonus or 0))
  stat_row(t, "pickup", "+" .. fmt(mods.character_item_pickup_distance_bonus or 0))
  for _, k in ipairs({ "all", "elite", "explosion", "turret", "companion" }) do
    if st.dmg[k] then stat_row(t, "dmg-" .. k, "+" .. fmt(st.dmg[k] * 100) .. " %") end
  end
  body.add({ type = "line" })
  local powers = body.add({ type = "flow", direction = "horizontal" })
  local tick = game.tick
  if st.val.mask_ticks then
    powers.add({ type = "button", tags = { bd_power = "mask" }, caption = { "bd-gui.power-mask" },
      enabled = A.ready_in(p.abilities, "mask", tick) == 0 })
  end
  if st.val.companions then
    powers.add({ type = "label", caption = { "bd-gui.companions", tostring(#p.companions), tostring(st.val.companions) } })
  end
  if st.flags.recall then
    powers.add({ type = "button", tags = { bd_power = "recall" }, caption = { "bd-gui.power-recall" } })
  end
  body.add({ type = "button", name = RESPEC, caption = { "bd-gui.respec" }, tooltip = { "bd-gui.respec-tooltip" } })
end

local function disciplines_tab(pane, player, p)
  local tab = pane.add({ type = "tab", caption = { "bd-gui.tab-disciplines" } })
  local body = pane.add({ type = "flow", direction = "horizontal" })
  pane.add_tab(tab, body)
  for _, tree in ipairs(tcfg.trees) do
    local col = body.add({ type = "frame", style = "inside_shallow_frame_with_padding", direction = "vertical" })
    col.add({ type = "label", style = "caption_label",
      caption = { "", { "bd-tree." .. tree }, " (" .. Talents.spent(tcfg, p, tree) .. ")" } })
    for _, row in ipairs(ROWS) do
      col.add({ type = "label", caption = { "bd-gui.row-" .. tostring(row) } })
      local grid = col.add({ type = "table", column_count = 4 })
      for _, node in ipairs(tcfg.nodes) do
        if node.tree == tree and node.row == row then
          local rank = p.talents[node.id] or 0
          local ok, why = Talents.can_rank(tcfg, rcfg, p, node.id)
          local style = node.locked and "red_slot_button" or (rank >= node.ranks and "yellow_slot_button" or "slot_button")
          grid.add({ type = "sprite-button", sprite = node.icon, number = rank > 0 and rank or nil, style = style,
            tags = { bd_node = node.id }, tooltip = node_tooltip(node, rank, ok, why), enabled = not node.locked })
        end
      end
    end
  end
end

local function relics_tab(pane, player)
  local tab = pane.add({ type = "tab", caption = { "bd-gui.tab-relics" } })
  local body = pane.add({ type = "flow", direction = "vertical" })
  pane.add_tab(tab, body)
  local help = body.add({ type = "label", caption = { "bd-gui.relics-help" } })
  help.style.single_line = false
  help.style.maximal_width = 520
  local inv = Equip.inventory(player.index)
  local grid = body.add({ type = "table", column_count = 8 })
  for i, slot in ipairs(Equip.slots()) do
    local col = grid.add({ type = "flow", direction = "vertical" })
    col.style.horizontal_align = "center"
    col.style.minimal_width = 96
    local r = Items.read(inv[i])
    local base = slot.base and Relic.base(relic_cfg, slot.base)
    local sprite = r and ("item/" .. Relic.base(relic_cfg, r.base).item) or (base and "item/" .. base.item) or "utility/slot_icon_resource"
    col.add({ type = "sprite-button", sprite = sprite, tags = { bd_relic_slot = i },
      style = r and "yellow_slot_button" or "slot_button", tooltip = r and { "", r.name, "\n", Relic.describe(relic_cfg, r) }
        or { "bd-gui.relic-slot-empty", slot.base and { "bd-relic-base." .. slot.base } or { "bd-gui.relic-slot-any" } } })
    col.add({ type = "label", caption = slot.base and { "bd-relic-base." .. slot.base } or { "bd-gui.relic-slot-any" } })
    if r then
      local c = Relic.rarity(relic_cfg, r.rarity).color
      col.add({ type = "label", caption = string.format("[color=%.2f,%.2f,%.2f]%s[/color]", c[1], c[2], c[3], r.name) })
    end
  end
  local sets = Relic.active_sets(relic_cfg, Equip.list(storage.players[player.index]))
  body.add({ type = "line" })
  body.add({ type = "label", style = "caption_label", caption = { "bd-gui.relic-sets" } })
  if #sets == 0 then body.add({ type = "label", caption = { "bd-gui.relic-no-set" } }) end
  for _, s in ipairs(sets) do
    local row = body.add({ type = "flow", direction = "horizontal" })
    row.add({ type = "sprite", sprite = "bd-set-" .. s.id })
    local text = row.add({ type = "flow", direction = "vertical" })
    text.add({ type = "label", caption = { "", { "bd-set.name-" .. s.id }, " (" .. s.pieces .. ")" } })
    for _, tier in ipairs({ 2, 4 }) do
      local l = text.add({ type = "label", caption = Relic.set_line(relic_cfg, s.id, tier) })
      if s.pieces < tier then l.style.font_color = { 0.5, 0.5, 0.5 } end
    end
  end
end

-- Codex and Hall of Delves (M8) -------------------------------------------------------------------

local function scroll(body, height)
  local s = body.add({ type = "scroll-pane", direction = "vertical" })
  s.style.maximal_height = height
  s.style.minimal_width = 520
  return s
end

local function codex_tab(pane, p)
  local tab = pane.add({ type = "tab", caption = { "bd-gui.tab-codex" } })
  local body = pane.add({ type = "flow", direction = "vertical" })
  pane.add_tab(tab, body)
  local c = p.codex or { kills = {}, seen = { themes = {}, affixes = {}, bosses = {} } }
  local help = body.add({ type = "label", caption = { "bd-meta.codex-help", tostring(ccfg.dmg_per_tier * 100) } })
  help.style.single_line = false
  help.style.maximal_width = 520
  local s = scroll(body, 420)
  local t = s.add({ type = "table", name = "bd_codex_species", column_count = 4 })
  t.style.horizontal_spacing = 16
  for _, key in ipairs({ "species", "kills", "tier", "bonus" }) do
    t.add({ type = "label", caption = { "bd-meta.codex-col-" .. key } }).style.font = "default-bold"
  end
  for _, sp in ipairs(ccfg.species) do
    local kills = c.kills[sp] or 0
    t.add({ type = "label", caption = { "", "[entity=" .. sp .. "] ", { "entity-name." .. sp } } })
    t.add({ type = "label", caption = tostring(kills) })
    local tier, nxt = Codex.tier(ccfg, kills), nil
    nxt = ccfg.tiers[tier + 1]
    t.add({ type = "label", caption = nxt and { "bd-meta.codex-tier-next", tostring(tier), tostring(nxt) } or tostring(tier) })
    t.add({ type = "label", caption = "+" .. string.format("%d", Codex.bonus(ccfg, kills) * 100) .. " %" })
  end
  -- pages: themes, lair affixes, bosses seen (lore in the tooltip)
  local function pages(kind, ids, name_key, lore_key)
    s.add({ type = "label", caption = { "bd-meta.codex-pages-" .. kind } }).style.font = "default-bold"
    local f = s.add({ type = "flow", name = "bd_codex_" .. kind, direction = "horizontal" })
    f.style.horizontal_spacing = 8
    local n = 0
    for _, id in ipairs(ids) do
      if c.seen[kind][id] then
        n = n + 1
        f.add({ type = "label", caption = { name_key .. id }, tooltip = { lore_key .. id } })
      end
    end
    if n == 0 then f.add({ type = "label", caption = { "bd-meta.codex-none" } }) end
  end
  local themes, affixes, bosses = {}, {}, {}
  for th in pairs(dcfg.themes) do themes[#themes + 1] = th end
  table.sort(themes)
  for id in pairs(lair_cfg.affixes) do affixes[#affixes + 1] = id end
  for id in pairs(bcfg.bosses) do bosses[#bosses + 1] = id end
  table.sort(affixes); table.sort(bosses)
  pages("themes", themes, "bd-theme.", "bd-meta.lore-theme-")
  pages("affixes", affixes, "bd-lair-affix.", "bd-lair-affix-desc.")
  pages("bosses", bosses, "bd-boss.", "bd-meta.lore-boss-")
end

local function hall_tab(pane)
  local tab = pane.add({ type = "tab", caption = { "bd-gui.tab-hall" } })
  local body = pane.add({ type = "flow", direction = "vertical" })
  pane.add_tab(tab, body)
  local top = Codex.top(storage.hall or {}, ccfg.hall_size)
  if #top == 0 then body.add({ type = "label", caption = { "bd-meta.hall-empty" } }); return end
  local t = scroll(body, 420).add({ type = "table", name = "bd_hall", column_count = 5 })
  t.style.horizontal_spacing = 16
  for _, key in ipairs({ "lair", "theme", "tier", "heat", "names" }) do
    t.add({ type = "label", caption = { "bd-meta.hall-col-" .. key } }).style.font = "default-bold"
  end
  for _, r in ipairs(top) do
    local lair = storage.lairs[r.lair]
    t.add({ type = "label", caption = "#" .. r.lair })
    t.add({ type = "label", caption = lair and { "bd-theme." .. lair.theme } or "-" })
    t.add({ type = "label", caption = lair and tostring(lair.tier) or "-" })
    t.add({ type = "label", caption = tostring(r.heat) })
    t.add({ type = "label", caption = table.concat(r.names or {}, ", ") })
  end
end

-- Window --------------------------------------------------------------------------------------

function Delver.open(player, tab)
  local old = player.gui.screen[NAME]
  local location = old and old.location
  if old then tab = tab or old.children[2].selected_tab_index; old.destroy() end
  local p = Profile.get(player.index)
  local frame = player.gui.screen.add({ type = "frame", name = NAME, direction = "vertical" })
  local bar = frame.add({ type = "flow", direction = "horizontal" })
  bar.add({ type = "label", caption = { "bd-gui.delver-title" }, style = "frame_title" })
  bar.add({ type = "empty-widget", style = "draggable_space_header" }).style.horizontally_stretchable = true
  bar.children[2].drag_target = frame
  bar.add({ type = "sprite-button", name = CLOSE, sprite = "utility/close", style = "close_button" })
  local pane = frame.add({ type = "tabbed-pane" })
  profile_tab(pane, player, p)
  disciplines_tab(pane, player, p)
  relics_tab(pane, player)
  codex_tab(pane, p)
  hall_tab(pane)
  pane.selected_tab_index = tab or 1
  if location then frame.location = location else frame.auto_center = true end
  player.set_shortcut_toggled(SHORTCUT, true)
end

function Delver.close(player)
  local f = player.gui.screen[NAME]
  if f then f.destroy() end
  player.set_shortcut_toggled(SHORTCUT, false)
end

function Delver.toggle(player)
  if player.gui.screen[NAME] then Delver.close(player) else Delver.open(player) end
end

--- Notify listener: rebuilds an open window.
function Delver.refresh(player)
  if player.gui.screen[NAME] then Delver.open(player) end
end

function Delver.on_toggle(e)
  local player = game.get_player(e.player_index)
  if player then Delver.toggle(player) end
end

function Delver.on_shortcut(e)
  if e.prototype_name == SHORTCUT then Delver.on_toggle(e) end
end

--- Handlers for buttons: `on_rank(player, id)`, `on_power(player, name)`, `on_respec(player)`.
function Delver.on_gui_click(e, on)
  local el = e.element
  if not (el and el.valid) then return end
  local player = game.get_player(e.player_index)
  if not player then return end
  if el.name == CLOSE then Delver.close(player)
  elseif el.name == RESPEC then on.respec(player)
  elseif el.tags and el.tags.bd_node then on.rank(player, el.tags.bd_node)
  elseif el.tags and el.tags.bd_power then on.power(player, el.tags.bd_power)
  elseif el.tags and el.tags.bd_relic_slot then on.relic(player, el.tags.bd_relic_slot) end
end

function Delver.on_gui_closed(e)
  if e.element and e.element.valid and e.element.name == NAME then
    local player = game.get_player(e.player_index)
    if player then Delver.close(player) end
  end
end

Delver.NAME = NAME
return Delver
