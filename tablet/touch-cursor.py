#!/usr/bin/env python3
# Double-tap warps the cursor to the tap point; single taps stay
# cursor-less (Wayland touch paradigm). Pointer-on-demand for touch use.
# Detection is kernel-level (BTN_TOUCH pairs), so it works everywhere.
# Coordinate mapping mirrors the display transform (same convention as
# auto-rotate.sh); portrait formulas are calibrated live — if the cursor
# lands mirrored, swap the t1/t3 arms below.
import array
import fcntl
import json
import os
import re
import select
import struct
import subprocess
import sys
import time

HOME = os.path.expanduser("~")


def _safe_crash_log(name):
    """Owner-only private log dir; kills any symlink/non-regular file at
    the log path before open() — never shared /tmp (symlink/truncation
    attack surface, marketplace security review 2026-09-08)."""
    log_dir = os.path.join(
        os.environ.get("XDG_STATE_HOME", os.path.expanduser("~/.local/state")),
        "tablet-companion", "logs")
    os.makedirs(log_dir, mode=0o700, exist_ok=True)
    try:
        os.chmod(log_dir, 0o700)
    except OSError:
        pass
    path = os.path.join(log_dir, name)
    if os.path.islink(path) or (os.path.exists(path) and not os.path.isfile(path)):
        os.remove(path)
    return path


CRASH_LOG = _safe_crash_log("touch-cursor-crash.log")
# Private, size-capped activity log (0.3.6 and older appended without a
# limit to ~/.local/state/omarchy/touch-cursor.log — issue #1).
LOG = _safe_crash_log("touch-cursor.log")
LOG_MAX = 512 * 1024  # bytes; one rotated copy (.1) is kept

# Exit status that tells systemd not to restart (RestartPreventExitStatus
# in touch-cursor.service): the device is unreadable until the user joins
# the 'input' group, so retrying only fills the journal.
EXIT_NO_ACCESS = 77

EV_FMT = "llHHi"  # kernel input_event: value is SIGNED (__s32)
EV_SIZE = struct.calcsize(EV_FMT)
EV_ABS, EV_KEY = 3, 1
ABS_X, ABS_Y = 0x00, 0x01
BTN_TOUCH = 0x14A

DOUBLE_MS = 800  # touch double-taps run slower than mouse clicks;
# 400ms caught only triple-clicks, 600ms still missed slow pairs.
RADIUS_UNITS = 450  # ~3% of panel diagonal


def log(msg):
    try:
        try:
            if os.path.getsize(LOG) > LOG_MAX:
                os.replace(LOG, LOG + ".1")
        except OSError:
            pass
        fd = os.open(LOG, os.O_WRONLY | os.O_APPEND | os.O_CREAT
                     | os.O_NOFOLLOW, 0o600)
        with os.fdopen(fd, "a") as f:
            f.write(f"{time.strftime('%H:%M:%S')} {msg}\n")
    except OSError:
        pass


def notify(title, body):
    for cmd in (["omarchy-notification-send", "-u", "normal", title, body],
                ["notify-send", title, body]):
        try:
            if subprocess.run(cmd, capture_output=True,
                              timeout=5).returncode == 0:
                return
        except (OSError, subprocess.SubprocessError):
            continue


def resolve_sig():
    if os.environ.get("HYPRLAND_INSTANCE_SIGNATURE"):
        return True
    try:
        uid = str(os.getuid())
        d = f"/run/user/{uid}/hypr"
        newest = sorted(os.listdir(d), key=lambda n: os.stat(
            os.path.join(d, n)).st_mtime, reverse=True)[0]
        os.environ["HYPRLAND_INSTANCE_SIGNATURE"] = newest
        return True
    except (OSError, IndexError):
        return False


def find_finger():
    """First touch-digitizer event node. Generic: any kernel name with
    Finger/Touchscreen, excluding touchpads (names vary per convertible)."""
    name = ""
    try:
        with open("/proc/bus/input/devices") as f:
            for line in f:
                if line.startswith("N:"):
                    name = line
                elif line.startswith("H:"):
                    low = name.lower()
                    if ("finger" in low or "touchscreen" in low) and "touchpad" not in low:
                        m = re.search(r"event\d+", line)
                        if m:
                            return "/dev/input/" + m.group(0)
                    name = ""
    except OSError:
        pass
    return ""


def abs_range(fd, axis):
    buf = array.array("i", [0] * 5)
    req = (2 << 30) | (20 << 16) | (0x45 << 8) | (0x40 + axis)
    fcntl.ioctl(fd, req, buf, True)
    return buf[1], buf[2]  # min, max


