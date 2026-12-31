/* ============================================================================
ObjectsAllied.FX 鈥?Allied Faction Objects (GBuffer + Hardware-Stencil LightPass)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose: Deferred Allied units/objects with SpecMap.b faction recolor & PointLight[8] LightPass.
- Completed: Inherits DeferredCommon.fxh Round 2 fixes (tangent negation, BumpScale=2.0, RT0 2x).
- Planned: Inherits unified G-Buffer/PBR SpecMap conversion updates from DeferredCommon.fxh.
- Caveats: High-quality Default only (pure OpacityOverride); LightPass writes Stencil bit 2 (0x04).
============================================================================ */

#define OBJ_ENABLE_SPECMAP_EMISSIVE
#include "DeferredObjectBuilding.fxh"
