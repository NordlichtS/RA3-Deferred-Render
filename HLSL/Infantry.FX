/* ============================================================================
Infantry.FX — 0/1/2-Bone Infantry & Faction-Colored BasicW3D Effects
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  Deferred 0/1/2-bone infantry shader (full BasicW3D material params, BlendMode
  routing, ColorSpecular-derived dielectric roughness/specularity in G-Buffer,
  faction recolor via Texture_0.a, and faction-tinted ColorEmissive/additive LightPass;
  Shininess disabled).
- Completed:
  * Migrated to DeferredBasicW3D.fxh with BASICW3D_SUPPORT_RECOLOR & MatID = 6.
- Planned:
  * Verify faction infantry & community faction-colored emissive props in-game.
- Caveats:
  * When HasRecolorColors is true, Texture_0.a is recolor mask only (never cutout).
============================================================================ */

#define BASICW3D_SUPPORT_RECOLOR
#define BASICW3D_MAT_ID COMMON_MATID_INFANTRY
#include "DeferredBasicW3D.fxh"
