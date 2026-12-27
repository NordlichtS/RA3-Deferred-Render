/* ============================================================================
FXProtonCollider.FX — Proton Collider Superweapon Beam (SM 3.0)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  Proton Collider variant of FXLightning.FX forcing additive One / One blend
  and applying Texture_2 mask channel.
- Completed:
  * Delegates implementation to FXLightning.FX with SUPPORT_PROTONCOLLIDER = 1.
- Planned:
  * None.
- Caveats:
  * Total #include depth is 2 (FXProtonCollider.FX -> FXLightning.FX -> COMMON.FXH).
============================================================================ */

#define SUPPORT_PROTONCOLLIDER 1

#include "FXLightning.FX"
