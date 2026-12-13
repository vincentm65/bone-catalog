#!/usr/bin/env python3
"""Windows desktop helper for the computer-windows plugin (Computer Use for Windows).

A small HTTP server on 127.0.0.1 that the plugin's Lua calls with
`bone.http`, so an action costs one local request instead of starting
PowerShell. Every request is a JSON POST {"token", "op", ...}; the reply is
{"result": ...} or {"error": "..."}. The port and a random token are written
to the --state file, which only this user can read (it lives under
%LOCALAPPDATA%). Exits after 30 idle minutes.

    pythonw.exe -I win_helper.py --state STATE_JSON

Needs Windows 10 or newer and Pillow (screenshots are scaled and encoded
with it); RapidOCR in the same environment adds find_text and marks.
It also runs agent-desktop for the accessibility-tree actions (op "run").
"""
import ctypes
import ctypes.wintypes as W
import hmac
import json
import os
import secrets
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, HTTPServer

IDLE_EXIT = 1800
HERE = os.path.dirname(os.path.abspath(__file__))


class Err(Exception):
    pass


# ---- Win32 -------------------------------------------------------------------

user32 = ctypes.WinDLL("user32", use_last_error=True)
gdi32 = ctypes.WinDLL("gdi32", use_last_error=True)
kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)
advapi32 = ctypes.WinDLL("advapi32", use_last_error=True)
shell32 = ctypes.WinDLL("shell32")
ole32 = ctypes.WinDLL("ole32")
dwmapi = ctypes.WinDLL("dwmapi")

ULONG_PTR = ctypes.c_size_t


class CURSORINFO(ctypes.Structure):
    _fields_ = [("cbSize", W.DWORD), ("flags", W.DWORD), ("hCursor", W.HANDLE), ("ptScreenPos", W.POINT)]


class ICONINFO(ctypes.Structure):
    _fields_ = [("fIcon", W.BOOL), ("xHotspot", W.DWORD), ("yHotspot", W.DWORD),
                ("hbmMask", W.HBITMAP), ("hbmColor", W.HBITMAP)]


class MONITORINFOEXW(ctypes.Structure):
    _fields_ = [("cbSize", W.DWORD), ("rcMonitor", W.RECT), ("rcWork", W.RECT), ("dwFlags", W.DWORD),
                ("szDevice", W.WCHAR * 32)]


class BITMAPINFOHEADER(ctypes.Structure):
    _fields_ = [("biSize", W.DWORD), ("biWidth", W.LONG), ("biHeight", W.LONG), ("biPlanes", W.WORD),
                ("biBitCount", W.WORD), ("biCompression", W.DWORD), ("biSizeImage", W.DWORD),
                ("biXPelsPerMeter", W.LONG), ("biYPelsPerMeter", W.LONG), ("biClrUsed", W.DWORD),
                ("biClrImportant", W.DWORD)]


class BITMAPINFO(ctypes.Structure):
    _fields_ = [("bmiHeader", BITMAPINFOHEADER), ("bmiColors", W.DWORD * 3)]


class MOUSEINPUT(ctypes.Structure):
    _fields_ = [("dx", W.LONG), ("dy", W.LONG), ("mouseData", W.DWORD), ("dwFlags", W.DWORD),
                ("time", W.DWORD), ("dwExtraInfo", ULONG_PTR)]


class KEYBDINPUT(ctypes.Structure):
    _fields_ = [("wVk", W.WORD), ("wScan", W.WORD), ("dwFlags", W.DWORD), ("time", W.DWORD),
                ("dwExtraInfo", ULONG_PTR)]


class HARDWAREINPUT(ctypes.Structure):
    _fields_ = [("uMsg", W.DWORD), ("wParamL", W.WORD), ("wParamH", W.WORD)]


class _INPUTUNION(ctypes.Union):
    _fields_ = [("mi", MOUSEINPUT), ("ki", KEYBDINPUT), ("hi", HARDWAREINPUT)]


class INPUT(ctypes.Structure):
    _fields_ = [("type", W.DWORD), ("u", _INPUTUNION)]


WNDENUMPROC = ctypes.WINFUNCTYPE(W.BOOL, W.HWND, W.LPARAM)
MONITORENUMPROC = ctypes.WINFUNCTYPE(W.BOOL, W.HMONITOR, W.HDC, ctypes.POINTER(W.RECT), W.LPARAM)


def proto(dll, name, res, *args):
    fn = getattr(dll, name)
    fn.restype, fn.argtypes = res, args
    return fn


