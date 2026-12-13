-- Small HUD (gui.left, per-user setting bd-show-hud): level, xp, ability cooldowns, companions.
local rcfg = require("prototypes.config.rpg")
local tcfg = require("prototypes.config.talents")
local Xp = require("scripts.rpg.xp")
local Talents = require("scripts.rpg.talents")
local Profile = require("scripts.rpg.profile")
local Apply = require("scripts.rpg.apply")
local A = require("scripts.rpg.abilities")
local dcfg = require("prototypes.config.dungeon")
local Where = require("scripts.rpg.where")

local Hud = {}
local NAME = "bd_hud"

local function cooldown(s, name, tick)
  if A.active(s, name, tick) then return { "bd-hud.active", tostring(math.ceil((s[name].until_tick - tick) / 60)) } end
  local r = A.ready_in(s, name, tick)
  if r == 0 then return { "bd-hud.ready" } end
  return { "bd-hud.cooldown", tostring(math.ceil(r / 60)) }
end

function Hud.update(player)
  local root = player.gui.left
  local old = root[NAME]
  if not player.mod_settings["bd-show-hud"].value then
    if old then old.destroy() end
    return
  end
  local p = Profile.peek(player.index)
  if not p then return end
  if old then old.destroy() end
  local frame = root.add({ type = "frame", name = NAME, direction = "vertical", style = "inside_shallow_frame_with_padding" })
  local cap = settings.global["bd-level-cap"].value
  local pts = Talents.available(tcfg, rcfg, p)
  frame.add({ type = "label", style = "caption_label",
    caption = pts > 0 and { "bd-hud.level-points", tostring(p.level), tostring(pts) } or { "bd-hud.level", tostring(p.level) } })
  local bar = frame.add({ type = "progressbar", value = p.level >= cap and 1 or p.xp / Xp.to_next(rcfg, p.level) })
  bar.style.width = 160
  local st = Apply.stats(p)
  local tick = game.tick
  if st.val.mask_ticks then
    frame.add({ type = "label", caption = { "", { "bd-hud.mask" }, " ", cooldown(p.abilities, "mask", tick) } })
  end
  if st.val.companions then
    frame.add({ type = "label", caption = { "", { "bd-hud.charm" }, " ", cooldown(p.abilities, "charm", tick), "  ",
      { "bd-gui.companions", tostring(#p.companions), tostring(st.val.companions) } } })
  end
  -- in a dungeon (M6a): current room, lair affixes, collapse timer
  local inst = Where.dungeon(player.physical_surface_index)
  if inst and inst.archetypes and inst.pop and inst.ox and player.character then
    local C = dcfg.cell
    local pos = player.physical_position
    local id = inst.pop.cell_room[math.floor((math.floor(pos.x) - inst.ox * C) / C) .. ":"
      .. math.floor((math.floor(pos.y) - inst.oy * C) / C)]
    local arch = id and inst.archetypes[id]
    if arch then
      local f = frame.add({ type = "flow", name = "bd_hud_room", direction = "horizontal" })
      f.style.vertical_align = "center"
      local s = f.add({ type = "sprite", sprite = "bd-room-" .. arch, tooltip = { "bd-room-hint." .. arch } })
      s.style.size = 24
      s.style.stretch_image_to_widget_size = true
      f.add({ type = "label", caption = { "bd-room." .. arch }, tooltip = { "bd-room-hint." .. arch } })
    end
    if inst.affixes and #inst.affixes > 0 then
      local f = frame.add({ type = "flow", name = "bd_hud_affixes", direction = "horizontal" })
      for _, a in ipairs(inst.affixes) do
        local s = f.add({ type = "sprite", sprite = "bd-lair-affix-" .. a,
          tooltip = { "", { "bd-lair-affix." .. a }, "\n", { "bd-lair-affix-desc." .. a } } })
        s.style.size = 20
        s.style.stretch_image_to_widget_size = true
      end
    end
    if inst.collapse_tick then
      local left = math.max(0, math.ceil((inst.collapse_tick - tick) / 60))
      local l = frame.add({ type = "label", name = "bd_hud_collapse",
        caption = { "bd-hud.collapse", ("%d:%02d"):format(math.floor(left / 60), left % 60) } })
      l.style.font_color = left <= 60 and { 1, 0.3, 0.2 } or { 1, 0.75, 0.3 }
    end
    local pz = inst.puzzle
    if pz and not pz.solved and pz.entity and pz.entity.valid then
      local caption = pz.kind == "socket"
        and { "bd-hud.socket", math.floor(100 * pz.entity.energy / pz.need) }
        or { "bd-hud.lock", pz.stage, #pz.codes }
      frame.add({ type = "label", name = "bd_hud_puzzle", caption = caption }).style.font_color = { 0.5, 0.85, 1 }
    end
  end
  if st.flags.recall then
    local used = p.abilities.recall_run ~= nil and storage.instances[tonumber(p.abilities.recall_run)] ~= nil
    frame.add({ type = "label", caption = { "", { "bd-hud.recall" }, " ", used and { "bd-hud.used" } or { "bd-hud.ready" } } })
  end
end

--- on_nth_tick hud_period.
function Hud.tick()
  for _, player in pairs(game.connected_players) do
    if Profile.peek(player.index) or player.gui.left[NAME] then Hud.update(player) end
  end
end

return Hud
