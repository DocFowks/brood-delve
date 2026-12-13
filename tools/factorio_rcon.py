"""M1 acceptance checks against a real headless Factorio server driven over RCON.

Scenarios:
  determinism  two servers from the same seed -> identical lairs; game == offline placement rules
  existing     save created WITHOUT the mod, structures on two future lair spots, then mod added
  perf         200 awake lairs vs the same save with every lair dormant (--benchmark)
  all          everything above

Usage: python -I tools/factorio_rcon.py [scenario] [--seed N]
Everything runs in the isolated .dev/ profile (see factorio_check.py).
"""
from __future__ import annotations

import argparse
import json
import os
import re
import secrets
import socket
import struct
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import factorio_check as fc  # noqa: E402

try:
    import lupa.lua52 as lua52
except ImportError:
    sys.exit("[factorio_rcon] lupa missing: .dev/venv/Scripts/python -m pip install lupa")

DEV = fc.DEV
SAVES = DEV / "saves"
MODS = DEV / "mods"  # replaced by a frozen copy in main(): the mod can be edited while a scenario runs


def freeze_mods() -> Path:
    """Copies .dev/mods (symlinks followed) to .dev/run-mods: a server and a client started minutes apart
    must see the same mod files, or the client is refused (mod checksum mismatch)."""
    import shutil
    dst = DEV / "run-mods"
    if dst.exists():
        shutil.rmtree(dst)
    dst.mkdir(parents=True)
    for entry in (DEV / "mods").iterdir():
        if entry.is_dir():
            shutil.copytree(entry, dst / entry.name, ignore=shutil.ignore_patterns(".git", "__pycache__"))
        else:
            shutil.copy2(entry, dst / entry.name)
    return dst
MOD_DIR = fc.MOD_SRC


# The first game.create_surface of a session costs the engine ~8.3 ms on its own (measured 2026-12-13,
# bare /sc call without the mod; the next one 2.7 ms): that tick is bounded loosely, the others at 2 ms.
FIRST_SURFACE_MS = 10.0


def sync_mod_list() -> None:
    """Copies .dev/mods/mod-list.json (enabled flags) into the frozen mods folder, when there is one."""
    if MODS and Path(MODS) != DEV / "mods":
        import shutil
        shutil.copy2(DEV / "mods" / "mod-list.json", Path(MODS) / "mod-list.json")


# --- RCON ---------------------------------------------------------------------------
class Rcon:
    def __init__(self, port: int, password: str, timeout: float = 900):
        self.sock = socket.create_connection(("127.0.0.1", port), timeout=10)
        self.sock.settimeout(timeout)
        self.next_id = 1
        if self._request(3, password) == -1:
            raise RuntimeError("RCON authentication failed")

    def _send(self, rid: int, kind: int, body: str) -> None:
        data = body.encode("utf-8") + b"\x00\x00"
        self.sock.sendall(struct.pack("<iii", len(data) + 8, rid, kind) + data)

    def _recv_exact(self, n: int) -> bytes:
        buf = b""
        while len(buf) < n:
            chunk = self.sock.recv(n - len(buf))
            if not chunk:
                raise ConnectionError("RCON closed")
            buf += chunk
        return buf

    def _recv(self) -> tuple[int, int, str]:
        size, = struct.unpack("<i", self._recv_exact(4))
        payload = self._recv_exact(size)
        rid, kind = struct.unpack("<ii", payload[:8])
        return rid, kind, payload[8:-2].decode("utf-8", errors="replace")

    def _request(self, kind: int, body: str) -> int:
        rid = self.next_id
        self.next_id += 1
        self._send(rid, kind, body)
        got, got_kind, _ = self._recv()
        if got_kind == 0:  # some servers send an empty RESPONSE_VALUE before the auth response
            got, got_kind, _ = self._recv()
        return got

    def cmd(self, text: str) -> str:
        rid = self.next_id
        self.next_id += 1
        self._send(rid, 2, text)
        _, _, body = self._recv()
        return body.strip()

    def close(self) -> None:
        self.sock.close()


def free_port(kind=socket.SOCK_STREAM) -> int:
    with socket.socket(socket.AF_INET, kind) as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


class Server:
    """Headless server on a save; RCON ready on enter; /quit (then kill) on exit."""

    def __init__(self, exe: Path, cfg: Path, save: Path, label: str):
        self.exe, self.cfg, self.save, self.label = exe, cfg, save, label
        self.password = secrets.token_hex(12)  # throwaway, never persisted
        self.port = free_port()
        self.game_port = free_port(socket.SOCK_DGRAM)
        settings = DEV / "config" / "server-settings.json"
        settings.write_text(json.dumps({
            "name": "brood-delve-test", "description": "", "max_players": 0,
            "visibility": {"public": False, "lan": False},
            "require_user_verification": False, "auto_pause": False, "autosave_interval": 0,
        }), encoding="utf-8")
        self.settings = settings

    def __enter__(self) -> Rcon:
        log = (DEV / f"server-{self.label}.log").open("w", encoding="utf-8")
        self.proc = subprocess.Popen([
            str(self.exe), "-c", str(self.cfg), "--mod-directory", str(MODS),
            "--start-server", str(self.save), "--server-settings", str(self.settings),
            "--port", str(self.game_port),
            "--rcon-port", str(self.port), "--rcon-password", self.password,
        ], stdout=log, stderr=subprocess.STDOUT)
        deadline = time.time() + 180
        while time.time() < deadline:
            if self.proc.poll() is not None:
                raise RuntimeError(f"server exited early, see .dev/server-{self.label}.log")
            try:
                self.rcon = Rcon(self.port, self.password)
                return self.rcon
            except (OSError, ConnectionError):
                time.sleep(1)
        raise TimeoutError("RCON not reachable")

    def __exit__(self, *exc) -> None:
        try:
            self.rcon.cmd("/quit")
            self.rcon.close()
        except Exception:
            pass
        try:
            self.proc.wait(timeout=60)
        except subprocess.TimeoutExpired:
            self.proc.kill()
            self.proc.wait()


# --- helpers ------------------------------------------------------------------------
def create_save(exe: Path, cfg: Path, name: str, seed: int) -> Path:
    save = SAVES / f"{name}.zip"
    if save.exists():
        save.unlink()
    code, out = fc.run(exe, cfg, ["--create", str(save), "--map-gen-seed", str(seed)], 600)
    if code != 0 or not save.exists():
        raise RuntimeError(f"--create failed ({code}): {out[-500:]}")
    return save


def lairs_json(rcon: Rcon) -> dict:
    raw = rcon.cmd("/bd-lairs json")
    start = raw.find("{")
    if start < 0:
        raise RuntimeError("unexpected /bd-lairs output: " + raw[:300])
    return json.loads(raw[start:])


def wait_jobs(rcon: Rcon, timeout: int = 300) -> dict:
    deadline = time.time() + timeout
    while time.time() < deadline:
        s = lairs_json(rcon)
        if s.get("jobs", 0) <= 0 and s.get("tick", 0) > 5:
            return s
        time.sleep(2)
    raise TimeoutError("backfill jobs did not finish")


def offline_rules():
    rt = lua52.LuaRuntime(unpack_returned_tuples=True)
    mod = (fc.MOD_SRC / "?.lua").as_posix()
    rt.execute(f'package.path = "{mod}"')
    rt.execute("""
      PM = require("scripts.lair.placement_math")
      CFG = require("prototypes.config.lairs")
      function desired(seed, rx, ry, R, density, min_distance)
        local p = { region_size = R, margin = CFG.placement.region_margin_chunks, density = density,
          min_distance = min_distance, ramp_tiles = CFG.placement.density_ramp_tiles,
          jitter_min = CFG.placement.jitter_min, jitter_max = CFG.placement.jitter_max, spawn = { x = 0, y = 0 } }
        local l = PM.region_lair(seed, "nauvis", rx, ry, p)
        if l then return l.x, l.y end
        return nil
      end
    """)
    return rt.globals().desired


def map_seed(rcon: Rcon) -> int:  # requires the Lua console to be acknowledged first
    out = rcon.cmd("/sc rcon.print(game.surfaces[1].map_gen_settings.seed)")
    m = re.search(r"\d+", out)
    if not m:
        raise RuntimeError("cannot read map seed: " + out)
    return int(m.group(0))


DEFAULTS = {"R": 8, "density": 0.55, "min_distance": 300}


# --- scenarios ----------------------------------------------------------------------
def scenario_determinism(exe, cfg, seed) -> bool:
    print("== determinism")
    fc.ensure_layout(Path(fc.load_env()["FACTORIO_PATH"]), enable_mod=True)
    results = []
    for run in (1, 2):
        save = create_save(exe, cfg, f"det{run}", seed)
        with Server(exe, cfg, save, f"det{run}") as rcon:
            t0 = time.time()
            rcon.cmd("/bd-dev-generate 32")
            s = wait_jobs(rcon)
            s["_map_seed"] = s["map_seed"]
            print(f"  run {run}: {s['count']} lairs, {s['regions_evaluated']} regions, "
                  f"rejections {s['rejections']}, generation {time.time() - t0:.0f}s")
            results.append(s)
    a, b = results
    ok = True
    if a["lairs"] != b["lairs"]:
        print("  FAIL: lairs differ between runs"); ok = False
    else:
        print(f"  same lairs in both runs ({len(a['lairs'])})")
    desired = offline_rules()
    by_id = {l[0]: l for l in a["lairs"]}
    import math
    jmin, jmax, radius = 6, 26, 6  # prototypes/config/lairs.lua placement window
    mismatch, outside = 0, 0
    for key, value in a["regions"]:
        _si, rx, ry = (int(x) for x in key.split(":"))
        want = desired(a["_map_seed"], rx, ry, DEFAULTS["R"], DEFAULTS["density"], DEFAULTS["min_distance"])
        if (want is not None) != (value != "false"):
            mismatch += 1
        if isinstance(value, int) and want is not None:
            l = by_id[value]
            for got, w in ((l[1], want[0]), (l[2], want[1])):
                base = math.floor(w / 32) * 32
                if not (base + jmin - radius <= got <= base + jmax + 1 + radius):
                    outside += 1
    print(f"  offline vs game: {mismatch} region mismatch(es), {outside} lair(s) outside their window")
    if mismatch or outside:
        ok = False
    if a["count"] and a["min_pair_distance"] < 63.5:
        print(f"  FAIL: min pair distance {a['min_pair_distance']:.0f}"); ok = False
    if a["count"] and a["min_spawn_distance"] < DEFAULTS["min_distance"] - 7:
        print(f"  FAIL: lair at {a['min_spawn_distance']:.0f} tiles from spawn"); ok = False
    print(f"  min pair distance {a['min_pair_distance']:.0f}, min spawn distance {a['min_spawn_distance']:.0f}")
    print(f"  themes {a['by_theme']} tiers {a['by_tier']}")
    return ok


def scenario_existing(exe, cfg, seed) -> bool:
    print("== existing save (mod added later)")
    env = fc.load_env()
    fc.ensure_layout(Path(env["FACTORIO_PATH"]), enable_mod=False)
    sync_mod_list()  # the frozen mods folder the servers use must see the mod disabled too
    save = create_save(exe, cfg, "existing", seed + 1)
    desired = offline_rules()
    blocked = []
    walls_at = {}
    with Server(exe, cfg, save, "existing-vanilla") as rcon:
        for _ in range(2):  # first Lua command only acknowledges the "achievements disabled" warning
            rcon.cmd("/sc rcon.print('ack')")
        rcon.cmd("/sc game.surfaces[1].request_to_generate_chunks({0,0}, 20) game.surfaces[1].force_generate_chunk_requests()")
        ms = map_seed(rcon)
        R = DEFAULTS["R"]
        for rx in range(-3, 3):
            for ry in range(-3, 3):
                w = desired(ms, rx, ry, R, DEFAULTS["density"], DEFAULTS["min_distance"])
                if w is not None and len(blocked) < 2:
                    x, y = w
                    out = rcon.cmd(f"/sc local s = game.surfaces[1] "
                                   f"if not s.is_chunk_generated({{{int(x // 32)},{int(y // 32)}}}) then rcon.print('skip') return end "
                                   f"local e = s.create_entity{{name='stone-wall', position={{{x + 20},{y}}}, force='player'}} "
                                   f"rcon.print(e and 'ok' or 'fail')")
                    if "ok" in out:
                        blocked.append((rx, ry))
                        walls_at[(rx, ry)] = (x + 20, y)
        rcon.cmd("/server-save")
    print(f"  walls placed near future lairs of regions {blocked}")
    fc.ensure_layout(Path(env["FACTORIO_PATH"]), enable_mod=True)
    sync_mod_list()
    with Server(exe, cfg, save, "existing-mod") as rcon:
        s = wait_jobs(rcon)
        print("  lairs:", s.get("lairs", [])[:3], "walls:", rcon.cmd("/sc rcon.print(serpent.line((function() local t = {} for _, e in ipairs(game.surfaces[1].find_entities_filtered({ force = 'player', name = 'stone-wall' })) do t[#t + 1] = { e.position.x, e.position.y } end return t end)()))").strip())
    regions = dict(s["regions"])
    ok = len(blocked) == 2 and s["count"] > 0
    for rx, ry in blocked:
        v = regions.get(f"1:{rx}:{ry}")
        print(f"  region {rx}:{ry} -> {v}, wall planned at {walls_at.get((rx, ry))}")
        if v != "rejected:structure":
            ok = False
    print(f"  backfill placed {s['count']} lairs over {s['regions_evaluated']} regions, rejections {s['rejections']}")
    return ok


def bench(exe, cfg, save: Path) -> float:
    code, out = fc.run(exe, cfg, ["--benchmark", str(save), "--benchmark-ticks", "7200",
                                  "--benchmark-runs", "3", "--benchmark-sanitize"], 900)
    m = re.search(r"avg:\s*([\d.]+)\s*ms", out)
    if code != 0 or not m:
        raise RuntimeError("benchmark failed: " + out[-400:])
    return float(m.group(1))


def scenario_perf(exe, cfg, seed) -> bool:
    print("== perf (200 awake lairs)")
    fc.ensure_layout(Path(fc.load_env()["FACTORIO_PATH"]), enable_mod=True)
    save = create_save(exe, cfg, "perf", seed + 2)
    with Server(exe, cfg, save, "perf") as rcon:
        rcon.cmd("/bd-dev-generate 20")
        wait_jobs(rcon)
        made = rcon.cmd("/bd-dev-spawn-grid 260 64")
        s = lairs_json(rcon)
        rcon.cmd("/server-save")
    awake = s["by_state"].get("awake", 0)
    print(f"  grid created {made.strip()} lairs, awake {awake}")
    active_save = SAVES / "perf-active.zip"
    active_save.write_bytes(save.read_bytes())
    with Server(exe, cfg, save, "perf-sleep") as rcon:
        rcon.cmd("/bd-dev-sleep-all")
        rcon.cmd("/server-save")
    t_active, t_sleep = bench(exe, cfg, active_save), bench(exe, cfg, save)
    delta = t_active - t_sleep
    print(f"  avg tick: active {t_active:.4f} ms, dormant {t_sleep:.4f} ms, overhead {delta:.4f} ms")
    return awake >= 200 and delta <= 0.05


def scenario_capture(exe, cfg, seed) -> bool:
    """Connects a windowed client to a server on the perf save and takes in-game screenshots."""
    print("== capture (windowed client)")
    save = SAVES / "perf-active.zip"
    if not save.exists():
        print("  run the perf scenario first"); return False
    client_data = DEV / "client-write-data"
    client_data.mkdir(parents=True, exist_ok=True)
    client_cfg = DEV / "config" / "client.ini"
    client_cfg.write_text("[path]\nread-data=__PATH__executable__/../../data\n"
                          f"write-data={client_data.as_posix()}\n", encoding="utf-8")
    out_dir = client_data / "script-output"
    for f in out_dir.glob("bd-m1-*.png"):
        f.unlink()
    server = Server(exe, cfg, save, "capture")
    with server as rcon:
        client = subprocess.Popen([str(exe), "-c", str(client_cfg), "--mod-directory", str(MODS),
                                   "--mp-connect", f"127.0.0.1:{server.game_port}"],
                                  stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env=client_env())
        try:
            for _ in range(2):
                rcon.cmd("/sc rcon.print('ack')")
            deadline = time.time() + 180
            while time.time() < deadline and "1" not in rcon.cmd("/sc rcon.print(#game.connected_players)"):
                time.sleep(2)
            time.sleep(8)
            rcon.cmd("/sc for _, s in pairs(game.surfaces) do s.peaceful_mode = true end")
            rcon.cmd("/bd-dev-chart 700")
            time.sleep(5)
            info = rcon.cmd("/sc rcon.print(#game.forces.player.find_chart_tags(game.surfaces[1]))")
            print("  chart tags / player:", info)
            shots = []
            for theme_index in range(6):
                lid = theme_index + 1
                rcon.cmd(f"/bd-dev-shot {lid} bd-m1-lair-{lid}.png 0")
                shots.append(f"bd-m1-lair-{lid}.png")
            rcon.cmd("/bd-dev-shot 3 bd-m1-night.png 0.5")
            rcon.cmd("/bd-dev-preview 3")
            time.sleep(2)
            rcon.cmd("/bd-dev-shot 3 bd-m1-preview.png 0 gui")
            time.sleep(10)
        finally:
            client.terminate()
            try:
                client.wait(timeout=30)
            except subprocess.TimeoutExpired:
                client.kill()
            # Steam may relaunch the client as a child process: stop anything using our client config.
            subprocess.run(["powershell", "-NoProfile", "-Command",
                            "Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -like '*"
                            + str(client_cfg) + "*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }"],
                           capture_output=True)
    got = sorted(p.name for p in out_dir.glob("bd-m1-*.png"))
    print("  screenshots:", got)
    return len(got) >= 8


# --- dungeon (M2) ---------------------------------------------------------------------
def client_env() -> dict:
    """Environment of a windowed test client. SteamAppId marks it as launched by Steam: otherwise the
    Steam API may answer "requires game restart" and hand the launch to Steam (user profile, no args)."""
    return {**os.environ, "SteamAppId": os.environ.get("FACTORIO_STEAM_APPID", "427520")}


def rjson(rcon: Rcon, command: str) -> dict:
    raw = rcon.cmd(command)
    start = raw.find("{")
    if start < 0:
        raise RuntimeError(f"unexpected {command} output: " + raw[:300])
    return json.loads(raw[start:raw.rfind("}") + 1])


def instances(rcon: Rcon) -> dict:
    return {i["id"]: i for i in rjson(rcon, "/bd-instances json").get("instances") or []}


def wait_ready(rcon: Rcon, ids, timeout: int = 300) -> dict:
    deadline = time.time() + timeout
    while time.time() < deadline:
        cur = instances(rcon)
        if all(i in cur and cur[i]["state"] != "generating" for i in ids):
            return cur
        time.sleep(1)
    raise TimeoutError(f"instances {ids} not ready")


def offline_gen_stats(n: int, tier: int) -> dict:
    rt = lua52.LuaRuntime(unpack_returned_tuples=True)
    rt.execute(f'package.path = "{(fc.MOD_SRC / "?.lua").as_posix()}"')
    acc, valid = rt.execute(f"""
      local hash = require("scripts.core.hash")
      local G = require("scripts.dungeon.gen.generate")
      local V = require("scripts.dungeon.gen.validate")
      local cfg = require("prototypes.config.dungeon")
      local acc, valid = 0, 0
      for seed = 1, {n} do
        local r = G.run({{ seed = seed * 7919 + {tier}, tier = {tier}, theme = "fungal_warren" }}, cfg)
        if V.result(r, cfg) then valid = valid + 1 end
        acc = hash.combine(acc, G.digest(r))
      end
      return acc, valid
    """)
    return {"digest": acc, "valid": valid}


def script_tick_ms(exe, cfg, save: Path, ticks: int = 900, runs: int = 3) -> tuple[list[float], float]:
    """Script time per tick (ms, minimum over `runs` benchmarks of the same save: removes machine
    noise, the game is deterministic) sorted from worst, and max whole update; tick 0 excluded."""
    best: dict[str, tuple[float, float]] = {}
    for _ in range(runs):
        code, out = fc.run(exe, cfg, ["--benchmark", str(save), "--benchmark-ticks", str(ticks),
                                      "--benchmark-verbose", "all"], 900)
        lines = [l for l in out.splitlines() if l.startswith("tick,") or re.match(r"^t\d+,", l)]
        if code != 0 or not lines:
            raise RuntimeError("verbose benchmark failed: " + out[-400:])
        head = lines[0].split(",")
        i_script, i_whole = head.index("scriptUpdate"), head.index("wholeUpdate")
        for l in lines[1:]:
            r = l.split(",")
            if r[0] == "t0":
                continue
            cur = (int(r[i_script]) / 1e6, int(r[i_whole]) / 1e6)
            prev = best.get(r[0])
            best[r[0]] = cur if prev is None else (min(prev[0], cur[0]), min(prev[1], cur[1]))
    return sorted((v[0] for v in best.values()), reverse=True), max(v[1] for v in best.values())


def scenario_dungeon(exe, cfg, seed) -> bool:
    print("== dungeon instances")
    fc.ensure_layout(Path(fc.load_env()["FACTORIO_PATH"]), enable_mod=True)
    save = create_save(exe, cfg, "dungeon", seed + 3)
    ok = True
    with Server(exe, cfg, save, "dungeon") as rcon:
        for _ in range(2):
            rcon.cmd("/sc rcon.print('ack')")
        rcon.cmd("/bd-dev-m6 affixes none")  # M6a lair affixes: checked by the m6a scenario
        rcon.cmd("/bd-dev-generate 32")
        s = wait_jobs(rcon)
        by_theme = {}
        for l in s["lairs"]:
            by_theme.setdefault(l[4], l[0])
        print(f"  {s['count']} lairs, one per theme: {by_theme}")
        # 1. pure generation inside the game == offline Lua 5.2
        g = rjson(rcon, "/bd-gen-stats 30 5")
        off = offline_gen_stats(30, 5)
        same = g["digest"] == off["digest"] and g["valid"] == 30 == off["valid"]
        print(f"  gen-stats in game {g['digest']} / offline {off['digest']}, valid {g['valid']}/30 -> {'same' if same else 'DIFFERENT'}")
        ok &= same
        # 2. one instance per theme, materialized exactly
        assert rjson(rcon, "/bd-dev-setting bd-max-instances 6")["value"] == 6
        t0 = time.time()
        ids = {}
        for theme, lair in by_theme.items():
            r = rjson(rcon, f"/bd-dev-instance create {lair}")
            ids[theme] = r["id"]
        cur = wait_ready(rcon, list(ids.values()))
        print(f"  {len(ids)} instances ready in {time.time() - t0:.0f}s")
        digests = {}
        for theme, iid in ids.items():
            c = rjson(rcon, f"/bd-dev-instance check {iid}")
            i = cur[iid]
            digests[theme] = c["digest"]
            print(f"  {theme:16} inst {iid}: {i['rooms']} rooms, {c['walk']} walk tiles (exp {c['expected_walk']}), "
                  f"out {c['out_of_map']}, lab {c['lab']}, wrong {c['wrong_floor']}, rocks {c['rocks']}/{c['expected_rocks']} "
                  f"(indestructible {c['indestructible_rocks']}), decoratives {c['decoratives']}, fx {c['fx']}, "
                  f"portal {c['portals']}, ready after {i['ready_tick'] - i['created_tick']} ticks -> {'OK' if c['ok'] else 'FAIL'}")
            ok &= bool(c["ok"])
        # 3. limit: fill up to 6 open instances with other lairs, the next one is refused
        others = [l[0] for l in s["lairs"] if l[0] not in by_theme.values()]
        made = [rjson(rcon, f"/bd-dev-instance create {lid}") for lid in others[:6 - len(ids)]]
        r = rjson(rcon, f"/bd-dev-instance create {others[6 - len(ids)]}")
        print(f"  {len(ids) + sum(1 for m in made if m.get('ok'))} open with max 6, one more: {r}")
        ok &= all(m.get("ok") for m in made) and r.get("ok") is False and r.get("why") == "limit"
        wait_ready(rcon, [m["id"] for m in made])
        # 4. lifetime: expire one, surface deleted on the next lifetime pass
        first_theme = next(iter(ids))
        iid = ids[first_theme]
        name = cur[iid]["surface"]
        rjson(rcon, f"/bd-dev-instance expire {iid}")
        time.sleep(3)
        gone = iid not in instances(rcon)
        surf = rcon.cmd(f"/sc rcon.print(game.get_surface('{name}') and 'present' or 'absent')").strip()
        print(f"  expired instance {iid}: record {'removed' if gone else 'KEPT'}, surface {surf}")
        ok &= gone and "absent" in surf
        # 5. same lair again: run 2, same plan
        lair = by_theme[first_theme]
        r = rjson(rcon, f"/bd-dev-instance create {lair}")
        cur = wait_ready(rcon, [r["id"]])
        same_plan = cur[r["id"]]["digest"] == digests[first_theme] and cur[r["id"]]["run"] == 2
        print(f"  lair {lair} again: run {cur[r['id']]['run']}, digest {'same' if same_plan else 'DIFFERENT'}")
        ok &= same_plan
        # 6. save while generating, resume after reload
        for i in list(instances(rcon)):
            rcon.cmd(f"/bd-dev-instance delete {i}")
        time.sleep(1)
        second = by_theme[list(by_theme)[1]]
        r = rjson(rcon, f"/bd-dev-instance create {second}")
        rcon.cmd("/server-save")
        time.sleep(2)
        resume_save, perf_save = SAVES / "dungeon-resume.zip", SAVES / "dungeon-gen.zip"
        resume_save.write_bytes(save.read_bytes())
        perf_save.write_bytes(save.read_bytes())
        resume_id, expect_digest = r["id"], digests[list(by_theme)[1]]
    print(f"  saved with instance {resume_id} still generating")
    with Server(exe, cfg, resume_save, "dungeon-reload") as rcon:
        cur = wait_ready(rcon, [resume_id])
        c = rjson(rcon, f"/bd-dev-instance check {resume_id}")
        resumed = c["ok"] and c["digest"] == expect_digest
        print(f"  after reload: {cur[resume_id]['state']}, check {'OK' if c['ok'] else 'FAIL'}, digest "
              f"{'same' if c['digest'] == expect_digest else 'DIFFERENT'}")
        ok &= resumed
    # 7. per-tick cost while a dungeon generates (save taken right after creation)
    # The first create_surface of a session costs ~5 ms once (the engine prepares the map-gen settings;
    # later surfaces ~0.4 ms): one tick may exceed the budget, every other tick must stay <= 2 ms.
    script, whole_ms = script_tick_ms(exe, cfg, perf_save)
    busy = [t for t in script if t > 0.05]
    print(f"  during generation (min of 3 runs per tick): {len(busy)} busy ticks, worst {script[0]:.2f} ms (first surface of the session), "
          f"next worst {script[1]:.2f} ms, median busy {busy[len(busy) // 2]:.2f} ms, max whole update {whole_ms:.2f} ms")
    ok &= script[0] <= FIRST_SURFACE_MS and script[1] <= 2.0
    return ok