GetDC = proto(user32, "GetDC", W.HDC, W.HWND)
ReleaseDC = proto(user32, "ReleaseDC", ctypes.c_int, W.HWND, W.HDC)
GetCursorInfo = proto(user32, "GetCursorInfo", W.BOOL, ctypes.POINTER(CURSORINFO))
GetIconInfo = proto(user32, "GetIconInfo", W.BOOL, W.HANDLE, ctypes.POINTER(ICONINFO))
DrawIconEx = proto(user32, "DrawIconEx", W.BOOL, W.HDC, ctypes.c_int, ctypes.c_int, W.HANDLE, ctypes.c_int,
                   ctypes.c_int, W.UINT, W.HBRUSH, W.UINT)
EnumDisplayMonitors = proto(user32, "EnumDisplayMonitors", W.BOOL, W.HDC, ctypes.POINTER(W.RECT),
                            MONITORENUMPROC, W.LPARAM)
GetMonitorInfoW = proto(user32, "GetMonitorInfoW", W.BOOL, W.HMONITOR, ctypes.POINTER(MONITORINFOEXW))
MonitorFromWindow = proto(user32, "MonitorFromWindow", W.HMONITOR, W.HWND, W.DWORD)
MonitorFromPoint = proto(user32, "MonitorFromPoint", W.HMONITOR, W.POINT, W.DWORD)
GetForegroundWindow = proto(user32, "GetForegroundWindow", W.HWND)
SetForegroundWindow = proto(user32, "SetForegroundWindow", W.BOOL, W.HWND)
AllowSetForegroundWindow = proto(user32, "AllowSetForegroundWindow", W.BOOL, W.DWORD)
BringWindowToTop = proto(user32, "BringWindowToTop", W.BOOL, W.HWND)
ShowWindow = proto(user32, "ShowWindow", W.BOOL, W.HWND, ctypes.c_int)
IsWindow = proto(user32, "IsWindow", W.BOOL, W.HWND)
IsIconic = proto(user32, "IsIconic", W.BOOL, W.HWND)
IsZoomed = proto(user32, "IsZoomed", W.BOOL, W.HWND)
IsWindowVisible = proto(user32, "IsWindowVisible", W.BOOL, W.HWND)
GetWindowTextLengthW = proto(user32, "GetWindowTextLengthW", ctypes.c_int, W.HWND)
GetWindowTextW = proto(user32, "GetWindowTextW", ctypes.c_int, W.HWND, W.LPWSTR, ctypes.c_int)
GetClassNameW = proto(user32, "GetClassNameW", ctypes.c_int, W.HWND, W.LPWSTR, ctypes.c_int)
GetWindowThreadProcessId = proto(user32, "GetWindowThreadProcessId", W.DWORD, W.HWND, ctypes.POINTER(W.DWORD))
EnumWindows = proto(user32, "EnumWindows", W.BOOL, WNDENUMPROC, W.LPARAM)
GetWindow = proto(user32, "GetWindow", W.HWND, W.HWND, W.UINT)
GetWindowLongW = proto(user32, "GetWindowLongW", W.LONG, W.HWND, ctypes.c_int)
GetWindowRect = proto(user32, "GetWindowRect", W.BOOL, W.HWND, ctypes.POINTER(W.RECT))
WindowFromPoint = proto(user32, "WindowFromPoint", W.HWND, W.POINT)
GetAncestor = proto(user32, "GetAncestor", W.HWND, W.HWND, W.UINT)
SetCursorPos = proto(user32, "SetCursorPos", W.BOOL, ctypes.c_int, ctypes.c_int)
GetCursorPos = proto(user32, "GetCursorPos", W.BOOL, ctypes.POINTER(W.POINT))
SendInput = proto(user32, "SendInput", W.UINT, W.UINT, ctypes.POINTER(INPUT), ctypes.c_int)
MapVirtualKeyW = proto(user32, "MapVirtualKeyW", W.UINT, W.UINT, W.UINT)
GetSystemMetrics = proto(user32, "GetSystemMetrics", ctypes.c_int, ctypes.c_int)
PostMessageW = proto(user32, "PostMessageW", W.BOOL, W.HWND, W.UINT, W.WPARAM, W.LPARAM)
AttachThreadInput = proto(user32, "AttachThreadInput", W.BOOL, W.DWORD, W.DWORD, W.BOOL)
OpenClipboard = proto(user32, "OpenClipboard", W.BOOL, W.HWND)
EmptyClipboard = proto(user32, "EmptyClipboard", W.BOOL)
SetClipboardData = proto(user32, "SetClipboardData", W.HANDLE, W.UINT, W.HANDLE)
CloseClipboard = proto(user32, "CloseClipboard", W.BOOL)

