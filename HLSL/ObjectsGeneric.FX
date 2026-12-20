/* ============================================================================
ObjectsGeneric.FX 鈥?Neutral Objects (Props skip LightPass; Units/Solid capture & mark bit 2)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose: Deferred neutral objects (GBuffer + LightPass for Units/Solid; skipped in Props).
- Completed: Configured via DeferredCommon.fxh (no faction recolor, 0/1-bone, RT0 2x, Skip {}).
- Planned: Inherits unified G-Buffer/PBR SpecMap conversion updates from DeferredCommon.fxh.
- Caveats: Neutral Props use Skip {} in DeferredPropEmissivePass; no _M/_L techniques.
============================================================================ */

#define FORBID_FACTION_COLOR
#include "DeferredObjectBuilding.fxh"