def scenario_capture_dungeon(exe, cfg, seed) -> bool:
    """Windowed client: descends into one dungeon per theme, screenshots, exits, then checks that an
    offline character is brought back when its dungeon expires."""
    print("== capture-dungeon (windowed client)")
    src = SAVES / "perf-active.zip"
    if not src.exists():
        print("  run the perf scenario first"); return False
    save = SAVES / "capture-dungeon.zip"
    save.write_bytes(src.read_bytes())
    client_data = DEV / "client-write-data"
    client_data.mkdir(parents=True, exist_ok=True)
    client_cfg = DEV / "config" / "client.ini"
    client_cfg.write_text("[path]\nread-data=__PATH__executable__/../../data\n"
                          f"write-data={client_data.as_posix()}\n", encoding="utf-8")
    out_dir = client_data / "script-output"
    for f in list(out_dir.glob("bd-m2-*.png")) + list(out_dir.glob("bd-m3-*.png")):
        f.unlink()
    ok = True

    def kill_client(client):
        client.terminate()
        try:
            client.wait(timeout=30)
        except subprocess.TimeoutExpired:
            client.kill()
        subprocess.run(["powershell", "-NoProfile", "-Command",
                        "Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -like '*"
                        + str(client_cfg) + "*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }"],
                       capture_output=True)

    def where(rcon) -> str:
        return rcon.cmd("/sc local p = game.players[1] rcon.print(p and p.physical_surface.name or 'none')").strip()

    def wait_where(rcon, inside: bool, timeout: float = 8) -> str:
        """Teleports happen mid-beam (~1.35 s after the order): poll the player's surface."""
        deadline = time.time() + timeout
        name = where(rcon)
        while time.time() < deadline and name.startswith("bd-lair-") != inside:
            time.sleep(0.1)
            name = where(rcon)
        return name

    server = Server(exe, cfg, save, "capture-dungeon")
    with server as rcon:
        client = subprocess.Popen([str(exe), "-c", str(client_cfg), "--mod-directory", str(MODS),
                                   "--mp-connect", f"127.0.0.1:{server.game_port}"],
                                  stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env=client_env())
        try:
            for _ in range(2):
                rcon.cmd("/sc rcon.print('ack')")
            deadline = time.time() + 180
            while time.time() < deadline and "1" not in rcon.cmd("/sc rcon.print(#game.connected_players)"):
                time.sleep(2)
            time.sleep(8)
            # freeplay plays its crash-site intro to a new player: leave it to get the character back
            rcon.cmd("/sc local p = game.players[1] if p.controller_type == defines.controllers.cutscene then p.exit_cutscene() end")
            time.sleep(2)
            assert rjson(rcon, "/bd-dev-setting bd-max-instances 8")["value"] == 8
            # the save has awake lairs with guards: peaceful mode alone does not calm the worms already
            # placed, so a cease-fire is added to keep the test character alive near entrances
            rcon.cmd("/sc for _, s in pairs(game.surfaces) do s.peaceful_mode = true end "
                     "game.forces.enemy.set_cease_fire('player', true) game.forces.player.set_cease_fire('enemy', true) "
                     "local b = game.forces['bd-brood'] if b then b.set_cease_fire('player', true) end")
            s = lairs_json(rcon)
            s_lairs = s["lairs"]
            by_theme = {}
            for l in s["lairs"]:
                by_theme.setdefault(l[4], l[0])
            print(f"  one lair per theme: {by_theme}")
            last = None
            for n, (theme, lair) in enumerate(sorted(by_theme.items())):
                rcon.cmd(f"/bd-dev-shot {lair} bd-m2-{n}-entrance.png 0")
                rcon.cmd(f"/bd-dev-shot {lair} bd-m2-{n}-entrance-night.png 0.5")
                r = rjson(rcon, f"/bd-dev-enter {lair}")
                if not r.get("ok"):
                    print(f"  {theme}: cannot enter lair {lair}: {r}"); ok = False; continue
                if n == 0:
                    time.sleep(0.3)
                    rcon.cmd("/bd-dev-dshot bd-m2-descent.png 1 gui")
                wait_ready(rcon, [r["id"]])
                if n == 0:  # beam teleport: first half on the character, then the character in the arrival beam
                    time.sleep(0.4)
                    rcon.cmd(f"/bd-dev-dshot bd-m2-{n}-{theme}-depart.png 1")
                inside = wait_where(rcon, True)
                if n == 0:
                    rcon.cmd(f"/bd-dev-dshot bd-m2-{n}-{theme}-arrive.png 1")
                time.sleep(1.5)
                rcon.cmd(f"/bd-dev-dshot bd-m2-{n}-{theme}.png 0.5")
                rcon.cmd(f"/bd-dev-dshot bd-m2-{n}-{theme}-map.png 0.1")
                if n == 0:  # arrival effect over (~2.5 s): portal loop alone, close up
                    time.sleep(2)
                    rcon.cmd(f"/bd-dev-dshot bd-m2-{n}-{theme}-close.png 1")
                # M3: populated room around an elite, then a Brood Cache
                rjson(rcon, f"/bd-dev-pop activate {r['id']} all")
                time.sleep(2)
                g = rjson(rcon, f"/bd-dev-pop goto {r['id']}")
                time.sleep(0.5)
                rcon.cmd(f"/bd-dev-dshot bd-m3-{n}-{theme}-room.png 0.7")
                if rjson(rcon, f"/bd-dev-pop goto-cache {r['id']}").get("ok"):
                    time.sleep(0.5)
                    rcon.cmd(f"/bd-dev-dshot bd-m3-{n}-{theme}-cache.png 1")
                time.sleep(1)
                amb = "/sc __brood-delve__ local a = storage.ambient[1] local s = game.players[1].physical_surface_index " \
                      "rcon.print(a and (a.surface == s and 'on' or 'stale') or 'off')"
                amb_in = rcon.cmd(amb).strip()  # 1.0.1: theme ambience loop running for this surface
                out = rjson(rcon, "/bd-dev-exit")
                still = where(rcon)  # the exit waits for the beam: still inside right after the order
                back = wait_where(rcon, False)
                time.sleep(1.2)
                amb_out = rcon.cmd(amb).strip()
                ok &= still.startswith("bd-lair-")
                good = inside.startswith("bd-lair-") and out.get("ok") and back == "nauvis" \
                    and amb_in == "on" and amb_out == "off"
                print(f"  {theme:16} ambience inside '{amb_in}', after exit '{amb_out}'")
                print(f"  {theme:16} lair {lair}: inside '{inside}', exit -> '{back}' {'OK' if good else 'FAIL'}")
                ok &= bool(good)
                last = (lair, r["id"])
            # offline evacuation: enter, disconnect, expire, character must be back on nauvis
            lair, _ = last
            r = rjson(rcon, f"/bd-dev-enter {lair}")
            wait_ready(rcon, [r["id"]])
            before = wait_where(rcon, True)
            unit = rcon.cmd("/sc rcon.print(game.players[1].character.unit_number)").strip()
            rcon.cmd("/sc game.players[1].insert({ name = 'iron-gear-wheel', count = 37 })")
            time.sleep(2)
        finally:
            kill_client(client)
        deadline = time.time() + 90
        online = "?"
        while time.time() < deadline:
            online = rcon.cmd("/sc rcon.print(#game.connected_players)").strip()
            if online == "0":
                break
            time.sleep(2)
        world = rcon.cmd("/sc local n = 0 for _, s in pairs(game.surfaces) do n = n + s.count_entities_filtered({ type = 'character' }) end rcon.print(n)").strip()
        rjson(rcon, f"/bd-dev-instance expire {r['id']}")
        time.sleep(3)
        gone = r["id"] not in instances(rcon)
        good = before.startswith("bd-lair-") and online == "0" and gone
        print(f"  offline: inside '{before}', players online {online}, characters in the world {world}, "
              f"dungeon deleted {gone} {'OK' if good else 'FAIL'}")
        ok &= good
        client = subprocess.Popen([str(exe), "-c", str(client_cfg), "--mod-directory", str(MODS),
                                   "--mp-connect", f"127.0.0.1:{server.game_port}"],
                                  stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env=client_env())
        try:
            deadline = time.time() + 180
            while time.time() < deadline and "1" not in rcon.cmd("/sc rcon.print(#game.connected_players)"):
                time.sleep(2)
            time.sleep(5)
            back = rcon.cmd(f"/sc local p = game.players[1] local c = p.character "
                            f"rcon.print(p.physical_surface.name .. ' ' .. tostring(c and c.unit_number) .. ' gears=' .. "
                            f"p.get_item_count('iron-gear-wheel') .. ' pos=' .. math.floor(p.physical_position.x) .. ',' .. math.floor(p.physical_position.y))").strip()
            rcon.cmd("/bd-dev-dshot bd-m2-reconnected.png 1")
            time.sleep(2)
        finally:
            kill_client(client)
        lx, ly = next((l[1], l[2]) for l in s_lairs if l[0] == lair)
        m = re.search(r"pos=(-?\d+),(-?\d+)", back)
        dist = ((int(m.group(1)) - lx) ** 2 + (int(m.group(2)) - ly) ** 2) ** 0.5 if m else 1e9
        good = back.startswith(f"nauvis {unit} gears=37") and dist <= 40
        print(f"  reconnected: '{back}', {dist:.0f} tiles from lair {lair} at ({lx:.0f},{ly:.0f}) {'OK' if good else 'FAIL'}")
        ok &= good
    got = sorted(p.name for p in out_dir.glob("bd-m2-*.png"))
    print(f"  screenshots ({len(got)}):", got)
    return ok and len(got) >= 20


def scenario_population(exe, cfg, seed) -> bool:
    """M3: per theme, plan validated in game, every room woken, spawns on floor tiles of the theme and on
    the dungeon force, labels on elites, rooms cleared after kills; elite affixes; per-tick cost of a
    tier-10 dungeon while it plans its population and while every room spawns."""
    print("== population")
    fc.ensure_layout(Path(fc.load_env()["FACTORIO_PATH"]), enable_mod=True)
    save = create_save(exe, cfg, "population", seed + 5)
    ok = True
    with Server(exe, cfg, save, "population") as rcon:
        for _ in range(2):
            rcon.cmd("/sc rcon.print('ack')")
        rcon.cmd("/bd-dev-m6 affixes none")  # M6a lair affixes: checked by the m6a scenario
        rcon.cmd("/bd-dev-generate 32")
        s = wait_jobs(rcon)
        by_theme = {}
        for l in s["lairs"]:
            by_theme.setdefault(l[4], l[0])
        assert rjson(rcon, "/bd-dev-setting bd-max-instances 8")["value"] == 8
        for n, (theme, lair) in enumerate(sorted(by_theme.items())):
            tier = [2, 4, 6, 8, 10, 3][n % 6]
            rcon.cmd(f"/sc __brood-delve__ storage.lairs[{lair}].tier = {tier}")
            r = rjson(rcon, f"/bd-dev-instance create {lair}")
            iid = r["id"]
            wait_ready(rcon, [iid])
            p = rjson(rcon, f"/bd-dev-pop plan {iid}")
            rjson(rcon, f"/bd-dev-pop activate {iid} all")
            deadline = time.time() + 60
            c = rjson(rcon, f"/bd-dev-pop check {iid}")
            while time.time() < deadline and (c["queue"] > 0 or c["spawned"] < c["planned"]):
                time.sleep(0.5)
                c = rjson(rcon, f"/bd-dev-pop check {iid}")
            good = (p["ok"] and p["placed_caches"] == p["caches"] and c["spawned"] == c["planned"] == p["spawns"]
                    and c["off_floor"] == 0 and c["wrong_force"] == 0 and c["labels"] == c["elites"]
                    and c["peaceful"] is False)
            k = rjson(rcon, f"/bd-dev-pop kill {iid} all")
            time.sleep(1)
            c2 = rjson(rcon, f"/bd-dev-pop check {iid}")
            all_cleared = c2["states"].get("cleared", 0) == p["rooms"] and c2["alive"] == 0
            good &= all_cleared
            print(f"  {theme:16} tier {tier:2} inst {iid}: plan {p['spent']}/{p['budget']} threat, {p['spawns']} spawns, "
                  f"{p['caches']} caches (placed {p['placed_caches']}), valid {p['ok']}; spawned {c['spawned']}, "
                  f"entities {c['entities']}, off floor {c['off_floor']} {c.get('off_names') or ''}, wrong force {c['wrong_force']}, elites {c['elites']} "
                  f"(labels {c['labels']}), evolution {c['evolution']:.2f}, peaceful {c['peaceful']}; killed {k['killed']}, "
                  f"rooms cleared {c2['states'].get('cleared', 0)}/{p['rooms']} -> {'OK' if good else 'FAIL'}")
            ok &= bool(good)
            last = iid
        a = rjson(rcon, f"/bd-dev-pop affixes {last}")
        good = (a["shielded"]["after"] >= a["shielded"]["before"] and a["shielded"]["shield_left"] < 1e9
                and a["splitter"]["children"] == 2 and a["molten"]["flames"] >= 1 and a["commander"]["sticker"] >= 1
                and a["vampiric"]["after"] > a["vampiric"]["before"] and a["labels"] >= 3)
        print(f"  affixes: {a} -> {'OK' if good else 'FAIL'}")
        ok &= bool(good)
        for i in list(instances(rcon)):
            rcon.cmd(f"/bd-dev-instance delete {i}")
        time.sleep(1)
        # per-tick cost: a tier-10 dungeon generating + planning, then every room spawning
        lair = by_theme["chitin_depths"]
        rcon.cmd(f"/sc __brood-delve__ storage.lairs[{lair}].tier = 10")
        r = rjson(rcon, f"/bd-dev-instance create {lair}")
        rcon.cmd("/server-save")
        time.sleep(2)
        gen_save = SAVES / "population-gen.zip"
        gen_save.write_bytes(save.read_bytes())
        wait_ready(rcon, [r["id"]])
        rjson(rcon, f"/bd-dev-pop activate {r['id']} all")
        rcon.cmd("/server-save")
        time.sleep(2)
        spawn_save = SAVES / "population-spawn.zip"
        spawn_save.write_bytes(save.read_bytes())
    script, whole = script_tick_ms(exe, cfg, gen_save, ticks=1500)
    print(f"  tier 10 generation + planning: worst {script[0]:.2f} ms (first surface of the session), next {script[1]:.2f} ms")
    ok &= script[0] <= FIRST_SURFACE_MS and script[1] <= 2.0
    script, whole = script_tick_ms(exe, cfg, spawn_save, ticks=300)
    busy = [t for t in script if t > 0.05]
    print(f"  tier 10 all rooms spawning: {len(busy)} busy ticks, worst {script[0]:.2f} ms, median busy "
          f"{busy[len(busy) // 2] if busy else 0:.2f} ms, max whole update {whole:.2f} ms")
    ok &= script[0] <= 2.0
    return ok


def scenario_death(exe, cfg, seed) -> bool:
    """M3 with a windowed client: open a cache (loot in the satchel), die (Echo Cache with gear and
    satchel, respawn at home), next run of the lair (Echo Cache at the same spot), take it back, leave
    through the portal (satchel secured)."""
    print("== death (windowed client)")
    src = SAVES / "perf-active.zip"
    if not src.exists():
        print("  run the perf scenario first"); return False
    save = SAVES / "death.zip"
    save.write_bytes(src.read_bytes())
    client_data = DEV / "client-write-data"
    client_data.mkdir(parents=True, exist_ok=True)
    client_cfg = DEV / "config" / "client.ini"
    client_cfg.write_text("[path]\nread-data=__PATH__executable__/../../data\n"
                          f"write-data={client_data.as_posix()}\n", encoding="utf-8")
    ok = True

    def where(rcon) -> str:
        return rcon.cmd("/sc local p = game.players[1] rcon.print(p and p.physical_surface.name or 'none')").strip()

    def wait_where(rcon, inside: bool, timeout: float = 20) -> str:
        deadline = time.time() + timeout
        name = where(rcon)
        while time.time() < deadline and name.startswith("bd-lair-") != inside:
            time.sleep(0.2)
            name = where(rcon)
        return name

    def count(rcon, item: str) -> int:
        return int(rcon.cmd(f"/sc local c = game.players[1].character rcon.print(c and c.get_item_count('{item}') or -1)").strip())

    server = Server(exe, cfg, save, "death")
    with server as rcon:
        client = subprocess.Popen([str(exe), "-c", str(client_cfg), "--mod-directory", str(MODS),
                                   "--mp-connect", f"127.0.0.1:{server.game_port}"],
                                  stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env=client_env())
        try:
            for _ in range(2):
                rcon.cmd("/sc rcon.print('ack')")
            deadline = time.time() + 180
            while time.time() < deadline and "1" not in rcon.cmd("/sc rcon.print(#game.connected_players)"):
                time.sleep(2)
            time.sleep(8)
            rcon.cmd("/sc local p = game.players[1] if p.controller_type == defines.controllers.cutscene then p.exit_cutscene() end")
            time.sleep(2)
            rcon.cmd("/sc game.forces.enemy.set_cease_fire('player', true) game.forces.player.set_cease_fire('enemy', true) "
                     "local b = game.forces['bd-brood'] if b then b.set_cease_fire('player', true) end")
            lair = lairs_json(rcon)["lairs"][0][0]
            rcon.cmd(f"/sc __brood-delve__ storage.lairs[{lair}].tier = 3")
            r = rjson(rcon, f"/bd-dev-enter {lair}")
            wait_ready(rcon, [r["id"]])
            inside = wait_where(rcon, True)
            iid = r["id"]
            c = rjson(rcon, f"/bd-dev-pop cache {iid}")
            loot = {i["name"]: i["count"] for i in c["items"]}
            sat = {i["name"]: i["count"] for i in c["satchel"]}
            # the satchel holds the cache loot, plus coins (M6a) and schematics (M7) from the same opening
            # coins go straight to the inventory (M6a), not to the satchel
            has = lambda bag: all(bag.get(k, 0) >= v for k, v in loot.items() if k != "coin")
            good = c["ok"] and len(loot) > 0 and has(sat) and c["again"] is False
            print(f"  inside '{inside}', cache {c.get('id')}: {loot}, satchel {sat}, holds the loot {has(sat)}, second open refused "
                  f"{c['again'] is False} -> {'OK' if good else 'FAIL'}")
            ok &= bool(good)
            rcon.cmd("/sc game.players[1].insert({ name = 'iron-gear-wheel', count = 37 })")
            gears = count(rcon, "iron-gear-wheel")
            rcon.cmd("/sc game.players[1].character.die()")
            time.sleep(0.5)
            rcon.cmd("/sc game.players[1].ticks_to_respawn = 60")
            deadline = time.time() + 30
            while time.time() < deadline and count(rcon, "iron-gear-wheel") < 0:
                time.sleep(0.5)
            time.sleep(1)
            home = where(rcon)
            e = rjson(rcon, f"/bd-dev-pop echo {lair}")["echoes"]
            sat_after = rjson(rcon, "/bd-dev-pop satchel")["items"]
            esat = {i["name"]: i["count"] for i in (e[0]["satchel"] if e else [])}
            good = (home == "nauvis" and len(e) == 1 and e[0]["items"] > 0 and esat == sat and not sat_after
                    and e[0].get("entity") and count(rcon, "iron-gear-wheel") == 0)
            print(f"  died: respawned on '{home}', echo {e[0] if e else None}, satchel now {sat_after} -> {'OK' if good else 'FAIL'}")
            ok &= bool(good)
            # next run of the same lair: the dungeon is deleted, a new one restores the echo at the same spot
            rjson(rcon, f"/bd-dev-instance expire {iid}")
            deadline = time.time() + 20
            while time.time() < deadline and iid in instances(rcon):
                time.sleep(0.5)
            r = rjson(rcon, f"/bd-dev-enter {lair}")
            wait_ready(rcon, [r["id"]])
            wait_where(rcon, True)
            iid2 = r["id"]
            w = rjson(rcon, f"/bd-dev-pop where {iid2}")
            e2 = rjson(rcon, f"/bd-dev-pop echo {lair}")["echoes"]
            ent = e2[0].get("entity") if e2 else None
            exp = (w["ox"] + e[0]["gx"], w["oy"] + e[0]["gy"]) if e else (0, 0)
            near = ent and abs(ent["x"] - exp[0]) <= 8 and abs(ent["y"] - exp[1]) <= 8
            print(f"  run 2 (inst {iid2}): echo at {ent and (round(ent['x'], 1), round(ent['y'], 1))}, expected near "
                  f"{exp} -> {'OK' if near else 'FAIL'}")
            ok &= bool(near)
            g = rjson(rcon, f"/bd-dev-pop goto {iid2} echo")
            time.sleep(2.5)  # arrival beam over
            rcon.cmd("/bd-dev-dshot bd-m3-echo.png 1")
            t = rjson(rcon, f"/bd-dev-pop take {iid2}")
            tsat = {i["name"]: i["count"] for i in t.get("satchel", [])}
            good = t.get("ok") and tsat == sat and count(rcon, "iron-gear-wheel") == gears
            left = rjson(rcon, f"/bd-dev-pop echo {lair}")["echoes"]
            print(f"  taken back: gears {count(rcon, 'iron-gear-wheel')}/{gears}, satchel back {tsat == sat} ({tsat}), echoes left {len(left)} "
                  f"-> {'OK' if good and not left else 'FAIL'}")
            ok &= bool(good) and not left
            name, n = next((k, v) for k, v in loot.items() if k != "coin")
            before = count(rcon, name)
            rjson(rcon, "/bd-dev-exit")
            back = wait_where(rcon, False)
            time.sleep(0.5)
            after = count(rcon, name)
            sat_end = rjson(rcon, "/bd-dev-pop satchel")["items"]
            good = back == "nauvis" and not sat_end and after >= before + n
            print(f"  exit -> '{back}': {name} {before} -> {after} (+{n} expected), satchel empty {not sat_end} -> {'OK' if good else 'FAIL'}")
            ok &= bool(good)
        finally:
            client.terminate()
            try:
                client.wait(timeout=30)
            except subprocess.TimeoutExpired:
                client.kill()
            subprocess.run(["powershell", "-NoProfile", "-Command",
                            "Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -like '*"
                            + str(client_cfg) + "*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }"],
                           capture_output=True)
    return ok


def xp_total(level: int, xp: float, x0: float = 100, exp: float = 1.6) -> float:
    """Total xp earned for (level, progress), with the curve of prototypes/config/rpg.lua."""
    return sum(int(x0 * l ** exp) for l in range(1, level)) + xp