def screen_geo():
    """(LOGICAL W, H, transform) for the internal display. monitors -j
    reports physical mode size — divide by scale (cursor.move + cursorpos
    live in logical space; seen 2026-09-05: asking x=1900 clamps at
    1535=1920/1.25). Internal display = first name starting with eDP."""
    try:
        out = subprocess.run(["hyprctl", "monitors", "-j"],
                             capture_output=True, text=True,
                             timeout=5).stdout
        for m in json.loads(out):
            if str(m.get("name", "")).startswith("eDP"):
                s = m.get("scale", 1) or 1
                t = m.get("transform", 0)
                w, h = m["width"] / s, m["height"] / s
                if t in (1, 3):  # portrait: physical dims don't rotate
                    w, h = h, w
                return w, h, t
    except Exception:
        pass
    return 1536, 864, 0


def to_screen(x, y, xmax, ymax, W, H, t):
    # Kernel axes are fixed to the panel (+x toward device-right,
    # +y toward device-bottom). Derived 2026-09-05 from the physical
    # rotation (NOT guessed): right-up = device CCW, so device-right
    # points viewer-up and device-bottom points viewer-right.
    # t1/t3 were swapped in the first version — symptom: cursor lands
    # mirrored (far window instead of under finger).
    nx, ny = x / xmax, y / ymax
    if t == 1:  # left-up (device CW): +x -> viewer-down, +y -> viewer-left
        return W - ny * W, nx * H
    if t == 2:  # bottom-up (180, symmetric)
        return W - nx * W, H - ny * H
    if t == 3:  # right-up (device CCW): +x -> viewer-up, +y -> viewer-right
        return ny * W, H - nx * H
    return nx * W, ny * H


def read_cursor():
    try:
        out = subprocess.run(["hyprctl", "cursorpos"], capture_output=True,
                             text=True, timeout=5).stdout.strip()
        x, y = out.split(",")
        return int(x), int(y)
    except Exception:
        return None


def focus_at(px, py):
    """Focus the topmost mapped client under (px, py) on the active
    workspace. Makes double-tap = go there (cursor + focus together),
    replacing the manual ping-pong of single taps."""
    try:
        clients = json.loads(subprocess.run(
            ["hyprctl", "clients", "-j"], capture_output=True, text=True,
            timeout=5).stdout)
        ws = json.loads(subprocess.run(
            ["hyprctl", "activeworkspace", "-j"], capture_output=True,
            text=True, timeout=5).stdout).get("id")
    except Exception:
        return False
    best, best_recency = None, None
    for c in clients:
        try:
            if not c.get("mapped") or c.get("hidden"):
                continue
            if c.get("workspace", {}).get("id") != ws:
                continue
            (ax, ay), (aw, ah) = c["at"], c["size"]
            if not (ax <= px < ax + aw and ay <= py < ay + ah):
                continue
            recency = c.get("focusHistoryID", 1 << 30)
            if best is None or recency < best_recency:
                best, best_recency = c, recency
        except (KeyError, TypeError):
            continue
    if best is None:
        return None  # empty desktop / layer surface — nothing to focus
    try:
        # Legacy `hyprctl dispatch focuswindow address:` does not survive
        # the Lua translation layer; the object form does (probed 2026).
        r = subprocess.run(
            ["hyprctl", "eval",
             f"hl.dispatch(hl.dsp.focus({{ window = "
             f"\"address:{best['address']}\" }}))"],
            capture_output=True, text=True, timeout=5)
        out = (r.stdout + r.stderr)[:60]
        return r.returncode == 0 and "error" not in out \
            and "warning" not in out
    except Exception:
        return False


def warp(sx, sy):
    """Absolute warp via the native cursor dispatcher (found by probing
    hl.dsp: cursor.move takes { x, y }). No converge loop, no uinput,
    rotation handled by the target mapping in to_screen(). Logs the
    ACTUAL landing so mapping vs execution errors stay separable."""
    if not resolve_sig():
        log("warp: no signature")
        return False
    try:
        r = subprocess.run(
            ["hyprctl", "eval",
             f"hl.dispatch(hl.dsp.cursor.move({{ x = {int(sx)}, "
             f"y = {int(sy)} }}))"],
            capture_output=True, text=True, timeout=5)
        ok = r.returncode == 0 and "error" not in (r.stdout + r.stderr)[:60]
        if not ok:
            log(f"warp eval failed: {(r.stdout + r.stderr)[:120]}")
            return False
        time.sleep(0.1)
        pos = read_cursor()
        if pos is None:
            return True  # dispatched; landing unverified
        dx, dy = int(sx - pos[0]), int(sy - pos[1])
        landed = abs(dx) < 12 and abs(dy) < 12
        log(f"landed at {pos[0]},{pos[1]} err=({dx},{dy}) "
            f"{'EXACT' if landed else 'OFF'}")
        focused = focus_at(pos[0], pos[1])
        if focused is not None:
            log(f"focus {'ok' if focused else 'FAILED'}")
        return landed
    except Exception as e:
        log(f"warp failed: {e}")
        return False