CreateCompatibleDC = proto(gdi32, "CreateCompatibleDC", W.HDC, W.HDC)
CreateCompatibleBitmap = proto(gdi32, "CreateCompatibleBitmap", W.HBITMAP, W.HDC, ctypes.c_int, ctypes.c_int)
SelectObject = proto(gdi32, "SelectObject", W.HGDIOBJ, W.HDC, W.HGDIOBJ)
BitBlt = proto(gdi32, "BitBlt", W.BOOL, W.HDC, ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_int, W.HDC,
               ctypes.c_int, ctypes.c_int, W.DWORD)
GetDIBits = proto(gdi32, "GetDIBits", ctypes.c_int, W.HDC, W.HBITMAP, W.UINT, W.UINT, ctypes.c_void_p,
                  ctypes.POINTER(BITMAPINFO), W.UINT)
DeleteObject = proto(gdi32, "DeleteObject", W.BOOL, W.HGDIOBJ)
DeleteDC = proto(gdi32, "DeleteDC", W.BOOL, W.HDC)

OpenProcess = proto(kernel32, "OpenProcess", W.HANDLE, W.DWORD, W.BOOL, W.DWORD)
GetCurrentProcess = proto(kernel32, "GetCurrentProcess", W.HANDLE)
GetCurrentThreadId = proto(kernel32, "GetCurrentThreadId", W.DWORD)
CloseHandle = proto(kernel32, "CloseHandle", W.BOOL, W.HANDLE)
QueryFullProcessImageNameW = proto(kernel32, "QueryFullProcessImageNameW", W.BOOL, W.HANDLE, W.DWORD, W.LPWSTR,
                                   ctypes.POINTER(W.DWORD))
GlobalAlloc = proto(kernel32, "GlobalAlloc", W.HGLOBAL, W.UINT, ctypes.c_size_t)
GlobalLock = proto(kernel32, "GlobalLock", ctypes.c_void_p, W.HGLOBAL)
GlobalUnlock = proto(kernel32, "GlobalUnlock", W.BOOL, W.HGLOBAL)
GlobalFree = proto(kernel32, "GlobalFree", W.HGLOBAL, W.HGLOBAL)

OpenProcessToken = proto(advapi32, "OpenProcessToken", W.BOOL, W.HANDLE, W.DWORD, ctypes.POINTER(W.HANDLE))
GetTokenInformation = proto(advapi32, "GetTokenInformation", W.BOOL, W.HANDLE, ctypes.c_int, ctypes.c_void_p,
                            W.DWORD, ctypes.POINTER(W.DWORD))

ShellExecuteW = proto(shell32, "ShellExecuteW", ctypes.c_void_p, W.HWND, W.LPCWSTR, W.LPCWSTR, W.LPCWSTR, W.LPCWSTR,
                      ctypes.c_int)
CoInitializeEx = proto(ole32, "CoInitializeEx", ctypes.c_long, ctypes.c_void_p, W.DWORD)

DwmGetWindowAttribute = proto(dwmapi, "DwmGetWindowAttribute", ctypes.c_long, W.HWND, W.DWORD, ctypes.c_void_p,
                              W.DWORD)


def dpi_aware():
    """Physical pixels everywhere, so coordinates are right on mixed-DPI screens."""
    try:
        fn = proto(user32, "SetProcessDpiAwarenessContext", W.BOOL, ctypes.c_void_p)
        if fn(ctypes.c_void_p(-4)):  # PER_MONITOR_AWARE_V2
            return
    except AttributeError:
        pass
    try:
        ctypes.WinDLL("shcore").SetProcessDpiAwareness(2)
        return
    except (AttributeError, OSError):
        pass
    user32.SetProcessDPIAware()


# ---- screens -----------------------------------------------------------------

def monitors():
    fg = GetForegroundWindow()
    focus = MonitorFromWindow(fg, 2) if fg else None
    out = []

    def each(h, _hdc, _rc, _lp):
        mi = MONITORINFOEXW()
        mi.cbSize = ctypes.sizeof(mi)
        GetMonitorInfoW(h, ctypes.byref(mi))
        r = mi.rcMonitor
        out.append({"name": mi.szDevice.rsplit("\\", 1)[-1] or ("DISPLAY%d" % (len(out) + 1)),
                    "x": r.left, "y": r.top, "w": r.right - r.left, "h": r.bottom - r.top, "scale": 1,
                    "focused": bool(focus) and h == focus, "primary": bool(mi.dwFlags & 1), "handle": h})
        return True

    EnumDisplayMonitors(None, None, MONITORENUMPROC(each), 0)
    if out and not any(m["focused"] for m in out):
        for m in out:
            m["focused"] = m["primary"]
    return out


