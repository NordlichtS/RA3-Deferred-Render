/* ============================================================================
BuildingsGeneric.FX 鈥?Neutral Buildings (Damage Cutout + Hardware-Stencil LightPass)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose: Deferred neutral structures with DamagedTexture cutout/charring + LightPass.
- Completed: Inherits Round 2 tangent negation, BumpScale=2.0, RT0 2x, Default OpacityOverride.
- Planned: Inherits unified G-Buffer/PBR updates from DeferredCommon.fxh.
- Caveats: #define SUPPORT_DAMAGE_TEXTURE & FORBID_FACTION_COLOR; high-quality Default only.
============================================================================ */

#define FORBID_FACTION_COLOR
#define SUPPORT_DAMAGE_TEXTURE
#include "DeferredObjectBuilding.fxh"
