#!/usr/bin/env python3
# Drives the private test X server (Xwayland inside the headless weston of
# tools/linux/session.sh) with XTest. Refuses the desktop's own display
# (the DISPLAY the session was started from, and :0). Usage:
#   xdrive.py :1 find NAME          -> prints window id, x, y, w, h
#   xdrive.py :1 move X Y | click [B] | down B | up B | key KEYSYM [MODS] | type TEXT
#   xdrive.py :1 sel                -> CLIPBOARD owner
import ctypes, os, sys, time

disp_name = sys.argv[1]
desk = os.environ.get("TOKI_DESKTOP_DISPLAY", ":0")
if disp_name.split(".")[0] in (":0", desk.split(".")[0]):
    sys.exit("refusing the desktop's own display")
X = ctypes.CDLL("libX11.so.6")
Xt = ctypes.CDLL("libXtst.so.6")
X.XOpenDisplay.restype = ctypes.c_void_p
X.XOpenDisplay.argtypes = [ctypes.c_char_p]
d = X.XOpenDisplay(disp_name.encode())
if not d:
    sys.exit("can't open " + disp_name)
vp = ctypes.c_void_p
X.XDefaultRootWindow.argtypes = [vp]; X.XDefaultRootWindow.restype = ctypes.c_ulong
X.XFlush.argtypes = [vp]; X.XSync.argtypes = [vp, ctypes.c_int]
X.XStringToKeysym.argtypes = [ctypes.c_char_p]; X.XStringToKeysym.restype = ctypes.c_ulong
X.XKeysymToKeycode.argtypes = [vp, ctypes.c_ulong]; X.XKeysymToKeycode.restype = ctypes.c_ubyte
Xt.XTestFakeMotionEvent.argtypes = [vp, ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_ulong]
Xt.XTestFakeButtonEvent.argtypes = [vp, ctypes.c_uint, ctypes.c_int, ctypes.c_ulong]
Xt.XTestFakeKeyEvent.argtypes = [vp, ctypes.c_uint, ctypes.c_int, ctypes.c_ulong]
X.XQueryTree.argtypes = [vp, ctypes.c_ulong, ctypes.POINTER(ctypes.c_ulong), ctypes.POINTER(ctypes.c_ulong), ctypes.POINTER(ctypes.POINTER(ctypes.c_ulong)), ctypes.POINTER(ctypes.c_uint)]
X.XFetchName.argtypes = [vp, ctypes.c_ulong, ctypes.POINTER(ctypes.c_char_p)]
X.XGetGeometry.argtypes = [vp, ctypes.c_ulong, ctypes.POINTER(ctypes.c_ulong), ctypes.POINTER(ctypes.c_int), ctypes.POINTER(ctypes.c_int), ctypes.POINTER(ctypes.c_uint), ctypes.POINTER(ctypes.c_uint), ctypes.POINTER(ctypes.c_uint), ctypes.POINTER(ctypes.c_uint)]
X.XTranslateCoordinates.argtypes = [vp, ctypes.c_ulong, ctypes.c_ulong, ctypes.c_int, ctypes.c_int, ctypes.POINTER(ctypes.c_int), ctypes.POINTER(ctypes.c_int), ctypes.POINTER(ctypes.c_ulong)]
root = X.XDefaultRootWindow(d)

def walk(w):
    r, p = ctypes.c_ulong(), ctypes.c_ulong()
    kids = ctypes.POINTER(ctypes.c_ulong)(); n = ctypes.c_uint()
    if X.XQueryTree(d, w, ctypes.byref(r), ctypes.byref(p), ctypes.byref(kids), ctypes.byref(n)):
        for i in range(n.value):
            yield kids[i]
            yield from walk(kids[i])

def keysym(name):
    return X.XKeysymToKeycode(d, X.XStringToKeysym(name.encode()))

MODS = {"ctrl": "Control_L", "shift": "Shift_L", "alt": "Alt_L"}
cmd = sys.argv[2]
args = sys.argv[3:]
if cmd == "find":
    for w in walk(root):
        name = ctypes.c_char_p()
        if X.XFetchName(d, w, ctypes.byref(name)) and name.value and args[0].encode() in name.value:
            rr = ctypes.c_ulong(); x = ctypes.c_int(); y = ctypes.c_int(); ww = ctypes.c_uint(); hh = ctypes.c_uint(); b = ctypes.c_uint(); dep = ctypes.c_uint()
            X.XGetGeometry(d, w, ctypes.byref(rr), ctypes.byref(x), ctypes.byref(y), ctypes.byref(ww), ctypes.byref(hh), ctypes.byref(b), ctypes.byref(dep))
            ax = ctypes.c_int(); ay = ctypes.c_int(); ch = ctypes.c_ulong()
            X.XTranslateCoordinates(d, w, root, 0, 0, ctypes.byref(ax), ctypes.byref(ay), ctypes.byref(ch))
            print(hex(w), ax.value, ay.value, ww.value, hh.value)
            break
elif cmd == "move":
    Xt.XTestFakeMotionEvent(d, -1, int(args[0]), int(args[1]), 0)
elif cmd == "click":
    b = int(args[0]) if args else 1
    Xt.XTestFakeButtonEvent(d, b, 1, 0); X.XFlush(d); time.sleep(0.05)
    Xt.XTestFakeButtonEvent(d, b, 0, 0)
elif cmd == "down":
    Xt.XTestFakeButtonEvent(d, int(args[0]), 1, 0)
elif cmd == "up":
    Xt.XTestFakeButtonEvent(d, int(args[0]), 0, 0)
elif cmd == "key":
    mods = [keysym(MODS[m]) for m in (args[1].split("+") if len(args) > 1 else [])]
    for m in mods: Xt.XTestFakeKeyEvent(d, m, 1, 0)
    k = keysym(args[0])
    Xt.XTestFakeKeyEvent(d, k, 1, 0); X.XFlush(d); time.sleep(0.03)
    Xt.XTestFakeKeyEvent(d, k, 0, 0)
    for m in reversed(mods): Xt.XTestFakeKeyEvent(d, m, 0, 0)
elif cmd == "type":
    shift = keysym("Shift_L")
    names = {" ": "space", ".": "period", ",": "comma", "'": "apostrophe", "-": "minus", "/": "slash", "=": "equal", ";": "semicolon"}
    shifted = {"!": "1", "?": "slash", "_": "minus", ":": "semicolon", "(": "9", ")": "0", "~": "grave", "+": "equal"}   # US layout
    for ch in args[0]:
        up = ch.isupper() or ch in shifted
        k = keysym(shifted[ch] if ch in shifted else names.get(ch, ch.lower() if ch.isalpha() else ch))
        if up: Xt.XTestFakeKeyEvent(d, shift, 1, 0)
        Xt.XTestFakeKeyEvent(d, k, 1, 0); Xt.XTestFakeKeyEvent(d, k, 0, 0)
        if up: Xt.XTestFakeKeyEvent(d, shift, 0, 0)
        X.XFlush(d); time.sleep(0.02)
X.XSync(d, 0)
