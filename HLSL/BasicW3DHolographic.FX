/* ============================================================================
BasicW3DHolographic.FX — StaticSort3 Holographic Shell (Oblique 3D Grid + Scroll)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose: Pure-forward StaticSort3 holographic shell using relative-world 45-degree oblique 3D cubic grid, slow upward drift, and faction color (no large-interval scanline).
- Completed: Wired to unified VS_HoloGrid / PS_HoloGrid in ForwardSpecialShell.fxh.
- Planned: Calibrate linear HDR brightness and drift speed against PostFX_Bloom in-game.
- Caveats: Stays in Forward StaticSort3; ZFunc = 2 (LESS, no equal).
============================================================================ */

#define SHELL_MODE_HOLOGRAPHIC          // Required: selects PS_HoloGrid (scroll + faction color)
#define SHELL_RENDER_BIN "StaticSort3"  // Required: forward holographic overlay queue in _SasGlobal
#define SHELL_SUPPORT_2BONE             // Optional: enables 2-bone soft skinning VS array slot
#include "ForwardSpecialShell.fxh"
