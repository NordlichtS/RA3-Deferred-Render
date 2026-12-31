/* ============================================================================
BuildingsAllied.FX 鈥?Allied Buildings (Damage Cutout + Hardware-Stencil LightPass)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose: Deferred Allied structures with faction recolor, DamagedTexture, and LightPass.
- Completed: Inherits Round 2 tangent negation, BumpScale=2.0, RT0 2x, Default OpacityOverride.
- Planned: Inherits unified G-Buffer/PBR updates from DeferredCommon.fxh.
- Caveats: #define SUPPORT_DAMAGE_TEXTURE; high-quality Default only.
============================================================================ */

#define SUPPORT_DAMAGE_TEXTURE
#define OBJ_ENABLE_SPECMAP_EMISSIVE
#include "DeferredObjectBuilding.fxh"
