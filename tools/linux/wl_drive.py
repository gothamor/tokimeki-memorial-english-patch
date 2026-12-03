#!/usr/bin/env python3
# A tiny Wayland client (wire protocol by hand, stdlib only) for testing the
# launcher and the game in a private headless sway (tools/linux/session.sh;
# docs/testing.md "Testing on Linux"): screenshots through wlr-screencopy,
# a virtual pointer and keyboard. It refuses the desktop's own runtime folder
# (/run/user/UID), so it can't reach the session the user is working in.
#   wl_drive.py shot OUT.png
#   wl_drive.py serve FIFO WIDTH HEIGHT    (the output's logical size), then
#     lines into FIFO: move X Y | click [1|2|3] | down B | up B | wheel N |
#     key EVDEV_CODE [ctrl] [shift] [alt] | type TEXT | sleep SECONDS | quit
import os, socket, struct, sys, time, zlib, array, mmap, select

runtime = os.environ["XDG_RUNTIME_DIR"]
if os.path.realpath(runtime) == "/run/user/%d" % os.getuid():
    sys.exit("refusing the desktop's own runtime folder: point XDG_RUNTIME_DIR at the test session's")
sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
sock.connect(os.path.join(runtime, os.environ["WAYLAND_DISPLAY"]))

next_id = 2
handlers = {}   # id -> (interface, callback(opcode, payload, fds))
buf = b""
fds_in = []

def new_id():
    global next_id
    i = next_id; next_id += 1; return i

def s_arg(s):
    b = s.encode() + b"\0"
    return struct.pack("<I", len(b)) + b + b"\0" * ((4 - len(b) % 4) % 4)

def send(obj, opcode, payload=b"", fds=()):
    msg = struct.pack("<II", obj, ((8 + len(payload)) << 16) | opcode) + payload
    if fds:
        sock.sendmsg([msg], [(socket.SOL_SOCKET, socket.SCM_RIGHTS, array.array("i", fds))])
    else:
        sock.sendall(msg)

def pump(timeout=2.0):
    global buf
    r, _, _ = select.select([sock], [], [], timeout)
    if not r:
        return False
    data, anc, _, _ = sock.recvmsg(65536, socket.CMSG_SPACE(16 * 4))
    for level, kind, d in anc:
        if level == socket.SOL_SOCKET and kind == socket.SCM_RIGHTS:
            a = array.array("i"); a.frombytes(d[:len(d) - len(d) % 4]); fds_in.extend(a)
    buf += data
    while len(buf) >= 8:
        obj, so = struct.unpack("<II", buf[:8]); size = so >> 16; op = so & 0xFFFF
        if len(buf) < size:
            break
        payload = buf[8:size]; buf = buf[size:]
        h = handlers.get(obj)
        if obj == 1 and op == 0:
            oid, code = struct.unpack("<II", payload[:8]); n = struct.unpack("<I", payload[8:12])[0]
            sys.exit("protocol error on %d: %d %s" % (oid, code, payload[12:12 + n - 1].decode()))
        if h:
            h(op, payload)
    return True

def roundtrip():
    cb = new_id(); done = []
    handlers[cb] = lambda op, p: done.append(1)
    send(1, 0, struct.pack("<I", cb))
    while not done:
        pump()

globals_ = {}
reg = new_id()
def on_global(op, p):
    if op == 0:
        name = struct.unpack("<I", p[:4])[0]; n = struct.unpack("<I", p[4:8])[0]
        iface = p[8:8 + n - 1].decode(); off = 8 + n + (4 - n % 4) % 4
        globals_[iface] = (name, struct.unpack("<I", p[off:off + 4])[0])
handlers[reg] = on_global
send(1, 1, struct.pack("<I", reg))
roundtrip()

def bind(iface, version):
    name, have = globals_[iface]
    i = new_id()
    send(reg, 0, struct.pack("<I", name) + s_arg(iface) + struct.pack("<II", min(version, have), i))
    return i

def memfd(size):
    fd = os.memfd_create("wltool")
    os.ftruncate(fd, size)
    return fd

cmd = sys.argv[1]
if cmd == "shot":
    output = bind("wl_output", 1); shm = bind("wl_shm", 1)
    mgr = bind("zwlr_screencopy_manager_v1", 3)
    frame = new_id(); info = {}
    def on_frame(op, p):
        if op == 0: info["fmt"], info["w"], info["h"], info["stride"] = struct.unpack("<IIII", p)
        elif op == 1: info["flags"] = struct.unpack("<I", p)[0]
        elif op == 2: info["ready"] = True
        elif op == 3: sys.exit("screencopy failed")
        elif op == 6: info["done"] = True
    handlers[frame] = on_frame
    send(mgr, 0, struct.pack("<IiI", frame, 1, output))
    v3 = globals_["zwlr_screencopy_manager_v1"][1] >= 3
    while ("done" not in info) if v3 else ("fmt" not in info):
        pump()
    w, h, stride = info["w"], info["h"], info["stride"]; size = stride * h
    fd = memfd(size); pool = new_id(); buffer = new_id()
    send(shm, 0, struct.pack("<I", pool) + struct.pack("<I", size), fds=[fd])
    send(pool, 0, struct.pack("<IiiiiI", buffer, 0, w, h, stride, info["fmt"]))
    send(frame, 0, struct.pack("<I", buffer))
    while "ready" not in info:
        pump(5)
    m = mmap.mmap(fd, size)
    rows = []
    for y in range(h):
        yy = h - 1 - y if info.get("flags", 0) & 1 else y
        row = m[yy * stride: yy * stride + w * 4]
        rgb = bytearray(w * 3)
        r, b = (0, 2) if info["fmt"] in (0x34324258, 0x34324241) else (2, 0)
        rgb[0::3] = row[r::4]; rgb[1::3] = row[1::4]; rgb[2::3] = row[b::4]
        rows.append(b"\0" + bytes(rgb))
    def chunk(t, d): return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xFFFFFFFF)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(b"".join(rows), 6)) + chunk(b"IEND", b"")
    open(sys.argv[2], "wb").write(png)
    print("%s %dx%d fmt=%x" % (sys.argv[2], w, h, info["fmt"]))
