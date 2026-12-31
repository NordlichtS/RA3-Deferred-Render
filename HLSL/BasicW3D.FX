/* ============================================================================
BasicW3D.FX — Simple Material (0/1/2-Bone, GBuffer + Emissive LightPass + Skip)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  Deferred BasicW3D material (single Texture_0, 0/1/2-bone skinning, ColorSpecular-derived
  dielectric roughness/specularity in G-Buffer, BlendMode/Emissive preshader routing,
  0 PointLight loops; Shininess disabled).
- Completed:
  * Migrated to DeferredBasicW3D.fxh (removed ShroudTexture and duplicated helpers).
- Planned:
  * Fine-tune BASICW3D_SPEC_SCALE & roughness range against in-game PBR scenes.
- Caveats:
  * Preserves exact parameter names (BlendMode, AlphaTestEnable, ColorEmissive, etc.).
============================================================================ */

#include "DeferredBasicW3D.fxh"