def draw_cursor(mdc, ox, oy):
    ci = CURSORINFO()
    ci.cbSize = ctypes.sizeof(ci)
    if not GetCursorInfo(ctypes.byref(ci)) or not ci.flags & 1 or not ci.hCursor:
        return
    ii = ICONINFO()
    hx = hy = 0
    if GetIconInfo(ci.hCursor, ctypes.byref(ii)):
        hx, hy = ii.xHotspot, ii.yHotspot
        for bm in (ii.hbmMask, ii.hbmColor):
            if bm:
                DeleteObject(bm)
    DrawIconEx(mdc, ci.ptScreenPos.x - hx - ox, ci.ptScreenPos.y - hy - oy, ci.hCursor, 0, 0, 0, None, 3)


def capture(x, y, w, h, cursor):
    """A native-resolution capture of a virtual-screen rectangle, as RGB bytes."""
    if w <= 0 or h <= 0 or w * h > 200_000_000:
        raise Err("bad capture size %dx%d" % (w, h))
    sdc = GetDC(None)
    if not sdc:
        raise Err("cannot read the screen")
    mdc = CreateCompatibleDC(sdc)
    bmp = CreateCompatibleBitmap(sdc, w, h)
    old = SelectObject(mdc, bmp)
    try:
        if not BitBlt(mdc, 0, 0, w, h, sdc, x, y, 0x00CC0020 | 0x40000000):  # SRCCOPY | CAPTUREBLT
            raise Err("cannot capture the screen: it is locked, or a UAC prompt is up (the secure desktop "
                      "cannot be captured or controlled)")
        if cursor:
            draw_cursor(mdc, x, y)
        SelectObject(mdc, old)
        old = None
        bi = BITMAPINFO()
        hdr = bi.bmiHeader
        hdr.biSize, hdr.biWidth, hdr.biHeight = ctypes.sizeof(BITMAPINFOHEADER), w, -h
        hdr.biPlanes, hdr.biBitCount, hdr.biCompression = 1, 32, 0
        buf = ctypes.create_string_buffer(w * h * 4)
        if GetDIBits(mdc, bmp, 0, h, buf, ctypes.byref(bi), 0) != h:
            raise Err("cannot read the captured screen")
    finally:
        if old is not None:
            SelectObject(mdc, old)
        DeleteObject(bmp)
        DeleteDC(mdc)
        ReleaseDC(None, sdc)
    bgrx = buf.raw
    rgb = bytearray(w * h * 3)
    rgb[0::3] = bgrx[2::4]
    rgb[1::3] = bgrx[1::4]
    rgb[2::3] = bgrx[0::4]
    return rgb


def write_atomic(path, *chunks):
    tmp = path + ".tmp"
    with open(tmp, "wb") as f:
        for c in chunks:
            f.write(c)
    os.replace(tmp, path)


def pil():
    try:
        from PIL import Image, ImageDraw, ImageFont
    except ImportError:
        raise Err("screenshots need Pillow in the helper's Python: uv pip install --python PYTHON pillow "
                  "(see the computer-windows README)")
    return Image, ImageDraw, ImageFont


def resample(Image, name):
    return getattr(getattr(Image, "Resampling", Image), name)


def op_grab(r):
    x, y, w, h = int(r["x"]), int(r["y"]), int(r["w"]), int(r["h"])
    rgb = capture(x, y, w, h, bool(r.get("cursor")))
    write_atomic(r["path"], b"P6\n%d %d\n255\n" % (w, h), rgb)
    return time.monotonic()


def op_zoom(r):
    Image, _, _ = pil()
    x, y, w, h = int(r["x"]), int(r["y"]), int(r["w"]), int(r["h"])
    im = Image.frombuffer("RGB", (w, h), bytes(capture(x, y, w, h, False)), "raw", "RGB", 0, 1)
    size = (max(1, int(r["iw"])), max(1, int(r["ih"])))
    if im.size != size:
        im = im.resize(size, resample(Image, "LANCZOS"))
    im.save(r["path"], "PNG", compress_level=1)
    return True


