"""Runtime D3DX9 effect loader validator for RA3-Deferred-Render.

Loads every *.fxo in the given directory via 64-bit d3dx9_35.dll using the exact
pSkipConstants list passed by RA3 1.12 (sub_9A73E0 -> sub_9BD350 -> D3DXCreateEffectEx).
On failure, retries each single skip-list name individually to identify the culprit(s).
"""

from __future__ import annotations

import ctypes as C
import ctypes.wintypes as W
import glob
import os
import sys

SKIP_NAMES: list[str] = [
    "AmbientLightColor",
    "DirectionalLight",
    "PointLight",
    "Cloud",
    "NoCloudMultiplier",
    "RecolorColor",
    "ShadowMapWorldToShadow",
    "OpacityOverride",
    "TintColor",
    "EyePosition",
    "ViewProjection",
    "WorldBones",
]
SKIP: bytes = (";".join(SKIP_NAMES) + ";").encode("ascii")


def _vt(obj: C.c_void_p, idx: int, res, *args):
    tbl = C.cast(C.cast(obj, C.POINTER(C.c_void_p))[0], C.POINTER(C.c_void_p))
    return C.WINFUNCTYPE(res, C.c_void_p, *args)(tbl[idx])


class _PresentParams(C.Structure):
    _fields_ = [
        ("w", W.UINT),
        ("h", W.UINT),
        ("fmt", C.c_int),
        ("cnt", W.UINT),
        ("ms", C.c_int),
        ("msq", W.DWORD),
        ("swap", C.c_int),
        ("hwnd", W.HWND),
        ("windowed", W.BOOL),
        ("ads", W.BOOL),
        ("adsf", C.c_int),
        ("flags", W.DWORD),
        ("rr", W.UINT),
        ("pi", W.UINT),
    ]


def _create_device():
    d3d9 = C.WinDLL("d3d9")
    dx = C.WinDLL("d3dx9_35")
    d3d9.Direct3DCreate9.restype = C.c_void_p
    dx.D3DXCreateEffectEx.argtypes = [
        C.c_void_p,
        C.c_void_p,
        W.UINT,
        C.c_void_p,
        C.c_void_p,
        C.c_char_p,
        W.DWORD,
        C.c_void_p,
        C.POINTER(C.c_void_p),
        C.POINTER(C.c_void_p),
    ]

    p = C.c_void_p(d3d9.Direct3DCreate9(32))
    if not p.value:
        raise RuntimeError("Direct3DCreate9(32) returned NULL")

    hwnd = C.windll.user32.GetDesktopWindow()
    pp = _PresentParams()
    pp.w = 64
    pp.h = 64
    pp.windowed = 1
    pp.swap = 1
    pp.hwnd = hwnd
    pp.pi = 0x80000000

    dev = C.c_void_p()
    hr = _vt(p, 16, C.c_long, W.UINT, C.c_int, W.HWND, W.DWORD, C.POINTER(_PresentParams), C.POINTER(C.c_void_p))(
        p, 0, 1, hwnd, 0x40 | 0x2, C.byref(pp), C.byref(dev)
    )
    if hr < 0 or not dev.value:
        _vt(p, 2, C.c_ulong)(p)
        raise RuntimeError(f"CreateDevice failed hr=0x{hr & 0xFFFFFFFF:08X}")

    pool = C.c_void_p()
    phr = dx.D3DXCreateEffectPool(C.byref(pool))
    if phr < 0 or not pool.value:
        _vt(dev, 2, C.c_ulong)(dev)
        _vt(p, 2, C.c_ulong)(p)
        raise RuntimeError(f"D3DXCreateEffectPool failed hr=0x{phr & 0xFFFFFFFF:08X}")

    return p, dev, pool, dx


def _try_load(dx, dev: C.c_void_p, data: bytes, skip: bytes, pool: C.c_void_p | None) -> tuple[int, str]:
    buf = C.create_string_buffer(data, len(data))
    eff = C.c_void_p()
    err = C.c_void_p()
    hr = dx.D3DXCreateEffectEx(dev, buf, len(data), None, None, skip, 0, pool, C.byref(eff), C.byref(err)) & 0xFFFFFFFF
    msg = ""
    if err.value:
        ptr = _vt(err, 3, C.c_void_p)(err)
        if ptr:
            msg = C.string_at(ptr).decode(errors="ignore").strip()
        _vt(err, 2, C.c_ulong)(err)
    if eff.value:
        _vt(eff, 2, C.c_ulong)(eff)
    return hr, msg


def main() -> int:
    if len(sys.argv) != 2:
        print(f"Usage: {sys.argv[0]} <fxo_dir>", file=sys.stderr)
        return 2

    target_dir = sys.argv[1]
    fxo_files = sorted(glob.glob(os.path.join(target_dir, "*.fxo")))
    if not fxo_files:
        print(f"[WARN] No .fxo files found in {target_dir}")
        return 0

    try:
        p, dev, pool, dx = _create_device()
    except Exception as exc:
        print(f"[WARNING] Skipping D3DX9 runtime validation ({exc})")
        return 0

    ok_count = 0
    fail_count = 0
    try:
        for path in fxo_files:
            name = os.path.basename(path)
            with open(path, "rb") as fp:
                data = fp.read()

            hr, msg = _try_load(dx, dev, data, SKIP, pool)
            if hr == 0:
                print(f"[OK]   {name}")
                ok_count += 1
            else:
                culprits = []
                for skip_name in SKIP_NAMES:
                    single_skip = (skip_name + ";").encode("ascii")
                    chr_hr, _ = _try_load(dx, dev, data, single_skip, None)
                    if chr_hr != 0:
                        culprits.append(skip_name)
                culprit_str = ",".join(culprits) if culprits else "(none individually; check empty skip/pool)"
                extra = f" msg={msg}" if msg else ""
                print(f"[FAIL] {name} hr=0x{hr:08X} culprit(s)={culprit_str}{extra}")
                fail_count += 1
    finally:
        _vt(pool, 2, C.c_ulong)(pool)
        _vt(dev, 2, C.c_ulong)(dev)
        _vt(p, 2, C.c_ulong)(p)

    print(f"D3DX9 runtime validation summary: {ok_count} OK, {fail_count} failed (total {len(fxo_files)}).")
    return 1 if fail_count > 0 else 0


if __name__ == "__main__":
    raise SystemExit(main())
