"""Double-click FX compiler, SCRAPEO validator, & BIG4 packager for RA3-Deferred-Render.

- Purpose:
  Placed at repo root so HLSL/ and COMPILED/ are direct relative subfolders.
  Can be double-clicked directly in Explorer to run interactively:
    1. Pre-flight scan of HLSL/*.FX and root *.scrapeo; lists files to compile.
    2. Prompts whether to recompile (can skip compile and pack existing FXOs).
    3. If compiling, optionally cleans existing .fxo/.scrapeo in COMPILED/ first.
    4. Validates compiled .fxo files via tools/validate_fxo_d3dx.py (d3dx9_35.dll + engine skip list).
    5. Lists all .fxo/.scrapeo in COMPILED/ and prompts whether to pack into BIG4.
    6. Prompts whether to copy/install the generated .big into RA3 Mods folder.
- Caveats:
  * Mod name length must remain <= 15 ASCII chars (RA3 1.12 strcpy_s hard limit).
  * Never touch .skudef during deployment; keep BIG4 total-size header little-endian.
"""

from __future__ import annotations

import argparse
import ctypes
from pathlib import Path
import shutil
import struct
import subprocess
import sys
import tempfile

# ============================================================================
# Target Mod & File Lists (edit as new shader families are added)
# ============================================================================
MOD_NAME: str = "mrttestmod"
MOD_VERSION: str = "1.0"

TARGET_FX_LIST: list[str] = [
    "Terrain.FX",
    "Skybox.FX",
    "DeferredSunAmbient.FX",
    "DeferredDebug.FX",
    "DeferredUnderwater.FX",
    "Ocean.FX",
    "OceanNoVertexTexture.FX",
    "ObjectsGeneric.FX",
    "ObjectsAllied.FX",
    "ObjectsSoviet.FX",
    "ObjectsJapan.FX",
    "ObjectsPBR.FX",
    "ObjectsAlliedTread.FX",
    "ObjectsGenericLightmap.FX",
    "ObjectsRoads.FX",
    "NormalMapped.FX",
    "BuildingsGeneric.FX",
    "BuildingsAllied.FX",
    "BuildingsSoviet.FX",
    "BuildingsJapan.FX",
    "BuildingsGenericDamageFill.FX",
    "BuildingsJapanBuildup.FX",
    "ObjectsFrozen.FX",
    "ObjectsFactionFrozen.FX",
    "BuildingsGenericFrozen.FX",
    "BuildingsFactionFrozen.FX",
    "ObjectsIronCurtain.FX",
    "ObjectsTesla.FX",
    "ObjectsTerrain.FX",
    "Infantry.FX",
    "InfantryFrozen.FX",
    "Tree.FX",
    "TreeSway.FX",
    "BasicW3D.FX",
    "BasicW3DSupportHDR.FX",
    "DefaultW3D.FX",
    "DefaultW3DNoFogNoCloud.FX",
    "BasicW3DHolographic.FX",
    "ObjectsFormationPreview.FX",
    "InfantryFormationPreview.FX",
    "ObjectsChronoRift.FX",
    "InfantryChronoRift.FX",
    "PostFX_Bloom.FX",
    "PostFX_Distortion.FX",
    "PostFX_LookupTable.FX",
]

TARGET_SCRAPEO_LIST: list[str] = [
    "ingame.scrapeo",
]

BIG4_MAGIC = b"BIG4"
BIG4_HEADER_SIZE = 16
BIG4_TABLE_FOOTER = b"L219\x00\x00\x00\x00"
BIG_INTERNAL_PREFIX = "shaders\\compiled\\"
PACK_EXTENSIONS = {".fxo", ".scrapeo"}
MAX_RA3_MOD_NAME_LEN = 15


def get_default_install_dir(mod_name: str) -> Path:
    """Resolves Windows 'My Documents\\Red Alert 3\\Mods\\<mod_name>'."""
    try:
        buf = ctypes.create_unicode_buffer(260)
        # CSIDL_PERSONAL (0x0005) = My Documents
        if ctypes.windll.shell32.SHGetFolderPathW(None, 5, None, 0, buf) == 0 and buf.value:
            return Path(buf.value) / "Red Alert 3" / "Mods" / mod_name
    except Exception:
        pass
    return Path.home() / "Documents" / "Red Alert 3" / "Mods" / mod_name


