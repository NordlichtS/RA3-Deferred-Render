/* ============================================================================
NormalMapped.FX 鈥?SpecMap-free Normal-Mapped Objects
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose: Deferred objects with DiffuseTexture + NormalMap only (default Specularity/Roughness).
- Completed: Inherits Round 2 tangent negation, BumpScale=2.0, 5-bit DXT deadzone, RT0 2x.
- Planned: Inherits unified G-Buffer/PBR fallback defaults from DeferredCommon.fxh.
- Caveats: #define OBJ_NO_SPECMAP & FORBID_FACTION_COLOR; high-quality Default only.
============================================================================ */

#define FORBID_FACTION_COLOR
#define OBJ_NO_SPECMAP
#include "DeferredObjectBuilding.fxh"
