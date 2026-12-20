/* ============================================================================
Tree.FX — Static Foliage (0/1/2-Bone, Texture_0.a Cutout, Always G-Buffer)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  Deferred static trees/foliage (0/1/2-bone, Texture_0.a & bone-alpha cutout, 0-pass LightPass).
- Completed:
  * Migrated to DeferredTree.fxh (#define TREE_MODE_BASIC, zero ShroudTexture).
- Planned:
  * Introduce differentiated branch wind motion and foliage SSS MatID in future pass.
- Caveats:
  * Always writes G-Buffer; local PointLights handled via TerrainPointLightMRT.
============================================================================ */

#define TREE_MODE_BASIC
#include "DeferredTree.fxh"
