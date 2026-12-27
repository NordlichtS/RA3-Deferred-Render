/* ============================================================================
ObjectsXray.FX — Screen-Space NDC Circle 2x2 Bayer Dither X-Ray Objects
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  RA3 1.12-compatible deferred replacement for RA3U ObjectsXray.fx
  (drops unsupported PartiallyTransparentWall RenderBin and WW3D.FXXrayMask).
- Completed:
  * Enabled OBJ_SUPPORT_XRAY (NDC circle r <= 0.25 clear, r >= 0.5 opaque,
    2x2 ordered Bayer dither, zero distance protection) inside G-Buffer.
- Planned:
  * Verify wall transparency feel in-game.
- Caveats:
  * Casts shadows matching official ObjectsXray.fx; no _M/_L techniques.
============================================================================ */

#define FORBID_FACTION_COLOR
#define OBJ_SUPPORT_XRAY
#include "DeferredObjectBuilding.fxh"
