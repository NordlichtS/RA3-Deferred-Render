/* ============================================================================
InfantryFrozen.FX — Frozen 0/1/2-Bone Infantry (Flat-Normal Ice; Bone Alpha Cutout)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose: Deferred 0/1/2-bone frozen infantry shell with bone-alpha 0.375 cutout.
- Completed: Migrated to DeferredFrozen.fxh (0/1/2 bones, 0-pass LightPass, MatID = 4).
- Planned: Align ice parameters with unified G-Buffer/PBR specification.
- Caveats: Local PointLights handled via TerrainPointLightMRT (Stencil bit 2 == 0).
============================================================================ */

#define FORBID_FACTION_COLOR
#define FROZEN_SINGLE_TEXTURE
#define FROZEN_MAX_BONES 2
#define FROZEN_DISABLE_POINTLIGHT_LOOP
#define FROZEN_MAT_ID COMMON_MATID_FROZEN_INFANTRY
#include "DeferredFrozen.fxh"
