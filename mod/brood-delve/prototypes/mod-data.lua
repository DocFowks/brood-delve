-- Extension registry: other mods may append rooms/affixes/boons/rosters in their data stage:
--   table.insert(data.raw["mod-data"]["bd-registry"].data.rooms, {...})
-- Read at runtime through prototypes.mod_data["bd-registry"].data.
data:extend({
  {
    type = "mod-data",
    name = "bd-registry",
    data_type = "brood-delve.registry",
    data = { schema = 1, rooms = {}, affixes = {}, boons = {}, rosters = {} },
  },
})
