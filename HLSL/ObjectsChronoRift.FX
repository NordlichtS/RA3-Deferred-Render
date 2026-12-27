/* ============================================================================
ObjectsChronoRift.FX — StaticSort2 Chrono Rift Shell (0/1/2-Bone)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose: Pure-forward additive Chrono Rift shell (POINT sparks + SOLID facet Fresnel).
- Completed: Migrated to ForwardSpecialShell.fxh (0 textures, 0 vertex normals, 0 Shroud).
- Planned: Calibrate additive spark HDR brightness against PostFX_Bloom in-game.
- Caveats: Stays in Forward StaticSort2; provides _CreateDepthMap; P1 resets FillMode = SOLID.
============================================================================ */

#define SHELL_MODE_CHRONO_RIFT          // Required: selects POINT + SOLID Chrono Rift passes + _CreateDepthMap
#define SHELL_RENDER_BIN "StaticSort2"  // Required: forward Chrono Rift queue in _SasGlobal
#define SHELL_SUPPORT_2BONE             // Optional: enables 2-bone soft skinning VS array slot
#include "ForwardSpecialShell.fxh"
