/* ============================================================================
TreeSway.FX — Wind-Swaying Foliage (0/1-Bone, Double-Sided, Always G-Buffer)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  Deferred double-sided swaying grass & trees with vanilla VertexColor.w wind sway.
- Completed:
  * Migrated to DeferredTree.fxh (#define TREE_MODE_SWAY, zero ShroudTexture).
- Planned:
  * Upgrade to leaf-flutter wind model and foliage SSS MatID in future pass.
- Caveats:
  * Always writes G-Buffer; local PointLights handled via TerrainPointLightMRT.
============================================================================ */

#define TREE_MODE_SWAY
#include "DeferredTree.fxh"