def validate_mod_name(mod_name: str) -> None:
    """Enforces RA3_1.12.game strcpy_s(g_ModName, 16, ...) <= 15 ASCII char hard limit."""
    if not mod_name or len(mod_name.encode("ascii")) > MAX_RA3_MOD_NAME_LEN:
        raise ValueError(
            f"Mod name '{mod_name}' exceeds RA3 1.12 hard limit of {MAX_RA3_MOD_NAME_LEN} ASCII chars."
        )


def ask_yes_no(prompt: str, *, default: bool = True, auto_yes: bool = False) -> bool:
    """Prompts user with [Y/n] or [y/N]; returns default on empty input or auto_yes mode."""
    if auto_yes:
        return default
    suffix = "[Y/n]" if default else "[y/N]"
    while True:
        try:
            ans = input(f"{prompt} {suffix}: ").strip().lower()
        except EOFError:
            return False
        if ans == "":
            return default
        if ans in ("y", "yes"):
            return True
        if ans in ("n", "no"):
            return False
        print("  Please enter 'y' or 'n'.")


def scan_targets(hlsl_dir: Path, repo_root: Path) -> tuple[list[Path], list[str], list[Path], list[str]]:
    """Scans HLSL/ for TARGET_FX_LIST and repo_root for TARGET_SCRAPEO_LIST (case-insensitive)."""
    if not hlsl_dir.is_dir():
        raise FileNotFoundError(f"HLSL directory not found: {hlsl_dir}")

    fx_map = {
        entry.name.lower(): entry
        for entry in hlsl_dir.iterdir()
        if entry.is_file() and entry.suffix.lower() == ".fx"
    }
    found_fx: list[Path] = []
    missing_fx: list[str] = []
    for name in TARGET_FX_LIST:
        src = fx_map.get(name.strip().lower())
        if src is None:
            missing_fx.append(name)
        else:
            found_fx.append(src)

    scrapeo_map = {
        entry.name.lower(): entry
        for entry in repo_root.iterdir()
        if entry.is_file() and entry.suffix.lower() == ".scrapeo"
    }
    found_scrapeo: list[Path] = []
    missing_scrapeo: list[str] = []
    for name in TARGET_SCRAPEO_LIST:
        src = scrapeo_map.get(name.strip().lower())
        if src is None:
            missing_scrapeo.append(name)
        else:
            found_scrapeo.append(src)

    return found_fx, missing_fx, found_scrapeo, missing_scrapeo


def list_staged_files(compiled_dir: Path) -> list[Path]:
    """Lists existing .fxo and .scrapeo files in COMPILED/, sorted by lowercase name."""
    if not compiled_dir.is_dir():
        return []
    return sorted(
        (p for p in compiled_dir.iterdir() if p.is_file() and p.suffix.lower() in PACK_EXTENSIONS),
        key=lambda p: p.name.lower(),
    )


def clean_staged_files(files: list[Path]) -> int:
    """Removes existing .fxo/.scrapeo files from COMPILED/ without touching .big archives."""
    removed = 0
    for path in files:
        path.unlink()
        removed += 1
    return removed


def validate_and_stage_scrapeo(
    found_scrapeo: list[Path],
    repo_root: Path,
    stage_dir: Path,
    check_script: Path,
) -> int:
    """Runs check_scrape.js on each .scrapeo and copies valid files to stage_dir."""
    fail_count = 0
    for src in found_scrapeo:
        if check_script.is_file():
            try:
                proc = subprocess.run(
                    ["node", str(check_script), str(src)],
                    cwd=str(repo_root),
                    capture_output=True,
                    text=True,
                )
            except FileNotFoundError:
                print(f"[FAIL] 'node' executable not found while validating {src.name}.")
                fail_count += 1
                continue

            out = (proc.stdout + "\n" + proc.stderr).strip()
            if proc.returncode != 0 or "0 warning(s)" not in out:
                print(f"[FAIL] {src.name} failed check_scrape.js:")
                if out:
                    print(out)
                fail_count += 1
                continue
            print(f"[OK]   {src.name} -> {out}")

        dst = stage_dir / src.name.lower()
        shutil.copy2(src, dst)
        print(f"[COPY] {src.name} -> {stage_dir.name}/{dst.name}")
    return fail_count


