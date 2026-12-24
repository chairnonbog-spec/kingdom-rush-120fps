#!/usr/bin/env python3
"""Kingdom Rush 1/2/3 - 120 FPS patch.

Patches the LÖVE 0.10.2 .love archive appended to each game's exe:
  * main.lua              : precise frame limiter (hybrid sleep+spin), re-applies
                            fps settings immediately after the launcher dialog
  * all-desktop/screen_settings.lua : adds the "120" fps option (launcher)
  * lib/klove/animation_db.lua      : reads the live TICK_LENGTH
  * lib/klove/simulation.lua        : bounded catch-up ticks so the simulation
                                      never runs in slow motion below 120 fps

Usage:
  py kr120fps_patch.py                    # apply to the three default Steam installs
  py kr120fps_patch.py --action status    # inspect patch state
  py kr120fps_patch.py --action restore   # restore original exes from backup
  py kr120fps_patch.py --action apply --exe "D:\\path\\Kingdom Rush.exe" ...
"""
import argparse
import hashlib
import os
import re
import shutil
import struct
import sys
import zipfile
import zlib

VERSION = "1.0"

if getattr(sys, "frozen", False):
    HERE = os.path.dirname(sys.executable)
    PATCH_DIR = os.path.join(getattr(sys, "_MEIPASS", HERE), "patch_files")
else:
    HERE = os.path.dirname(os.path.abspath(__file__))
    PATCH_DIR = os.path.join(HERE, "patch_files")

REPLACEMENTS = {
    "main.lua": "main.lua",
    "all-desktop/screen_settings.lua": "screen_settings.lua",
    "lib/klove/animation_db.lua": "animation_db.lua",
    "lib/klove/simulation.lua": "simulation.lua",
}

GAME_EXES = [
    ("Kingdom Rush", "Kingdom Rush.exe"),
    ("Kingdom Rush Frontiers", "Kingdom Rush Frontiers.exe"),
    ("Kingdom Rush Origins", "Kingdom Rush Origins.exe"),
]

FALLBACK_EXES = [
    r"E:\SteamLibrary\steamapps\common\Kingdom Rush\Kingdom Rush.exe",
    r"E:\SteamLibrary\steamapps\common\Kingdom Rush Frontiers\Kingdom Rush Frontiers.exe",
    r"E:\SteamLibrary\steamapps\common\Kingdom Rush Origins\Kingdom Rush Origins.exe",
]

MARKER = b"kr_precise_wait"


def _steam_libraries():
    libs = []
    steam_root = None
    try:
        import winreg
        with winreg.OpenKey(winreg.HKEY_CURRENT_USER, r"Software\Valve\Steam") as key:
            steam_root = winreg.QueryValueEx(key, "SteamPath")[0]
    except Exception:
        pass
    if not steam_root:
        for p in (r"C:\Program Files (x86)\Steam", r"C:\Program Files\Steam"):
            if os.path.isdir(p):
                steam_root = p
                break
    if steam_root:
        libs.append(steam_root)
        for vdf in (os.path.join(steam_root, "steamapps", "libraryfolders.vdf"),
                    os.path.join(steam_root, "config", "libraryfolders.vdf")):
            if os.path.isfile(vdf):
                try:
                    text = open(vdf, "r", encoding="utf-8", errors="ignore").read()
                    for m in re.finditer(r'"path"\s+"([^"]+)"', text):
                        libs.append(m.group(1).replace("\\\\", "\\"))
                except Exception:
                    pass
    for p in (r"E:\SteamLibrary", r"D:\SteamLibrary", r"F:\SteamLibrary"):
        if os.path.isdir(p):
            libs.append(p)
    out = []
    for lib in libs:
        lib = os.path.normpath(lib)
        if lib not in out:
            out.append(lib)
    return out


def discover_exes():
    found = []
    for lib in _steam_libraries():
        common = os.path.join(lib, "steamapps", "common")
        for folder, exe in GAME_EXES:
            p = os.path.join(common, folder, exe)
            if os.path.isfile(p) and p not in found:
                found.append(p)
    return found or list(FALLBACK_EXES)