else:
    # serve FIFO: a virtual pointer and keyboard that stay while this runs.
    import ctypes
    xkb = ctypes.CDLL("libxkbcommon.so.0")
    xkb.xkb_context_new.restype = ctypes.c_void_p
    xkb.xkb_keymap_new_from_names.restype = ctypes.c_void_p
    xkb.xkb_keymap_new_from_names.argtypes = [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_int]
    xkb.xkb_keymap_get_as_string.restype = ctypes.c_void_p
    xkb.xkb_keymap_get_as_string.argtypes = [ctypes.c_void_p, ctypes.c_int]
    ctx = xkb.xkb_context_new(0)
    km = xkb.xkb_keymap_new_from_names(ctx, None, 0)
    text = ctypes.string_at(xkb.xkb_keymap_get_as_string(km, 1)) + b"\0"
    seat = bind("wl_seat", 5)
    vmgr = bind("zwp_virtual_keyboard_manager_v1", 1)
    vk = new_id()
    send(vmgr, 0, struct.pack("<II", seat, vk))
    fd = memfd(len(text)); os.pwrite(fd, text, 0)
    send(vk, 0, struct.pack("<II", 1, len(text)), fds=[fd])
    pmgr = bind("zwlr_virtual_pointer_manager_v1", 1)
    vp = new_id()
    send(pmgr, 0, struct.pack("<II", seat, vp))
    roundtrip()
    W, H = int(sys.argv[3]), int(sys.argv[4])   # the output's logical size
    def now(): return int(time.monotonic() * 1000) & 0xFFFFFFFF
    MODS = {"shift": (42, 1), "ctrl": (29, 4), "alt": (56, 8)}
    def key(code, mods=()):
        mask = 0
        for m in mods:
            send(vk, 1, struct.pack("<III", now(), MODS[m][0], 1)); mask |= MODS[m][1]
        if mods: send(vk, 2, struct.pack("<IIII", mask, 0, 0, 0))
        send(vk, 1, struct.pack("<III", now(), code, 1)); roundtrip(); time.sleep(0.02)
        send(vk, 1, struct.pack("<III", now(), code, 0))
        for m in mods:
            send(vk, 1, struct.pack("<III", now(), MODS[m][0], 0))
        if mods: send(vk, 2, struct.pack("<IIII", 0, 0, 0, 0))
        roundtrip(); time.sleep(0.03)
    row1 = "qwertyuiop"; row2 = "asdfghjkl"; row3 = "zxcvbnm"
    codes = {c: 16 + i for i, c in enumerate(row1)}
    codes.update({c: 30 + i for i, c in enumerate(row2)})
    codes.update({c: 44 + i for i, c in enumerate(row3)})
    codes.update({str((i + 1) % 10): 2 + i for i in range(10)})
    codes.update({" ": 57, ".": 52, ",": 51, "-": 12, "'": 40})
    shifted = {"!": 2, "?": 53, "(": 10, ")": 11}
    fifo = sys.argv[2]
    while True:
        with open(fifo) as f:
            for line in f:
                a = line.split()
                if not a: continue
                c = a[0]
                if c == "quit": sys.exit(0)
                if c == "move":
                    send(vp, 1, struct.pack("<IIIII", now(), int(a[1]), int(a[2]), W, H)); send(vp, 4); roundtrip()
                elif c in ("down", "up", "click"):
                    b = {"1": 0x110, "2": 0x112, "3": 0x111}[a[1] if len(a) > 1 else "1"]
                    if c in ("down", "click"):
                        send(vp, 2, struct.pack("<III", now(), b, 1)); send(vp, 4); roundtrip()
                    if c == "click": time.sleep(0.05)
                    if c in ("up", "click"):
                        send(vp, 2, struct.pack("<III", now(), b, 0)); send(vp, 4); roundtrip()
                elif c == "wheel":
                    send(vp, 3, struct.pack("<IIi", now(), 0, int(float(a[1]) * 256))); send(vp, 4); roundtrip()
                elif c == "key":
                    key(int(a[1]), a[2:])
                elif c == "type":
                    for ch in line[5:].rstrip("\n"):
                        if ch in shifted: key(shifted[ch], ["shift"])
                        elif ch.isupper(): key(codes[ch.lower()], ["shift"])
                        else: key(codes[ch])
                elif c == "sleep":
                    t_end = time.time() + float(a[1])
                    while time.time() < t_end: pump(0.05)
                pump(0.01)