def scenario_rpg(exe, cfg, seed) -> bool:
    """M4 with a windowed client: xp and levels, talents -> exact character modifiers, 100 random
    respec / respawn / surface / foreign-mod cycles without drift, scripted damage applied once,
    kill xp (character, factory turret excluded), then in a dungeon: teleport shield, Cartographer,
    drones, mask (ignored by a live room, broken by an attack), charm (force, follow, fight),
    room-clear xp, recall once per descent; handler cost; screenshots."""
    import random
    print("== rpg (windowed client)")
    src = SAVES / "perf-active.zip"
    if not src.exists():
        print("  run the perf scenario first"); return False
    save = SAVES / "rpg.zip"
    save.write_bytes(src.read_bytes())
    client_data = DEV / "client-write-data"
    client_data.mkdir(parents=True, exist_ok=True)
    client_cfg = DEV / "config" / "client.ini"
    client_cfg.write_text("[path]\nread-data=__PATH__executable__/../../data\n"
                          f"write-data={client_data.as_posix()}\n", encoding="utf-8")
    ok = True

    def check(label: str, good: bool, detail: str = "") -> None:
        nonlocal ok
        print(f"  {label}: {detail} -> {'OK' if good else 'FAIL'}")
        ok &= bool(good)

    def dev(cmd: str) -> dict:
        return rjson(rcon, "/bd-dev-rpg " + cmd)

    def where() -> str:
        return rcon.cmd("/sc local p = game.players[1] rcon.print(p and p.physical_surface.name or 'none')").strip()

    def wait_where(inside: bool, timeout: float = 20) -> str:
        deadline = time.time() + timeout
        name = where()
        while time.time() < deadline and name.startswith("bd-lair-") != inside:
            time.sleep(0.1)
            name = where()
        return name

    def mods_match(st: dict, foreign: dict) -> tuple[bool, str]:
        bad = []
        for m, v in st["mods"].items():
            want = foreign.get(m, 0) + st["target"].get(m, 0)
            if abs(v - want) > 1e-6:
                bad.append(f"{m} {v} != {want}")
        return not bad, "; ".join(bad)

    server = Server(exe, cfg, save, "rpg")
    with server as rcon:
        client = subprocess.Popen([str(exe), "-c", str(client_cfg), "--mod-directory", str(MODS),
                                   "--mp-connect", f"127.0.0.1:{server.game_port}"],
                                  stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env=client_env())
        try:
            for _ in range(2):
                rcon.cmd("/sc rcon.print('ack')")
            deadline = time.time() + 180
            while time.time() < deadline and "1" not in rcon.cmd("/sc rcon.print(#game.connected_players)"):
                time.sleep(2)
            time.sleep(8)
            rcon.cmd("/sc local p = game.players[1] if p.controller_type == defines.controllers.cutscene then p.exit_cutscene() end")
            time.sleep(2)
            rcon.cmd("/sc game.forces.enemy.set_cease_fire('player', true) game.forces.player.set_cease_fire('enemy', true)")

            # 1. xp and levels
            st = dev("state")
            need = 100 + int(100 * 2 ** 1.6)
            g = dev(f"grant {need + 5}")
            check("xp", st["level"] == 1 and g["levels"] == 2 and g["state"]["level"] == 3
                  and abs(g["state"]["xp"] - 5) < 1e-6 and g["state"]["points"] == 2,
                  f"level 1 -> {g['state']['level']}, xp {g['state']['xp']}, points {g['state']['points']}")
            g = dev("grant 100000000")
            check("level cap", g["state"]["level"] == 60 and g["state"]["points"] == 65 and g["state"]["xp"] == 0,
                  f"level {g['state']['level']}, points {g['state']['points']}")
            # back below the cap so that the xp checks below can gain (level 40 = 43 points, enough for the builds)
            rcon.cmd("/sc __brood-delve__ local p = storage.players[1] p.level, p.xp = 40, 0")

            # 2. talents -> exact modifiers
            for node, n in [("grit", 5), ("firepower", 5), ("juggernaut", 1), ("fleetfoot", 5), ("deep_pockets", 3),
                            ("long_arm", 3), ("field_forge", 3), ("scavenger", 3)]:
                r = dev(f"talent {node} {n}")
            st = r["state"]
            m = st["mods"]
            exp = {"character_health_bonus": 5 * 40 + 125, "character_running_speed_modifier": 0.25 - 0.15,
                   "character_inventory_slots_bonus": 15, "character_build_distance_bonus": 6,
                   "character_reach_distance_bonus": 6, "character_crafting_speed_modifier": 0.6,
                   "character_item_pickup_distance_bonus": 3, "character_loot_pickup_distance_bonus": 3}
            bad = [k for k, v in exp.items() if abs(m[k] - v) > 1e-6]
            check("talents -> modifiers", not bad and st["satchel"] == 70 and st["max_health"] == 250 + 325,
                  f"{ {k: m[k] for k in exp} }, satchel {st['satchel']}, max health {st['max_health']}"
                  + (f", wrong {bad}" if bad else ""))
            r = dev("talent glass_cannon")
            check("keystone exclusive", r["results"] == ["exclusive"], str(r["results"]))
            # Juggernaut alone: negative running speed; Glass Cannon: +30 % damage taken
            dev("respec")
            rcon.cmd("/sc __brood-delve__ storage.players[1].talents = { juggernaut = 1 }")
            st = dev("respawn")
            rcon.cmd("/sc __brood-delve__ storage.players[1].talents = { glass_cannon = 1 }")
            dev("respawn")
            h = dev("hurt 20")
            want = h["before"] - h["dealt"] * 1.3
            check("negative speed, damage taken", abs(st["mods"]["character_running_speed_modifier"] + 0.15) < 1e-6
                  and abs(h["after"] - want) < 1e-3,
                  f"juggernaut alone speed {st['mods']['character_running_speed_modifier']}, glass cannon health "
                  f"{h['before']} -> {h['after']} (expected {want:.2f})")
            dev("respec")

            # 3. 100 random cycles without drift
            rng = random.Random(seed)
            foreign: dict = {}
            rcon.cmd("/sc if not game.surfaces['bd-rpg-test'] then game.create_surface('bd-rpg-test') end")
            nodes = ["grit", "fleetfoot", "long_arm", "field_forge", "scavenger", "deep_pockets", "firepower",
                     "juggernaut", "glass_cannon"]
            mods = list(exp)
            fails, kinds = [], {}
            for i in range(100):
                k = rng.choice(["respec", "respawn", "surface", "talent", "talent", "foreign"])
                kinds[k] = kinds.get(k, 0) + 1
                if k == "respec":
                    st = dev("respec")["state"]
                elif k == "respawn":
                    st = dev("respawn")
                    foreign = {}
                elif k == "surface":
                    rcon.cmd("/sc local p = game.players[1] p.teleport({0, 0}, 'bd-rpg-test')")
                    rcon.cmd("/sc local p = game.players[1] p.teleport(game.surfaces.nauvis.find_non_colliding_position('character', {0, 0}, 50, 1), 'nauvis')")
                    st = dev("state")
                elif k == "talent":
                    st = dev(f"talent {rng.choice(nodes)}")["state"]
                else:
                    mod, d = rng.choice(mods), rng.randint(0, 3)  # another mod adds its share
                    if mod == "character_health_bonus":
                        d *= 10
                    foreign[mod] = foreign.get(mod, 0) + d
                    st = dev(f"foreign {mod} {d}")
                good, why = mods_match(st, foreign)
                if not good:
                    fails.append(f"#{i} {k}: {why}")
            check("100 cycles without drift", not fails, f"{kinds}" + (f", first failures {fails[:3]}" if fails else ""))
            rcon.cmd("/sc game.delete_surface('bd-rpg-test')")
            # a foreign share survives a refresh
            st = dev("respawn")
            st = dev("foreign character_running_speed_modifier 0.5")
            st = dev("respec")["state"]
            check("other mod keeps its share", abs(st["mods"]["character_running_speed_modifier"] - 0.5) < 1e-6,
                  f"running speed after respec {st['mods']['character_running_speed_modifier']}")
            dev("respawn")

            # 4. scripted damage, applied once
            dev("respec")
            dev("talent firepower 5")
            h = dev("hit small-biter 10")
            want = h["before"] - h["dealt"] * 1.4
            check("damage +40 %", abs(h["after"] - want) < 1e-3 and h["calls"] == 1,
                  f"health {h['before']} -> {h['after']} (expected {want:.3f}), extra calls {h['calls']}")
            dev("talent executioner 3")
            h = dev("hit medium-biter 10 elite")
            want = h["before"] - h["dealt"] * (1 + 0.4 + 0.45)
            check("damage vs elite +85 %", abs(h["after"] - want) < 1e-3 and h["calls"] == 1,
                  f"health {h['before']} -> {h['after']} (expected {want:.3f}), extra calls {h['calls']}")
            b = rjson(rcon, "/bd-dev-rpg bench 2000")
            print(f"  handler cost: 2000 hits, handler off {b['base']}, on {b['with']}")

            # 5. kill xp: character yes, factory turret no
            k = dev("kill small-biter")
            got = xp_total(**k["after"]) - xp_total(**k["before"])
            check("kill xp (character)", abs(got - k["expected"]) < 1e-6, f"+{got:.3f} (expected {k['expected']:.3f})")
            k = dev("kill small-biter turret")
            got = xp_total(**k["after"]) - xp_total(**k["before"])
            check("kill xp (factory turret)", got == 0, f"+{got}")

            # 6. dungeon build: Artificer drones, Xenologist mask + charm, Pathfinder Cartographer + Escape Artist
            dev("respec")
            # xenologist keystone needs 10 points in the tree: mask 3 + charm 3 + mutagenesis 3 + decipher 1
            for node, n in [("firepower", 5), ("grit", 3), ("overwatch", 5), ("field_forge", 3), ("long_arm", 2),
                            ("drone_swarm", 1), ("pheromone_mask", 3), ("charm", 3), ("mutagenesis", 3), ("decipher", 1),
                            ("apex_predator", 1),
                            ("fleetfoot", 5), ("deep_pockets", 3), ("scavenger", 3), ("cartographer", 1),
                            ("escape_artist", 1)]:
                r = dev(f"talent {node} {n}")
                if any(x != "ok" for x in r["results"]):
                    check(f"talent {node}", False, str(r["results"]))
            st = r["state"]
            check("build", st["flags"].get("drones") and st["flags"].get("apex") and st["flags"].get("recall")
                  and st["flags"].get("reveal") and st["val"].get("companions") == 3, f"{st['flags']}, points left {st['points']}")
            lair = lairs_json(rcon)["lairs"][0][0]
            rcon.cmd(f"/sc __brood-delve__ storage.lairs[{lair}].tier = 2")
            r = rjson(rcon, f"/bd-dev-enter {lair}")
            iid = r["id"]
            wait_ready(rcon, [iid])
            inside = wait_where(True)
            st = dev("state")
            check("teleport shield", inside.startswith("bd-lair-") and st["destructible"] is False,
                  f"on '{inside}', destructible {st['destructible']}")
            time.sleep(2.5)
            st = dev("state")
            check("teleport shield ends", st["destructible"] is True, f"destructible {st['destructible']}")
            charted = rcon.cmd(f"/sc __brood-delve__ local inst = storage.instances[{iid}] local s = game.players[1].physical_surface "
                               "local n, t = 0, 0 for _, room in ipairs(inst.layout.rooms) do t = t + 1 "
                               "local x, y = inst.ox * 32 + room.x * 32 + 16, inst.oy * 32 + room.y * 32 + 16 "
                               "if game.forces.player.is_chunk_charted(s, {math.floor(x / 32), math.floor(y / 32)}) then n = n + 1 end end "
                               "rcon.print(n .. '/' .. t)").strip()
            a, t = charted.split("/")
            check("Cartographer", a == t and int(t) > 0, f"rooms charted {charted}")
            d = dev("drones")
            check("drones", d["drones"] == 2 and d["owned"] == 2, str(d))

            # 7. mask: a live room ignores the masked player; an attack breaks it
            rjson(rcon, f"/bd-dev-pop activate {iid} all")
            time.sleep(1.5)
            m = dev("mask")
            g = rjson(rcon, f"/bd-dev-pop goto {iid}")
            hp0 = m["state"]["health"]
            time.sleep(4)
            st = dev("state")
            near = int(rcon.cmd("/sc local c = game.players[1].character rcon.print(#c.surface.find_entities_filtered({ position = c.position, radius = 12, force = 'bd-brood' }))").strip())
            check("masked in a live room", m["ok"] and g.get("ok") and st["destructible"] is False and st["health"] == hp0 and near > 0,
                  f"enemies within 12 tiles {near}, health {hp0} -> {st['health']}")
            rcon.cmd("/sc game.players[1].clear_console()")
            rcon.cmd("/bd-dev-dshot bd-m4-mask.png 1 gui")
            dev("hit small-biter 1")
            st = dev("state")
            check("attack breaks the mask", st["destructible"] is True, f"destructible {st['destructible']}")

            # 8. charm: force, follow, fight (the brood ignores the player meanwhile, not the companion)
            rcon.cmd("/sc local b = game.forces['bd-brood'] b.set_cease_fire('player', true) game.forces.player.set_cease_fire(b, true)")
            c = dev("charm")
            check("charm", c.get("ok") and c.get("force") == "bd-thralls" and c["state"]["companions"] == 1,
                  f"force {c.get('force')}, companions {c.get('state', {}).get('companions')}")
            uid = c.get("unit")

            # 9. room-clear xp: every room killed in one tick (no kill credit: no cause); the companion stays
            before = dev("state")
            rooms = json.loads(rcon.cmd(f"/sc __brood-delve__ local inst = storage.instances[{iid}] local out = {{}} "
                                        "for id, r in pairs(inst.pop.rooms) do out[#out + 1] = { state = r.state, spent = r.plan.spent, n = #r.plan.spawns } end "
                                        "rcon.print(helpers.table_to_json({ rooms = out, all = inst.pop.all_cleared or false, tier = inst.tier }))"))
            bx = rjson(rcon, f"/bd-dev-m8 boss_xp {iid}")
            rjson(rcon, f"/bd-dev-pop kill {iid} all")
            after = dev("state")
            open_threat = sum(r["spent"] for r in rooms["rooms"] if r["n"] > 0 and r["state"] != "cleared")
            all_threat = sum(r["spent"] for r in rooms["rooms"] if r["n"] > 0)
            # room / dungeon clear xp times the lair affixes' xp_mult (M6a), plus the boss kill xp (M6b)
            want = (0.5 * open_threat + (0 if rooms["all"] else 0.1 * rooms["tier"] * all_threat)) * bx["xp_mult"] + bx["xp"]
            got = xp_total(after["level"], after["xp"]) - xp_total(before["level"], before["xp"])
            cleared = rcon.cmd(f"/sc __brood-delve__ rcon.print(tostring(storage.instances[{iid}].pop.all_cleared))").strip()
            check("room + dungeon clear xp", cleared == "true" and abs(got - want) < 1e-3,
                  f"+{got:.2f} (expected {want:.2f}), all cleared {cleared}")


            # 10. the companion follows, then fights a biter
            def thrall_dist() -> float:
                return float(rcon.cmd(f"/sc __brood-delve__ local th = storage.thralls[{uid}] local c = game.players[1].character "
                                      "if not (th and th.entity.valid) then rcon.print(-1) return end local u = th.entity "
                                      "rcon.print(((u.position.x - c.position.x) ^ 2 + (u.position.y - c.position.y) ^ 2) ^ 0.5)").strip())
            if uid:
                rcon.cmd("/sc local c = game.players[1].character "
                         "local p = c.surface.find_non_colliding_position('character', { c.position.x + 20, c.position.y }, 10, 0.5) "
                         "if p then c.teleport(p) end")
                d0 = thrall_dist()
                time.sleep(5)
                d1 = thrall_dist()
                check("companion follows", d0 > 10 and 0 <= d1 < d0 - 5, f"distance {d0:.1f} -> {d1:.1f}")
                hp = rcon.cmd(f"/sc __brood-delve__ local u = storage.thralls[{uid}].entity "
                              "local b = u.surface.create_entity({ name = 'small-biter', force = 'enemy', position = { u.position.x + 3, u.position.y } }) "
                              "storage.bd_test_biter = b rcon.print(b and b.health or -1)").strip()
                time.sleep(4)
                res = rcon.cmd(f"/sc __brood-delve__ local b = storage.bd_test_biter local th = storage.thralls[{uid}] "
                               "rcon.print((b and b.valid and b.health or 0) .. ' ' .. tostring(th and th.entity.valid)) storage.bd_test_biter = nil").strip()
                bh, alive = res.split()
                check("companion fights", float(bh) < float(hp), f"biter health {hp} -> {bh}, companion alive {alive}")
                rcon.cmd("/sc game.players[1].clear_console()")
                rcon.cmd("/bd-dev-dshot bd-m4-companion.png 1 gui")

            # 11. Delver window and HUD
            rcon.cmd("/sc game.players[1].clear_console()")
            g1 = dev("gui 1")
            time.sleep(0.5)
            rcon.cmd("/bd-dev-dshot bd-m4-delver-profile.png 1 gui")
            g2 = dev("gui 2")
            time.sleep(0.5)
            rcon.cmd("/bd-dev-dshot bd-m4-delver-disciplines.png 1 gui")
            check("GUI", g1["window"] and g1["hud"] and g2["window"], f"{g1}, {g2}")
            dev("gui close")

            # 12. recall: out with the satchel secured; once per descent
            r = dev("recall")
            out = wait_where(False)
            check("recall", r["ok"] and out == "nauvis", f"-> '{out}'")
            time.sleep(1)
            # the boss died in step 9, so the lair is cleared (M7): reopen it to go back into the same dungeon
            rcon.cmd(f"/bd-lair-state {lair} awake")
            r2 = rjson(rcon, f"/bd-dev-enter {lair}")
            inside = wait_where(True)
            r = dev("recall")
            check("recall once per descent", r2.get("id") == iid and r["ok"] is False, f"same dungeon {r2.get('id') == iid}, refused {r['ok'] is False}")
            rjson(rcon, "/bd-dev-exit")
            wait_where(False)
        finally:
            client.terminate()
            try:
                client.wait(timeout=30)
            except subprocess.TimeoutExpired:
                client.kill()
            subprocess.run(["powershell", "-NoProfile", "-Command",
                            "Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -like '*"
                            + str(client_cfg) + "*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }"],
                           capture_output=True)
    return ok


def locale_file_keys(path: Path) -> set:
    keys, section = set(), ""
    for ln in path.read_text(encoding="utf-8").splitlines():
        ln = ln.strip()
        if ln.startswith("[") and ln.endswith("]"):
            section = ln[1:-1]
        elif "=" in ln and not ln.startswith(";"):
            keys.add(f"{section}.{ln.split('=', 1)[0]}")
    return keys


def locale_keys(lang: str) -> set:
    keys, section = set(), ""
    for f in (MOD_DIR / "locale" / lang).glob("*.cfg"):
        for ln in f.read_text(encoding="utf-8").splitlines():
            ln = ln.strip()
            if ln.startswith("[") and ln.endswith("]"):
                section = ln[1:-1]
            elif "=" in ln and not ln.startswith(";"):
                keys.add(f"{section}.{ln.split('=', 1)[0]}")
    return keys


def relic_locale_needed() -> set:
    """Locale keys the relic code builds, read from the config (ids of rarities, bases, affixes, sets)."""
    import re
    src = (MOD_DIR / "prototypes" / "config" / "relics.lua").read_text(encoding="utf-8")

    def block(name: str) -> str:
        start = src.index(f"  {name} = {{")
        depth, i = 0, start + len(name) + 6
        while True:
            c = src[i]
            depth += c == "{"
            if c == "}":
                if depth == 0:
                    return src[start:i]
                depth -= 1
            i += 1

    ids = lambda name: re.findall(r'\{ id = "([a-z_]+)"', block(name))
    need = {"bd.relic-found", "bd.relic-usage", "bd.relic-given", "bd.relic-no-room", "bd.relic-not-relic",
            "bd.relic-wrong-slot", "bd.recall-refreshed", "bd-relic.ilvl", "bd-relic.salvage",
            "item-name.bd-resonant-dust", "item-name.bd-relic-forge", "entity-name.bd-relic-forge",
            "technology-name.bd-relic-forging", "mod-setting-name.bd-relic-base-slots"}
    need |= {f"bd-rarity.{r}" for r in ids("rarities")}
    for b in ids("bases"):
        need |= {f"bd-relic-base.{b}", f"bd-relic-implicit.{b}", f"item-name.bd-relic-{b}"}
    need |= {f"bd-affix.{a}" for a in ids("affixes") + ids("maluses")}
    for s in ids("sets"):
        need |= {f"bd-set.name-{s}", f"bd-set.bonus2-{s}", f"bd-set.bonus4-{s}"}
    need |= {f"bd-forge.{k}" for k in ("title", "dust", "empty", "salvage", "reroll-head", "reroll", "salvaged",
                                       "rerolled", "no-dust", "no-affix")}
    need |= {f"bd-gui.{k}" for k in ("tab-relics", "relics-help", "relic-slot-empty", "relic-slot-any", "relic-sets", "relic-no-set")}
    return need