def op_encode(r):
    Image, _, _ = pil()
    im = Image.open(r["src"])
    im.load()
    size = (max(1, int(r["w"])), max(1, int(r["h"])))
    if im.size != size:
        im = im.resize(size, resample(Image, "BOX"))
    if r.get("crop"):
        im = im.crop(tuple(int(v) for v in r["crop"]))
    im.save(r["dst"], "PNG", compress_level=1)
    return True


def op_marks(r):
    Image, ImageDraw, ImageFont = pil()
    im = Image.open(r["src"]).convert("RGB")
    d = ImageDraw.Draw(im)
    try:
        font = ImageFont.load_default(size=10)
    except TypeError:
        font = ImageFont.load_default()
    for m in r["items"]:
        d.rectangle([m["x1"] - 2, m["y1"] - 2, m["x2"] + 1, m["y2"] + 1], outline="#ff00c8")
        d.rectangle([m["lx"], m["ly"], m["lx"] + m["lw"], m["ly"] + 10], fill="#ff00c8")
        d.text((m["lx"] + 2, m["ly"] - 1), str(m["label"]), fill="white", font=font)
    im.save(r["dst"], "PNG", compress_level=1)
    return True


def op_same(r):
    try:
        with open(r["a"], "rb") as fa, open(r["b"], "rb") as fb:
            return fa.read() == fb.read()
    except OSError:
        return False


# ---- windows -----------------------------------------------------------------

def window_text(h):
    n = GetWindowTextLengthW(h)
    buf = ctypes.create_unicode_buffer(n + 1)
    GetWindowTextW(h, buf, n + 1)
    return buf.value


def class_name(h):
    buf = ctypes.create_unicode_buffer(256)
    GetClassNameW(h, buf, 256)
    return buf.value


def process_of(h):
    pid = W.DWORD()
    GetWindowThreadProcessId(h, ctypes.byref(pid))
    return pid.value


def exe_name(pid):
    hp = OpenProcess(0x1000, False, pid)  # PROCESS_QUERY_LIMITED_INFORMATION
    if not hp:
        return ""
    try:
        buf = ctypes.create_unicode_buffer(1024)
        n = W.DWORD(1024)
        if QueryFullProcessImageNameW(hp, 0, buf, ctypes.byref(n)):
            return os.path.basename(buf.value)
        return ""
    finally:
        CloseHandle(hp)


def token_elevated(hp):
    tok = W.HANDLE()
    if not OpenProcessToken(hp, 0x0008, ctypes.byref(tok)):  # TOKEN_QUERY
        return None
    try:
        val, n = W.DWORD(), W.DWORD()
        if GetTokenInformation(tok, 20, ctypes.byref(val), 4, ctypes.byref(n)):  # TokenElevation
            return bool(val.value)
        return None
    finally:
        CloseHandle(tok)


SELF_ELEVATED = None


def elevated(pid):
    """True when the process runs as administrator and this helper does not:
    Windows then drops the helper's input to its windows (UIPI)."""
    if SELF_ELEVATED:
        return False
    hp = OpenProcess(0x1000, False, pid)
    if not hp:
        return False
    try:
        e = token_elevated(hp)
        return True if e is None else e
    finally:
        CloseHandle(hp)


def bounds(h):
    r = W.RECT()
    if DwmGetWindowAttribute(h, 9, ctypes.byref(r), ctypes.sizeof(r)) != 0:  # EXTENDED_FRAME_BOUNDS
        GetWindowRect(h, ctypes.byref(r))
    return r.left, r.top, r.right - r.left, r.bottom - r.top


def info(h):
    pid = process_of(h)
    exe = exe_name(pid)
    return {"id": "0x%x" % h, "class": exe or class_name(h), "title": window_text(h), "admin": elevated(pid)}


def listed(h):
    if not IsWindowVisible(h) or GetWindowTextLengthW(h) == 0:
        return False
    cloaked = W.DWORD()
    if DwmGetWindowAttribute(h, 14, ctypes.byref(cloaked), 4) == 0 and cloaked.value:  # CLOAKED
        return False
    ex = GetWindowLongW(h, -20)  # GWL_EXSTYLE
    if ex & 0x80:  # WS_EX_TOOLWINDOW
        return False
    return not GetWindow(h, 4) or bool(ex & 0x40000)  # GW_OWNER, WS_EX_APPWINDOW


def top_windows():
    out = []

    def each(h, _lp):
        if listed(h):
            out.append(h)
        return True

    EnumWindows(WNDENUMPROC(each), 0)
    return out


