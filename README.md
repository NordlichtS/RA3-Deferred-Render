# RA3-Deferred-Render

[中文说明（占位）](README.zh-CN.md)

This project upgrades opaque geometry rendering in Command & Conquer: Red Alert 3 (version 1.12, Windows PC) from forward shading to deferred shading. It does not modify the closed-source game executable. Instead, it relies entirely on SCRAPE pipeline scripts and Direct3D 9 HLSL shaders to run a four-target G-Buffer, fullscreen deferred lighting, and local light accumulation while preserving vanilla water, decal, translucent, particle, post-processing, and HUD rendering order.

## Improvements Over Vanilla Red Alert 3

- Deferred rendering pipeline with no game executable changes. Hardware MSAA is forced off at frame entry, and opaque geometry writes into a four-target 32-bit-per-channel G-Buffer. A fullscreen pass linearizes hardware depth each frame into the engine depth texture, replacing the expensive vanilla geometry redraw pass.
- Modular shader structure. The project includes 45 active FX shaders and 7 shared header files organized by material family, all targeting high-quality Shader Model 3.0. A standalone four-quadrant debug view shader is included for inspecting base color, world normal, material channels, and linear depth.
- Physically inspired sun and sky lighting. The main deferred lighting pass uses hardware early depth rejection, explicit sun specular highlights with grazing fade, procedural sky and dynamic cloud reflections (with optional custom cubemap support), filtered shadows with separate ground and object bias, and centralized shroud fog sampling.
- Community PBR material support. A dedicated PBR object shader is added for custom assets using standard base color, roughness, metalness, faction recolor mask, linear emissive mask, and ordered dither transparency.
- Local lighting and terrain fixes. Objects, buildings, infantry, and terrain accumulate local point lights cleanly using hardware stencil bit 2 to prevent double lighting. The vanilla terrain tangent basis flip and slope self-shadowing issues are fixed, and terrain water reflections now run as a two-pass depth-prefilled reflection.
- Rebuilt special material shells. Frozen, Chrono Rift, Iron Curtain, Tesla, holographic, and formation preview effects are updated to fit cleanly into the new lighting pipeline.
- Procedural sky, water, and underwater rendering. A procedural sky dome with a dynamic cloud layer feeds both the main view and water reflections. Ocean water uses zero-refraction additive blending with reprojected reflections, separate water and sun Fresnel terms, dual-layer sun highlights, and soft shadows. Underwater fog and caustics run in two passes with water-plane early depth rejection.
- Updated post-processing. The old six-texture bloom is replaced with a two-layer half-float temporal Kawase bloom with a soft-knee threshold and bright highlight boost. Screen distortion adds a small deadzone clamp to remove the subtle full-screen bilinear shift found in vanilla. Final compositing unifies bloom addition, rational tone mapping, and 3D lookup table color grading.
- Automated build and validation workflow. The build script (`compile_and_pack_big.py`) compiles all shaders with `fxc.exe` (with optional global `#define` macros), validates runtime loading with `d3dx9_35.dll` using the exact skip-constants list from Red Alert 3 version 1.12, runs optional static SCRAPE syntax and line-length checks when Node.js is installed, and packs a BIG4 archive for testing.

## Getting Started

If you just want to try the mod, pre-compiled packages are already available on the Releases page. Download the latest package from Releases and place it in your Red Alert 3 Mods folder.

If you want to build from source yourself, **you can directly double-click `compile_and_pack_big.py` at the root of this repository** to open an interactive console window (no `.bat` wrapper needed). All confirmation prompts use `1` to execute and `0` to skip (or press `Enter` for the default):

1. **Pre-flight scan & compile (`1` / `0`)**: Auto-discovers all `.fx` / `.FX` files in `HLSL/` (no hardcoded shader list) and `ingame.scrapeo`. You can choose `0` to skip compilation and directly pack existing `.fxo` files in `COMPILED/`. If compiling (`1`):
   - Optionally cleans existing `.fxo`/`.scrapeo` files in `COMPILED/` first (`1` / `0`).
   - Prompts for optional space-separated extra preprocessor macros to `#define` across all shaders (e.g. `ENV_CUSTOM`; press `Enter` for none, without `/D` or `-D` prefixes; `_WW3D_` is permanently defined in `HLSL/COMMON.FXH`).
   - Compiles discovered shaders into `COMPILED/` via `tools/fxc.exe` (skipping any `.fx` file that fails to compile and reporting it in the summary) and runs `tools/validate_fxo_d3dx.py` (`d3dx9_35.dll` runtime check).
2. **BIG4 packing (`1` / `0`)**: Lists every `.fxo` and `.scrapeo` file in `COMPILED/` and asks whether to pack them into `COMPILED/mrttestmod_1.0.big`.
3. **Local installation (`1` / `0`)**: Asks whether to copy the generated `.big` file to `Documents\Red Alert 3\Mods\mrttestmod` (does not create or modify any `.skudef` file).

For automated or non-interactive CLI usage, run `python compile_and_pack_big.py` with flags such as `--compile-only`, `--skip-compile`, `--clean`, `-D <MACRO>`, `-y`, and `--no-pause`.

Build requirements include Windows, Python 3.10 or newer, and `d3dx9_35.dll` from the DirectX End-User Runtime for runtime effect validation. **Node.js is not required** unless you modify `.scrapeo` files and want to run `tools/check_scrape.js` (if `node` is not installed, `compile_and_pack_big.py` automatically skips the SCRAPE check and proceeds). The default mod name and version can be adjusted at the top of `compile_and_pack_big.py` (keep mod names to 15 ASCII characters or fewer due to an engine limit).

## Repository Contents

- ingame.scrapeo controls the per-frame deferred rendering pipeline.
- HLSL holds the 45 active FX shaders and 7 shared header files.
- compile_and_pack_big.py handles batch compilation, validation, BIG4 packing, and optional local installation.
- tools contains fxc.exe, check_scrape.js for SCRAPE validation, and validate_fxo_d3dx.py for D3DX9 runtime load checks.

## Known Issues

- Hardware MSAA must remain disabled. Turning on anti-aliasing conflicts with the deferred G-Buffer pipeline.
- Only high-quality Shader Model 3.0 techniques are currently implemented. Medium and low LOD techniques are omitted for now.
- Particles and lasers still use the vanilla forward shaders and have not yet been migrated to match the new linear HDR brightness scale.
- Severe vertex displacement distortion can occur on ocean waves when the camera moves very close to the water surface.
- Lighting, roughness, shadow bias, bloom, and tone mapping parameters are still undergoing live visual tuning in game.
- Shadow map rendering currently tests the L16 format, which may require falling back to R16F or R32F on drivers or hardware that do not support L16 as a render target.
- The ambient occlusion channel in the community PBR object shader is reserved and currently unused.
- Only vanilla Red Alert 3 version 1.12 is targeted. Shaders exclusive to the Uprising expansion are not included.

## License and Attribution

Please read the LICENSE file before using this repository. Individual human developers are permitted to download the repository, compile and run it personally, and fork or submit Pull Requests on GitHub. Commercial use, redistribution outside GitHub forks, automated crawling or scraping, AI model training, and using automated coding agents to copy or rewrite this code are strictly prohibited without prior written permission.

This project references publicly available Red Alert 3 and Command & Conquer 4 shader and SCRAPE materials owned by Electronic Arts Inc., strictly for non-commercial research and community modding. The bundled fxc.exe compiler is a Microsoft DirectX SDK tool subject to Microsoft's applicable terms.