def compile_fx_list(found_fx: list[Path], hlsl_dir: Path, stage_dir: Path, fxc_path: Path) -> tuple[int, int]:
    """Compiles found_fx using fxc.exe (/O2 /T fx_2_0 /D _WW3D_ /I HLSL) into stage_dir."""
    if not fxc_path.is_file():
        raise FileNotFoundError(f"fxc.exe not found: {fxc_path}")

    ok_count = 0
    fail_count = 0
    for src in found_fx:
        out_fxo = stage_dir / f"{src.stem.lower()}.fxo"
        cmd = [
            str(fxc_path),
            "/nologo",
            "/O2",
            "/T",
            "fx_2_0",
            "/D",
            "_WW3D_",
            "/I",
            str(hlsl_dir),
            "/Fo",
            str(out_fxo),
            str(src),
        ]
        proc = subprocess.run(cmd, cwd=str(hlsl_dir.parent), capture_output=True, text=True)
        if proc.returncode == 0:
            print(f"[OK]   HLSL/{src.name} -> {stage_dir.name}/{out_fxo.name}")
            ok_count += 1
        else:
            print(f"[FAIL] HLSL/{src.name} (exit {proc.returncode})")
            if proc.stdout.strip():
                print(proc.stdout.strip())
            if proc.stderr.strip():
                print(proc.stderr.strip())
            fail_count += 1
    return ok_count, fail_count


def run_runtime_validator(target_dir: Path, repo_root: Path) -> int:
    """Runs tools/validate_fxo_d3dx.py against target_dir and returns its exit code."""
    validator = repo_root / "tools" / "validate_fxo_d3dx.py"
    print(f"\n--- D3DX9 Runtime Load Check ({target_dir.name}) ---")
    proc = subprocess.run([sys.executable, str(validator), str(target_dir)], cwd=str(repo_root))
    return proc.returncode


def collect_pack_files(compiled_dir: Path) -> list[tuple[str, Path]]:
    """Collects all .fxo and .scrapeo files in COMPILED/, sorted by internal lowercase path."""
    items: list[tuple[str, Path]] = []
    for entry in compiled_dir.iterdir():
        if entry.is_file() and entry.suffix.lower() in PACK_EXTENSIONS:
            items.append((f"{BIG_INTERNAL_PREFIX}{entry.name.lower()}", entry))
    items.sort(key=lambda pair: pair[0])
    return items


def build_big4(items: list[tuple[str, Path]], big_path: Path) -> int:
    """Writes a standard EA BIG4 archive and returns total byte size."""
    table_size = sum(8 + len(internal.encode("ascii")) + 1 for internal, _ in items)
    first_offset = BIG4_HEADER_SIZE + table_size + len(BIG4_TABLE_FOOTER)

    offsets: list[tuple[int, int, str, Path]] = []
    cursor = first_offset
    for internal, src in items:
        size = src.stat().st_size
        offsets.append((cursor, size, internal, src))
        cursor += size
    total_size = cursor

    with big_path.open("wb") as fp:
        fp.write(BIG4_MAGIC)
        fp.write(struct.pack("<I", total_size))
        fp.write(struct.pack(">II", len(offsets), first_offset))

        for offset, size, internal, _ in offsets:
            fp.write(struct.pack(">II", offset, size))
            fp.write(internal.encode("ascii") + b"\x00")

        fp.write(BIG4_TABLE_FOOTER)

        for _, _, _, src in offsets:
            fp.write(src.read_bytes())

    return total_size


def verify_big4(big_path: Path, expected_count: int) -> None:
    """Verifies BIG4 header and entry bounds after writing."""
    data = big_path.read_bytes()
    if len(data) < BIG4_HEADER_SIZE:
        raise RuntimeError("BIG4 file smaller than 16-byte header")

    magic = data[0:4]
    le_total_size = struct.unpack("<I", data[4:8])[0]
    be_count, be_first_offset = struct.unpack(">II", data[8:16])

    if magic != BIG4_MAGIC or le_total_size != len(data) or be_count != expected_count:
        raise RuntimeError(
            f"BIG4 header mismatch: magic={magic!r}, le_size={le_total_size}/{len(data)}, count={be_count}/{expected_count}"
        )

    pos = BIG4_HEADER_SIZE
    prev_end = be_first_offset
    for idx in range(be_count):
        off, sz = struct.unpack(">II", data[pos : pos + 8])
        pos += 8
        nul = data.index(b"\x00", pos)
        pos = nul + 1
        if off != prev_end or off + sz > len(data):
            raise RuntimeError(f"Entry {idx} layout mismatch")
        prev_end = off + sz

    if data[pos:be_first_offset] != BIG4_TABLE_FOOTER or prev_end != len(data):
        raise RuntimeError("BIG4 table footer or payload end mismatch")


