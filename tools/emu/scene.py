"""Run named scenes in the isolated emulator, traced, and report what they showed.

Usage:
  python tools/emu/scene.py list
  python tools/emu/scene.py run NAME [NAME ...] [--all] [--state S] [--build B]
                                [--hidden] [--mute] [--shots] [--keep] [--native]
                                [--presses N]
  python tools/emu/scene.py report [NAME ...]

One runner for the forcers (force_*.py) and their run scripts. Scenes are
listed in tools/emu/scenes.json: a forcer and its arguments, the keys that
start the scene and how many presses follow. For each scene `run`:
  1. loads the save state (--state, default the Sunday 95/4/23 state of the
     build; --build names the build folder under .emu, as launch_state.ps1);
  2. starts the forcer, then presses the keys (drive.ps1);
  3. once the forcer has let go of the GDB stub, traces every string drawn
     (text_trace.py) into .emu/trace/scene_NAME.jsonl until the presses end;
  4. prints the scene's coverage: strings seen per translation file, Japanese
     text drawn that matches no translation, and warnings (text_coverage.py).
--shots also takes a screenshot per press (.emu/shots/NAME_NN.png).
--presses N overrides the catalog's press count (e.g. to go on into the
ending's credits).
A scene marked "rides": true has a forcer whose rules act on every hit and
so never let go of the stub: the forcer traces the text itself
(text_trace.ride, TOKI_TRACE_OUT/TOKI_TRACE_STOP) and stops when told.
--hidden never shows the game's window and --mute silences it (both the
emulator and the native game; also TOKI_EMU_HIDDEN=1 / TOKI_EMU_MUTED=1).
`report` prints the coverage of every scene trace so far (or the named ones).
The emulator is closed after the last scene unless --keep. TOKI_EMU_DIR runs
another isolated copy (with TOKI_GDB_PORT set to its stub's port) and
TOKI_TRACE_DIR / TOKI_SHOTS_DIR move the traces and shots, so a second
session can test beside the first (testing.md "A second emulator").

Only on the harness's test cards and the isolated emulator (AGENTS.md): the
forcers change game state in RAM.

--native runs the scenes on the native port instead (docs/native-port.md
"P6"): per scene a fresh `tkn play --gdb 2347` (the debug build) on a copy
of the 95/4/23 card, GAME START and the album load fast-forwarded to the
Sunday-night planning screen (the save state's point), then the same forcer,
keys and tracer, pointed at the native window and stub (TOKI_GDB_PORT).
The player's own cards are never used.
"""

from __future__ import annotations

import collections
import json
import os
import shutil
import subprocess
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent
sys.path.insert(0, str(HERE))
sys.path.insert(0, str(ROOT / "tools"))
import text_coverage  # noqa: E402
import text_trace  # noqa: E402

