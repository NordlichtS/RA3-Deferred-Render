/* ============================================================================
ObjectsTerrain.FX 鈥?TerrainLikeGroundObject (0-Bone Rigid, MacroTexture)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose: Deferred cliff/rock objects in RenderBin="TerrainLikeGroundObject" with MacroTexture.
- Completed: Removed OBJ_EMPTY_LIGHTPASS so cliffs capture PointLight[8] and write Stencil
  bit 2 in DeferredObjectLightPass (fixing dark cliff patches lacking underlying terrain);
  enabled OBJ_ENABLE_PROP_EMISSIVE so cliff/seawall/rock meshes in renderProps also capture
  PointLight[8] and write Stencil bit 2.
- Planned: Inherits unified G-Buffer/PBR updates from DeferredCommon.fxh.
- Caveats: Paired with renderbin TerrainLikeGroundObject inside DeferredObjectLightPass.
============================================================================ */

#define FORBID_FACTION_COLOR
#define OBJ_MAX_BONES 0
#define SUPPORT_TERRAIN_MACRO
#define OBJ_RENDER_BIN "TerrainLikeGroundObject"
#define OBJ_MAT_ID COMMON_MATID_GROUND_OBJECT
#define OBJ_SHADOW_Z_BIAS 2.0
#define OBJ_ENABLE_PROP_EMISSIVE
#include "DeferredObjectBuilding.fxh"