def print_compact_names(paths: list[Path], cols: int = 3) -> None:
    """Prints filenames in aligned columns so long lists stay readable in console."""
    names = [p.name for p in paths]
    if not names:
        return
    width = max(len(n) for n in names) + 2
    for idx in range(0, len(names), cols):
        row = "".join(n.ljust(width) for n in names[idx : idx + cols]).rstrip()
        print(f"    {row}")


def main() -> int:
    parser = argparse.ArgumentParser(description="Compile HLSL shaders, validate SCRAPEO, and pack RA3 BIG4 mod")
    parser.add_argument("-y", "--yes", action="store_true", help="Non-interactive mode (accept default prompt answers)")
    parser.add_argument("--no-pause", action="store_true", help="Do not pause for Enter before exiting")
    parser.add_argument("--compile-only", action="store_true", help="Validate SCRAPEO and compile FX to temp dir only")
    parser.add_argument("--skip-compile", action="store_true", help="Skip compilation and use existing COMPILED/ files")
    parser.add_argument("--clean", action="store_true", help="Clean existing .fxo/.scrapeo in COMPILED/ before compiling")
    args = parser.parse_args()

    exit_code = 0
    try:
        validate_mod_name(MOD_NAME)
        repo_root = Path(__file__).resolve().parent
        hlsl_dir = repo_root / "HLSL"
        compiled_dir = repo_root / "COMPILED"
        compiled_dir.mkdir(parents=True, exist_ok=True)
        fxc_path = repo_root / "tools" / "fxc.exe"
        check_script = repo_root / "tools" / "check_scrape.js"

        print(f"Workspace : {repo_root}")
        print(f"Source    : HLSL/ | Staging & Output: COMPILED/")
        print(f"Target Mod: {MOD_NAME} v{MOD_VERSION}")

        # --- Step 0: Pre-flight scan ---
        print(f"\n=== [0/3] Pre-flight File Scan ===")
        found_fx, missing_fx, found_scrapeo, missing_scrapeo = scan_targets(hlsl_dir, repo_root)
        print(f"FX shaders in HLSL/ ({len(found_fx)}/{len(TARGET_FX_LIST)}):")
        for src in found_fx:
            print(f"  [FOUND FX]      HLSL/{src.name}")
        for name in missing_fx:
            print(f"  [MISSING FX]    HLSL/{name}")

        print(f"SCRAPEO scripts in root ({len(found_scrapeo)}/{len(TARGET_SCRAPEO_LIST)}):")
        for src in found_scrapeo:
            print(f"  [FOUND SCRAPEO] {src.name}")
        for name in missing_scrapeo:
            print(f"  [MISSING SCRAP] {name}")

        existing_staged = list_staged_files(compiled_dir)
        big_filename = f"{MOD_NAME}_{MOD_VERSION}.big"
        big_path = compiled_dir / big_filename
        print(
            f"\nCOMPILED/ status: {len(existing_staged)} staged file(s) (.fxo/.scrapeo)"
            + (f", {big_filename} ({big_path.stat().st_size:,} bytes)" if big_path.is_file() else ", no .big yet")
        )

        # --- Step 1: Compile (with optional pre-clean) ---
        print("\n=== [1/3] Compile Shaders & Validate SCRAPEO ===")
        if args.skip_compile:
            do_compile = False
        elif args.compile_only:
            do_compile = True
        else:
            print(
                f"Ready to validate {len(found_scrapeo)} SCRAPEO + compile {len(found_fx)} FX shader(s) -> COMPILED/."
            )
            do_compile = ask_yes_no(
                "Recompile shaders and validate SCRAPEO now?",
                default=True,
                auto_yes=args.yes,
            )

        if do_compile:
            if missing_fx or missing_scrapeo:
                print("[ERROR] Cannot compile: missing target source file(s) listed above.")
                return 1

            if args.compile_only:
                with tempfile.TemporaryDirectory() as tmp_dir:
                    stage_dir = Path(tmp_dir)
                    scrape_fails = validate_and_stage_scrapeo(found_scrapeo, repo_root, stage_dir, check_script)
                    ok_count, fail_count = compile_fx_list(found_fx, hlsl_dir, stage_dir, fxc_path)
                    rt_fails = run_runtime_validator(stage_dir, repo_root)
            else:
                if existing_staged:
                    print(f"\nExisting .fxo/.scrapeo files in COMPILED/ ({len(existing_staged)}):")
                    print_compact_names(existing_staged)
                    do_clean = True if args.clean else ask_yes_no(
                        f"Clean these {len(existing_staged)} existing file(s) in COMPILED/ before compiling?",
                        default=False,
                        auto_yes=args.yes,
                    )
                    if do_clean:
                        removed = clean_staged_files(existing_staged)
                        print(f"[CLEAN] Removed {removed} existing file(s) from COMPILED/.")
                    else:
                        print("[KEEP] Keeping existing files in COMPILED/ (matching names will be overwritten).")

                scrape_fails = validate_and_stage_scrapeo(found_scrapeo, repo_root, compiled_dir, check_script)
                ok_count, fail_count = compile_fx_list(found_fx, hlsl_dir, compiled_dir, fxc_path)
                rt_fails = run_runtime_validator(compiled_dir, repo_root)

            print(
                f"Build summary: {ok_count} FX ok, {fail_count} FX failed, "
                f"{scrape_fails} SCRAPEO failed, D3DX9 rt_fails={rt_fails}."
            )
            if fail_count > 0 or scrape_fails > 0 or rt_fails != 0:
                return 1
        else:
            print("[SKIPPED] Compilation skipped; using existing files in COMPILED/.")

        if args.compile_only:
            print("\n[COMPILE-ONLY] Skipping BIG4 packing and installation.")
            return 0

        # --- Step 2: Pack BIG4 ---
        print("\n=== [2/3] Pack BIG4 Archive ===")
        items = collect_pack_files(compiled_dir)
        if not items:
            print(f"[SKIPPED] No .fxo or .scrapeo files found in {compiled_dir} to pack.")
            return exit_code

        print(f"Files in COMPILED/ to pack into COMPILED/{big_filename} ({len(items)}):")
        for internal, src in items:
            print(f"  - {src.name:<34} -> {internal} ({src.stat().st_size:,} bytes)")

        do_pack = ask_yes_no(
            f"\nPack these {len(items)} file(s) into COMPILED/{big_filename}?",
            default=True,
            auto_yes=args.yes,
        )
        if do_pack:
            total_size = build_big4(items, big_path)
            verify_big4(big_path, len(items))
            print(f"[OK] Generated: COMPILED/{big_path.name} ({total_size:,} bytes, {len(items)} entries)")
        else:
            print("[SKIPPED] BIG4 packing skipped by user.")

        # --- Step 3: Copy / Install BIG ---
        print("\n=== [3/3] Copy & Install BIG ===")
        if not big_path.is_file():
            print(f"[SKIPPED] COMPILED/{big_filename} does not exist; nothing to install.")
            return exit_code

        install_dir = get_default_install_dir(MOD_NAME)
        print(f"Archive to install : COMPILED/{big_filename} ({big_path.stat().st_size:,} bytes)")
        print(f"Target install dir : {install_dir}")
        print("Note               : .skudef will NOT be created or modified.")

        do_copy = ask_yes_no(
            f"\nCopy {big_filename} to {install_dir}?",
            default=True,
            auto_yes=args.yes,
        )
        if do_copy:
            install_dir.mkdir(parents=True, exist_ok=True)
            dst_path = install_dir / big_filename
            shutil.copy2(big_path, dst_path)
            print(f"[OK] Installed: {dst_path}")
        else:
            print("[SKIPPED] Copy/install skipped by user.")
    except Exception as exc:
        print(f"[ERROR] {exc}")
        exit_code = 1
    finally:
        if not args.no_pause:
            try:
                input("\nPress Enter to exit...")
            except EOFError:
                pass

    return exit_code


if __name__ == "__main__":
    raise SystemExit(main())