CATALOG = HERE / "scenes.json"
TRACES = Path(os.environ.get("TOKI_TRACE_DIR") or ROOT / ".emu" / "trace").resolve()
DEFAULT_STATE = ".emu/savestates_backup/grammar_sunday_0423.sav"
DEFAULT_BUILD = "grammar"
EMU_DIR = Path(os.environ.get("TOKI_EMU_DIR") or ROOT / ".emu" / "duckstation").resolve()
PS = ["powershell.exe", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File"]

# The native port (--native).
NATIVE_PORT = "2347"
NATIVE_DIR = ROOT / "native" / ".build" / "scene"
# TOKI_NATIVE_TKN: a copy of tkn.exe under native/ that other builds won't replace mid-sweep.
NATIVE_TKN = Path(os.environ.get("TOKI_NATIVE_TKN") or ROOT / "native" / ".build" / "bin" / "tkn.exe")
NATIVE_CARD = ".emu/memcard_backup/mainloop_Tokimeki Memorial - Forever with You (Japan) (PlayStation the Best)_1.mcd"
NATIVE_CUE = ("Tokimeki Memorial - Forever with You (Japan) (PlayStation the Best)/"
              "Tokimeki Memorial - Forever with You (Japan) (PlayStation the Best).cue")
NATIVE_LOAD = "1400:start,2000:circle,2400:circle"   # GAME START, album 1, Load: Sunday 95/4/23 night
NATIVE_READY = 2900                      # frames, fast-forwarded
NATIVE_LOADED = "[tty] zero 0"           # the album load's last tty line


def stop_native() -> None:
    subprocess.run(["powershell.exe", "-NoProfile", "-Command",
                    "Get-Process tkn -ErrorAction SilentlyContinue | Where-Object "
                    f"{{ $_.Path -like '{ROOT}\\native\\*' }} | Stop-Process -Force"],
                   capture_output=True)
    time.sleep(1)


def launch_native(hidden: bool = False, mute: bool = False) -> None:
    """A fresh native game on the test card, at the Sunday-night planning screen."""
    stop_native()
    saves = NATIVE_DIR / "saves"
    shots = NATIVE_DIR / "screenshots"
    saves.mkdir(parents=True, exist_ok=True)
    shots.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(ROOT / NATIVE_CARD, saves / "card1.mcd")
    log = NATIVE_DIR / "tkn.log"
    with open(log, "w", encoding="utf-8") as out:
        subprocess.Popen([str(NATIVE_TKN), "play", NATIVE_CUE, "--out", "native/.build/game",
                          "--saves", str(saves), "--screenshots", str(shots), "--gdb", NATIVE_PORT,
                          "--press", NATIVE_LOAD, "--fast-until", str(NATIVE_READY)]
                         + (["--hidden"] if hidden else []) + (["--mute"] if mute else []),
                         cwd=ROOT, stdout=out, stderr=subprocess.STDOUT)
    t0 = time.time()
    while time.time() - t0 < 900:   # a first debug build takes minutes
        text = log.read_text(encoding="utf-8", errors="replace")
        # Ready once the album load has put the save into RAM too: a
        # forcer's write before it is overwritten by the save (a girl's met
        # flag, a birthday).
        if "[ready]" in text and NATIVE_LOADED in text:
            time.sleep(0.5)
            return
        if "Crash" in text or "Build failed" in text or "Stopped" in text:
            raise RuntimeError(f"the native game didn't start: see {log}")
        time.sleep(0.5)
    raise RuntimeError(f"the native game didn't reach frame {NATIVE_READY}: see {log}")


def catalog():
    return {s["name"]: s for s in json.loads(CATALOG.read_text(encoding="utf-8"))["scenes"]}


def keys(scene: dict, shots: bool) -> str:
    seq = [scene.get("start", "C,wait:10000")]
    wait = scene.get("wait", 3500)
    plan = scene.get("keylist", "").split(";") if scene.get("keylist") else []
    for i in range(1, scene.get("presses", 30) + 1):
        if shots:
            seq.append(f"shot:{scene['name']}_{i:02d}")
        k = plan[i - 1] if i <= len(plan) and plan[i - 1] else scene.get("key", "C")
        seq.append(k.replace("+", ",wait:600,"))
        seq.append(f"wait:{wait}")
    return ",".join(seq)


_reported: set = set()


def native_report(name: str) -> None:
    """The native game's own report of a crash or stray access, if any; its
    whole log is kept beside the trace as tkn_NAME.log."""
    log = NATIVE_DIR / "tkn.log"
    if not log.exists() or name in _reported:
        return
    _reported.add(name)
    text = log.read_text(encoding="utf-8", errors="replace")
    (TRACES / "native").mkdir(parents=True, exist_ok=True)
    (TRACES / "native" / f"tkn_{name}.log").write_text(text, encoding="utf-8")
    for line in text.splitlines():
        if line.startswith(("== Crash", "== Unhandled", "== Stopped", "[stray]", "[bad jump]")):
            print("  native: " + line.strip("= "), flush=True)


def run(scene: dict, state: str, build: str, hidden: bool, shots: bool, built, native: bool = False,
        mute: bool = False) -> None:
    name = scene["name"]
    traces = TRACES / "native" if native else TRACES   # native traces beside, not over, DuckStation's
    traces.mkdir(parents=True, exist_ok=True)
    out = traces / f"scene_{name}.jsonl"
    out.unlink(missing_ok=True)
    print(f"== {name}: {scene['what']}", flush=True)
    if native:
        launch_native(hidden, mute)
    else:
        launch = PS + [str(HERE / "launch_state.ps1"), "-State", state, "-Build", build]
        subprocess.run(launch + (["-Hidden"] if hidden else []) + (["-Muted"] if mute else []),
                       cwd=ROOT, capture_output=True)
    forcer = None
    rides = bool(scene.get("rides")) and bool(scene.get("tool"))
    stop_file = traces / f"scene_{name}.stop"
    stop_file.unlink(missing_ok=True)
    if scene.get("tool"):
        args = scene["tool"].split()
        log = open(traces / f"scene_{name}.tool.log", "w", encoding="utf-8")
        env = dict(os.environ)
        if rides:
            env.update(TOKI_TRACE_OUT=str(out), TOKI_TRACE_STOP=str(stop_file))
        forcer = subprocess.Popen([sys.executable, str(HERE / args[0])] + args[1:] + ["--timeout", "600"],
                                  cwd=ROOT, stdout=log, stderr=subprocess.STDOUT, env=env)
        time.sleep(3)
    target = ["-Native", "-EmuDir", str(NATIVE_DIR)] if native else []
    drive = subprocess.Popen(PS + [str(HERE / "drive.ps1"), "-Seq", keys(scene, shots)] + target, cwd=ROOT,
                             stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    # The stub takes one client cleanly: wait for the forcer to let go.
    while forcer is not None and not rides and forcer.poll() is None:
        if drive.poll() is not None:
            forcer.kill()
            print("  the forcer never fired; nothing traced", flush=True)
            if native:
                native_report(name)
            return
        time.sleep(0.5)
    if forcer is not None and not rides:
        print("  forcer: " + " / ".join((traces / f"scene_{name}.tool.log").read_text(
            encoding="utf-8", errors="replace").split("\n")[-3:]).strip(), flush=True)
    g = None if rides else text_trace.connect(30)
    done = []
    # Natively the game runs at full speed while traced, but DuckStation
    # slows down at each traced string, so the same presses cover less of
    # the scene natively: keep pressing the scene's key until the DuckStation
    # trace's length (if there is one).
    t0 = time.time()
    reference = TRACES / f"scene_{name}.jsonl"
    until = 0.0
    if native and reference.exists():
        lines = reference.read_text(encoding="utf-8").splitlines()
        until = json.loads(lines[-1])["t"] if lines else 0.0
    extra = [drive]

    def stop() -> bool:
        if extra[-1].poll() is None:
            return False
        if time.time() - t0 < until:
            extra.append(subprocess.Popen(
                PS + [str(HERE / "drive.ps1"), "-Seq", f"{scene.get('key', 'C')},wait:{scene.get('wait', 3500)}"] + target,
                cwd=ROOT, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL))
            return False
        done.append(time.time())
        return time.time() - done[0] > 3
    try:
        if rides:
            # The forcer traces: tell it when the presses are over.
            while not stop() and forcer.poll() is None:
                time.sleep(0.5)
            stop_file.touch()
            try:
                forcer.wait(30)
            except subprocess.TimeoutExpired:
                forcer.kill()
            stop_file.unlink(missing_ok=True)
            print("  forcer: " + " / ".join((traces / f"scene_{name}.tool.log").read_text(
                encoding="utf-8", errors="replace").split("\n")[-3:]).strip(), flush=True)
            hits = len(out.read_text(encoding="utf-8").splitlines()) if out.exists() else 0
        else:
            hits = text_trace.trace(g, out, stop)
    finally:
        if native:
            native_report(name)
    print(f"  traced {hits} string(s) -> {out}", flush=True)
    show(text_coverage.analyze([out], built), built, scene.get("covers", []))


def show(res, built, covers) -> None:
    """Per file: strings seen / translated, and distinct English texts seen /
    translated (many strings share their English, e.g. per-girl copies)."""
    strings = built[1]
    total = collections.Counter(k[0] for k in strings)
    per = collections.Counter(k[0] for k in res.seen)
    texts = collections.defaultdict(set)
    for k, raw in strings.items():
        texts[k[0]].add(raw)
    seen_texts = collections.defaultdict(set)
    for k in res.seen:
        seen_texts[k[0]].add(strings[k])
    for name in sorted(set(per) | set(covers)):
        mark = "" if per[name] or name not in covers else "   <- expected"
        print(f"  {name:28} {per[name]:5} / {total[name]:5} strings, "
              f"{len(seen_texts[name]):5} / {len(texts[name]):5} texts{mark}")
    for (shown, ra), n in res.untranslated.most_common(8):
        print(f"  untranslated {n}x ra {ra}: {shown}")
    for (what, shown), n in res.warnings.most_common(8):
        print(f"  warning {n}x {what}: {shown}")


def main() -> int:
    args = sys.argv[1:]
    if not args or args[0] not in ("list", "run", "report"):
        sys.exit(__doc__)
    scenes = catalog()
    if args[0] == "list":
        for s in scenes.values():
            print(f"{s['name']:18} {s['what']}  [{s.get('tool') or 'no forcer'}]")
        return 0
    opts = {"--state": DEFAULT_STATE, "--build": DEFAULT_BUILD, "--presses": ""}
    for opt in list(opts):
        if opt in args:
            i = args.index(opt)
            opts[opt] = args[i + 1]
            del args[i:i + 2]
    flags = {f for f in ("--all", "--hidden", "--mute", "--shots", "--keep", "--native") if f in args}
    if os.environ.get("TOKI_EMU_HIDDEN") == "1":
        flags.add("--hidden")
    if os.environ.get("TOKI_EMU_MUTED") == "1":
        flags.add("--mute")
    if "--native" in flags:
        os.environ["TOKI_GDB_PORT"] = NATIVE_PORT   # the forcers, the tracer (gdbstub.py)
    names = [a for a in args[1:] if not a.startswith("--")]
    built = text_coverage.build_index()
    if args[0] == "report":
        logs = ([TRACES / f"scene_{n}.jsonl" for n in names] if names
                else sorted(TRACES.glob("scene_*.jsonl")))
        res = text_coverage.analyze([p for p in logs if p.exists()], built)
        print(f"{res.drawn} strings drawn; {len(res.seen)} translated strings seen")
        show(res, built, [])
        return 0
    todo = list(scenes) if "--all" in flags else names
    unknown = [n for n in todo if n not in scenes]
    if unknown or not todo:
        sys.exit(f"unknown scene(s): {', '.join(unknown)}" if unknown else __doc__)
    try:
        for n in todo:
            try:
                scene = dict(scenes[n], presses=int(opts["--presses"])) if opts["--presses"] else scenes[n]
                run(scene, opts["--state"], opts["--build"], "--hidden" in flags, "--shots" in flags, built,
                    "--native" in flags, "--mute" in flags)
            except (OSError, RuntimeError) as e:   # the game crashed or never started: go on
                if "--native" in flags:
                    native_report(n)
                print(f"  FAILED: {e}", flush=True)
    finally:
        if "--keep" not in flags and "--native" in flags:
            stop_native()
        elif "--keep" not in flags:
            subprocess.run(["powershell.exe", "-NoProfile", "-Command",
                            "Get-Process duckstation* -ErrorAction SilentlyContinue | Where-Object "
                            f"{{ $_.Path -like '{EMU_DIR}\\*' }} | Stop-Process -Force"],
                           capture_output=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
