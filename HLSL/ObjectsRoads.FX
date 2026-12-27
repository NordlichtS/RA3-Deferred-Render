/* ============================================================================
ObjectsRoads.FX 鈥?Road Mesh Objects (GBuffer + Hardware-Stencil LightPass)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose: Deferred road/bridge mesh props/objects via DeferredCommon.fxh.
- Completed: Inherits Round 2 tangent negation, BumpScale=2.0, MipMapLodBias=-1.0, RT0 2x;
  enabled OBJ_ENABLE_PROP_EMISSIVE so road meshes placed in renderProps capture PointLight[8]
  and write Stencil bit 2 instead of falling back to TerrainPointLightMRT.
- Planned: Inherits unified G-Buffer/PBR SpecMap conversion updates from DeferredCommon.fxh.
- Caveats: High-quality Default only; no _M/_L techniques; 0-pass _CreateShadowMap (ground road).
============================================================================ */

#define FORBID_FACTION_COLOR
#define OBJ_RENDER_BIN "TerrainLikeGroundObject"
#define OBJ_MAT_ID COMMON_MATID_GROUND_OBJECT
#define OBJ_NO_CAST_SHADOWS
#define OBJ_ENABLE_PROP_EMISSIVE
#include "DeferredObjectBuilding.fxh"
