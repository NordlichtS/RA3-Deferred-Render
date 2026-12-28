/* ============================================================================
ObjectsStealthed.FX — StaticSort3 Stealthed Overlay (Absolute-World 3D Grid + Alpha Blend)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose: Pure-forward translucent stealthed shell using absolute-world 45-degree oblique 3D cubic grid, interlaced VPOS.y Fresnel exponent (pow 1 / pow 2 alternating rows), faction color, and alpha blending (SRCALPHA / INVSRCALPHA).
- Completed: Added SHELL_MODE_STEALTHED (PS_Stealthed) in ForwardSpecialShell.fxh reusing EvaluateHoloGridMask() and GetFacetFresnelCheap().
- Planned: Calibrate STEALTH_BRIGHTNESS and STEALTH_OPACITY_SCALE in-game.
- Caveats: Stays in Forward StaticSort3 (no scanline, no scroll); ZFunc = 2 (LESS, no equal); alpha driven by Fresnel * grid * boneAlpha * OpacityOverride.
============================================================================ */

#define SHELL_MODE_STEALTHED            // Required: selects PS_Stealthed (absolute-world grid + interlaced Fresnel + alpha blend)
#define SHELL_RENDER_BIN "StaticSort3"  // Required: forward translucent overlay queue in _SasGlobal
#define SHELL_SUPPORT_2BONE             // Optional: enables 2-bone soft skinning VS array slot
#include "ForwardSpecialShell.fxh"
