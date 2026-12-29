import os
import re
import shutil
import struct
import subprocess
import sys

WINDOWS = os.name == "nt"
SHIM_TARGET = re.compile(r'"%(?:dp0%|~dp0)\\?([^"]+)"\s+%\*')
BATCH = (".cmd", ".bat")
CMD_UNSAFE = re.compile(r"[&|<>^%\r\n]")
JOB_EXTENDED_LIMITS = 9
KILL_ON_JOB_CLOSE = 0x2000
LIMIT_FLAGS_AT = 16
SYNCHRONIZE = 0x100000
QUERY_LIMITED = 0x1000
APPEND_DATA = 0x4
SHARE_ALL = 0x7
OPEN_ALWAYS = 4
STILL_RUNNING = 258

if WINDOWS:
    import _winapi
    import ctypes
    from ctypes import wintypes

    kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)
    kernel32.CreateJobObjectW.restype = wintypes.HANDLE
    kernel32.CreateJobObjectW.argtypes = (ctypes.c_void_p, wintypes.LPCWSTR)
    kernel32.SetInformationJobObject.argtypes = (wintypes.HANDLE, ctypes.c_int, ctypes.c_void_p, wintypes.DWORD)
    kernel32.AssignProcessToJobObject.argtypes = (wintypes.HANDLE, wintypes.HANDLE)
    kernel32.TerminateJobObject.argtypes = (wintypes.HANDLE, wintypes.UINT)
    kernel32.CloseHandle.argtypes = (wintypes.HANDLE,)
    kernel32.GetCurrentProcess.restype = wintypes.HANDLE
    ntdll = ctypes.WinDLL("ntdll")
    ntdll.NtQueryInformationProcess.argtypes = (wintypes.HANDLE, ctypes.c_int, ctypes.c_void_p, wintypes.ULONG,
                                                ctypes.c_void_p)
    os.chdir(os.path.dirname(sys.executable))


def find(name, *folders):
    folders = [os.path.expanduser(folder) for folder in folders]
    if WINDOWS:
        folders.append(os.path.join(os.environ.get("APPDATA", ""), "npm"))
    return shutil.which(name) or shutil.which(name, path=os.pathsep.join(folders))


def resolve(argv):
    if not WINDOWS:
        return argv
    found = shutil.which(argv[0])
    if not found:
        raise RuntimeError(argv[0] + " was not found: set the provider's command to a full path or a program on PATH")
    if found.lower().endswith(BATCH):
        with open(found, encoding="utf-8", errors="replace") as f:
            targets = SHIM_TARGET.findall(f.read())
        if targets:
            folder = os.path.dirname(found)
            target = os.path.normpath(os.path.join(folder, targets[-1]))
            if target.lower().endswith(".exe"):
                return [target] + argv[1:]
            node = os.path.join(folder, "node.exe")
            if not os.path.isfile(node):
                node = shutil.which("node")
            if not node:
                raise RuntimeError("Node.js was not found, and " + found + " needs it: install Node.js")
            return [node, target] + argv[1:]
    return [found] + argv[1:]


def spawn(argv, **options):
    if WINDOWS and not options.get("shell") and argv[0].lower().endswith(BATCH):
        unsafe = next((arg for arg in argv[1:] if CMD_UNSAFE.search(arg)), None)
        if unsafe is not None:
            raise RuntimeError("cannot pass " + repr(unsafe) + " to " + argv[0]
                               + " safely: set the provider's command to the program itself, not a batch file")
    proc = subprocess.Popen(argv, start_new_session=True, **options)
    if WINDOWS:
        proc.job = kernel32.CreateJobObjectW(None, None)
        kernel32.AssignProcessToJobObject(proc.job, int(proc._handle))
    return proc


def kill_job(proc):
    kernel32.TerminateJobObject(proc.job, 1)


def contain():
    global own_job
    if WINDOWS:
        own_job = kernel32.CreateJobObjectW(None, None)
        limits = ctypes.create_string_buffer(144 if ctypes.sizeof(ctypes.c_void_p) == 8 else 112)
        struct.pack_into("I", limits, LIMIT_FLAGS_AT, KILL_ON_JOB_CLOSE)
        kernel32.SetInformationJobObject(own_job, JOB_EXTENDED_LIMITS, limits, len(limits))
        kernel32.AssignProcessToJobObject(own_job, kernel32.GetCurrentProcess())


def alive(pid):
    if not WINDOWS:
        try:
            os.kill(pid, 0)
        except ProcessLookupError:
            return False
        except OSError:
            pass
        return True
    try:
        handle = _winapi.OpenProcess(SYNCHRONIZE, False, pid)
    except OSError:
        return False
    try:
        return _winapi.WaitForSingleObject(handle, 0) == STILL_RUNNING
    finally:
        _winapi.CloseHandle(handle)


def parent(pid):
    handle = _winapi.OpenProcess(QUERY_LIMITED, False, pid)
    try:
        info = (ctypes.c_void_p * 6)()
        ntdll.NtQueryInformationProcess(handle, 0, info, ctypes.sizeof(info), None)
        return info[5]
    finally:
        _winapi.CloseHandle(handle)


def append(path, data):
    if not WINDOWS:
        fd = os.open(path, os.O_WRONLY | os.O_APPEND | os.O_CREAT, 0o600)
        try:
            os.write(fd, data)
        finally:
            os.close(fd)
        return
    handle = _winapi.CreateFile(path, APPEND_DATA, SHARE_ALL, 0, OPEN_ALWAYS, 0, 0)
    try:
        _winapi.WriteFile(handle, data)
    finally:
        _winapi.CloseHandle(handle)