def scenario_relics(exe, cfg, seed) -> bool:
    """M5 with a windowed client: locale fr/en complete, drop determinism, equip -> exact modifiers,
    wrong slot refused, sets (2/4), damage reduction, 40 equip/unequip cycles without drift, Delver
    Relics tab, Forge (reroll one affix, salvage), cache and elite relics from the seed into the satchel,
    a satchel relic into the Echo Cache with its data, equipped relics kept on death, and after save,
    quit and reload. Screenshots."""
    import random
    print("== relics (windowed client)")
    ok = True

    def check(label: str, good: bool, detail: str = "") -> None:
        nonlocal ok
        print(f"  {label}: {detail} -> {'OK' if good else 'FAIL'}")
        ok &= bool(good)

    need = relic_locale_needed()
    for lang in ("fr", "en"):
        missing = sorted(need - locale_keys(lang))
        check(f"locale {lang}", not missing, f"{len(need)} keys" + (f", missing {missing}" if missing else ""))

    src = SAVES / "perf-active.zip"
    if not src.exists():
        print("  run the perf scenario first"); return False
    save = SAVES / "relics.zip"
    save.write_bytes(src.read_bytes())
    client_data = DEV / "client-write-data"
    client_data.mkdir(parents=True, exist_ok=True)
    client_cfg = DEV / "config" / "client.ini"
    client_cfg.write_text("[path]\nread-data=__PATH__executable__/../../data\n"
                          f"write-data={client_data.as_posix()}\n", encoding="utf-8")
    H = "character_health_bonus"

    def session(body, locale: str = "") -> None:
        client_cfg.write_text("[path]\nread-data=__PATH__executable__/../../data\n"
                              f"write-data={client_data.as_posix()}\n"
                              + (f"[general]\nlocale={locale}\n" if locale else ""), encoding="utf-8")
        server = Server(exe, cfg, save, "relics")
        with server as rcon:
            client = subprocess.Popen([str(exe), "-c", str(client_cfg), "--mod-directory", str(MODS),
                                       "--mp-connect", f"127.0.0.1:{server.game_port}"],
                                      stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env=client_env())
            try:
                for _ in range(2):
                    rcon.cmd("/sc rcon.print('ack')")
                deadline = time.time() + 180
                while time.time() < deadline and "1" not in rcon.cmd("/sc rcon.print(#game.connected_players)"):
                    time.sleep(2)
                time.sleep(8)
                rcon.cmd("/sc local p = game.players[1] if p.controller_type == defines.controllers.cutscene then p.exit_cutscene() end")
                time.sleep(2)
                rcon.cmd("/sc game.forces.enemy.set_cease_fire('player', true) game.forces.player.set_cease_fire('enemy', true)")
                body(rcon)
            finally:
                client.terminate()
                try:
                    client.wait(timeout=30)
                except subprocess.TimeoutExpired:
                    client.kill()
                subprocess.run(["powershell", "-NoProfile", "-Command",
                                "Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -like '*"
                                + str(client_cfg) + "*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }"],
                               capture_output=True)

    saved = {}
    WORD = {"fr": "PV max", "en": "max health"}

    def translation(rcon, label: str) -> None:
        t = rjson(rcon, "/bd-dev-relic translate")
        deadline, r = time.time() + 15, {}
        while time.time() < deadline:
            r = rjson(rcon, "/bd-dev-relic translated")
            if r["done"]:
                break
            time.sleep(0.5)
        loc = r.get("locale", "")[:2]
        good = r.get("done") and r.get("translated") and "Unknown key" not in r["result"] and WORD.get(loc, "?") in r["result"]
        check(f"tooltip translated ({label}, client {loc})", good, r.get("result", "").replace("\n", " / ")[:160])

    def wait_surface(rcon, inside: bool, timeout: float = 20) -> str:
        deadline = time.time() + timeout
        name = ""
        while time.time() < deadline:
            name = rcon.cmd("/sc rcon.print(game.players[1].physical_surface.name)").strip()
            if name.startswith("bd-lair-") == inside:
                break
            time.sleep(0.2)
        return name

    def first(rcon) -> None:
        dev = lambda c: rjson(rcon, "/bd-dev-relic " + c)
        rpg = lambda c: rjson(rcon, "/bd-dev-rpg " + c)
        rpg("respec")
        base = dev("clear")

        # 1. drop determinism (pure roll in game)
        a, b, c = dev("drop 77 5 1"), dev("drop 77 5 1"), dev("drop 78 5 1")
        check("drop determinism", a == b and a["relic"] and a != c, f"{a['relic']['name']} / {c['relic']['name']}")
        n = sum(1 for s in range(200) if dev(f"drop {s} 4 0.2")["relic"])
        check("drop chance 20 %", 20 <= n <= 60, f"{n}/200")

        # 2. give: item with tags, label and description
        g = dev("give rare - 3 4242")
        lab = rcon.cmd("/sc __brood-delve__ local inv = game.players[1].get_main_inventory() for i = 1, #inv do "
                       "local s = inv[i] if s.valid_for_read and s.is_item_with_tags and s.get_tag('bd_relic') then "
                       "rcon.print(s.label .. '|' .. tostring(s.label_color.r) .. '|' .. tostring(s.custom_description ~= nil)) return end end").strip()
        check("give", g["ok"] and lab.split("|")[0] == g["relic"]["name"], lab)

        # 3. equip: exact modifiers (implicit + affixes), wrong slot refused
        e = dev("equip legendary charm 5 11")
        r = e["state"]["equipped"][0]
        scale = 1 + 0.15 * (r["ilvl"] - 1)
        want_h = round(20 * scale) + sum(x["value"] for x in r["affixes"] if x["id"] == "vitality")
        got_h = e["state"]["mods"][H] - (base["mods"][H] or 0)
        check("equip -> health", e["ok"] and abs(got_h - want_h) < 1e-6, f"+{got_h} (want {want_h}), affixes {[x['id'] for x in r['affixes']]}")
        translation(rcon, "charm")
        w = dev("wrong")
        check("wrong slot refused", w["ok"] is False and w["why"] == "bd.relic-wrong-slot", str(w))

        # 4. four pieces, then a set
        for i, b2 in enumerate(["sigil", "totem", "core"]):
            dev(f"equip epic {b2} 5 {100 + i}")
        s = dev("setall chitin_crown")
        dr = s["val"].get("damage_reduction", 0)
        check("set 4 pieces", s["sets"] == [{"id": "chitin_crown", "pieces": 4}] and dr >= 0.15 - 1e-9
              and s["dmg"].get("elite", 0) >= 0.2 - 1e-9, f"sets {s['sets']}, reduction {dr}, elite {s['dmg'].get('elite')}")
        h = rpg("hurt 100")
        taken = s["val"].get("damage_taken", 0)
        want = h["dealt"] * (1 - min(dr, 0.5) + taken)
        check("damage reduction", abs((h["before"] - h["after"]) - want) < 0.05, f"lost {h['before'] - h['after']:.2f} (want {want:.2f})")
        rcon.cmd("/sc local c = game.players[1].character c.health = c.max_health")
        rpg("gui 3")
        time.sleep(1)
        rcon.cmd("/sc game.players[1].clear_console()")
        rcon.cmd("/bd-dev-dshot bd-m5-delver-relics.png 1 gui")
        rpg("gui close")

        # 5. cycles: unequip / re-equip, character modifiers == applied (no drift)
        rng = random.Random(seed)
        drift = []
        for k in range(40):
            if rng.random() < 0.5:
                st = dev(f"unequip {rng.randint(1, 4)}")["state"]
            else:
                b2 = rng.choice(["charm", "sigil", "totem", "core"])
                st = dev(f"equip {rng.choice(['common', 'rare', 'epic', 'hive_touched'])} {b2} {rng.randint(1, 10)} {rng.randint(1, 10 ** 6)}")["state"]
            for m, v in st["mods"].items():
                want = (base["mods"][m] or 0) + (st["applied"] or {}).get(m, 0)
                if v is not None and abs(v - want) > 1e-6:
                    drift.append(f"#{k} {m} {v} != {want}")
        for i, b2 in enumerate(["charm", "sigil", "totem", "core"]):
            dev(f"equip legendary {b2} 10 {200 + i}")
        raw = rcon.cmd("/bd-dev-relic bench 200")
        import re as _re
        m_ms = _re.search(r"([0-9.]+)\s*ms", raw)
        per = float(m_ms.group(1)) if m_ms else -1
        check("equip/unequip cost", 0 <= per < 0.5, f"{per:.4f} ms per change (4 relics)")
        st = dev("clear")
        back = [m for m, v in st["mods"].items() if v is not None and abs(v - (base["mods"][m] or 0)) > 1e-6]
        check("40 cycles, no drift", not drift and not back, "; ".join(drift[:3] + back[:3]))

        # 6. Forge: reroll one affix, salvage
        f = dev("forge legendary sigil 6 555")
        dev("dust 200")
        rr = dev("reroll 2")
        diff = [i for i, (x, y) in enumerate(zip(rr["before"]["affixes"], rr["after"]["affixes"])) if x != y] if rr["ok"] else []
        check("forge reroll", f["panel"] and rr["ok"] and diff == [1] and rr["after"]["rerolls"] == 1,
              f"changed {diff}, dust left {rr['dust']}")
        rcon.cmd("/sc game.players[1].clear_console()")
        rcon.cmd("/bd-dev-dshot bd-m5-forge.png 1 gui")
        d0 = rr["dust"]
        rcon.cmd("/sc game.players[1].remove_item({ name = 'bd-resonant-dust', count = 100000 })")
        no = dev("reroll 1")
        fs = dev("forgestate")
        check("reroll refused without dust", no["ok"] is False and fs["relic"] == rr["after"], f"ok {no['ok']}")
        dev(f"dust {d0}")
        sv = dev("salvage")
        check("forge salvage", sv["ok"] and sv["state"]["dust"] == d0 + sv["dust"] and sv["dust"] >= 16,
              f"+{sv['dust']} dust")
        dev("forge hive_touched core 8 777")
        time.sleep(0.5)
        rcon.cmd("/sc game.players[1].clear_console()")
        rcon.cmd("/bd-dev-dshot bd-m5-forge-hive.png 1 gui")
        rcon.cmd("/sc game.players[1].opened = nil")

        # 7. dungeon: cache and elite relics from the seed, into the satchel
        dev("equip rare charm 3 9")
        saved["equipped"] = dev("list")["equipped"]
        lair = lairs_json(rcon)["lairs"][0][0]
        rcon.cmd(f"/sc __brood-delve__ storage.lairs[{lair}].tier = 6")
        r = rjson(rcon, f"/bd-dev-enter {lair}")
        iid = r["id"]
        wait_ready(rcon, [iid])
        wait_surface(rcon, True)
        deadline = time.time() + 10
        while time.time() < deadline and "true" not in rcon.cmd("/sc rcon.print(tostring(game.players[1].character ~= nil))"):
            time.sleep(0.3)
        time.sleep(1)
        # the brood is its own force: no fight while the test walks the dungeon (hostility is unchanged)
        rcon.cmd("/sc game.forces['bd-brood'].set_cease_fire('player', true) game.forces.player.set_cease_fire('bd-brood', true) "
                 "game.players[1].character.destructible = false")
        cs = dev(f"caches {iid}")
        if "caches" not in cs:
            check("caches command", False, str(cs)); return
        bad = [c for c in cs["caches"] if c["got"] != c["want"]]
        majors = [c for c in cs["caches"] if c["major"]]
        check("cache relics = seed", not bad and all(c["got"] for c in majors) and len(cs["satchel"]) == sum(1 for c in cs["caches"] if c["got"]),
              f"{sum(1 for c in cs['caches'] if c['got'])}/{len(cs['caches'])} caches, majors {len(majors)}")
        rjson(rcon, f"/bd-dev-pop activate {iid} all")
        time.sleep(1.5)
        el = dev(f"elites {iid}")
        if "elites" not in el:
            check("elites command", False, str(el)); return
        want_n = sum(1 for x in el["elites"] if x["want"])
        check("elite relics = seed", el["new"] == want_n and len(el["elites"]) > 0, f"{len(el['elites'])} elites, {el['new']} relics (want {want_n})")
        rcon.cmd("/sc game.players[1].clear_console()")
        rcon.cmd("/bd-dev-dshot bd-m5-dungeon.png 1 gui")
        in_satchel = len(dev("satchel")["relics"])
        main0 = dev("list")["main_relics"]
        rjson(rcon, "/bd-dev-exit")
        wait_surface(rcon, False)
        time.sleep(1)
        main1 = dev("list")["main_relics"]
        check("satchel relics secured on exit", in_satchel > 0 and main1 - main0 == in_satchel, f"{in_satchel} in satchel -> +{main1 - main0} in inventory")
        r = rjson(rcon, f"/bd-dev-enter {lair}")
        wait_ready(rcon, [r["id"]])
        wait_surface(rcon, True)
        deadline = time.time() + 10
        while time.time() < deadline and "true" not in rcon.cmd("/sc rcon.print(tostring(game.players[1].character ~= nil))"):
            time.sleep(0.3)
        time.sleep(1)
        rcon.cmd("/sc game.players[1].character.destructible = false")
        dev("tosatchel epic totem 6 31337")

        # 8. death in the dungeon: satchel relics into the Echo Cache with their data, equipped kept
        names = sorted(x["name"] for x in dev("satchel")["relics"])
        rcon.cmd("/sc game.players[1].character.destructible = true game.players[1].character.die()")
        time.sleep(1)
        echo = rcon.cmd(f"/sc __brood-delve__ local list = storage.echo_caches[{lair}] or {{}} local rec = list[1] local out = {{}} "
                        "if rec then for i = 1, #rec.satchel do local s = rec.satchel[i] if s.valid_for_read and s.is_item_with_tags then "
                        "local t = s.get_tag('bd_relic') out[#out + 1] = t and t.name or '?' end end end table.sort(out) "
                        "rcon.print(table.concat(out, ','))").strip()
        got = [x for x in echo.split(",") if x]
        mode = rcon.cmd("/sc rcon.print(settings.global['bd-death-penalty'].value)").strip()
        check("echo keeps relic data", (got == names) if mode == "echo_cache" else True, f"{mode}: {len(got)}/{len(names)} relics")
        deadline = time.time() + 40
        while time.time() < deadline and "true" not in rcon.cmd("/sc rcon.print(tostring(game.players[1].character ~= nil))"):
            time.sleep(1)
        st = dev("list")
        check("equipped kept on death", [x["name"] for x in st["equipped"]] == [x["name"] for x in saved["equipped"]]
              and abs(st["mods"][H] - (base["mods"][H] or 0) - st["applied"].get(H, 0)) < 1e-6,
              f"{[x['name'] for x in st['equipped']]}, health bonus {st['mods'][H]}")
        saved["mods"] = st["mods"]
        rcon.cmd("/server-save")
        time.sleep(3)

    def second(rcon) -> None:
        translation(rcon, "after reload")
        st = rjson(rcon, "/bd-dev-relic list")
        if "mods" not in st:
            check("after save, quit, reload", False, str(st)); return
        check("after save, quit, reload", [x for x in st["equipped"]] == saved["equipped"]
              and all(abs((st["mods"][m] or 0) - (v or 0)) < 1e-6 for m, v in saved["mods"].items()),
              f"{[x['name'] for x in st['equipped']]}, health bonus {st['mods'][H]}")

    session(first)
    session(second, "en")
    return ok


def m6a_locale_needed() -> set:
    """Locale keys the M6a code asks for: rooms, room hints, lair affixes and their descriptions."""
    rooms = (fc.MOD_SRC / "prototypes" / "config" / "rooms.lua").read_text(encoding="utf-8")
    affixes = (fc.MOD_SRC / "prototypes" / "config" / "lair_affixes.lua").read_text(encoding="utf-8")
    body = rooms[rooms.index("archetypes = {"):rooms.index("-- Archetype weight")]
    ids = re.findall(r"^    (\w+) = \{", body, re.M)
    need = {f"bd-room.{i}" for i in ids} | {f"bd-room-hint.{i}" for i in ids if i not in ("antechamber", "boss_chamber")}
    for a in re.findall(r"^    (\w+) = \{", affixes, re.M):
        need |= {f"bd-lair-affix.{a}", f"bd-lair-affix-desc.{a}"}
    need |= {f"bd.affix-{k}" for k in ("blink", "hoarder", "paradise-given", "hunting-pack", "bounty-paid",
                                         "bounty-mark", "no-construction", "collapse-warn")}
    need |= {"entity-name.bd-hive-door", "entity-name.bd-chitin-wall"}
    return need


# archetype -> (roles to force, tier, check on its room entry of /bd-dev-m6 info)
M6A_CASES = {
    "acid_lake": ("generic,key", 6, lambda r, i: r["tiles"].get("water-green", 0) > 0 and r["tiles"].get("water-shallow", 0) > 0),
    "gauntlet": ("generic,key", 6, lambda r, i: r["entities"].get("land-mine", 0) > 0),
    "worm_pit": ("generic,key", 6, lambda r, i: r["entities"].get("huge-rock", 0) > 0),
    "ore_vein": ("generic,key", 6, lambda r, i: sum(r["entities"].get(o, 0) for o in ("iron-ore", "copper-ore", "coal", "stone", "bd-hive-ore")) > 0),
    "ichor_well": ("generic,key", 6, lambda r, i: r["entities"].get("bd-ichor-vent", 0) > 0),
    "hatchery": ("generic,key", 6, lambda r, i: r["kinds"].get("spawner", 0) >= 2),
    "swarm_hall": ("generic,key", 6, lambda r, i: r.get("waves") == 3),
    "treasure_vault": ("treasure", 6, lambda r, i: r["caches"] == 1),
    "wreck_vault": ("treasure", 6, lambda r, i: r["entities"].get("wrecks", 0) > 0),
    "secret": ("treasure", 6, lambda r, i: r["entities"].get("bd-chitin-wall", 0) > 0 and i["secret_cells"] > 0),
    "rest_nest": ("treasure", 6, lambda r, i: r["spawns"] == 0 and r.get("cache_kind") == "ammo"),
    "merchant": ("treasure", 6, lambda r, i: r["entities"].get("market", 0) == 1 and r["spawns"] == 0),
}


MP_FAILS: list[str] = []  # multiplayer sync failures of client sessions (desync, client dropped): fail the scenario


def desync_lines(logs: list[Path]) -> list[str]:
    out = []
    for f in logs:
        if f.exists():
            text = f.read_text(encoding="utf-8", errors="replace")
            out += [f"{f.parent.name}/{f.name}: {ln.strip()[:120]}" for ln in text.splitlines() if "desync" in ln.lower()]
    return out


def client_session(exe, cfg, save: Path, label: str, body, locale: str = "", before=None) -> None:
    """Dedicated server + one windowed client connected to it (real multiplayer: the client simulates the same game);
    body(rcon) runs once the player is in. Multiplayer sync check around it: CRC forced before and after the body,
    then the client must still be connected and no log may mention a desync (else MP_FAILS). `before(rcon)` runs on
    the server before the client joins."""
    client_data = DEV / "client-write-data"
    client_data.mkdir(parents=True, exist_ok=True)
    for old in ("factorio-current.log", "factorio-previous.log"):
        if (client_data / old).exists():
            (client_data / old).unlink()
    client_cfg = DEV / "config" / "client.ini"
    client_cfg.write_text("[path]\nread-data=__PATH__executable__/../../data\n"
                          f"write-data={client_data.as_posix()}\n"
                          + (f"[general]\nlocale={locale}\n" if locale else ""), encoding="utf-8")
    server = Server(exe, cfg, save, label)
    with server as rcon:
        if before:
            for _ in range(2):  # the first commands after start-up can be dropped
                rcon.cmd("/sc rcon.print('ack')")
            before(rcon)
        client = subprocess.Popen([str(exe), "-c", str(client_cfg), "--mod-directory", str(MODS),
                                   "--mp-connect", f"127.0.0.1:{server.game_port}"],
                                  stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env=client_env())
        try:
            for _ in range(2):
                rcon.cmd("/sc rcon.print('ack')")
            deadline = time.time() + 180
            while time.time() < deadline and "1" not in rcon.cmd("/sc rcon.print(#game.connected_players)"):
                time.sleep(2)
            time.sleep(8)
            rcon.cmd("/sc local p = game.players[1] if p.controller_type == defines.controllers.cutscene then p.exit_cutscene() end")
            time.sleep(2)
            rcon.cmd("/sc game.forces.enemy.set_cease_fire('player', true) game.forces.player.set_cease_fire('enemy', true)")
            rcon.cmd("/sc game.force_crc()")
            body(rcon)
            rcon.cmd("/sc game.force_crc()")
            time.sleep(3)
            conn = rcon.cmd("/sc rcon.print(#game.connected_players)").strip()
            if conn != "1":
                MP_FAILS.append(f"{label}: client dropped ({conn} connected)")
        finally:
            client.terminate()
            try:
                client.wait(timeout=30)
            except subprocess.TimeoutExpired:
                client.kill()
            subprocess.run(["powershell", "-NoProfile", "-Command",
                            "Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -like '*"
                            + str(client_cfg) + "*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }"],
                           capture_output=True)
    desync = desync_lines([DEV / f"server-{label}.log", client_data / "factorio-current.log"])
    if desync:
        MP_FAILS.append(f"{label}: {desync[:3]}")
    print(f"  multiplayer sync ({label}): {'desync ' + str(desync[:3]) if desync else 'no desync, client still connected'}", flush=True)


def scenario_mp_probe(exe, cfg, seed) -> bool:
    """Self-test of the multiplayer sync check: a global set on the server before the client joins (outside storage) decides
    whether a rock is created, a CRC is forced; the check must report the desync. Passes when the desync IS detected."""
    print("== mp-probe (deliberate desync, the sync check must catch it)")
    fc.ensure_layout(Path(fc.load_env()["FACTORIO_PATH"]), enable_mod=True)
    save = create_save(exe, cfg, "mp-probe", seed + 53)
    fails = len(MP_FAILS)

    def before(rcon):
        # state kept outside storage (the classic multiplayer bug): the client joining later does not have it
        rcon.cmd("/sc bd_probe_flag = true")

    def body(rcon):
        print("    server flag:", rcon.cmd("/sc rcon.print(tostring(bd_probe_flag)) if bd_probe_flag then local p = game.players[1].position "
                 "game.players[1].surface.create_entity({name = 'big-rock', position = {p.x + 5, p.y + 5}}) end").strip())
        for _ in range(3):
            rcon.cmd("/sc game.force_crc()")
            time.sleep(4)

    client_session(exe, cfg, save, "mp-probe", body, before=before)
    caught = MP_FAILS[fails:]
    del MP_FAILS[fails:]
    print(f"  deliberate desync caught: {caught[:1]} -> {'OK' if caught else 'FAIL'}", flush=True)
    return bool(caught)


