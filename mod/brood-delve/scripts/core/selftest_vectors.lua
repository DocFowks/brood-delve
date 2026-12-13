-- Golden vectors computed by an independent Python reference implementation
-- (see docs/specs/2026-12-12-M0-bootstrap.md). Shared by tests/ and the in-game selftest:
-- identical results prove that Factorio's Lua and the test runtime generate the same content.
return {
  fmix = {
    { input = 1, expected = 1364076727 },
    { input = 0xdeadbeef, expected = 233162409 },
  },
  hash_string = {
    { input = "brood", expected = 2431555973 },
    { input = "", expected = 2872998923 },
  },
  combine = {
    { args = { 1, 2, 3 }, expected = 1272988909 },
    { args = { 3, 2, 1 }, expected = 3633081808 },
    { args = { -1 }, expected = 1645243454 },
    { args = { "nauvis", 5 }, expected = 1425202240 },
    { args = { 0 }, expected = 2610738074 },
    { args = {}, expected = 0 },
  },
  rng_u32 = {
    { seed = 12345, expected = { 518667457, 440444462, 4232892992, 3757857622, 3939018813 } },
    { seed = 0, expected = { 3809008728, 1133695204, 53579671 } },
  },
  rng_seed_state = {
    { seed = 12345, expected = { 1200724404, 818072533, 996137225, 2397394836 } },
  },
  rng_dice = {
    { seed = 42, lo = 1, hi = 6, expected = { 1, 2, 3, 1, 1, 1, 5, 5, 1, 3 } },
  },
}
