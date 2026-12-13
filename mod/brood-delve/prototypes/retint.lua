-- Data-stage helpers for vanilla copies: tint every sprite layer but shadows and lights (icons skipped),
-- and a tinted icon list.
local R = {}

local SKIP = { icon = true, icons = true }
function R.retint(t, tint)
  if type(t) ~= "table" then return end
  if (t.filename or t.filenames or t.stripes) and not t.draw_as_shadow and not t.draw_as_light then t.tint = tint end
  for k, v in pairs(t) do if not SKIP[k] and type(v) == "table" then R.retint(v, tint) end end
end

function R.icons_of(proto, tint)
  if proto.icons then
    local out = table.deepcopy(proto.icons)
    for _, l in ipairs(out) do l.tint = tint end
    return out
  end
  return { { icon = proto.icon, icon_size = proto.icon_size or 64, tint = tint } }
end

return R