def scenario_m6a_client(exe, cfg, seed, check) -> None:
    """M6a with a windowed client: acid ford burns and landfill fills the lake, rest nest heals and gives
    ammo, caches give coins, the pheromone mask does not wake rooms, engineer's paradise parts, no
    construction, toxic air + fragile damage, gauntlet slow zones and flame vents, Trapsense marks, the
    merchant sells for coins, wreck salvage with Salvager, chitin walls only hurt by explosions and kept
    off the map by the Cartographer, HUD and lair preview captures."""
    src = SAVES / "perf-active.zip"
    if not src.exists():
        check("client part", False, "run the perf scenario first"); return
    save = SAVES / "m6a-client.zip"
    save.write_bytes(src.read_bytes())
    SC = "/sc __brood-delve__ "

    def body(rcon) -> None:
        m6 = lambda c: rjson(rcon, "/bd-dev-m6 " + c)
        hp = lambda: float(rcon.cmd("/sc rcon.print(game.players[1].character.health)").strip())
        players = rcon.cmd("/sc rcon.print(#game.connected_players)").strip()
        lairs = lairs_json(rcon)["lairs"]
        print(f"  connected players {players}, lairs {len(lairs)}, first {lairs[0] if lairs else None}")
        lair = lairs[0][0]
        rcon.cmd(SC + f"storage.lairs[{lair}].tier = 6")
        rcon.cmd(SC + "local p = storage.players[1] p.talents.trapsense = 3 p.talents.cartographer = 1 "
                 "p.talents.salvager = 3 p.stats = nil")

        def enter(rooms: str, affixes: str) -> tuple[int, dict]:
            m6("room clear")
            m6("room " + rooms)
            m6("affixes " + affixes)
            r = rjson(rcon, f"/bd-dev-enter {lair}")
            iid = r["id"]
            wait_ready(rcon, [iid])
            deadline = time.time() + 30
            while time.time() < deadline:
                st = rcon.cmd("/sc rcon.print(game.players[1].physical_surface.name .. '|' .. tostring(game.players[1].character ~= nil))").strip()
                if st.startswith("bd-lair-") and st.endswith("true"):
                    break
                time.sleep(0.3)
            time.sleep(1)
            rcon.cmd("/sc game.forces['bd-brood'].set_cease_fire('player', true) game.forces.player.set_cease_fire('bd-brood', true) "
                     "game.players[1].character.destructible = false")
            return iid, m6(f"info {iid}")

        def leave(iid: int) -> None:
            rjson(rcon, "/bd-dev-exit")
            time.sleep(4)
            rcon.cmd(f"/bd-dev-instance delete {iid}")
            time.sleep(1)

        def first(info: dict, arch: str) -> int | None:
            return next((r["id"] for r in info["rooms"] if r["archetype"] == arch), None)

        def go(iid: int, x: float, y: float) -> None:
            rcon.cmd(f"/sc local p = game.players[1] p.teleport({{{x}, {y}}})")

        def heal_full() -> None:
            rcon.cmd("/sc local c = game.players[1].character c.health = c.max_health")

        # --- run 1: acid lake, rest nest, caches and coins, mask, cartographer + secret (fresh map run)
        iid, info = enter("generic=acid_lake,key=acid_lake,treasure=rest_nest", "none")
        lake, nest = first(info, "acid_lake"), first(info, "rest_nest")
        if lake:
            ford = m6(f"spot {iid} {lake} tile water-shallow")
            deep = m6(f"spot {iid} {lake} tile water-green")
            rcon.cmd("/sc game.players[1].character.destructible = true")
            heal_full()
            go(iid, ford["x"], ford["y"])
            h0 = hp(); time.sleep(2); h1 = hp()
            rcon.cmd("/sc game.players[1].character.destructible = false")
            heal_full()
            rcon.cmd("/sc game.players[1].clear_console()")
            rcon.cmd("/bd-dev-dshot bd-m6a-acid-lake.png 0.5 gui")
            check("acid ford burns", 20 <= h0 - h1 <= 60, f"-{h0 - h1:.1f} hp in 2 s on the ford")
            res = rcon.cmd(SC + "local p = game.players[1] p.teleport(p.physical_surface.find_non_colliding_position('character', "
                           f"{{{deep['x']}, {deep['y']}}}, 12, 0.5)) "
                           "p.cursor_stack.set_stack({name = 'landfill', count = 10}) "
                           f"p.build_from_cursor({{position = {{{deep['x']}, {deep['y']}}}, terrain_building_size = 1}}) "
                           f"rcon.print(p.physical_surface.get_tile({deep['x']}, {deep['y']}).name) p.cursor_stack.clear()").strip()
            check("landfill fills the lake", res == "landfill", res)
        else:
            check("acid lake drawn", False, str([r["archetype"] for r in info["rooms"]]))
        if nest:
            rcon.cmd("/sc local c = game.players[1].character c.health = c.max_health / 2")
            go(iid, *[m6(f"goto {iid} {nest}")[k] for k in ("x", "y")])
            h0 = hp(); time.sleep(3); h1 = hp()
            check("rest nest heals", h1 - h0 >= 5, f"+{h1 - h0:.1f} hp in 3 s")
            o = m6(f"open {iid} {nest}")
            names = [it["name"] for it in o.get("items") or []]
            check("rest nest ammo cache", o["ok"] and o["kind"] == "ammo" and "repair-pack" in names
                  and any("magazine" in n for n in names) and o["coins"] == 0, str(names))
        other = next((r["id"] for r in info["rooms"] if r["caches"] > 0 and r["archetype"] != "rest_nest"), None)
        if other:
            o = m6(f"open {iid} {other}")
            check("cache gives coins", o["ok"] and o["coins"] > 0, f"{o['coins']} coins, {len(o['items'])} stacks")
        sleeper = next((r["id"] for r in info["rooms"] if r["spawns"] > 0 and r["archetype"] != "boss_chamber"
                        and m6(f"room_state {iid} {r['id']}")["state"] == "asleep"), None)
        if sleeper:
            rcon.cmd(SC + "storage.players[1].abilities.mask = {until_tick = game.tick + 3600, ready_at = game.tick + 3600, cooldown = 0}")
            g = m6(f"goto {iid} {sleeper}")
            time.sleep(1.5)
            masked = m6(f"room_state {iid} {sleeper}")["state"]
            rcon.cmd(SC + "storage.players[1].abilities.mask = nil")
            time.sleep(1.5)
            woke = m6(f"room_state {iid} {sleeper}")["state"]
            check("mask does not wake rooms", masked == "asleep" and woke == "active", f"masked {masked}, then {woke}")
        rcon.cmd("/sc local c = game.players[1].character c.health = c.max_health")
        leave(iid)

        # --- run 2: merchant, gauntlet, paradise, no construction, toxic air + fragile, trapsense
        iid, info = enter("generic=gauntlet,key=gauntlet,treasure=merchant", "engineers_paradise,no_construction,toxic_air,fragile")
        time.sleep(1)
        turrets = int(rcon.cmd("/sc rcon.print(game.players[1].get_item_count('gun-turret'))").strip())
        check("engineer's paradise parts", turrets >= 2, f"{turrets} gun turrets")
        built = rcon.cmd("/sc local p = game.players[1] local n0 = p.get_item_count('stone-wall') p.cursor_stack.set_stack({name = 'stone-wall', count = 5}) "
                         "local pos = p.physical_surface.find_non_colliding_position('stone-wall', p.physical_position, 6, 1) "
                         "p.build_from_cursor({position = pos}) "
                         "rcon.print(p.physical_surface.count_entities_filtered({position = pos, radius = 0.5, name = 'stone-wall'}) "
                         ".. '|' .. (p.get_item_count('stone-wall') - n0)) p.cursor_stack.clear()").strip()
        check("no construction", built.split("|")[0] == "0" and built.split("|")[1] == "5", f"walls|items {built}")
        gaunt, shop = first(info, "gauntlet"), first(info, "merchant")
        if gaunt:
            # toxic air is everywhere but the antechamber: measured in the merchant room, away from traps
            m6(f"goto {iid} {shop or gaunt}")
            rcon.cmd("/sc game.players[1].character.destructible = true")
            heal_full()
            h0 = hp(); time.sleep(2); h1 = hp()
            rcon.cmd("/sc game.players[1].character.destructible = false")
            heal_full()
            want = (2 + 0.6 * 6) * 2 * 1.3
            check("toxic air + fragile", want * 0.6 <= h0 - h1 <= want * 1.8, f"-{h0 - h1:.1f} hp in 2 s (about {want:.1f})")
            m6(f"goto {iid} {gaunt}")
            time.sleep(1.5)
            marks = int(rcon.cmd("/sc local n = 0 for _, o in pairs(rendering.get_all_objects('brood-delve')) do "
                                 "if o.valid and o.type == 'circle' then n = n + 1 end end rcon.print(n)").strip())
            check("trapsense marks mines", marks > 0, f"{marks} marks")
            slow = m6(f"spot {iid} {gaunt} entity land-mine")
            rcon.cmd("/sc game.players[1].clear_console()")
            rcon.cmd("/bd-dev-dshot bd-m6a-gauntlet.png 0.6")
            # slow zones: walk over each until a sticker shows
            stuck = rcon.cmd(SC + f"local inst = storage.instances[{iid}] local rt = inst.rooms_rt[{gaunt}] "
                             "local p = game.players[1] local s = rt.slows[1] p.teleport(p.physical_surface.find_non_colliding_position('character', s, 2, 0.5)) "
                             "rcon.print(#(rt.slows or {}) .. '|' .. #(rt.vents or {}))").strip()
            time.sleep(1)
            sticker = rcon.cmd("/sc local n = 0 for _, s in ipairs(game.players[1].character.stickers or {}) do "
                               "if s.name == 'slowdown-sticker' then n = n + 1 end end rcon.print(n)").strip()
            check("gauntlet slow zone", sticker != "0", f"zones|vents {stuck}, stickers {sticker}")
            rcon.cmd(SC + f"local inst = storage.instances[{iid}] local v = inst.rooms_rt[{gaunt}].vents[1] "
                     "local p = game.players[1] p.teleport(p.physical_surface.find_non_colliding_position('character', {v.x + 4, v.y}, 4, 0.5))")
            time.sleep(4)
            fires = rcon.cmd(SC + f"local v = storage.instances[{iid}].rooms_rt[{gaunt}].vents[1] "
                             "rcon.print(game.players[1].physical_surface.count_entities_filtered({position = v, radius = 4, type = 'fire'}))").strip()
            check("gauntlet flame vents", fires != "0", f"{fires} flames")
        if shop:
            m6(f"goto {iid} {shop}")
            offers = rcon.cmd(SC + f"local m = storage.instances[{iid}].rooms_rt[{shop}].market local out = {{}} "
                              "for _, o in ipairs(m.get_market_items()) do out[#out + 1] = o.price[1].name .. ':' .. o.price[1].count .. '>' .. o.offer.item end "
                              "rcon.print(table.concat(out, ','))").strip()
            ok_offers = offers and all(x.startswith("coin:") for x in offers.split(","))
            check("merchant sells for coins", ok_offers and len(offers.split(",")) == 6, offers)
            rcon.cmd("/sc game.players[1].clear_console()")
            rcon.cmd("/bd-dev-dshot bd-m6a-merchant-hud.png 0.8 gui")
        rcon.cmd("/sc local c = game.players[1].character c.health = c.max_health")
        leave(iid)

        # --- run 3: wrecks (Salvager), secret room (chitin wall, Cartographer), swarm hall doors
        iid, info = enter("treasure=secret,generic=swarm_hall,key=swarm_hall", "darkness,bounty")
        sec = first(info, "secret")
        if sec:
            res = rcon.cmd(SC + f"local s = game.players[1].physical_surface local inst = storage.instances[{iid}] "
                           f"local w = s.find_entities_filtered({{name = 'bd-chitin-wall', limit = 1}})[1] "
                           "local h0 = w.health w.damage(200, 'player', 'physical') local h1 = w.health "
                           "w.damage(100, 'player', 'explosion') local h2 = w.valid and w.health or 0 "
                           "rcon.print(h0 .. '|' .. h1 .. '|' .. h2)").strip()
            h0, h1, h2 = res.split("|")
            check("chitin wall: explosions only", float(h0) == float(h1) and float(h2) < float(h1), f"hp {h0} -> {h1} (bullets) -> {h2} (explosion)")
        hall = first(info, "swarm_hall")
        if hall:
            m6(f"goto {iid} {hall}")
            time.sleep(2)
            st = m6(f"room_state {iid} {hall}")
            rcon.cmd("/sc game.players[1].clear_console()")
            rcon.cmd("/bd-dev-dshot bd-m6a-swarm-hall.png 0.6 gui")
            check("swarm hall seals on entry", st["state"] == "active" and st["doors"] > 0 and st["wave"] == 1,
                  f"{st}")
        dark = rcon.cmd("/sc rcon.print(game.players[1].physical_surface.daytime)").strip()
        check("darkness", abs(float(dark) - 0.5) < 1e-6, dark)
        # 1.0.1: door and secret rows are real gates / walls carried to the cave edge (bright close-ups)
        cnt = rcon.cmd("/sc local s = game.players[1].physical_surface rcon.print("
                       "s.count_entities_filtered({name = 'bd-hive-door'}) .. '|' .. s.count_entities_filtered({name = 'bd-hive-wall'}) "
                       ".. '|' .. s.count_entities_filtered({name = 'bd-chitin-wall'}))").strip()
        gates, hwalls, cwalls = (int(x) for x in cnt.split("|"))
        check("rows carried to the edge", (gates == 0 or hwalls > 0) and (cwalls > 0 or not sec), f"gates {gates}, hive walls {hwalls}, chitin walls {cwalls}")
        # every gate run has as many hive walls on each side (1.0.1, centered doors)
        sym = rcon.cmd("/sc local s = game.players[1].physical_surface local lines, bad = 0, 0 "
                       "local function at(n, x, y) return s.find_entity(n, {x, y}) end "
                       "for _, g in ipairs(s.find_entities_filtered({name = 'bd-hive-door'})) do "
                       "local dx, dy = 1, 0 if g.direction == defines.direction.north then dx, dy = 0, 1 end "
                       "local x, y = g.position.x, g.position.y "
                       "if not at('bd-hive-door', x - dx, y - dy) then lines = lines + 1 "
                       "local a = 0 while at('bd-hive-wall', x - dx * (a + 1), y - dy * (a + 1)) do a = a + 1 end "
                       "local e = 0 while at('bd-hive-door', x + dx * (e + 1), y + dy * (e + 1)) do e = e + 1 end "
                       "local b = 0 while at('bd-hive-wall', x + dx * (e + 1 + b), y + dy * (e + 1 + b)) do b = b + 1 end "
                       "if a ~= b then bad = bad + 1 end end end rcon.print(lines .. '|' .. bad)").strip()
        lines_n, bad_n = (int(x) for x in sym.split("|"))
        check("doors centered", lines_n > 0 and bad_n == 0 if gates else True, f"{lines_n} door lines, {bad_n} uneven")
        for name, shot in (("bd-hive-door", "bd-101-hive-door.png"), ("bd-chitin-wall", "bd-101-chitin-wall.png")):
            rcon.cmd(f"/sc local p = game.players[1] local s = p.physical_surface "
                     f"local e = s.find_entities_filtered({{name = '{name}', limit = 1}})[1] "
                     "if e then s.always_day = true p.teleport(s.find_non_colliding_position('character', "
                     "{e.position.x, e.position.y + 5}, 8, 0.5) or e.position) end")
            time.sleep(1)
            rcon.cmd("/sc game.players[1].clear_console()")
            rcon.cmd(f"/bd-dev-dshot {shot} 0.9")
        rcon.cmd("/sc game.players[1].physical_surface.always_day = false")
        if sec:
            # player out of the dungeon (no charting around them), map wiped, then the Cartographer reveal
            rjson(rcon, "/bd-dev-exit")
            time.sleep(3)
            m6(f"reveal {iid}")
            time.sleep(3)
            res = rcon.cmd(SC + f"local inst = storage.instances[{iid}] local s = game.get_surface(inst.surface_index) "
                           f"local f = game.forces.player local room = inst.layout.rooms[{sec}] local r0 = inst.layout.rooms[1] "
                           "rcon.print(tostring(f.is_chunk_charted(s, {inst.ox + room.x, inst.oy + room.y})) .. '|' "
                           ".. tostring(f.is_chunk_charted(s, {inst.ox + r0.x, inst.oy + r0.y})))").strip()
            secret_charted, ante_charted = res.split("|")
            check("cartographer skips the secret room", secret_charted == "false" and ante_charted == "true",
                  f"secret charted {secret_charted}, antechamber charted {ante_charted}")
            rcon.cmd(f"/bd-dev-instance delete {iid}")
            time.sleep(1)
        else:
            leave(iid)

        # --- run 4: wreck vault + Salvager, lair preview capture
        iid, info = enter("treasure=wreck_vault", "none")
        wv = first(info, "wreck_vault")
        if wv:
            wr = m6(f"wreck {iid}")
            res = rcon.cmd(SC + f"local p = game.players[1] local s = p.physical_surface "
                           f"local w = s.find_entities_filtered({{position = {{{wr['x']}, {wr['y']}}}, radius = 0.5, type = 'container'}})[1] "
                           "local inside = 0 for _, it in ipairs(w.get_inventory(defines.inventory.chest).get_contents()) do inside = inside + it.count end "
                           "local before = 0 for _, it in ipairs(p.get_main_inventory().get_contents()) do before = before + it.count end "
                           "p.teleport(s.find_non_colliding_position('character', w.position, 4, 0.5)) p.mine_entity(w, true) "
                           "local after = 0 for _, it in ipairs(p.get_main_inventory().get_contents()) do after = after + it.count end "
                           "rcon.print(inside .. '|' .. (after - before))").strip()
            inside, got = (int(x) for x in res.split("|"))
            check("wreck salvage with Salvager", got >= inside * 1.3, f"wreck held {inside}, got {got} (Salvager +45 %)")
        leave(iid)
        rcon.cmd("/bd-dev-m6 room clear")
        rcon.cmd("/bd-dev-m6 affixes darkness,bounty,collapsing,toxic_air")
        rcon.cmd(SC + f"local p = game.players[1] local l = storage.lairs[{lair}] "
                 "p.teleport({l.position.x + 3, l.position.y + 3}, game.surfaces[l.surface_index])")
        time.sleep(1)
        shown = str(m6(f"preview_gui {lair}")["icons"])
        time.sleep(1)
        rcon.cmd("/sc game.players[1].clear_console()")
        rcon.cmd("/bd-dev-dshot bd-m6a-preview.png 1 gui")
        check("lair preview shows the affixes", shown == "4", f"{shown} icons")
        rcon.cmd("/sc game.players[1].opened = nil")
        rcon.cmd("/bd-dev-m6 affixes clear")

    client_session(exe, cfg, save, "m6a-client", body)


def scenario_m6a_client_only(exe, cfg, seed) -> bool:
    print("== m6a (windowed client)")
    ok = True

    def check(label: str, good: bool, detail: str = "") -> None:
        nonlocal ok
        print(f"  {label}: {detail} -> {'OK' if good else 'FAIL'}", flush=True)
        ok &= bool(good)

    scenario_m6a_client(exe, cfg, seed, check)
    return ok


def m6b_locale_needed() -> set:
    """Locale keys the M6b code asks for: bosses, epithets, phases, messages, puzzle texts, glyphs."""
    bosses = (fc.MOD_SRC / "prototypes" / "config" / "bosses.lua").read_text(encoding="utf-8")
    body = bosses[bosses.index("bosses = {"):bosses.index("mechanics = {")]
    ids = re.findall(r"^    (\w+) = \{", body, re.M)
    n = int(re.search(r"epithets = (\d+)", bosses).group(1))
    need = {f"bd-boss.{i}" for i in ids} | {f"bd-boss-epithet.{i}" for i in range(1, n + 1)}
    need |= {f"bd-boss.{k}" for k in ("title", "phase-fight", "phase-shielded", "phase-enraged", "awakens", "enraged",
                                       "retreat", "burrow", "shielded", "shield-down", "party-down", "slain")}
    need |= {f"bd.{k}" for k in ("puzzle-solved", "puzzle-next-code", "lock-dial-title", "lock-dial-help",
                                  "lock-dial-try", "lock-dial-wrong")}
    need |= {f"virtual-signal-name.bd-glyph-{i:02d}" for i in range(1, 13)}
    need |= {f"entity-name.{e}" for e in ("bd-hive-lock", "bd-power-socket", "bd-egg-sac", "bd-boss-pylon")}
    need |= {f"bd-room.{k}" for k in ("lock_chamber", "power_gate")} | {f"bd-room-hint.{k}" for k in ("lock_chamber", "power_gate")}
    need |= {"bd-hud.socket", "bd-hud.lock"}
    return need


def scenario_m6b(exe, cfg, seed) -> bool:
    """M6b (server only): hive lock opened by a circuit (wrong code refused, two codes from T8), power socket
    fed by kills then filled, the five bosses with their signatures (sacs, charges + enrage, retreat, satellites
    + burrow, pylons + turrets + shield), the shield phase mechanic, effective health scaling, doors on wake
    and on death, kill counter."""
    print("== m6b (server)")
    ok = True

    def check(label: str, good: bool, detail: str = "") -> None:
        nonlocal ok
        print(f"  {label}: {detail} -> {'OK' if good else 'FAIL'}", flush=True)
        ok &= bool(good)

    need = m6b_locale_needed()
    for lang in ("fr", "en"):
        missing = sorted(need - locale_keys(lang))
        check(f"locale {lang}", not missing, f"{len(need)} keys" + (f", missing {missing}" if missing else ""))

    fc.ensure_layout(Path(fc.load_env()["FACTORIO_PATH"]), enable_mod=True)
    save = create_save(exe, cfg, "m6b", seed + 13)
    with Server(exe, cfg, save, "m6b") as rcon:
        for _ in range(2):
            rcon.cmd("/sc rcon.print('ack')")
        rcon.cmd("/bd-dev-generate 32")
        s = wait_jobs(rcon)
        lair_ids = [l[0] for l in s["lairs"]]
        assert rjson(rcon, "/bd-dev-setting bd-max-instances 8")["value"] == 8
        b6 = lambda c: rjson(rcon, "/bd-dev-m6b " + c)

        def drop(iid: int) -> None:
            rcon.cmd(f"/bd-dev-instance delete {iid}")
            time.sleep(0.5)

        def make(tier: int, rooms: str = "") -> tuple[int, dict]:
            """Instance of the first lair whose dungeon is not the fallback plan (that one has no lock)."""
            rcon.cmd("/bd-dev-m6 room clear")
            if rooms:
                rcon.cmd("/bd-dev-m6 room " + rooms)
            rcon.cmd("/bd-dev-m6 affixes none")
            for lair in lair_ids:
                rcon.cmd(f"/sc __brood-delve__ storage.lairs[{lair}].tier = {tier}")
                iid = rjson(rcon, f"/bd-dev-instance create {lair}")["id"]
                wait_ready(rcon, [iid])
                fb = rcon.cmd(f"/sc __brood-delve__ rcon.print(tostring(storage.instances[{iid}].layout.fallback))").strip()
                if fb != "true":
                    return iid, b6(f"info {iid}")
                drop(iid)
            raise RuntimeError("every lair fell back")

        # 1. hive lock: wrong code refused, right code opens the door
        iid, info = make(3, "key=lock_chamber")
        pz = info.get("puzzle") or {}
        check("lock chamber built", pz.get("kind") == "lock" and pz.get("doors", 0) > 0 and len(pz.get("codes", [])) == 1,
              f"{pz.get('kind')}, doors {pz.get('doors')}, codes {pz.get('codes')}")
        w = b6(f"wire {iid} wrong")
        time.sleep(1.5)
        st = b6(f"info {iid}")["puzzle"]
        check("wrong circuit code refused", w["ok"] and not st["solved"] and st["doors"] > 0, f"read {w.get('read')}")
        w = b6(f"wire {iid}")
        time.sleep(1.5)
        st = b6(f"info {iid}")["puzzle"]
        check("circuit code opens the door", st["solved"] and st["doors"] == 0, f"read {w.get('read')}, {st['solved']}, doors {st['doors']}")
        drop(iid)

        # 2. tier 9: two codes in a row
        iid, info = make(9, "key=lock_chamber")
        pz = info.get("puzzle") or {}
        b6(f"wire {iid}")
        time.sleep(1.5)
        st1 = b6(f"info {iid}")["puzzle"]
        b6(f"wire {iid}")
        time.sleep(1.5)
        st2 = b6(f"info {iid}")["puzzle"]
        check("T9 lock asks two codes", len(pz.get("codes", [])) == 2 and st1["stage"] == 2 and not st1["solved"] and st2["solved"],
              f"{len(pz.get('codes', []))} codes, after 1st: stage {st1['stage']} solved {st1['solved']}, after 2nd: {st2['solved']}")
        drop(iid)

        # 3. power socket: kills feed it, then full energy opens the door
        iid, info = make(4, "key=power_gate")
        pz = info.get("puzzle") or {}
        check("power gate built", pz.get("kind") == "socket" and pz.get("doors", 0) > 0 and pz.get("need", 0) > 0,
              f"{pz.get('kind')}, doors {pz.get('doors')}, need {pz.get('need')}")
        rid = pz.get("room")
        rjson(rcon, f"/bd-dev-pop activate {iid} {rid}")
        time.sleep(2)
        rjson(rcon, f"/bd-dev-pop kill {iid} {rid}")
        time.sleep(1)
        e1 = b6(f"info {iid}")["puzzle"]["energy"]
        check("kills feed the socket", e1 > 0, f"{e1 / 1e6:.2f} MJ of {pz.get('need', 0) / 1e6:.0f}")
        b6(f"charge {iid} 1")
        time.sleep(1.5)
        st = b6(f"info {iid}")["puzzle"]
        check("full socket opens the door", st["solved"] and st["doors"] == 0, f"solved {st['solved']}, doors {st['doors']}")
        drop(iid)

        # 4. bosses
        def boss(bid: str, mechs: str, tier: int = 5) -> tuple[int, dict]:
            b6(f"boss {bid} {mechs}")
            iid, info = make(tier)
            b = info.get("boss") or {}
            w = b6(f"wake {iid}")["boss"]
            check(f"{bid} wakes", w["state"] == "fight" and w["name"] == f"bd-boss-{bid}" and w["doors"] > 0,
                  f"state {w['state']}, {w['name']}, doors {w['doors']}, mechs {w['mechs']}")
            time.sleep(1)
            return iid, b6(f"info {iid}")["boss"]

        iid, b = boss("broodmother", "adds_waves,arena_hazard")
        check("broodmother: egg sacs", b["sacs"] == 4, f"{b['sacs']} sacs")
        # effective health: same hit on the boss and on a vanilla spawner next to it
        res = rcon.cmd(f"/sc __brood-delve__ local inst = storage.instances[{iid}] local e = inst.boss.entity "
                       "local s = e.surface local v = s.create_entity({name = 'biter-spawner', force = 'bd-brood', "
                       "position = s.find_non_colliding_position('biter-spawner', {e.position.x + 12, e.position.y}, 20, 1)}) "
                       "local h0, v0 = e.health, v.health e.damage(300, 'player', 'fire') v.damage(300, 'player', 'fire') "
                       "rcon.print((h0 - e.health) .. '|' .. (v0 - v.health) .. '|' .. inst.boss.hp_mult) v.destroy()").strip()
        db, dv, hm = (float(x) for x in res.split("|"))
        check("effective health = hp x hp_mult(tier)", dv > 0 and abs(db * hm - dv) / dv < 0.05,
              f"boss -{db:.1f}, spawner -{dv:.1f}, mult {hm:.2f}")
        st = b6(f"parts {iid} sacs")["boss"]
        check("egg sacs destroyed", st["sacs"] == 0, f"{st['sacs']}")
        b6(f"hp {iid} 0.001")
        rcon.cmd(f"/sc __brood-delve__ local e = storage.instances[{iid}].boss.entity e.damage(100000, 'player', 'explosion')")
        time.sleep(0.5)
        st = b6(f"info {iid}")["boss"]
        kills = rcon.cmd("/sc __brood-delve__ rcon.print(storage.boss_kills.broodmother or 0)").strip()
        check("boss death opens the doors and counts", st["state"] == "dead" and st["doors"] == 0 and kills == "1",
              f"state {st['state']}, doors {st['doors']}, kills {kills}")
        drop(iid)

        iid, b = boss("behemoth_alpha", "adds_waves,summon_elites")
        b6(f"hp {iid} 0.25")
        time.sleep(1.5)
        st = b6(f"info {iid}")["boss"]
        check("behemoth alpha enrages under 30 %", st["enraged"], f"enraged {st['enraged']}")
        drop(iid)

        iid, b = boss("acid_queen", "arena_hazard,adds_waves")
        b6(f"hp {iid} 0.45")
        time.sleep(1.5)
        st = b6(f"info {iid}")["boss"]
        check("acid queen retreats (invulnerable)", st["invulnerable"], f"invulnerable {st['invulnerable']}")
        drop(iid)

        iid, b = boss("worm_tyrant", "adds_waves,summon_elites")
        check("worm tyrant: satellites", b["satellites"] == 4, f"{b['satellites']} satellites")
        b6(f"hp {iid} 0.6")
        time.sleep(1.5)
        st = b6(f"info {iid}")["boss"]
        moved = abs(st["ex"] - b["ex"]) + abs(st["ey"] - b["ey"]) > 1
        check("worm tyrant burrows elsewhere", moved and abs(st["hp"] - 0.6) < 0.05,
              f"({b['ex']:.0f},{b['ey']:.0f}) -> ({st['ex']:.0f},{st['ey']:.0f}), hp {st['hp']:.2f}")
        drop(iid)

        iid, b = boss("corrupted_core", "adds_waves,arena_hazard")
        check("corrupted core: pylons, turrets, shield", b["pylons"] == 4 and b["turrets"] == 3 and b["invulnerable"],
              f"pylons {b['pylons']}, turrets {b['turrets']}, invulnerable {b['invulnerable']}")
        res = rcon.cmd(f"/sc __brood-delve__ local e = storage.instances[{iid}].boss.entity local h0 = e.health "
                       "e.damage(500, 'player', 'explosion') rcon.print(h0 - e.health)").strip()
        check("shielded boss takes no damage", abs(float(res)) < 1e-6, f"-{res}")
        b6(f"parts {iid} pylons")
        time.sleep(1.5)
        st = b6(f"info {iid}")["boss"]
        check("pylons down: shield off", not st["invulnerable"], f"invulnerable {st['invulnerable']}")
        drop(iid)

        iid, b = boss("broodmother", "shield_phase,adds_waves")
        b6(f"hp {iid} 0.45")
        time.sleep(1.5)
        st = b6(f"info {iid}")["boss"]
        check("shield phase mechanic", st["pylons"] == 3 and st["invulnerable"], f"pylons {st['pylons']}, invulnerable {st['invulnerable']}")
        drop(iid)
        b6("boss clear")
    return ok


