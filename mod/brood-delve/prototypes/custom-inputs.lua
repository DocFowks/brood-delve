data:extend({
  {
    type = "custom-input",
    name = "bd-interact",
    key_sequence = "SHIFT + F", -- plain F is vanilla "pick up items"
    consuming = "none",
    include_selected_prototype = true,
  },
  {
    type = "custom-input",
    name = "bd-satchel",
    key_sequence = "SHIFT + G",
    consuming = "none",
  },
  -- M4: Delver window and active abilities (SHIFT + R is vanilla "rotate reverse": recall uses H)
  { type = "custom-input", name = "bd-delver", key_sequence = "SHIFT + D", consuming = "none" },
  { type = "custom-input", name = "bd-mask", key_sequence = "SHIFT + M", consuming = "none" },
  { type = "custom-input", name = "bd-charm", key_sequence = "SHIFT + C", consuming = "none" },
  { type = "custom-input", name = "bd-recall", key_sequence = "SHIFT + H", consuming = "none" },
  {
    type = "shortcut",
    name = "bd-toggle-delver",
    action = "lua",
    toggleable = true,
    associated_control_input = "bd-delver",
    icon = "__brood-delve__/graphics/icons/shortcut/delver-x56.png",
    icon_size = 56,
    small_icon = "__brood-delve__/graphics/icons/shortcut/delver-x24.png",
    small_icon_size = 24,
    order = "z[brood-delve]-a[delver]",
  },
})