def _osk_open():
    """True while our board is up (typing context — never warp)."""
    try:
        r = subprocess.run(["pgrep", "-f", "[c]ustom-kbd\\.py"],
                           capture_output=True, timeout=5)
        return r.returncode == 0
    except Exception:
        return False


def watch(fd, xmax, ymax):
    x = y = None
    last_t, last_x, last_y = 0.0, 0, 0
    in_contact, contact_pos = False, []
    geo_at = 0.0
    W, H, t = 1536, 864, 0
    while True:
        r, _, _ = select.select([fd], [], [], 1.0)
        if not r:
            continue
        try:
            data = os.read(fd, EV_SIZE * 64)
        except BlockingIOError:
            continue
        for off in range(0, len(data) - EV_SIZE + 1, EV_SIZE):
            try:
                _, _, typ, code, val = struct.unpack(
                    EV_FMT, data[off:off + EV_SIZE])
            except struct.error:
                break
            if typ == EV_ABS and code == ABS_X:
                x = val
                if in_contact:
                    contact_pos.append((val, y))
            elif typ == EV_ABS and code == ABS_Y:
                y = val
                if in_contact and x is not None:
                    contact_pos.append((x, val))
            elif typ == EV_KEY and code == BTN_TOUCH:
                if val == 1 and not in_contact:
                    in_contact, contact_pos = True, []
                elif val == 0 and in_contact:
                    in_contact = False
                    # Tap point: freshest in-contact position wins (DOWN
                    # itself carries no coordinates); a perfectly still
                    # finger emits no ABS during contact, so fall back to
                    # last-known coords (never drop taps).
                    if contact_pos:
                        tx, ty = contact_pos[-1]
                        tx = tx if tx is not None else x
                        ty = ty if ty is not None else y
                    else:
                        tx, ty = x, y
                    if tx is None or ty is None:
                        continue
                    now = time.monotonic() * 1000
                    dx, dy = tx - last_x, ty - last_y
                    if now - last_t < DOUBLE_MS and \
                            dx * dx + dy * dy < \
                            RADIUS_UNITS * RADIUS_UNITS:
                        if _osk_open():
                            # Board is up: only skip taps landing ON it
                            # (typing double-letters). Taps elsewhere warp
                            # normally — pointer on demand must work with
                            # the board open (tablet has no touchpad).
                            if time.monotonic() - geo_at > 5:
                                W, H, t = screen_geo()
                                geo_at = time.monotonic()
                            _sx, _sy = to_screen(tx, ty, xmax, ymax, W, H, t)
                            if _sy > H - 380:
                                last_t = 0.0
                                continue
                        if time.monotonic() - geo_at > 5:
                            W, H, t = screen_geo()
                            geo_at = time.monotonic()
                        sx, sy = to_screen(tx, ty, xmax, ymax, W, H, t)
                        ok = warp(sx, sy)
                        log(f"warp x={tx} y={ty} -> {int(sx)},{int(sy)} "
                            f"t={t} ok={ok}")
                        last_t = 0.0
                    else:
                        last_t, last_x, last_y = now, tx, ty


def main():
    last_err = None
    delay = 5
    while True:
        node = find_finger()
        if not node:
            err = "no touchscreen node found"
        else:
            fd = None
            try:
                fd = os.open(node, os.O_RDONLY | os.O_NONBLOCK)
            except PermissionError:
                msg = (f"cannot read {node}: needs 'input' group membership "
                       "(README → Optional features) — stopping")
                log(msg)
                print("touch-cursor: " + msg, file=sys.stderr)
                notify("Tablet double-tap cursor is off",
                       "Cannot read the touchscreen: add yourself to the "
                       "'input' group (see the Tablet Companion README).")
                sys.exit(EXIT_NO_ACCESS)
            except OSError as e:
                err = f"device error: {e}"
            else:
                try:
                    _, xmax = abs_range(fd, ABS_X)
                    _, ymax = abs_range(fd, ABS_Y)
                    log(f"listening {node} xmax={xmax} ymax={ymax}")
                    last_err, delay = None, 5
                    watch(fd, xmax, ymax)
                    err = "device closed"
                except OSError as e:
                    err = f"device error: {e}"
                except Exception:
                    err = "crash (see touch-cursor-crash.log)"
                    with open(CRASH_LOG, "a") as f:
                        f.write(time.strftime("[%H:%M:%S] "))
                        import traceback
                        traceback.print_exc(file=f)
                finally:
                    try:
                        os.close(fd)
                    except OSError:
                        pass
        # Log only when the error changes; back off while it repeats.
        if err != last_err:
            log(err)
            last_err, delay = err, 5
        else:
            delay = min(delay * 2, 60)
        time.sleep(delay)


main()