def scenario_m6b_client(exe, cfg, seed) -> bool:
    """M6b with a windowed client: the hive lock dial (a wrong code calls an ambush, the right one opens the
    door), Decipher's hint drawn for the player only, the boss bar (name, health, phase) and captures of the
    lock chamber and of a boss fight."""
    print("== m6b (windowed client)")
    ok = True

    def check(label: str, good: bool, detail: str = "") -> None:
        nonlocal ok
        print(f"  {label}: {detail} -> {'OK' if good else 'FAIL'}", flush=True)
        ok &= bool(good)

    src = SAVES / "perf-active.zip"
    if not src.exists():
        check("client part", False, "run the perf scenario first"); return False
    save = SAVES / "m6b-client.zip"
    save.write_bytes(src.read_bytes())
    out_dir = DEV / "client-write-data" / "script-output"
    for f in out_dir.glob("bd-m6b-*.png"):
        f.unlink()
    SC = "/sc __brood-delve__ "

    def body(rcon) -> None:
        b6 = lambda c: rjson(rcon, "/bd-dev-m6b " + c)
        players = rcon.cmd("/sc rcon.print(#game.connected_players)").strip()
        check("client connected", players == "1", players)
        lair_ids = [l[0] for l in lairs_json(rcon)["lairs"]]
        for lair in lair_ids:
            rcon.cmd(SC + f"storage.lairs[{lair}].tier = 9")
        rcon.cmd(SC + "local p = storage.players[1] p.talents.decipher = 3 p.stats = nil")

        def leave(iid: int) -> None:
            rjson(rcon, "/bd-dev-exit")
            time.sleep(4)
            rcon.cmd(f"/bd-dev-instance delete {iid}")
            time.sleep(1)

        def enter(rooms: str) -> int:
            """Enters the first lair whose dungeon is not the fallback plan (that one has no lock)."""
            rcon.cmd("/bd-dev-m6 room clear")
            rcon.cmd("/bd-dev-m6 room " + rooms)
            rcon.cmd("/bd-dev-m6 affixes none")
            for lair in lair_ids:
                r = rjson(rcon, f"/bd-dev-enter {lair}")
                if "id" not in r:  # lair cleared or on cooldown after an earlier step: try the next one
                    print(f"  (lair {lair} refused: {r})")
                    continue
                iid = r["id"]
                wait_ready(rcon, [iid])
                fb = rcon.cmd(SC + f"rcon.print(tostring(storage.instances[{iid}].layout.fallback))").strip()
                if fb != "true":
                    break
                leave(iid)
            deadline = time.time() + 30
            while time.time() < deadline:
                st = rcon.cmd("/sc rcon.print(game.players[1].physical_surface.name .. '|' .. tostring(game.players[1].character ~= nil))").strip()
                if st.startswith("bd-lair-") and st.endswith("true"):
                    break
                time.sleep(0.3)
            time.sleep(1)
            rcon.cmd("/sc game.forces['bd-brood'].set_cease_fire('player', true) game.forces.player.set_cease_fire('bd-brood', true) "
                     "game.players[1].character.destructible = false")
            return iid

        # lock chamber: Decipher hint, wrong dial = ambush, right dials open the door
        iid = enter("key=lock_chamber")
        b6(f"goto {iid} lock")
        time.sleep(2)
        hints = rcon.cmd("/sc local n = 0 for _, o in pairs(rendering.get_all_objects('brood-delve')) do "
                         "if o.valid and o.type == 'text' and o.players and #o.players == 1 then n = n + 1 end end rcon.print(n)").strip()
        check("Decipher draws the code for the player", hints != "0", f"{hints} hint(s)")
        rcon.cmd("/sc game.players[1].clear_console()")
        rcon.cmd("/bd-dev-dshot bd-m6b-lock.png 0.7 gui")
        rcon.cmd(SC + "local p = game.players[1] local e = p.physical_surface.find_entities_filtered({name = 'bd-hive-lock'})[1] p.opened = e")
        time.sleep(1)
        dial = rcon.cmd("/sc rcon.print(tostring(game.players[1].gui.screen.bd_lock_dial ~= nil))").strip()
        check("opening the lock shows the dial", dial == "true", dial)
        rcon.cmd("/bd-dev-dshot bd-m6b-dial.png 1 gui")
        near = "/sc local c = game.players[1].character rcon.print(c.surface.count_entities_filtered({position = c.position, radius = 16, force = 'bd-brood', type = 'unit'}))"
        n0 = int(rcon.cmd(near).strip())
        w = b6(f"dial {iid} wrong")
        time.sleep(0.5)
        n1 = int(rcon.cmd(near).strip())
        check("wrong dial calls an ambush", not w["right"] and n1 > n0, f"units around {n0} -> {n1}")
        r1 = b6(f"dial {iid}")
        r2 = b6(f"dial {iid}")
        st = b6(f"info {iid}")["puzzle"]
        check("right dials open the door (two codes at T9)", r1["right"] and r2["right"] and st["solved"] and st["doors"] == 0,
              f"stage after 1st {r1['stage']}, solved {st['solved']}, doors {st['doors']}")
        leave(iid)

        # boss: wake, bar, capture
        b6("boss broodmother adds_waves,arena_hazard")
        iid = enter("")
        b6(f"goto {iid} boss")
        time.sleep(3)
        bar = rcon.cmd("/sc local f = game.players[1].gui.top.bd_boss_bar rcon.print(f and (f.v.hp.value .. '|' .. tostring(f.v.title.caption[1])) or 'none')").strip()
        info = b6(f"info {iid}")["boss"]
        check("boss wakes when the party walks in, bar shown", info["state"] == "fight" and bar.startswith("1|bd-boss.title"),
              f"state {info['state']}, bar {bar}")
        rcon.cmd("/sc game.players[1].clear_console()")
        rcon.cmd("/bd-dev-dshot bd-m6b-broodmother.png 0.5 gui")
        b6(f"hp {iid} 0.4")
        time.sleep(1)
        bar = rcon.cmd("/sc local f = game.players[1].gui.top.bd_boss_bar rcon.print(f and f.v.hp.value or -1)").strip()
        check("bar follows the health", abs(float(bar) - 0.4) < 0.05, bar)
        b6(f"hp {iid} 0.001")
        rcon.cmd(SC + f"storage.instances[{iid}].boss.entity.damage(100000, 'player', 'explosion')")
        time.sleep(1)
        bar = rcon.cmd("/sc rcon.print(tostring(game.players[1].gui.top.bd_boss_bar ~= nil))").strip()
        check("bar gone with the boss", bar == "false", bar)
        leave(iid)
        b6("boss corrupted_core")
        iid = enter("")
        b6(f"goto {iid} boss")
        time.sleep(3)
        rcon.cmd("/sc game.players[1].clear_console()")
        rcon.cmd("/bd-dev-dshot bd-m6b-corrupted-core.png 0.5 gui")
        leave(iid)
        # 1.1.0: every boss in daylight, close up (art, skin, arena sigil, crown); adapted units around the last one
        crowned = {"behemoth_alpha", "acid_queen", "worm_tyrant"}
        for boss in ("broodmother", "behemoth_alpha", "acid_queen", "worm_tyrant", "corrupted_core"):
            b6(f"boss {boss}")
            iid = enter("")
            rcon.cmd(SC + f"storage.instances[{iid}].adapt = 'fire'")
            b6(f"goto {iid} boss")
            time.sleep(3)
            sig = rcon.cmd(SC + f"local b = storage.instances[{iid}].boss "
                           "rcon.print(tostring(b.sigil and b.sigil.valid) .. '|' .. #rendering.get_all_objects('brood-delve'))").strip()
            has_sigil, n_obj = sig.split("|")
            check(f"{boss} adornments", (has_sigil == "true") == (boss in crowned), f"arena sigil {has_sigil}, render objects {n_obj}")
            rcon.cmd(SC + f"local b = storage.instances[{iid}].boss local p = game.players[1] local s = p.physical_surface "
                     "s.always_day = true p.teleport(s.find_non_colliding_position('character', {b.entity.position.x, "
                     "b.entity.position.y + 7}, 10, 0.5) or p.position)")
            time.sleep(1.5)
            rcon.cmd("/sc game.players[1].clear_console()")
            rcon.cmd(f"/bd-dev-dshot bd-110-boss-{boss}.png 1")
            if boss == "broodmother":  # broodlings (hive-veins skin) hatch from the sacs; chitin skins on elites
                rcon.cmd("/sc game.players[1].character.destructible = false")
                brood = "0"
                for _ in range(20):
                    time.sleep(1)
                    brood = rcon.cmd("/sc rcon.print(game.players[1].physical_surface.count_entities_filtered({name = "
                                     "{'bd-small-biter-brood', 'bd-medium-biter-brood', 'bd-big-biter-brood', "
                                     "'bd-behemoth-biter-brood'}}))").strip()
                    if brood.isdigit() and int(brood) > 0:
                        break
                check("broodlings hatched (hive-veins skin)", brood.isdigit() and int(brood) > 0, brood)
                rcon.cmd("/sc local p = game.players[1] local s = p.physical_surface "
                         "for i, n in ipairs({'bd-big-biter-elite', 'bd-big-spitter-elite', 'bd-behemoth-biter-elite', "
                         "'bd-behemoth-spitter-elite'}) do local pos = s.find_non_colliding_position(n, "
                         "{p.position.x - 6 + i * 3, p.position.y - 3}, 6, 0.5) "
                         "if pos then s.create_entity({name = n, position = pos, force = 'enemy'}) end end")
                time.sleep(1.5)
                rcon.cmd(f"/bd-dev-dshot bd-110-skins-elites-broodlings.png 1")
                rcon.cmd("/sc local s = game.players[1].physical_surface for _, e in ipairs(s.find_entities_filtered("
                         "{name = {'bd-big-biter-elite', 'bd-big-spitter-elite'}})) do e.damage(10000000, 'player', 'explosion') end")
                time.sleep(0.4)
                corpses = rcon.cmd("/sc rcon.print(game.players[1].physical_surface.count_entities_filtered({name = "
                                   "{'bd-big-biter-elite-corpse', 'bd-big-spitter-elite-corpse'}}))").strip()
                check("elite skinned corpses", corpses.isdigit() and int(corpses) >= 2, corpses)
                rcon.cmd("/sc game.players[1].character.destructible = true")
            if boss in ("behemoth_alpha", "acid_queen"):  # skins on attack and death (corpse of its own)
                rcon.cmd(SC + f"local b = storage.instances[{iid}].boss local p = game.players[1] "
                         "p.character.destructible = false p.teleport(p.physical_surface.find_non_colliding_position("
                         "'character', {b.entity.position.x, b.entity.position.y + 4}, 6, 0.5) or p.position)")
                time.sleep(2)
                rcon.cmd(f"/bd-dev-dshot bd-110-boss-{boss}-attack.png 1")
                rcon.cmd(SC + f"storage.instances[{iid}].boss.entity.damage(10000000, 'player', 'explosion')")
                time.sleep(0.4)
                rcon.cmd(f"/bd-dev-dshot bd-110-boss-{boss}-die.png 1")
                corpse = rcon.cmd(f"/sc rcon.print(game.players[1].physical_surface.count_entities_filtered("
                                  f"{{name = 'bd-boss-{boss}-corpse'}}))").strip()
                check(f"{boss} skinned corpse", corpse == "1", corpse)
                rcon.cmd("/sc game.players[1].character.destructible = true")
            if boss == "corrupted_core":  # adapted (fire) and elite units of a populated room
                rjson(rcon, f"/bd-dev-pop activate {iid} all")
                time.sleep(2)
                rjson(rcon, f"/bd-dev-pop goto {iid}")
                time.sleep(1)
                rcon.cmd("/sc game.players[1].physical_surface.always_day = true game.players[1].clear_console()")
                rcon.cmd("/bd-dev-dshot bd-110-room-adapted.png 1")
            rcon.cmd("/sc game.players[1].physical_surface.always_day = false")
            leave(iid)
        b6("boss clear")
        rcon.cmd("/bd-dev-m6 room clear")

    client_session(exe, cfg, save, "m6b-client", body)
    return ok


def m6c_locale_needed() -> set:
    """Locale keys the M6c code asks for: boons, rarities, shrine texts."""
    cfg = (fc.MOD_SRC / "prototypes" / "config" / "boons.lua").read_text(encoding="utf-8")
    ids = re.findall(r'\{ id = "(\w+)"', cfg)
    need = {f"bd-boon.{i}" for i in ids} | {f"bd-boon-desc.{i}" for i in ids}
    need |= {f"bd-boon-rarity.{r}" for r in ("common", "rare", "epic")}
    need |= {f"bd-shrine.{k}" for k in ("title", "help", "pick", "chosen", "already", "lost")}
    need |= {"entity-name.bd-shrine", "bd-room.shrine", "bd-room-hint.shrine"}
    need |= {f"bd-tree.{t}" for t in ("vanguard", "artificer", "xenologist", "pathfinder")}
    return need


def scenario_m6c(exe, cfg, seed) -> bool:
    """M6c with a windowed client: locale, the shrine room built, the offer shown on entering (3 cards,
    seeded), a pick changing the stats through Stats.total, the boon lost on leaving and on death, Deep
    Delver (4 cards, one positive lair affix more) and captures."""
    print("== m6c (windowed client)")
    ok = True

    def check(label: str, good: bool, detail: str = "") -> None:
        nonlocal ok
        print(f"  {label}: {detail} -> {'OK' if good else 'FAIL'}", flush=True)
        ok &= bool(good)

    need = m6c_locale_needed()
    for lang in ("fr", "en"):
        missing = sorted(need - locale_keys(lang))
        check(f"locale {lang}", not missing, f"{len(need)} keys" + (f", missing {missing}" if missing else ""))
    src = SAVES / "perf-active.zip"
    if not src.exists():
        check("client part", False, "run the perf scenario first"); return False
    save = SAVES / "m6c-client.zip"
    save.write_bytes(src.read_bytes())
    out_dir = DEV / "client-write-data" / "script-output"
    for f in out_dir.glob("bd-m6c-*.png"):
        f.unlink()
    SC = "/sc __brood-delve__ "
    positive = set(re.findall(r"^    (\w+) = \{[^\n]*positive = true", (fc.MOD_SRC / "prototypes" / "config" / "lair_affixes.lua")
                              .read_text(encoding="utf-8"), re.M))

    def body(rcon) -> None:
        c6 = lambda c: rjson(rcon, "/bd-dev-m6c " + c)
        lair_ids = [l[0] for l in lairs_json(rcon)["lairs"]]
        for lair in lair_ids:
            rcon.cmd(SC + f"storage.lairs[{lair}].tier = 4")
        rcon.cmd(SC + "local p = storage.players[1] p.talents = {} p.stats = nil")

        def leave(iid: int) -> None:
            rjson(rcon, "/bd-dev-exit")
            time.sleep(4)
            rcon.cmd(f"/bd-dev-instance delete {iid}")
            time.sleep(1)

        def enter(affixes: str = "none") -> int:
            deadline = time.time() + 40  # after a death: wait for the respawn
            while time.time() < deadline and rcon.cmd("/sc rcon.print(tostring(game.players[1].character ~= nil))").strip() != "true":
                time.sleep(0.5)
            rcon.cmd("/bd-dev-m6 room clear")
            rcon.cmd("/bd-dev-m6 room treasure=shrine")
            rcon.cmd("/bd-dev-m6 affixes " + affixes)
            for lair in lair_ids:
                iid = rjson(rcon, f"/bd-dev-enter {lair}")["id"]
                wait_ready(rcon, [iid])
                deadline = time.time() + 30
                while time.time() < deadline:
                    st = rcon.cmd("/sc rcon.print(game.players[1].physical_surface.name .. '|' .. tostring(game.players[1].character ~= nil))").strip()
                    if st.startswith("bd-lair-") and st.endswith("true"):
                        break
                    time.sleep(0.3)
                if c6(f"info {iid}")["shrines"]:
                    break
                leave(iid)
            time.sleep(1)
            rcon.cmd("/sc game.forces['bd-brood'].set_cease_fire('player', true) game.forces.player.set_cease_fire('bd-brood', true) "
                     "game.players[1].character.destructible = false")
            return iid

        # 1. offer on entering, pick, stats
        iid = enter()
        info = c6(f"info {iid}")
        check("shrine built", len(info["shrines"]) == 1 and info["shrines"][0]["entity"], str(info["shrines"]))
        base = c6("stats")
        c6(f"goto {iid}")
        time.sleep(2)
        cards = rcon.cmd("/sc local f = game.players[1].gui.screen.bd_shrine rcon.print(f and #f.cards.children or -1)").strip()
        check("offer shown on entering the shrine room", cards == "3", f"{cards} cards")
        rcon.cmd("/sc game.players[1].clear_console()")
        rcon.cmd("/bd-dev-dshot bd-m6c-shrine.png 1 gui")
        offer = c6(f"offer {iid}")["offer"]
        r = c6(f"pick {iid} first")
        changed = json.dumps(r["stats"], sort_keys=True) != json.dumps(base, sort_keys=True)
        gui = rcon.cmd("/sc rcon.print(tostring(game.players[1].gui.screen.bd_shrine ~= nil))").strip()
        check("pick applies the boon through the stats", r["ok"] and changed and gui == "false",
              f"{r['boon']} from {offer}, stats changed {changed}")
        again = c6(f"pick {iid} {offer[1]}")
        check("one boon per shrine", not again["ok"], str(again["ok"]))
        leave(iid)
        after = c6("stats")
        boons = rcon.cmd(SC + "rcon.print(serpent.line(storage.players[1].boons))").strip()
        check("boon lost on leaving", json.dumps(after, sort_keys=True) == json.dumps(base, sort_keys=True) and boons == "{}",
              f"boons {boons}")

        # 2. death drops the boons too
        iid = enter()
        c6(f"goto {iid}")
        time.sleep(1)
        c6(f"pick {iid} first")
        rcon.cmd("/sc local c = game.players[1].character c.destructible = true c.die()")
        time.sleep(2)
        boons = rcon.cmd(SC + "rcon.print(serpent.line(storage.players[1].boons))").strip()
        check("boon lost on death", boons == "{}", boons)
        time.sleep(6)
        rcon.cmd(f"/bd-dev-instance delete {iid}")
        time.sleep(1)

        # 3. Deep Delver: 4 cards, one positive lair affix more
        rcon.cmd(SC + "local p = storage.players[1] p.talents = { deep_delver = 1 } p.stats = nil")
        rcon.cmd("/bd-dev-m6 affixes clear")
        iid = enter("clear")
        affixes = rcon.cmd(SC + f"rcon.print(table.concat(storage.instances[{iid}].affixes, ','))").strip().split(",")
        c6(f"goto {iid}")
        time.sleep(2)
        cards = rcon.cmd("/sc local f = game.players[1].gui.screen.bd_shrine rcon.print(f and #f.cards.children or -1)").strip()
        check("Deep Delver: 4 boons offered", cards == "4", f"{cards} cards")
        check("Deep Delver: a positive lair affix", any(a in positive for a in affixes), f"affixes {affixes}")
        rcon.cmd("/sc game.players[1].clear_console()")
        rcon.cmd("/bd-dev-dshot bd-m6c-shrine-deep.png 1 gui")
        leave(iid)
        rcon.cmd(SC + "local p = storage.players[1] p.talents = {} p.stats = nil")
        rcon.cmd("/bd-dev-m6 room clear")
        rcon.cmd("/bd-dev-m6 affixes clear")

    client_session(exe, cfg, save, "m6c-client", body)
    return ok


def m7_locale_needed() -> set:
    """Locale keys of the M7 prototypes and messages."""
    src = fc.MOD_SRC
    mat = (src / "prototypes" / "config" / "materials.lua").read_text(encoding="utf-8")
    items_block = mat[mat.index("items = {"):mat.index("},", mat.index("items = {"))]
    items = set(re.findall(r'"(bd-[a-z0-9-]+)"', items_block)) - {"bd-ichor"}
    muts = set(re.findall(r'item = "(bd-mutagen-[a-z]+)"', (src / "prototypes" / "config" / "mutagens.lua").read_text(encoding="utf-8")))
    buildings = {"bd-chitin-wall-player", "bd-acid-sprayer", "bd-brood-incubator", "bd-ichor-generator", "bd-hive-drill",
                 "bd-pheromone-beacon", "bd-xeno-analyzer", "bd-extraction-link"}
    need = {f"item-name.{n}" for n in items | muts | buildings | {"bd-portable-fab", "bd-bio-module-1", "bd-bio-module-2", "bd-bio-module-3"}}
    need |= {f"entity-name.{n}" for n in buildings | {"bd-ichor-vent", "bd-hive-ore", "bd-ichor-wellhead",
                                                     "bd-portable-fab-machine"}}
    need |= {"fluid-name.bd-ichor"}
    techs = set(re.findall(r'tech\("(bd-[a-z0-9-]+)"', (src / "prototypes" / "items" / "materials.lua").read_text(encoding="utf-8")))
    need |= {f"technology-name.{t}" for t in techs} | {f"technology-description.{t}" for t in techs}
    need |= {f"recipe-name.{r}" for r in ("bd-chitin-plate-from-ore", "bd-catalysed-plastic", "bd-ichor-from-fish",
                                         "bd-ichor-from-wood", "bd-ichor-from-chitin", "bd-insight")}
    need |= {f"bd-aftermath.{k}" for k in ("cleared", "claim", "claim-tooltip", "purge", "purge-tooltip", "claimed", "purged",
                                          "starved", "wellhead-lost")}
    need |= {"bd-mutagen.used", "bd-mutagen.need-rank", "bd-link.outside", "bd-link.linked",
             "bd-lair-state.outpost", "bd-lair-state.purged"}
    return need


def scenario_m7(exe, cfg, seed) -> bool:
    """M7 (server only): boss kill clears the lair (force bonus), claim -> fed wellhead makes Ichor, starving
    relapses, purge (loot chest, evolution down, capped bonuses), schematic pity, Insight capped per hour,
    Extraction Link, acid sprayer, pheromone beacon, chitin drops, hive ore and ichor vents in dungeons."""
    print("== m7 (server)")
    ok = True

    def check(label: str, good: bool, detail: str = "") -> None:
        nonlocal ok
        print(f"  {label}: {detail} -> {'OK' if good else 'FAIL'}", flush=True)
        ok &= bool(good)

    need = m7_locale_needed()
    for lang in ("fr", "en"):
        missing = sorted(need - locale_keys(lang))
        check(f"locale {lang}", not missing, f"{len(need)} keys" + (f", missing {missing}" if missing else ""))

    fc.ensure_layout(Path(fc.load_env()["FACTORIO_PATH"]), enable_mod=True)
    save = create_save(exe, cfg, "m7", seed + 17)
    with Server(exe, cfg, save, "m7") as rcon:
        for _ in range(2):
            rcon.cmd("/sc rcon.print('ack')")
        rcon.cmd("/bd-dev-generate 32")
        s = wait_jobs(rcon)
        lair_ids = [l[0] for l in s["lairs"]]
        assert rjson(rcon, "/bd-dev-setting bd-max-instances 8")["value"] == 8
        m7 = lambda c: rjson(rcon, "/bd-dev-m7 " + c)

        def make(lair: int, tier: int, rooms: str = "") -> int | None:
            rcon.cmd("/bd-dev-m6 room clear")
            if rooms:
                rcon.cmd("/bd-dev-m6 room " + rooms)
            rcon.cmd("/bd-dev-m6 affixes none")
            rcon.cmd(f"/sc __brood-delve__ storage.lairs[{lair}].tier = {tier}")
            iid = rjson(rcon, f"/bd-dev-instance create {lair}")["id"]
            wait_ready(rcon, [iid])
            return iid

        # 1. boss kill -> cleared, health bonus
        a, b = lair_ids[0], lair_ids[1]
        i1 = make(a, 4)
        r = m7(f"kill_boss {i1}")
        bon = m7("bonus")
        check("boss kill clears the lair", r["ok"] and r["lair_state"] == "cleared", f"boss {r.get('state')}, lair {r.get('lair_state')}")
        check("boss kill force bonus", bon["health"] == 10, f"character health +{bon['health']}")

        # 2. claim -> outpost, fed wellhead makes ichor, starving relapses
        c = m7(f"claim {a}")
        li = m7(f"lair {a}")
        check("claim makes an outpost", c["ok"] and li["state"] == "outpost" and li["outpost"]["valid"], str(li))
        f = m7(f"feed {a} raw-fish 5")
        time.sleep(6)
        li = m7(f"lair {a}")
        check("fed wellhead makes Ichor", f["ok"] and li["outpost"]["ichor"] > 0 and li["outpost"]["done"] > 0,
              f"ichor {li['outpost']['ichor']}, crafts {li['outpost']['done']}")
        time.sleep(5.5)  # upkeep poll (300 ticks) saw the production
        li = m7(f"lair {a}")
        check("upkeep check follows production", li["outpost"]["last_done"] > 0, f"last_done {li['outpost']['last_done']}")
        r = m7(f"starve {a}")
        li = m7(f"lair {a}")
        check("starved outpost relapses", r["state"] == "awake" and "outpost" not in li, f"state {r['state']}")

        # 3. purge: chest, nests, evolution down (capped), bonuses
        rcon.cmd("/sc game.forces.enemy.set_evolution_factor(0.5, game.surfaces.nauvis)")
        i2 = make(b, 6)
        m7(f"kill_boss {i2}")
        e0 = m7("evo")["evo"]
        p = m7(f"purge {b}")
        e1 = m7("evo")["evo"]
        li = m7(f"lair {b}")
        bon = m7("bonus")
        check("purge: loot, entrance gone", p["ok"] and p["items"] > 0 and li["state"] == "purged" and not li["entrance"],
              f"{p['items']} item kinds, {p['nests']} nests, state {li['state']}")
        check("purge lowers evolution", abs((e0 - e1) - 0.06) < 1e-6, f"{e0:.3f} -> {e1:.3f}")
        check("purge force bonuses", abs(bon["mining"] - 0.02) < 1e-9 and abs(bon["lab"] - 0.03) < 1e-9,
              f"mining {bon['mining']}, lab {bon['lab']}")
        rcon.cmd(f"/bd-dev-instance delete {i1}")
        rcon.cmd(f"/bd-dev-instance delete {i2}")
        time.sleep(1)

        # 4. schematic pity
        r = m7("schematic 12")
        check("schematic pity", r["got"] >= 3, f"{r['got']} schematics in 12 major caches")

        # 5. Insight: capped per hour
        r = m7("insight 10")
        t1 = m7("insight_tick")
        t2 = m7("insight_tick")
        check("Insight adds research progress", r["ok"] and t1["progress"] > r["progress"],
              f"{r['research']} ({r['units']} units): {r['progress']:.2f} -> {t1['progress']:.2f}")
        check("Insight capped per hour", abs(t2["progress"] - t1["progress"]) < 1e-9 and t2["sparks_left"] > 0,
              f"then {t2['progress']:.2f}, {t2['sparks_left']} sparks waiting")

        # 6. dungeon resources, chitin drops, Extraction Link
        i3 = make(lair_ids[2], 3)
        rcon.cmd(f"/bd-dev-pop activate {i3} all")
        time.sleep(4)
        r = m7(f"chitin {i3} 40")
        check("kills drop chitin", r["chitin"] > 0, f"{r['killed']} kills, {r['chitin']} chitin")
        r = m7(f"link {i3}")
        li = m7(f"lair {lair_ids[2]}")
        check("Extraction Link shares with the entrance", r["ok"] and li.get("link", {}).get("iron-plate") == 37,
              f"link {r.get('link_id')}, entrance {li.get('link')}")
        rcon.cmd(f"/bd-dev-instance delete {i3}")
        found_ore = found_vent = None
        for rooms, key in (("generic=ore_vein", "hive_ore"), ("generic=ichor_well", "vents")):
            for lair in lair_ids[3:12]:
                iid = make(lair, 8, rooms)
                h = m7(f"hive_ore {iid}")
                rcon.cmd(f"/bd-dev-instance delete {iid}")
                time.sleep(0.5)
                if h[key] > 0:
                    if key == "hive_ore":
                        found_ore = h
                    else:
                        found_vent = h
                    break
        check("hive ore veins in deep dungeons", found_ore is not None, str(found_ore))
        check("ichor wells pump Ichor", found_vent is not None and found_vent["crude"] == 0, str(found_vent))

        # 7. acid sprayer, pheromone beacon
        r = m7("sprayer")
        deadline = time.time() + 20
        while True:
            time.sleep(2)
            sc = m7("sprayer_check")
            if sc["hit"] > 0 or time.time() > deadline:
                break
        check("acid sprayer hurts with Ichor", r["ok"] and sc["hit"] > 0, f"{sc['hit']}/4 biters hit, {sc['flames']} acid puddles")
        r = m7("beacon")
        time.sleep(6)
        bc = m7("beacon_check")
        check("pheromone beacon absorbs pollution", r["ok"] and bc["after"] < r["before"],
              f"{r['before']:.0f} -> {bc['after']:.0f}")
    return ok