def parse_exe(data):
    eocd = data.rfind(b"PK\x05\x06")
    if eocd < 0:
        raise ValueError("not a LÖVE fused exe (no zip EOCD)")
    sig, disk, cddisk, nthis, ntotal, cdsize, cdoff, cmtlen = struct.unpack("<IHHHHIIH", data[eocd:eocd + 22])
    zip_start = eocd - cdsize - cdoff
    if zip_start <= 0:
        raise ValueError("unexpected zip layout")
    entries = []
    p = zip_start + cdoff
    for _ in range(ntotal):
        if data[p:p + 4] != b"PK\x01\x02":
            raise ValueError("bad central directory")
        (_, _, _, flags, method, mtime, mdate, crc, csize, usize,
         nlen, elen, cmlen, _, iattr, eattr, off) = struct.unpack("<IHHHHHHIIIHHHHHII", data[p:p + 46])
        name = data[p + 46:p + 46 + nlen]
        cd_raw = data[p:p + 46 + nlen + elen + cmlen]
        p += 46 + nlen + elen + cmlen
        lo = zip_start + off
        if data[lo:lo + 4] != b"PK\x03\x04":
            raise ValueError("bad local header for %r" % name)
        (_, _, _, _, _, _, _, lcsize, _, lnlen, lelen) = struct.unpack("<IHHHHHIIIHH", data[lo:lo + 30])
        local_raw = data[lo:lo + 30 + lnlen + lelen + lcsize]
        entries.append({"name": name, "mtime": mtime, "mdate": mdate,
                        "cd_raw": cd_raw, "local_raw": local_raw,
                        "eattr": eattr, "iattr": iattr})
    return data[:zip_start], entries


def _cd(name, flags, method, mtime, mdate, crc, csize, usize, off, eattr=0, iattr=0):
    return struct.pack("<IHHHHHHIIIHHHHHII", 0x02014b50, 0x031E, 20, flags, method,
                       mtime, mdate, crc, csize, usize, len(name), 0, 0, 0,
                       iattr, eattr, off) + name


def _local(name, flags, method, mtime, mdate, crc, csize, usize):
    return struct.pack("<IHHHHHIIIHH", 0x04034b50, 20, flags, method, mtime,
                       mdate, crc, csize, usize, len(name), 0) + name


def build_patched(pe, entries, replacements, out_path):
    repl = {k.encode(): v for k, v in replacements.items()}
    out = open(out_path, "wb")
    try:
        out.write(pe)
        offset = 0
        cds = []
        for e in entries:
            name = e["name"]
            if name in repl:
                data = repl.pop(name)
                crc = zlib.crc32(data) & 0xFFFFFFFF
                co = zlib.compressobj(9, zlib.DEFLATED, -15)
                cdata = co.compress(data) + co.flush()
                local = _local(name, 0x0802, 8, e["mtime"], e["mdate"], crc, len(cdata), len(data)) + cdata
                cd = _cd(name, 0x0802, 8, e["mtime"], e["mdate"], crc, len(cdata), len(data), offset,
                         e["eattr"], e["iattr"])
            else:
                local = e["local_raw"]
                cd = bytearray(e["cd_raw"])
                struct.pack_into("<I", cd, 42, offset)
                cd = bytes(cd)
            out.write(local)
            cds.append(cd)
            offset += len(local)
        if repl:
            raise KeyError("missing archive entries: %s" % ", ".join(k.decode() for k in repl))
        cd_blob = b"".join(cds)
        eocd = struct.pack("<IHHHHIIH", 0x06054b50, 0, 0, len(cds), len(cds), len(cd_blob), offset, 0)
        out.write(cd_blob)
        out.write(eocd)
    finally:
        out.close()


def read_archive(exe_path):
    with zipfile.ZipFile(exe_path) as z:
        return {name: z.read(name) for name in z.namelist()}