def op_windows(_r):
    fg = GetForegroundWindow()
    mons = {m["handle"]: m["name"] for m in monitors()}
    rows = []
    for h in top_windows():
        w = info(h)
        w["focused"] = h == fg
        w["screen"] = mons.get(MonitorFromWindow(h, 2), "?")
        w["minimized"] = bool(IsIconic(h))
        w["maximized"] = bool(IsZoomed(h))
        if not w["minimized"]:
            w["x"], w["y"], w["w"], w["h"] = bounds(h)
        rows.append(w)
    return rows


def op_window_at(r):
    h = WindowFromPoint(W.POINT(int(r["x"]), int(r["y"])))
    h = h and GetAncestor(h, 2)  # GA_ROOT
    return info(h) if h else None


def op_active(_r):
    h = GetForegroundWindow()
    return info(h) if h else None


# ---- input -------------------------------------------------------------------

EXTENDED = {0x21, 0x22, 0x23, 0x24, 0x25, 0x26, 0x27, 0x28, 0x2C, 0x2D, 0x2E, 0x5B, 0x5C, 0x5D, 0x6F, 0x90,
            0xA3, 0xA5}


def send(*inputs):
    arr = (INPUT * len(inputs))(*inputs)
    if SendInput(len(inputs), arr, ctypes.sizeof(INPUT)) != len(inputs):
        raise Err("Windows refused the input (error %d)" % ctypes.get_last_error())


def key_input(code, up):
    vk = code & 0xFF
    sc = MapVirtualKeyW(vk, 4)  # MAPVK_VK_TO_VSC_EX
    flags = 0x0002 if up else 0
    if code & 0x100 or vk in EXTENDED or (sc >> 8) in (0xE0, 0xE1):
        flags |= 0x0001
    i = INPUT(type=1)
    i.u.ki = KEYBDINPUT(vk, sc & 0xFF, flags, 0, 0)
    return i


def unicode_input(unit, up):
    i = INPUT(type=1)
    i.u.ki = KEYBDINPUT(0, unit, 0x0004 | (0x0002 if up else 0), 0, 0)
    return i


def mouse_input(flags, data=0):
    i = INPUT(type=0)
    i.u.mi = MOUSEINPUT(0, 0, data & 0xFFFFFFFF, flags, 0, 0)
    return i


def button_flags(name):
    if GetSystemMetrics(23):  # SM_SWAPBUTTON: the primary button is the right one
        name = {"left": "right", "right": "left"}.get(name, name)
    flags = {"left": (0x0002, 0x0004), "right": (0x0008, 0x0010), "middle": (0x0020, 0x0040)}.get(name)
    if not flags:
        raise Err("button must be left, right or middle")
    return flags


def op_move(r):
    if not SetCursorPos(int(r["x"]), int(r["y"])):
        raise Err("cannot move the pointer (error %d)" % ctypes.get_last_error())
    return True


def op_cursor(_r):
    p = W.POINT()
    GetCursorPos(ctypes.byref(p))
    return {"x": p.x, "y": p.y}


def op_click(r):
    down, up = button_flags(r.get("button", "left"))
    count = max(1, min(3, int(r.get("count", 1))))
    for n in range(count):
        send(mouse_input(down))
        time.sleep(0.01)
        send(mouse_input(up))
        if n < count - 1:
            time.sleep(0.06)
    return True


def op_button(r):
    down, up = button_flags(r.get("button", "left"))
    send(mouse_input(down if r.get("down") else up))
    return True


def op_scroll(r):
    dx, dy = int(r.get("dx", 0)), int(r.get("dy", 0))
    for _ in range(abs(dy)):
        send(mouse_input(0x0800, 120 if dy > 0 else -120))  # WHEEL
        time.sleep(0.01)
    for _ in range(abs(dx)):
        send(mouse_input(0x1000, 120 if dx > 0 else -120))  # HWHEEL
        time.sleep(0.01)
    return True


def op_keys(r):
    delay = max(0, min(200, int(r.get("delay") or 0))) / 1000
    for code, down in r["events"]:
        send(key_input(int(code), not down))
        if delay:
            time.sleep(delay)
    return True


def tap(vk):
    send(key_input(vk, False), key_input(vk, True))


def op_type(r):
    for ch in r["text"]:
        if ch == "\r":
            continue
        if ch == "\n":
            tap(0x0D)
        elif ch == "\t":
            tap(0x09)
        else:
            b = ch.encode("utf-16-le")
            units = [int.from_bytes(b[i:i + 2], "little") for i in range(0, len(b), 2)]
            send(*[unicode_input(u, False) for u in units], *[unicode_input(u, True) for u in units])
        time.sleep(0.004)
    return True


