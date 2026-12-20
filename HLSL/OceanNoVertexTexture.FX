/* ============================================================================
OceanNoVertexTexture.FX — Water Variant Without Dynamic VTF Displacement
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  Fallback ocean shader replacing VS vertex-texture displacement with 3-wave
  analytic sine height summation while sharing Ocean.FX PS_ULTRAHIGH.
- Completed:
  * Inherits all Round 2 Ocean.FX PS fixes (MIP 0 static disp, Rdown reflection,
    cubic Fresnel, dual specular, PCF2x2 +1.5) via #include "Ocean.FX".
- Planned:
  * Keep synchronized with Ocean.FX updates.
- Caveats:
  * Include depth is 2 (OceanNoVertexTexture.FX -> Ocean.FX -> COMMON.FXH); do not add
    another #include layer inside Ocean.FX.
============================================================================ */

#define DONT_DO_DYNAMIC_DISPLACEMENT
#include "Ocean.FX"
