"""Tell wezterm.lua whether a key is still held: WezTerm has no key-release event.

Usage: key-watch.py <keysym> <file>. Writes "down" to the file while the key is
held and "up" once it is released (or was not held to begin with).
"""
import ctypes
import os
import sys
import time

POLL_SECONDS = 0.004
MAX_SECONDS = 30

keysym, path = sys.argv[1:3]


def report(state):
    with open(path + ".new", "w") as f:
        f.write(state)
    os.replace(path + ".new", path)


x = ctypes.CDLL("libX11.so.6")
x.XOpenDisplay.restype = ctypes.c_void_p
x.XStringToKeysym.restype = ctypes.c_ulong
x.XKeysymToKeycode.argtypes = [ctypes.c_void_p, ctypes.c_ulong]
x.XKeysymToKeycode.restype = ctypes.c_ubyte
x.XQueryKeymap.argtypes = [ctypes.c_void_p, ctypes.c_char_p]

display = x.XOpenDisplay(None)
if not display:
    sys.exit("no X display")
code = x.XKeysymToKeycode(display, x.XStringToKeysym(keysym.encode()))
keys = ctypes.create_string_buffer(32)


def held():
    x.XQueryKeymap(display, keys)
    return keys.raw[code // 8] >> (code % 8) & 1


deadline = time.monotonic() + MAX_SECONDS
if held():
    report("down")
    while held() and time.monotonic() < deadline:
        time.sleep(POLL_SECONDS)
report("up")