def scenario_m8(exe, cfg, seed) -> bool:
    """M8 (server only): Heat pressures (forced affixes, multipliers, budget with the party, no shrine, enraged boss),
    Hall record, hive adaptation (tally, threshold, variants spawned, mirror), Incursions (group, setting), Codex tiers."""
    print("== m8 (server)")
    ok = True

    def check(label: str, good: bool, detail: str = "") -> None:
        nonlocal ok
        print(f"  {label}: {detail} -> {'OK' if good else 'FAIL'}", flush=True)
        ok &= bool(good)

    src = fc.MOD_SRC
    need = set()
    for lang_file in ("meta.cfg",):
        need |= {k for k in locale_file_keys(src / "locale" / "en" / lang_file)}
    heat = (src / "prototypes" / "config" / "heat.lua").read_text(encoding="utf-8")
    for pid in re.findall(r'id = "([a-z_]+)"', heat):
        need |= {f"bd-heat.{pid}", f"bd-heat-desc.{pid}"}
    need |= {"bd-lair-affix.mirror", "bd-lair-affix-desc.mirror"}
    for lang in ("fr", "en"):
        missing = sorted(need - locale_keys(lang))
        check(f"locale {lang}", not missing, f"{len(need)} keys" + (f", missing {missing}" if missing else ""))

    fc.ensure_layout(Path(fc.load_env()["FACTORIO_PATH"]), enable_mod=True)
    save = create_save(exe, cfg, "m8", seed + 23)
    with Server(exe, cfg, save, "m8") as rcon:
        for _ in range(2):
            rcon.cmd("/sc rcon.print('ack')")
        rcon.cmd("/bd-dev-generate 32")
        s = wait_jobs(rcon)
        lair_ids = [l[0] for l in s["lairs"]]
        assert rjson(rcon, "/bd-dev-setting bd-max-instances 8")["value"] == 8
        m8 = lambda c: rjson(rcon, "/bd-dev-m8 " + c)

        def make(lair: int, tier: int, pressures: str = "none", party: int = 1, rooms: str = "", affixes: str = "none") -> dict:
            rcon.cmd("/bd-dev-m6 room clear")
            if rooms:
                rcon.cmd("/bd-dev-m6 room " + rooms)
            rcon.cmd("/bd-dev-m6 affixes " + affixes)
            rcon.cmd(f"/sc __brood-delve__ storage.lairs[{lair}].tier = {tier}")
            r = m8(f"create {lair} {pressures} {party}")
            wait_ready(rcon, [r["id"]])
            return r

        # 1. Heat: forced affixes, multipliers, enraged boss
        a = lair_ids[0]
        r = make(a, 4, "swarm,armored,timer,boss_enraged")
        check("heat total and forced affixes", r["heat"] == 6 and "armored" in r["affixes"] and "collapsing" in r["affixes"],
              f"heat {r['heat']}, affixes {r['affixes']}")
        check("heat multipliers", r["reward_mult"] >= 1.6 - 1e-9 and r["xp_mult"] >= 1.48 - 1e-9 and r["ilvl_bonus"] == 1
              and abs(r["budget_mult"] - 1.25) < 1e-9 and r["boss_enraged"],
              f"loot x{r['reward_mult']:.2f}, xp x{r['xp_mult']:.2f}, ilvl +{r['ilvl_bonus']}, budget x{r['budget_mult']}, enraged {r['boss_enraged']}")
        k = rjson(rcon, f"/bd-dev-m7 kill_boss {r['id']}")
        hall = m8("hall")["top"]
        check("Hall records the heat", k["ok"] and any(h["lair"] == a and h["heat"] == 6 for h in hall), f"{hall[:2]}")
        # 2. budget: swarm + party of 2 = x2.0 on the same layout
        b = lair_ids[1]
        r0 = make(b, 5)
        p0 = m8(f"plan {r0['id']}")
        rcon.cmd(f"/bd-dev-instance delete {r0['id']}")
        rcon.cmd(f"/sc __brood-delve__ storage.lairs[{b}].run_count = 0")  # same run seed: same archetypes
        r1 = make(b, 5, "swarm", 2)
        p1 = m8(f"plan {r1['id']}")
        ratio = p1["budget"] / max(1, p0["budget"])
        check("swarm and party scale the threat budget", abs(ratio - 2.0) < 0.1 and r1["party_n"] == 2,
              f"budget {p0['budget']} -> {p1['budget']} (x{ratio:.2f}), units {p0['units']} -> {p1['units']}")
        rcon.cmd(f"/bd-dev-instance delete {r1['id']}")
        # 3. no shrine
        c = lair_ids[2]
        rs = make(c, 4, "none", 1, "treasure=shrine")
        arch0 = m8(f"plan {rs['id']}")["archetypes"]
        rcon.cmd(f"/bd-dev-instance delete {rs['id']}")
        rn = make(c, 4, "no_shrine", 1, "treasure=shrine")
        arch1 = m8(f"plan {rn['id']}")["archetypes"]
        rcon.cmd(f"/bd-dev-instance delete {rn['id']}")
        check("no_shrine pressure removes the shrine", arch0.get("shrine", 0) >= 1 and arch1.get("shrine", 0) == 0,
              f"shrines {arch0.get('shrine', 0)} -> {arch1.get('shrine', 0)}")
        # 4. adaptation: tally from damage, threshold, variants spawned, mirror
        m8("adapt_set none 0")
        d = lair_ids[3]
        ri = make(d, 3)
        m8(f"activate {ri['id']}")
        time.sleep(4)
        hit = rcon.cmd(f"/sc __brood-delve__ local i = storage.instances[{ri['id']}] local s = game.get_surface(i.surface_index) local n = 0 "
                       "for _, e in ipairs(s.find_entities_filtered({ type = 'unit' })) do e.damage(5, 'player', 'laser') n = n + 1 end "
                       "rcon.print(n)").strip()
        t = m8("adapt")
        check("damage feeds the adaptation tally", t["tally"].get("laser", 0) > 0, f"{hit} units hit, tally {t['tally']}, pick {t['pick']}")
        rcon.cmd(f"/bd-dev-instance delete {ri['id']}")
        m8("adapt_set fire 30000")
        t = m8("adapt")
        rf = make(d, 3)
        m8(f"activate {rf['id']}")
        time.sleep(4)
        names = m8(f"units {rf['id']}")["names"]
        adapted = sum(n for k2, n in names.items() if k2.endswith("-adapt-fire"))
        check("hive adapts to fire", t["pick"] == "fire" and rf["adapt"] == "fire" and adapted > 0,
              f"pick {t['pick']}, inst {rf['adapt']}, units {names}")
        rcon.cmd(f"/bd-dev-instance delete {rf['id']}")
        m8("adapt_set none 0")
        rm = make(d, 6, affixes="mirror")
        m8(f"activate {rm['id']}")
        time.sleep(4)
        names = m8(f"units {rm['id']}")["names"]
        adapted = sum(n for k2, n in names.items() if "-adapt-" in k2)
        plain = sum(n for k2, n in names.items() if "-adapt-" not in k2 and not k2.endswith("-elite") and not k2.startswith("bd-boss"))
        check("mirror adapts at once", rm["adapt"] == "physical" and "mirror" in rm["affixes"] and adapted > 0,
              f"adapt {rm['adapt']}, adapted {adapted}, plain {plain}")
        rcon.cmd(f"/bd-dev-instance delete {rm['id']}")
        # 5. Incursions
        e = lair_ids[4]
        inc = m8(f"incursion {e}")
        check("raging lair sends an Incursion", inc["ok"] and inc["members"] > 0 and inc["command"] == inc["attack"],
              f"{inc}")
        off = m8("incursion_tick off")
        on = m8("incursion_tick on")
        check("Incursions follow the setting", off["count"] == 0 and on["count"] >= 1, f"off {off['count']}, on {on['count']}")
        # 6. Codex tiers
        c1 = m8("credit small-biter 24")
        c2 = m8("credit small-biter 1")
        check("Codex tier at 25 kills", c1.get("bonus") == 0 and abs(c2.get("bonus", 0) - 0.02) < 1e-9, f"{c1} -> {c2}")
    return ok


def scenario_m8_client(exe, cfg, seed) -> bool:
    """M8 with a windowed client: Heat checkboxes in the lair preview (pressures saved, heat shown, used on entry),
    small satchel, Codex credit on kill and damage bonus, Codex and Hall tabs, Hive Speaker near a lair, captures."""
    print("== m8 (windowed client)")
    ok = True

    def check(label: str, good: bool, detail: str = "") -> None:
        nonlocal ok
        print(f"  {label}: {detail} -> {'OK' if good else 'FAIL'}", flush=True)
        ok &= bool(good)

    src = SAVES / "perf-active.zip"
    if not src.exists():
        check("client part", False, "run the perf scenario first"); return False
    save = SAVES / "m8-client.zip"
    save.write_bytes(src.read_bytes())
    out_dir = DEV / "client-write-data" / "script-output"
    for f in out_dir.glob("bd-m8-*.png"):
        f.unlink()
    SC = "/sc __brood-delve__ "

    def body(rcon) -> None:
        sc = lambda code: rcon.cmd(SC + code).strip()
        lair_ids = [l[0] for l in lairs_json(rcon)["lairs"]]
        sc("local p = storage.players[1] p.talents = {} p.stats = nil p.pressures = {}")
        rcon.cmd("/bd-dev-m6 affixes none")
        lair = lair_ids[0]
        sc(f"storage.lairs[{lair}].tier = 3")
        # 1. Heat checkboxes
        rjson(rcon, f"/bd-dev-m6 preview_gui {lair}")
        for pid in ("swarm", "small_satchel"):
            rjson(rcon, f"/bd-dev-m8 heat_click {pid}")
        pres = sc("rcon.print(table.concat(storage.players[1].pressures, ','))")
        label = rjson(rcon, "/bd-dev-m8 heat_label")
        check("Heat checkboxes set the pressures", pres == "swarm,small_satchel" and label["heat"] == "2", f"{pres}, heat {label['heat']}")
        rcon.cmd("/sc game.players[1].clear_console()")
        rcon.cmd("/bd-dev-dshot bd-m8-heat.png 1 gui")
        sc("local f = game.players[1].gui.screen.bd_lair_preview if f then f.destroy() end")
        # 2. entry uses them; small satchel
        iid = rjson(rcon, f"/bd-dev-enter {lair}")["id"]
        wait_ready(rcon, [iid])
        deadline = time.time() + 30
        while time.time() < deadline and not rcon.cmd("/sc rcon.print(game.players[1].physical_surface.name)").strip().startswith("bd-lair-"):
            time.sleep(0.3)
        time.sleep(1)
        info = rjson(rcon, f"/bd-dev-m8 inst {iid}")
        size = str(rjson(rcon, "/bd-dev-m8 satchel")["size"])
        check("entry uses the chosen pressures", info["heat"] == 2 and info["pressures"] == ["swarm", "small_satchel"], f"heat {info['heat']}")
        check("small satchel inside", size == "20", f"{size} slots")
        # 3. Codex credit on a kill by the character
        rcon.cmd("/sc game.forces['bd-brood'].set_cease_fire('player', true) game.players[1].character.destructible = false")
        before = rjson(rcon, "/bd-dev-m8 codex")["codex"].get("kills", {}).get("small-biter", 0)
        sc("local c = game.players[1].character local s = c.surface "
           "local pos = s.find_non_colliding_position('small-biter', { c.position.x + 4, c.position.y }, 8, 0.5) "
           "local u = s.create_entity({ name = 'small-biter', position = pos, force = 'bd-brood' }) u.die(game.players[1].force, c)")
        after = rjson(rcon, "/bd-dev-m8 codex")["codex"].get("kills", {}).get("small-biter", 0)
        check("kill by the character feeds the Codex", after == before + 1, f"small-biter {before} -> {after}")
        rjson(rcon, "/bd-dev-exit")
        time.sleep(4)
        size = str(rjson(rcon, "/bd-dev-m8 satchel")["size"])
        check("satchel back to full outside", size == "40", f"{size} slots")
        rcon.cmd(f"/bd-dev-instance delete {iid}")
        # 4. Codex damage bonus: big-biter, 100 laser, before / after 2000 kills (+8 %)
        h0 = rjson(rcon, "/bd-dev-m8 hit big-biter 100 laser")
        rjson(rcon, "/bd-dev-m8 credit big-biter 2000")
        h1 = rjson(rcon, "/bd-dev-m8 hit big-biter 100 laser")
        check("Codex damage bonus", abs(h1["lost"] - h0["lost"] * 1.08) < 0.5, f"lost {h0['lost']:.1f} -> {h1['lost']:.1f}")
        # 5. Codex and Hall tabs
        hid = rjson(rcon, f"/bd-dev-m8 create {lair_ids[1]} timer 1")["id"]
        wait_ready(rcon, [hid])
        rjson(rcon, f"/bd-dev-m7 kill_boss {hid}")
        rows = str(rjson(rcon, "/bd-dev-m8 delver 4 bd_codex_species")["cells"])
        check("Codex tab lists the species", rows == str(4 * 15), f"{rows} cells")
        rcon.cmd("/sc game.players[1].clear_console()")
        rcon.cmd("/bd-dev-dshot bd-m8-codex.png 1 gui")
        hall = str(rjson(rcon, "/bd-dev-m8 delver 5 bd_hall")["cells"])
        check("Hall tab lists the record", hall == "10", f"{hall} cells")
        rcon.cmd("/sc game.players[1].clear_console()")
        rcon.cmd("/bd-dev-dshot bd-m8-hall.png 1 gui")
        rjson(rcon, "/bd-dev-m8 delver 0")
        # 6. Hive Speaker near a lair entrance
        rcon.cmd("/sc game.players[1].character.destructible = true")
        sp0 = rjson(rcon, f"/bd-dev-m8 speaker {lair_ids[2]}")
        sc("local p = storage.players[1] p.talents = { hive_speaker = 1 } p.stats = nil")
        sp1 = rjson(rcon, f"/bd-dev-m8 speaker {lair_ids[2]}")
        check("Hive Speaker: guards ignore the player", sp0["destructible"] and not sp1["destructible"],
              f"destructible {sp0['destructible']} -> {sp1['destructible']}")
        sc("local p = storage.players[1] p.talents = {} p.stats = nil p.pressures = {}")

    client_session(exe, cfg, save, "m8-client", body)
    return ok


def scenario_mp(exe, cfg, seed) -> bool:
    """M8 acceptance: dedicated server + windowed client(s), one hour of scripted play at game speed x4: the players go
    down together (party), kill, clear the boss, come back, claim or purge, Incursions, Heat. Pass: no desync in any
    log, every client still connected at the end. MP_CLIENTS (default 1): a second client needs a second Factorio
    account (Steam clients of one account share its name and the server refuses the second)."""
    n_clients = int(os.environ.get("MP_CLIENTS", "1"))
    print(f"== mp (server + {n_clients} windowed client(s), 1 h of game time)")
    ok = True

    def check(label: str, good: bool, detail: str = "") -> None:
        nonlocal ok
        print(f"  {label}: {detail} -> {'OK' if good else 'FAIL'}", flush=True)
        ok &= bool(good)

    src = SAVES / "perf-active.zip"
    if not src.exists():
        check("mp", False, "run the perf scenario first"); return False
    save = SAVES / "mp.zip"
    save.write_bytes(src.read_bytes())
    clients = []
    for k in range(1, n_clients + 1):
        data = DEV / f"mp-client{k}-write-data"
        data.mkdir(parents=True, exist_ok=True)
        for old in ("factorio-current.log", "factorio-previous.log"):
            if (data / old).exists():
                (data / old).unlink()
        (data / "player-data.json").write_text(json.dumps({"service-username": f"Delver{k}"}), encoding="utf-8")
        ini = DEV / "config" / f"mp-client{k}.ini"
        ini.write_text("[path]\nread-data=__PATH__executable__/../../data\n" f"write-data={data.as_posix()}\n", encoding="utf-8")
        clients.append((data, ini))
    server = Server(exe, cfg, save, "mp")
    procs = []
    game_hour = 216000
    with server as rcon:
        try:
            for _ in range(2):
                rcon.cmd("/sc rcon.print('ack')")
            for data, ini in clients:
                procs.append(subprocess.Popen([str(exe), "-c", str(ini), "--mod-directory", str(MODS),
                                               "--mp-connect", f"127.0.0.1:{server.game_port}"],
                                              stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env=client_env()))
                time.sleep(20)
            deadline = time.time() + 240
            want = str(n_clients)
            while time.time() < deadline and rcon.cmd("/sc rcon.print(#game.connected_players)").strip() != want:
                time.sleep(3)
            n = rcon.cmd("/sc rcon.print(#game.connected_players)").strip()
            check("clients connected", n == want, f"{n} players")
            if n != want:
                return False
            time.sleep(8)
            rcon.cmd("/sc for _, p in pairs(game.players) do if p.controller_type == defines.controllers.cutscene then p.exit_cutscene() end end")
            m8 = lambda c: rjson(rcon, "/bd-dev-m8 " + c)
            lair_ids = [l[0] for l in lairs_json(rcon)["lairs"]]
            assert rjson(rcon, "/bd-dev-setting bd-max-instances 4")["value"] == 4
            rcon.cmd("/bd-dev-setting bd-incursion-interval-minutes 5")
            rcon.cmd("/bd-dev-m6 affixes clear")
            rcon.cmd("/bd-dev-m6 room clear")
            start = int(rcon.cmd("/sc rcon.print(game.tick)").strip())
            rcon.cmd("/sc game.speed = 4")
            t_real = time.time()
            runs = parties = bosses = 0
            heats = ["none", "swarm", "armored,darkness", "elites,toxic", "swarm,boss_enraged,no_shrine"]
            i = 0
            while True:
                tick = int(rcon.cmd("/sc rcon.print(game.tick)").strip())
                if tick - start >= game_hour or time.time() - t_real > 55 * 60:
                    break
                lair = lair_ids[i % len(lair_ids)]
                i += 1
                rcon.cmd(f"/sc __brood-delve__ local p = storage.players[1] or {{}} storage.players[1] = p "
                         f"p.pressures = {{}} for id in string.gmatch('{heats[i % len(heats)]}', '[^,]+') do "
                         "if id ~= 'none' then p.pressures[#p.pressures + 1] = id end end")
                if not m8(f"party_place {lair}")["ok"]:
                    continue
                time.sleep(1)
                r = rjson(rcon, f"/bd-dev-enter {lair}")
                if not r.get("ok"):
                    continue
                iid = r["id"]
                wait_ready(rcon, [iid], timeout=300)
                time.sleep(3)
                pl = m8("players")["players"]
                inside = [p for p in pl if p["inst"] == iid]
                runs += 1
                info = m8(f"inst {iid}")
                if len(inside) == n_clients and info.get("party_n") == n_clients:
                    parties += 1
                m8(f"activate {iid}")
                time.sleep(4)
                m8(f"kill {iid} 40")
                k = rjson(rcon, f"/bd-dev-m7 kill_boss {iid}")
                if k.get("ok"):
                    bosses += 1
                time.sleep(2)
                m8("exit_all")
                rcon.cmd("/sc game.force_crc()")
                time.sleep(4)
                rjson(rcon, f"/bd-dev-m7 {'claim' if i % 2 else 'purge'} {lair}")
                if i % 3 == 0:
                    m8(f"incursion {lair_ids[(i + 7) % len(lair_ids)]}")
                rcon.cmd(f"/bd-dev-instance delete {iid}")
                conn = rcon.cmd("/sc rcon.print(#game.connected_players)").strip()
                print(f"  run {runs}: lair {lair}, heat {info.get('heat')}, party {info.get('party_n')}, inside {len(inside)}, "
                      f"boss {k.get('ok')}, game min {(tick - start) / 3600:.1f}, connected {conn}", flush=True)
                if conn != want:
                    break
            tick = int(rcon.cmd("/sc rcon.print(game.tick)").strip())
            rcon.cmd("/sc game.speed = 1")
            n = rcon.cmd("/sc rcon.print(#game.connected_players)").strip()
            check("one hour of game time", tick - start >= game_hour, f"{(tick - start) / 3600:.1f} game minutes in {(time.time() - t_real) / 60:.1f} real minutes")
            check("the whole party went down together", runs > 0 and parties == runs, f"{parties}/{runs} runs, {bosses} bosses")
            check("every client still connected", n == want, f"{n} players")
        finally:
            for pr in procs:
                pr.terminate()
                try:
                    pr.wait(timeout=30)
                except subprocess.TimeoutExpired:
                    pr.kill()
            for _, ini in clients:
                subprocess.run(["powershell", "-NoProfile", "-Command",
                                "Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -like '*"
                                + str(ini) + "*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }"],
                               capture_output=True)
    logs = [DEV / "server-mp.log"] + [data / "factorio-current.log" for data, _ in clients]
    desync = desync_lines(logs)
    check("no desync in the logs", not desync, f"{len(logs)} logs" + (f", {desync[:3]}" if desync else ""))
    return ok


def scenario_m7_client(exe, cfg, seed) -> bool:
    """M7 with a windowed client: mutagens (effect, expiry, Mutagenesis gate, mask), the portable fab (deployed in a
    dungeon, packed on leaving), the claim / purge buttons of a cleared lair, captures."""
    print("== m7 (windowed client)")
    ok = True

    def check(label: str, good: bool, detail: str = "") -> None:
        nonlocal ok
        print(f"  {label}: {detail} -> {'OK' if good else 'FAIL'}", flush=True)
        ok &= bool(good)

    src = SAVES / "perf-active.zip"
    if not src.exists():
        check("client part", False, "run the perf scenario first"); return False
    save = SAVES / "m7-client.zip"
    save.write_bytes(src.read_bytes())
    out_dir = DEV / "client-write-data" / "script-output"
    for f in out_dir.glob("bd-m7-*.png"):
        f.unlink()
    SC = "/sc __brood-delve__ "

    def body(rcon) -> None:
        sc = lambda code: rcon.cmd(SC + code).strip()
        lair_ids = [l[0] for l in lairs_json(rcon)["lairs"]]
        sc("local p = storage.players[1] p.talents = {} p.stats = nil")

        def use(item: str) -> None:
            rcon.cmd(f"/sc local p = game.players[1] p.cursor_stack.set_stack({{name = '{item}', count = 1}}) "
                     "p.use_from_cursor(p.physical_position) p.cursor_stack.clear()")
            time.sleep(1.2)  # capsule cooldown is 60 ticks

        speed = lambda: float(rcon.cmd("/sc rcon.print(game.players[1].character.character_running_speed_modifier)").strip())
        # 1. haste: effect, then expiry
        s0 = speed()
        use("bd-mutagen-haste")
        muts = sc("rcon.print(serpent.line(storage.players[1].muts))")
        s1 = speed()
        check("haste mutagen applies", abs(s1 - s0 - 0.4) < 1e-6 and "haste" in muts, f"speed {s0:.2f} -> {s1:.2f}")
        sc("storage.players[1].muts.haste = game.tick")
        time.sleep(1.5)
        s2 = speed()
        check("mutagen expires", abs(s2 - s0) < 1e-6, f"speed back to {s2:.2f}")
        # 2. Mutagenesis gate, then the oblivion mask at rank 3
        n0 = int(rcon.cmd("/sc rcon.print(game.players[1].get_item_count('bd-mutagen-oblivion'))").strip())
        use("bd-mutagen-oblivion")
        n1 = int(rcon.cmd("/sc rcon.print(game.players[1].get_item_count('bd-mutagen-oblivion'))").strip())
        check("advanced mutagen needs Mutagenesis", n1 == n0 + 1, f"item given back ({n0} -> {n1})")
        rcon.cmd("/sc game.players[1].remove_item({name = 'bd-mutagen-oblivion', count = 1})")
        sc("local p = storage.players[1] p.talents = { mutagenesis = 3 } p.stats = nil")
        use("bd-mutagen-oblivion")
        masked = sc("local a = storage.players[1].abilities.mask rcon.print(tostring(a and a.until_tick > game.tick))")
        check("oblivion mutagen masks the player", masked == "true", masked)
        # 3. portable fab: deployed in a dungeon, packed on leaving
        sc("local p = storage.players[1] p.talents = { portable_fab = 1 } p.stats = nil")
        rcon.cmd("/bd-dev-m6 affixes none")
        iid = rjson(rcon, f"/bd-dev-enter {lair_ids[0]}")["id"]
        wait_ready(rcon, [iid])
        deadline = time.time() + 30
        while time.time() < deadline and not rcon.cmd("/sc rcon.print(game.players[1].physical_surface.name)").strip().startswith("bd-lair-"):
            time.sleep(0.3)
        time.sleep(1)
        rcon.cmd("/sc game.forces['bd-brood'].set_cease_fire('player', true) game.players[1].character.destructible = false")
        use("bd-portable-fab")
        fab = sc("local e = storage.rewards.fabs[1] rcon.print(tostring(e and e.valid and e.name))")
        check("portable fab deploys in a dungeon", fab == "bd-portable-fab-machine", fab)
        rcon.cmd("/sc game.players[1].clear_console()")
        rcon.cmd("/bd-dev-dshot bd-m7-portable-fab.png 1")
        ex = rjson(rcon, "/bd-dev-exit")
        time.sleep(4)
        print("  exit:", ex, rcon.cmd("/sc rcon.print(game.players[1].physical_surface.name)").strip())
        back = int(rcon.cmd("/sc rcon.print(game.players[1].get_item_count('bd-portable-fab'))").strip())
        gone = sc("rcon.print(tostring(storage.rewards.fabs[1] == nil))")
        check("portable fab packed on leaving", back == 1 and gone == "true", f"items {back}, fab gone {gone}")
        rcon.cmd(f"/bd-dev-instance delete {iid}")
        # 4. claim / purge buttons on a cleared lair
        rcon.cmd(f"/bd-lair-state {lair_ids[1]} cleared")
        rjson(rcon, f"/bd-dev-m6 preview_gui {lair_ids[1]}")
        btn = rcon.cmd("/sc local f = game.players[1].gui.screen.bd_lair_preview local n = {} "
                       "local function walk(e) for _, c in ipairs(e.children) do if c.type == 'button' then n[#n + 1] = c.name end walk(c) end end "
                       "if f then walk(f) end rcon.print(table.concat(n, ','))").strip()
        check("cleared lair offers claim and purge", "bd_lair_claim" in btn and "bd_lair_purge" in btn and "bd_lair_descend" not in btn, btn)
        rcon.cmd("/sc game.players[1].clear_console()")
        rcon.cmd("/bd-dev-dshot bd-m7-aftermath.png 1 gui")
        sc("local p = storage.players[1] p.talents = {} p.stats = nil")

    client_session(exe, cfg, save, "m7-client", body)
    return ok


