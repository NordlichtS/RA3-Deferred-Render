/* ============================================================================
DefaultW3DNoFogNoCloud.FX — Unlit Emissive Forward Variant (No Cast Shadows)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  No-fog/no-cloud DefaultW3D variant; shares unlit Default & Skip {} with DefaultW3D.FX
  while disabling _CreateShadowMap casting.
- Completed:
  * Merged source via #define DEFAULTW3D_NO_CAST_SHADOWS + #include "DefaultW3D.FX".
- Planned:
  * Automatically inherits future DefaultW3D.FX updates.
- Caveats:
  * Include depth is 2 (DefaultW3DNoFogNoCloud.FX -> DefaultW3D.FX -> COMMON.FXH).
============================================================================ */

#define DEFAULTW3D_NO_CAST_SHADOWS
#include "DefaultW3D.FX"