def op_clipboard(r):
    data = (r["text"].replace("\r\n", "\n").replace("\n", "\r\n") + "\0").encode("utf-16-le")
    for _ in range(25):
        if OpenClipboard(None):
            break
        time.sleep(0.02)
    else:
        raise Err("the clipboard is busy")
    try:
        EmptyClipboard()
        h = GlobalAlloc(0x0002, len(data))  # GMEM_MOVEABLE
        p = GlobalLock(h)
        ctypes.memmove(p, data, len(data))
        GlobalUnlock(h)
        if not SetClipboardData(13, h):  # CF_UNICODETEXT
            GlobalFree(h)
            raise Err("cannot set the clipboard (error %d)" % ctypes.get_last_error())
    finally:
        CloseClipboard()
    return True


# ---- dispatch ----------------------------------------------------------------

def find_window(arg):
    if not arg:
        h = GetForegroundWindow()
        if not h:
            raise Err("no window is focused")
        return h
    if arg.lower().startswith("0x"):
        h = int(arg, 16)
        if not IsWindow(h):
            raise Err("no window " + arg + "; list them with windows")
        return h
    q = arg.lower()
    for h in top_windows():
        w = info(h)
        if q in w["title"].lower() or q in w["class"].lower():
            return h
    raise Err("no window matches %r; list them with windows" % arg)


def focus(h):
    if IsIconic(h):
        ShowWindow(h, 9)  # SW_RESTORE
    if SetForegroundWindow(h) and GetForegroundWindow() == h:
        return
    fg = GetForegroundWindow()
    me, other = GetCurrentThreadId(), (GetWindowThreadProcessId(fg, None) if fg else 0)
    attached = bool(other) and other != me and AttachThreadInput(me, other, True)
    try:
        # Windows hands the foreground only to the process that sent the
        # last input; a zero mouse move counts, and unlike an Alt tap it
        # leaves no menu or access-key mode behind.
        send(mouse_input(0x0001))
        SetForegroundWindow(h)
        BringWindowToTop(h)
    finally:
        if attached:
            AttachThreadInput(me, other, False)
    time.sleep(0.05)
    if GetForegroundWindow() != h:
        raise Err("Windows would not focus that window; click it or its taskbar button instead")


def op_dispatch(r):
    name, _, arg = str(r["command"]).strip().partition(" ")
    name, arg = name.lower(), arg.strip()
    if name == "exec":
        if not arg:
            raise Err("exec needs a program, file or URL, e.g. \"exec notepad\"")
        if arg.startswith('"'):
            prog, _, rest = arg[1:].partition('"')
        else:
            prog, _, rest = arg.partition(" ")
        # ShellExecute, as the Run box does: programs on PATH or in App Paths,
        # files, folders, URLs and protocols, with no cmd.exe parsing. The
        # zero mouse move makes this process the last to send input, so it
        # may pass the foreground on to the window it starts.
        send(mouse_input(0x0001))
        AllowSetForegroundWindow(0xFFFFFFFF)  # ASFW_ANY
        code = ShellExecuteW(None, None, prog, rest.strip() or None, None, 1) or 0  # SW_SHOWNORMAL
        if code <= 32:
            raise Err("cannot start %s (ShellExecute error %d)" % (prog, code))
        return "started " + arg
    shows = {"minimize": 6, "maximize": 3, "restore": 9}
    if name in ("focus", "close") or name in shows:
        h = find_window(arg)
        title = info(h)
        if name == "focus":
            focus(h)
        elif name == "close":
            PostMessageW(h, 0x0010, 0, 0)  # WM_CLOSE
        else:
            ShowWindow(h, shows[name])
        return "%s %s — %s" % (name, title["class"], title["title"])
    raise Err("unknown dispatcher %r; use focus, exec, close, minimize, maximize or restore" % name)


# ---- OCR ---------------------------------------------------------------------

ocr_lock = threading.Lock()
ocr_handle = None


def has_rapidocr():
    import importlib.util
    return importlib.util.find_spec("rapidocr") is not None


def ocr_engine():
    global ocr_handle
    with ocr_lock:
        if ocr_handle is None:
            if not has_rapidocr():
                raise Err("OCR needs RapidOCR in the helper's Python: uv pip install --python PYTHON rapidocr "
                          "onnxruntime (see the computer-windows README)")
            sys.path.insert(0, HERE)
            from ocr_engine import make_handle
            ocr_handle = make_handle()
        return ocr_handle


