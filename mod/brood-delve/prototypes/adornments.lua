-- Sprites of the monster adornments (1.1.0): one "bd-adorn-<file>" per file of prototypes/config/adornments.lua.
local cfg = require("prototypes.config.adornments")

local protos = {}
for _, f in ipairs(cfg.files) do
  protos[#protos + 1] = { type = "sprite", name = cfg.prefix .. f, filename = cfg.dir .. f .. ".png",
                          size = 128, scale = cfg.sprite_tiles * 32 / 128, flags = { "linear-minification", "linear-magnification" } }
end
data:extend(protos)