def scenario_m6a(exe, cfg, seed) -> bool:
    """M6a (server only): every archetype forced and found on the surface (lake tiles, mines, rocks, ores,
    oil, spawners, waves, wrecks, chitin walls, market, ammo cache), a swarm hall sealed then opened wave
    after wave, forced lair affixes (darkness, collapse timer, bounty and hoarder elites, wide tunnels,
    puddles, trees, multipliers), the collapse deleting the instance, the preview of the next run, and
    the per-tick cost of a tier-10 dungeon with acid lakes while it generates."""
    print("== m6a (server)")
    ok = True

    def check(label: str, good: bool, detail: str = "") -> None:
        nonlocal ok
        print(f"  {label}: {detail} -> {'OK' if good else 'FAIL'}")
        ok &= bool(good)

    need = m6a_locale_needed()
    for lang in ("fr", "en"):
        missing = sorted(need - locale_keys(lang))
        check(f"locale {lang}", not missing, f"{len(need)} keys" + (f", missing {missing}" if missing else ""))

    fc.ensure_layout(Path(fc.load_env()["FACTORIO_PATH"]), enable_mod=True)
    save = create_save(exe, cfg, "m6a", seed + 11)
    with Server(exe, cfg, save, "m6a") as rcon:
        for _ in range(2):
            rcon.cmd("/sc rcon.print('ack')")
        rcon.cmd("/bd-dev-generate 32")
        s = wait_jobs(rcon)
        lairs = [l for l in s["lairs"] if l[4] not in ("flooded_burrows",)]
        lair = lairs[0][0]
        assert rjson(rcon, "/bd-dev-setting bd-max-instances 8")["value"] == 8

        def make(tier: int, rooms: str = "", affixes: str = "none") -> tuple[int, dict]:
            rcon.cmd("/bd-dev-m6 room clear")
            if rooms:
                rcon.cmd("/bd-dev-m6 room " + rooms)
            rcon.cmd("/bd-dev-m6 affixes " + affixes)
            rcon.cmd(f"/sc __brood-delve__ storage.lairs[{lair}].tier = {tier}")
            iid = rjson(rcon, f"/bd-dev-instance create {lair}")["id"]
            wait_ready(rcon, [iid])
            return iid, rjson(rcon, f"/bd-dev-m6 info {iid}")

        def drop(iid: int) -> None:
            rcon.cmd(f"/bd-dev-instance delete {iid}")
            time.sleep(0.5)

        # 1. every archetype, forced
        for arch, (roles, tier, test) in M6A_CASES.items():
            iid, info = make(tier, ",".join(f"{r}={arch}" for r in roles.split(",")))
            mine = [r for r in info["rooms"] if r["archetype"] == arch]
            good = len(mine) > 0 and all(test(r, info) for r in mine)
            sample = mine[0] if mine else {}
            check(f"archetype {arch}", good, f"{len(mine)} room(s), e.g. {sample.get('entities')} {sample.get('tiles')} "
                  f"kinds {sample.get('kinds')} spawns {sample.get('spawns')} caches {sample.get('caches')}")
            if arch == "swarm_hall" and mine:
                rid = mine[0]["id"]
                rjson(rcon, f"/bd-dev-pop activate {iid} {rid} waves")
                time.sleep(1.5)
                st = rjson(rcon, f"/bd-dev-m6 room_state {iid} {rid}")
                sealed = st["doors"] > 0 and st["wave"] == 1 and st["state"] == "active"
                waves = [st["wave"]]
                for _ in range(6):
                    rjson(rcon, f"/bd-dev-pop kill {iid} {rid}")
                    time.sleep(1.5)
                    st = rjson(rcon, f"/bd-dev-m6 room_state {iid} {rid}")
                    waves.append(st.get("wave"))
                    if st["state"] == "cleared":
                        break
                check("swarm hall sealed, waves, opened", sealed and st["state"] == "cleared" and st["doors"] == 0
                      and max(w for w in waves if w) == 3, f"waves {waves}, final {st}")
            drop(iid)

        # 2. forced lair affixes
        forced = "darkness,swarming,collapsing,bounty,hoarder,wide_tunnels,flooded,overgrown,rich_veins,fragile"
        iid, info = make(6, affixes=forced)
        tiles = sum(r["tiles"].get("water-shallow", 0) for r in info["rooms"])
        trees = sum(r["entities"].get("dead-tree-desert", 0) + r["entities"].get("dry-tree", 0) for r in info["rooms"])
        mult = 1.1 * 1.15 * 1.3 * 1.1 * 1.1 * 1.0 * 1.05 * 1.05 * 1.0 * 1.25
        check("lair affixes", info["affixes"] == forced.split(",") and abs(info["daytime"] - 0.5) < 1e-6
              and 0 < info["collapse_in"] <= 14 * 3600 and info["bounty"] == 1 and info["hoarder"] == 1
              and info["door_w"] >= 6 and tiles > 0 and trees > 0 and abs(info["reward_mult"] - mult) < 1e-6,
              f"daytime {info['daytime']}, collapse in {info['collapse_in']} ticks, bounty {info['bounty']}, hoarder "
              f"{info['hoarder']}, min door {info['door_w']}, puddles {tiles}, trees {trees}, reward x{info['reward_mult']:.3f}")
        rcon.cmd(f"/sc __brood-delve__ storage.instances[{iid}].collapse_tick = game.tick + 90")
        time.sleep(4)
        gone = str(iid) not in {str(k) for k in instances(rcon)}
        check("collapse deletes the instance", gone, f"instances {list(instances(rcon))}")
        if not gone:
            drop(iid)

        # 3. preview of the next run == the run that comes
        rcon.cmd("/bd-dev-m6 affixes clear")
        rcon.cmd("/bd-dev-m6 room clear")
        rcon.cmd(f"/sc __brood-delve__ storage.lairs[{lair}].tier = 9")
        pv = rjson(rcon, f"/bd-dev-m6 preview {lair}")
        iid = rjson(rcon, f"/bd-dev-instance create {lair}")["id"]
        wait_ready(rcon, [iid])
        info = rjson(rcon, f"/bd-dev-m6 info {iid}")
        check("preview = next run", pv["affixes"] == info["affixes"] and len(info["affixes"]) == 3,
              f"{pv['affixes']} / {info['affixes']}, rooms {[r['archetype'] for r in info['rooms']]}")
        drop(iid)

        # 4. per-tick cost: tier 10 with acid lakes and gauntlets, generating
        rcon.cmd("/bd-dev-m6 room generic=acid_lake,key=gauntlet")
        rcon.cmd("/bd-dev-m6 affixes flooded,overgrown")
        rcon.cmd(f"/sc __brood-delve__ storage.lairs[{lair}].tier = 10")
        r = rjson(rcon, f"/bd-dev-instance create {lair}")
        rcon.cmd("/server-save")
        time.sleep(2)
        gen_save = SAVES / "m6a-gen.zip"
        gen_save.write_bytes(save.read_bytes())
        wait_ready(rcon, [r["id"]])
    script, whole = script_tick_ms(exe, cfg, gen_save, ticks=1500)
    check("tier 10 generation with features", script[1] <= 2.0,
          f"worst {script[0]:.2f} ms (first surface of the session), next {script[1]:.2f} ms")
    print("== m6a (windowed client)")
    scenario_m6a_client(exe, cfg, seed, check)
    return ok


def scenario_weapons(exe, cfg, seed) -> bool:
    """W1 signature weapons (server only): Chimera type choice and streak block, Arc chain and wet bonus, Shard
    shatter / elite shield / spread / per-tick cap, Glaive return and refund, real fire through shooting_state,
    cleanup, no script error in the server log."""
    print("== weapons (server)")
    ok = True

    def check(label: str, good: bool, detail: str = "") -> None:
        nonlocal ok
        print(f"  {label}: {detail} -> {'OK' if good else 'FAIL'}", flush=True)
        ok &= bool(good)

    src = fc.MOD_SRC
    en, fr = (locale_file_keys(src / "locale" / lang / "weapons.cfg") for lang in ("en", "fr"))
    check("locale weapons.cfg en == fr", en == fr and len(en) > 0, f"{len(en)} keys, diff {sorted(en ^ fr)}")

    fc.ensure_layout(Path(fc.load_env()["FACTORIO_PATH"]), enable_mod=True)
    save = create_save(exe, cfg, "weapons", seed + 41)
    X, Y = 200, 200
    with Server(exe, cfg, save, "weapons") as rcon:
        for _ in range(2):
            rcon.cmd("/sc rcon.print('ack')")
        w = lambda c: rjson(rcon, "/bd-dev-weapons " + c)
        rcon.cmd(f"/sc local s = game.surfaces[1]; s.request_to_generate_chunks({{{X + 60}, {Y}}}, 4); "
                 f"s.force_generate_chunk_requests(); "
                 f"for _, e in pairs(s.find_entities_filtered({{area = {{{{{X - 40}, {Y - 40}}}, {{{X + 180}, {Y + 40}}}}}}})) do "
                 f"if e.valid and e.type ~= 'character' then e.destroy() end end; "
                 f"local t = {{}}; for x = {X - 40}, {X + 180} do for y = {Y - 40}, {Y + 40} do "
                 f"t[#t + 1] = {{name = 'lab-dark-1', position = {{x, y}}}} end end; s.set_tiles(t); "
                 f"game.forces.enemy.kill_all_units(); rcon.print('arena')")
        sel = rcon.cmd("/bd-selftest")
        check("selftest", "fail" not in sel.lower() and sel.strip() != "", sel.strip()[:300])

        # 1. Chimera on a variant that resists physical: never physical; a streak of 3 blocks the type
        sh = w(f"shooter {X} {Y}")["id"]
        u = w(f"spawn bd-medium-biter-adapt-physical 1 {X + 5} {Y}")["units"][0]
        h0 = w(f"inspect {u}")["health"]
        w("reset")
        w(f"fire chimera {sh} {u} 4")
        st = w("stats")["stats"].get("chimera", {})
        check("chimera avoids the resisted type", "physical" not in st and sum(st.values()) == 4, f"{st}")
        check("chimera streak switches type", len(st) >= 2 and max(st.values()) == 3, f"{st}")
        ins = w(f"inspect {u}")
        check("chimera hurts", ins["health"] < h0 - 1, f"health {h0:.1f} -> {ins['health']:.1f}")

        # 2. Arc: dry pack (1 + 4 hits), wet pack (one more jump, wet hits)
        w("reset")
        pack = w(f"spawn big-biter 6 {X + 20} {Y}")["units"]
        w(f"fire arc {sh} {pack[0]}")
        time.sleep(1.5)
        st = w("stats")["stats"].get("arc", {})
        check("arc dry chain", st.get("hits") == 5 and st.get("chains") == 1 and not st.get("wet_hits"), f"{st}")
        w(f"tile water-shallow {X + 40} {Y} 4")
        wet = w(f"spawn big-biter 7 {X + 39} {Y - 1}")["units"]
        w("reset")
        w(f"fire arc {sh} {wet[0]}")
        time.sleep(1.5)
        st = w("stats")["stats"].get("arc", {})
        check("arc wet chain", st.get("hits") == 6 and st.get("wet_hits", 0) >= 1, f"{st}")

        # 3. Shards: shatter at 5 breaks the elite shield and spreads
        w("reset")
        el = w(f"elite medium-biter shielded {X + 60} {Y}")
        w(f"spawn behemoth-biter 4 {X + 61} {Y + 1}")
        w(f"fire shard {sh} {el['unit']} 5")
        time.sleep(0.5)
        ins, st = w(f"inspect {el['unit']}"), w("stats")["stats"].get("shard", {})
        check("shard shatter breaks the shield", st.get("shatters", 0) >= 1 and st.get("shields_broken") == 1
              and (ins["shield"] == 0 or not ins["alive"]), f"{st}, shield {el['shield']} -> {ins['shield']}")
        check("shard spreads", 1 <= st.get("spread", 0) <= 4 * st.get("shatters", 1), f"{st}")
        # per-tick cap: 30 targets reach 5 shards in the same tick
        w("reset")
        crowd = w(f"spawn behemoth-biter 30 {X + 90} {Y}")["units"]
        for n in crowd:
            w(f"fire shard {sh} {n} 4")
        q0 = w("stats")["queue"]
        q1 = w(f"fire_all shard {sh} 1 " + ",".join(str(n) for n in crowd))["queue"]  # one command = one tick
        time.sleep(1.5)
        s2 = w("stats")
        st = s2["stats"].get("shard", {})
        check("shard shatters capped per tick", q0 == 0 and q1 == len(crowd) and st.get("shatters", 0) >= len(crowd)
              and st.get("ticks_with_shatters", 0) >= 4 and s2["queue"] == 0,
              f"{st}, queue {q0} -> {q1} -> {s2['queue']}")

        # 4. Glaive: real projectile out and back, caught = refunded; shooter gone = lost, nothing on the ground
        w("reset")
        g = w(f"shooter {X + 130} {Y}")["id"]
        w(f"spawn behemoth-biter 2 {X + 136} {Y}")
        before = w(f"ammo {g}")["glaives"]
        w(f"glaive {g} {X + 150} {Y}")
        time.sleep(3)
        st, after = w("stats")["stats"].get("glaive", {}), w(f"ammo {g}")["glaives"]
        check("glaive returns and is caught", st.get("turns") == 1 and st.get("caught") == 1 and after == before + 1,
              f"{st}, glaives {before} -> {after}")
        check("glaive cuts through survivors both ways", st.get("out_hits") == 2 and st.get("back_hits") == 2, f"{st}")
        g2 = w(f"shooter {X + 130} {Y + 10}")["id"]
        w(f"glaive {g2} {X + 150} {Y + 10}")
        w(f"clear {X + 130} {Y + 10} 1")
        time.sleep(3)
        st = w("stats")["stats"].get("glaive", {})
        items = rcon.cmd(f"/sc rcon.print(#game.surfaces[1].find_entities_filtered({{type = 'item-entity', "
                         f"area = {{{{{X + 100}, {Y - 30}}}, {{{X + 180}, {Y + 30}}}}}}}))").strip()
        check("glaive lost when the shooter is gone", st.get("lost", 0) >= 1 and items == "0", f"{st}, items on ground {items}")

        # 5. Real fire (spike S0): a character without player shoots with shooting_state
        w("reset")
        r = w(f"shooter {X - 20} {Y}")["id"]
        tgt = w(f"spawn behemoth-biter 1 {X - 12} {Y}")["units"][0]
        w(f"shoot chimera {r} {tgt}")
        time.sleep(1)
        w(f"shoot chimera {r} off")
        st = w("stats")["stats"].get("chimera", {})
        check("real fire triggers the script effect (S0)", sum(st.values()) > 0, f"{st}")
        w("reset")
        w(f"shoot glaive {r} {tgt}")
        time.sleep(1.5)
        w(f"shoot glaive {r} off")
        st = w("stats")["stats"].get("glaive", {})
        check("real glaive throw: scripted flight hits", st.get("throws", 0) >= 1 and st.get("out_hits", 0) >= 1, f"{st}")

        # 6. reset leaves nothing behind
        w("reset")
        s3 = w("stats")
        check("state cleared", s3["arcs"] == 0 and s3["shards"] == 0 and s3["queue"] == 0 and s3["chimera"] == 0, f"{s3}")
    log = (DEV / "server-weapons.log").read_text(encoding="utf-8", errors="replace")
    errs = [ln for ln in log.splitlines() if "Error" in ln and "brood-delve" in ln]
    check("no script error in the server log", not errs, f"{errs[:3]}")
    return ok


def scenario_weapons_perf(exe, cfg, seed) -> bool:
    """W1 perf: 4 shooters (one per weapon) firing at 50 behemoths each, vs the same save not firing.
    Mean script time per tick over a 900-tick benchmark; budget +0.3 ms (spec)."""
    print("== weapons-perf")
    fc.ensure_layout(Path(fc.load_env()["FACTORIO_PATH"]), enable_mod=True)
    save = create_save(exe, cfg, "weapons-perf", seed + 43)
    X, Y = 200, 200
    with Server(exe, cfg, save, "weapons-perf") as rcon:
        for _ in range(2):
            rcon.cmd("/sc rcon.print('ack')")
        w = lambda c: rjson(rcon, "/bd-dev-weapons " + c)
        rcon.cmd(f"/sc local s = game.surfaces[1]; s.request_to_generate_chunks({{{X + 60}, {Y}}}, 5); "
                 f"s.force_generate_chunk_requests(); game.forces.enemy.kill_all_units(); "
                 f"for _, e in pairs(s.find_entities_filtered({{area = {{{{{X - 30}, {Y - 30}}}, {{{X + 150}, {Y + 30}}}}}}})) do "
                 f"if e.valid and e.type ~= 'character' then e.destroy() end end; "
                 f"local t = {{}}; for x = {X - 30}, {X + 150} do for y = {Y - 30}, {Y + 30} do "
                 f"t[#t + 1] = {{name = 'lab-dark-1', position = {{x, y}}}} end end; s.set_tiles(t); rcon.print('arena')")
        shooters = []
        for i, weapon in enumerate(("chimera", "arc", "shard", "glaive")):
            x = X + i * 40
            sid = w(f"shooter {x} {Y}")["id"]
            units = w(f"spawn behemoth-biter 50 {x + 8} {Y - 4}")["units"]
            w(f"shoot {weapon} {sid} {units[0]}")
            w(f"give_ammo {sid} {weapon} 400")
            shooters.append(sid)
        rcon.cmd("/sc __brood-delve__ for _, c in pairs(storage.weapons.dev.shooters) do c.destructible = false end")
        time.sleep(2)
        st = w("stats")["stats"]
        print(f"  firing before save: {st}")
        rcon.cmd("/server-save")
    firing = SAVES / "weapons-perf-firing.zip"
    firing.write_bytes(save.read_bytes())
    with Server(exe, cfg, save, "weapons-perf-idle") as rcon:
        for _ in range(2):
            rcon.cmd("/sc rcon.print('ack')")
        for sid in shooters:
            rcon.cmd(f"/bd-dev-weapons shoot chimera {sid} off")
        rcon.cmd("/server-save")
    fire_ms, _ = script_tick_ms(exe, cfg, firing)
    idle_ms, _ = script_tick_ms(exe, cfg, save)
    mean = lambda v: sum(v) / max(1, len(v))
    delta = mean(fire_ms) - mean(idle_ms)
    print(f"  script ms/tick: firing mean {mean(fire_ms):.4f} (worst {fire_ms[0]:.3f}), idle mean {mean(idle_ms):.4f}, "
          f"delta {delta:.4f}")
    return bool(st) and delta <= 0.3


def scenario_weapons_client(exe, cfg, seed) -> bool:
    """W1 captures (windowed client): each weapon fired by a scripted shooter next to the player, a burst of
    screenshots per weapon, then the inventory with the four guns (tooltips / icons)."""
    print("== weapons-client (windowed client)")
    out_dir = DEV / "client-write-data" / "script-output"
    out_dir.mkdir(parents=True, exist_ok=True)
    for f in out_dir.glob("bd-w1-*.png"):
        f.unlink()
    fc.ensure_layout(Path(fc.load_env()["FACTORIO_PATH"]), enable_mod=True)
    save = create_save(exe, cfg, "weapons-client", seed + 47)
    X, Y = 200, 200

    def body(rcon):
        w = lambda c: rjson(rcon, "/bd-dev-weapons " + c)
        rcon.cmd(f"/sc local s = game.surfaces[1]; s.request_to_generate_chunks({{{X + 60}, {Y}}}, 5); "
                 f"s.force_generate_chunk_requests(); game.forces.enemy.kill_all_units(); "
                 f"for _, e in pairs(s.find_entities_filtered({{area = {{{{{X - 30}, {Y - 30}}}, {{{X + 170}, {Y + 30}}}}}}})) do "
                 f"if e.valid and e.type ~= 'character' then e.destroy() end end; "
                 f"local t = {{}}; for x = {X - 30}, {X + 170} do for y = {Y - 30}, {Y + 30} do "
                 f"t[#t + 1] = {{name = 'grass-1', position = {{x, y}}}} end end; s.set_tiles(t); "
                 f"game.players[1].character.destructible = false; rcon.print('arena')")
        w(f"tile water-shallow {X + 48} {Y} 4")
        for i, weapon in enumerate(("chimera", "arc", "shard", "glaive")):
            x = X + i * 40
            rcon.cmd(f"/sc game.players[1].teleport({{{x + 3}, {Y + 6}}})")
            sid = w(f"shooter {x} {Y}")["id"]
            if weapon == "shard":
                w(f"elite big-biter shielded {x + 9} {Y}")
            units = w(f"spawn behemoth-biter 7 {x + 8} {Y - 1}")["units"]
            rcon.cmd(f"/sc __brood-delve__ storage.weapons.dev.shooters[{sid}].destructible = false")
            w(f"shoot {weapon} {sid} {units[0]}")
            time.sleep(0.6)
            for k in range(4):
                rcon.cmd(f"/bd-dev-dshot bd-w1-{weapon}-{k}.png 1.4")
                time.sleep(0.25)
            w(f"shoot {weapon} {sid} off")
            if weapon == "glaive":
                # the glaive crosses the screen in ~1 s: a slow one next to the player shows the sprite in flight
                rcon.cmd(f"/sc local p = game.players[1] p.surface.create_entity({{name = 'bd-glaive-out', "
                         f"position = {{p.position.x - 2, p.position.y}}, target = {{p.position.x + 4, p.position.y}}, "
                         f"speed = 0.01, max_range = 6, force = 'player'}})")
                for k in range(2):
                    time.sleep(0.3)
                    rcon.cmd(f"/bd-dev-dshot bd-w1-glaive-flight-{k}.png 3")
        rcon.cmd("/bd-dev-weapons give 1")
        rcon.cmd("/sc local p = game.players[1] p.opened = defines.gui_type.controller")
        time.sleep(1)
        rcon.cmd("/bd-dev-dshot bd-w1-inventory.png 1 gui")
        time.sleep(3)

    client_session(exe, cfg, save, "weapons-client", body)
    got = sorted(p.name for p in out_dir.glob("bd-w1-*.png"))
    print(f"  screenshots ({len(got)}):", got)
    return len(got) >= 19


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("scenario", nargs="?", default="all",
                    help="all, or one or more (comma separated) of the scenario names below")
    ap.add_argument("--seed", type=int, default=424242)
    args = ap.parse_args()
    env = fc.load_env()
    if not env.get("FACTORIO_PATH"):
        print("FACTORIO_PATH missing", file=sys.stderr)
        return 2
    exe, cfg = fc.ensure_layout(Path(env["FACTORIO_PATH"]))
    global MODS
    MODS = freeze_mods()
    runs = {"determinism": scenario_determinism, "existing": scenario_existing, "perf": scenario_perf,
            "dungeon": scenario_dungeon, "capture": scenario_capture,
            "capture-dungeon": scenario_capture_dungeon, "population": scenario_population, "death": scenario_death,
            "rpg": scenario_rpg, "relics": scenario_relics, "m6a": scenario_m6a, "m6a-client": scenario_m6a_client_only, "m6b": scenario_m6b, "m6b-client": scenario_m6b_client, "m6c": scenario_m6c, "m7": scenario_m7, "m7-client": scenario_m7_client, "m8": scenario_m8, "m8-client": scenario_m8_client, "mp": scenario_mp, "weapons": scenario_weapons, "weapons-perf": scenario_weapons_perf, "weapons-client": scenario_weapons_client, "mp-probe": scenario_mp_probe}
    names = [n for n in runs if not n.startswith("capture") and n not in ("death", "rpg", "relics", "m6a", "m6a-client", "m6b", "m6b-client", "m6c", "m7", "m7-client", "m8", "m8-client", "mp", "weapons", "weapons-perf", "weapons-client", "mp-probe")] if args.scenario == "all" else args.scenario.split(",")
    unknown = [n for n in names if n not in runs]
    if unknown:
        print("unknown scenario(s):", unknown, "- known:", sorted(runs), file=sys.stderr)
        return 2
    results = {}
    try:
        for n in names:
            try:
                fails = len(MP_FAILS)
                results[n] = runs[n](exe, cfg, args.seed)
                if len(MP_FAILS) > fails:
                    print("  multiplayer sync FAIL:", MP_FAILS[fails:], flush=True)
                    results[n] = False
            except Exception:  # one scenario crashing must not hide the next ones
                import traceback
                traceback.print_exc()
                results[n] = False
            print(f"  -> {'OK' if results[n] else 'FAIL'}", flush=True)
    finally:
        fc.ensure_layout(Path(env["FACTORIO_PATH"]), enable_mod=True)
    print("\nRESULT:", "OK" if all(results.values()) else "FAIL", results)
    return 0 if all(results.values()) else 1


if __name__ == "__main__":
    sys.exit(main())