def main_file_state(main_bytes):
    if main_bytes.startswith(b"\x1bLJ"):
        return "original"
    if MARKER in main_bytes:
        return "patched"
    return "unknown"


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def apply_one(exe):
    print("\n== %s" % exe)
    if not os.path.isfile(exe):
        print("  [skip] exe not found")
        return False
    z = read_archive(exe)
    if "main.lua" not in z:
        print("  [skip] main.lua not found in archive")
        return False
    state = main_file_state(z["main.lua"])
    if state == "patched":
        print("  [ok] already patched")
        return True
    if state != "original":
        print("  [skip] unrecognized main.lua")
        return False
    for entry in REPLACEMENTS:
        if entry not in z:
            print("  [skip] archive entry missing: %s" % entry)
            return False

    replacements = {}
    for entry, fname in REPLACEMENTS.items():
        p = os.path.join(PATCH_DIR, fname)
        if not os.path.isfile(p):
            print("  [error] patch source missing: %s" % p)
            return False
        replacements[entry] = open(p, "rb").read()

    data = open(exe, "rb").read()
    pe, entries = parse_exe(data)
    tmp = exe + ".kr120.tmp"
    build_patched(pe, entries, replacements, tmp)
    # validate rebuilt archive before touching the original
    with zipfile.ZipFile(tmp) as zz:
        if zz.testzip() is not None:
            os.remove(tmp)
            print("  [error] rebuilt archive failed CRC check")
            return False
        if MARKER not in zz.read("main.lua"):
            os.remove(tmp)
            print("  [error] patched main.lua check failed")
            return False

    bak = exe + ".120fps.bak"
    if not os.path.isfile(bak):
        shutil.copy2(exe, bak)
    elif sha256(bak) != sha256(exe):
        alt = exe + ".kr120.orig.bak"
        shutil.copy2(exe, alt)
        print("  [info] existing .120fps.bak differs; saved original to %s" % os.path.basename(alt))
    try:
        os.replace(tmp, exe)
    except PermissionError:
        os.remove(tmp)
        print("  [error] cannot replace exe (is the game running?)")
        return False
    print("  [done] patched (sha256 %s)" % sha256(exe)[:16])
    return True


def restore_one(exe):
    print("\n== %s" % exe)
    for bak in (exe + ".kr120.orig.bak", exe + ".120fps.bak"):
        if os.path.isfile(bak):
            try:
                shutil.copy2(bak, exe)
            except PermissionError:
                print("  [error] cannot replace exe (is the game running?)")
                return False
            print("  [restored] from %s" % os.path.basename(bak))
            return True
    print("  [skip] no backup found")
    return False


def status_one(exe):
    print("\n== %s" % exe)
    if not os.path.isfile(exe):
        print("  missing")
        return
    try:
        z = read_archive(exe)
        print("  state: %s" % main_file_state(z.get("main.lua", b"")))
    except Exception as e:
        print("  error: %s" % e)
    for bak in (exe + ".kr120.orig.bak", exe + ".120fps.bak"):
        if os.path.isfile(bak):
            print("  backup: %s" % os.path.basename(bak))


def main():
    ap = argparse.ArgumentParser(description="Kingdom Rush 1/2/3 120 FPS patch v%s" % VERSION)
    ap.add_argument("--action", choices=["apply", "restore", "status"], default="apply")
    ap.add_argument("--exe", action="append", default=None, help="explicit exe path (repeatable)")
    ap.add_argument("--no-pause", action="store_true", help="do not wait for Enter when run as exe")
    ap.add_argument("--version", action="version", version="kr120fps_patch " + VERSION)
    args = ap.parse_args()
    exes = args.exe if args.exe else discover_exes()
    print("Kingdom Rush 120 FPS Patch v%s" % VERSION)
    print("Found %d game exe(s):" % len(exes))
    for e in exes:
        print("  - %s" % e)
    fn = {"apply": apply_one, "restore": restore_one, "status": status_one}[args.action]
    ok = True
    for exe in exes:
        ok = fn(exe) and ok
    if args.action == "apply" and ok:
        print("\nDone. Launch the game, choose 120 in the launcher's FPS option, then press START.")
    if getattr(sys, "frozen", False) and not args.no_pause:
        try:
            input("\nPress Enter to exit...")
        except EOFError:
            pass


if __name__ == "__main__":
    main()