def op_ocr(r):
    handle = ocr_engine()
    with ocr_lock:
        return handle({"image": r["path"], "key": r.get("key", "")})


def op_warm(_r):
    if has_rapidocr():
        threading.Thread(target=lambda: ocr_engine(), daemon=True).start()
    return True


def op_run(r):
    argv = [str(a) for a in r["argv"]]
    timeout = max(1, int(r.get("timeout") or 30000)) / 1000
    try:
        p = subprocess.run(argv, stdin=subprocess.DEVNULL, capture_output=True, timeout=timeout,
                           creationflags=0x08000000)  # CREATE_NO_WINDOW
    except subprocess.TimeoutExpired:
        return {"timed_out": True}
    except OSError as e:
        raise Err("cannot run %s: %s" % (argv[0], e))
    return {"code": p.returncode, "stdout": p.stdout.decode("utf-8", "replace"),
            "stderr": p.stderr.decode("utf-8", "replace")}


def op_status(_r):
    try:
        import PIL
        pillow = PIL.__version__
    except ImportError:
        pillow = None
    return {"pillow": pillow, "rapidocr": has_rapidocr(), "admin": bool(SELF_ELEVATED), "python": sys.version.split()[0]}


OPS = {
    "ping": lambda r: True, "time": lambda r: time.monotonic(), "status": op_status, "monitors": lambda r: [
        {k: v for k, v in m.items() if k != "handle"} for m in monitors()],
    "grab": op_grab, "zoom": op_zoom, "encode": op_encode, "marks": op_marks, "same": op_same,
    "windows": op_windows, "window_at": op_window_at, "active": op_active,
    "move": op_move, "cursor": op_cursor, "click": op_click, "button": op_button, "scroll": op_scroll,
    "keys": op_keys, "type": op_type, "clipboard": op_clipboard, "dispatch": op_dispatch,
    "ocr": op_ocr, "warm": op_warm, "run": op_run,
}


# ---- server ------------------------------------------------------------------

TOKEN = secrets.token_hex(32)
last_request = time.monotonic()


class Handler(BaseHTTPRequestHandler):
    def do_POST(self):
        global last_request
        last_request = time.monotonic()
        status, out = 200, None
        try:
            n = int(self.headers.get("Content-Length") or 0)
            req = json.loads(self.rfile.read(n) or b"{}")
            if not hmac.compare_digest(str(req.get("token", "")).encode(), TOKEN.encode()):
                status, out = 403, {"error": "bad token"}
            else:
                fn = OPS.get(req.get("op"))
                out = {"result": fn(req)} if fn else {"error": "unknown op %r" % req.get("op")}
        except Err as e:
            out = {"error": str(e)}
        except Exception as e:  # noqa: BLE001
            out = {"error": "%s: %s" % (type(e).__name__, e)}
        body = json.dumps(out).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *_args):
        pass


def running(state):
    """Another helper already answers on the state file's port."""
    import urllib.request
    try:
        with open(state) as f:
            s = json.load(f)
        req = urllib.request.Request("http://127.0.0.1:%d/" % int(s["port"]), method="POST",
                                     data=json.dumps({"token": s["token"], "op": "ping"}).encode())
        with urllib.request.urlopen(req, timeout=2) as resp:
            return json.load(resp).get("result") is True
    except Exception:  # noqa: BLE001
        return False


def main():
    global SELF_ELEVATED
    state = sys.argv[sys.argv.index("--state") + 1]
    log = open(os.path.join(os.path.dirname(state), "helper.log"), "a", buffering=1, encoding="utf-8")
    sys.stdout = sys.stderr = log
    if running(state):
        return
    dpi_aware()
    CoInitializeEx(None, 0x2 | 0x4)  # APARTMENTTHREADED | DISABLE_OLE1DDE, for ShellExecute
    SELF_ELEVATED = token_elevated(GetCurrentProcess())
    srv = HTTPServer(("127.0.0.1", 0), Handler)
    srv.timeout = 30
    write_atomic(state, json.dumps({"port": srv.server_address[1], "token": TOKEN, "pid": os.getpid()}).encode())
    print("%s helper on port %d" % (time.strftime("%Y-%m-%d %H:%M:%S"), srv.server_address[1]))
    while time.monotonic() - last_request < IDLE_EXIT:
        srv.handle_request()
    srv.server_close()


if __name__ == "__main__":
    main()
