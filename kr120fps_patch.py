#!/usr/bin/env python3
"""Kingdom Rush 1/2/3 - 120 FPS patch.

Patches the LÖVE 0.10.2 .love archive appended to each game's exe:
  * main.lua              : precise frame limiter (hybrid sleep+spin), re-applies
                            fps settings immediately after the launcher dialog,
                            speed / time-stop buttons, level timer, skill
                            countdowns, battle stats, advanced settings & hotkeys
  * all-desktop/screen_settings.lua : adds the "120" fps option (launcher)
  * lib/klove/animation_db.lua      : reads the live TICK_LENGTH
  * lib/klove/simulation.lua        : bounded catch-up ticks so the simulation
                                      never runs in slow motion below 120 fps,
                                      plus speed_mult support (2x toggle button)

Usage:
  py kr120fps_gui.py [exe]              # GUI (also the one-click exe)
  py kr120fps_patch.py                  # apply to the three default Steam installs
  py kr120fps_patch.py --action status  # inspect patch state
  py kr120fps_patch.py --action restore # restore original exes from backup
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

VERSION = "1.3"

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


def discover_games():
    """Return {1: exe_path, 2: exe_path, 3: exe_path} for installed Steam games."""
    found = {}
    for lib in _steam_libraries():
        common = os.path.join(lib, "steamapps", "common")
        for i, (folder, exe) in enumerate(GAME_EXES, 1):
            if i in found:
                continue
            p = os.path.join(common, folder, exe)
            if os.path.isfile(p):
                found[i] = p
    for i, p in enumerate(FALLBACK_EXES, 1):
        if i not in found and os.path.isfile(p):
            found[i] = p
    return found


def discover_exes():
    games = discover_games()
    return [games[i] for i in sorted(games)] or list(FALLBACK_EXES)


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


def main_file_state(main_bytes):
    if main_bytes.startswith(b"\x1bLJ"):
        return "original"
    if MARKER in main_bytes:
        return "patched"
    return "unknown"


def inspect_exe(exe):
    """Inspect a game exe cheaply (only reads main.lua from the archive)."""
    exe = (exe or "").strip().strip('"')
    info = {"state": "missing", "detail": "文件不存在", "backup": None, "exe": exe}
    if not exe or not os.path.isfile(exe):
        return info
    for bak in (exe + ".kr120.orig.bak", exe + ".120fps.bak"):
        if os.path.isfile(bak):
            info["backup"] = bak
            break
    try:
        with zipfile.ZipFile(exe) as z:
            names = set(z.namelist())
            if "main.lua" not in names:
                info["state"] = "unknown"
                info["detail"] = "不是 Kingdom Rush/LÖVE 融合 exe（未找到 main.lua）"
                return info
            state = main_file_state(z.read("main.lua"))
    except Exception as e:
        info["state"] = "error"
        info["detail"] = "无法读取：%s" % e
        return info
    info["state"] = state
    if state == "original":
        info["detail"] = "原始未修改的游戏文件"
    elif state == "patched":
        info["detail"] = "已应用 120 FPS 增强补丁"
    else:
        info["detail"] = "main.lua 既不是原版字节码，也不包含本补丁"
    return info


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def _remove_quiet(path):
    try:
        os.remove(path)
    except OSError:
        pass


def apply_patch(exe):
    """Apply the patch. Returns (ok, message)."""
    exe = (exe or "").strip().strip('"')
    if not exe or not os.path.isfile(exe):
        return False, "找不到游戏文件：%s" % exe
    info = inspect_exe(exe)
    if info["state"] == "patched":
        return True, "该游戏已经打过补丁，无需重复操作。"
    if info["state"] != "original":
        return False, "无法打补丁：%s" % info["detail"]
    try:
        with zipfile.ZipFile(exe) as z:
            names = set(z.namelist())
    except Exception as e:
        return False, "无法读取游戏文件：%s" % e
    missing = [entry for entry in REPLACEMENTS if entry not in names]
    if missing:
        return False, "游戏版本不匹配，缺少归档条目：%s" % ", ".join(missing)

    replacements = {}
    for entry, fname in REPLACEMENTS.items():
        p = os.path.join(PATCH_DIR, fname)
        if not os.path.isfile(p):
            return False, "补丁资源缺失：%s" % p
        with open(p, "rb") as f:
            replacements[entry] = f.read()

    tmp = exe + ".kr120.tmp"
    try:
        with open(exe, "rb") as f:
            data = f.read()
        pe, entries = parse_exe(data)
        build_patched(pe, entries, replacements, tmp)
        with zipfile.ZipFile(tmp) as zz:
            if zz.testzip() is not None:
                raise ValueError("重建归档未通过 CRC 校验")
            if MARKER not in zz.read("main.lua"):
                raise ValueError("补丁标记校验失败")
        bak = exe + ".120fps.bak"
        if not os.path.isfile(bak):
            shutil.copy2(exe, bak)
        elif sha256(bak) != sha256(exe):
            shutil.copy2(exe, exe + ".kr120.orig.bak")
        os.replace(tmp, exe)
    except PermissionError:
        _remove_quiet(tmp)
        return False, "无法替换 exe：请先完全退出游戏，或以管理员身份运行本工具。"
    except Exception as e:
        _remove_quiet(tmp)
        return False, "打补丁失败：%s" % e
    return True, "补丁已成功应用（SHA256 %s）。\n\n启动游戏后，在启动器设置 → 每秒帧数中选择 120，再点击开始。\n进入关卡后，右上角暂停按钮旁新增「倍速」与「时停」按钮，点击可在 1x / 2x / 0.5x 之间切换。" % sha256(exe)[:16]


def restore_patch(exe):
    """Restore the original exe from backup. Returns (ok, message)."""
    exe = (exe or "").strip().strip('"')
    if not exe or not os.path.isfile(exe):
        return False, "找不到游戏文件：%s" % exe
    for bak in (exe + ".kr120.orig.bak", exe + ".120fps.bak"):
        if os.path.isfile(bak):
            try:
                shutil.copy2(bak, exe)
            except PermissionError:
                return False, "无法还原 exe：请先完全退出游戏，或以管理员身份运行本工具。"
            except Exception as e:
                return False, "还原失败：%s" % e
            return True, "已从 %s 还原为原版 exe。" % os.path.basename(bak)
    return False, "未找到备份文件（.120fps.bak），无法还原。"


def apply_one(exe):
    print("\n== %s" % exe)
    ok, msg = apply_patch(exe)
    print("  [%s] %s" % ("done" if ok else "error", msg))
    return ok


def restore_one(exe):
    print("\n== %s" % exe)
    ok, msg = restore_patch(exe)
    print("  [%s] %s" % ("restored" if ok else "error", msg))
    return ok


def status_one(exe):
    print("\n== %s" % exe)
    info = inspect_exe(exe)
    print("  state: %s" % info["state"])
    if info["detail"]:
        print("  detail: %s" % info["detail"])
    if info["backup"]:
        print("  backup: %s" % os.path.basename(info["backup"]))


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
