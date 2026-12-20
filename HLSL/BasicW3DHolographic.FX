/* ============================================================================
BasicW3DHolographic.FX — StaticSort3 Holographic Shell (Wireframe + 3D Cubic Grid)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose: Pure-forward StaticSort3 holographic shell (Texture_0 + SignedFresnel + 3D grid).
- Completed: Migrated to ForwardSpecialShell.fxh (removed ShroudTexture sampling).
- Planned: Calibrate linear HDR brightness against PostFX_Bloom in-game.
- Caveats: Stays in Forward StaticSort3; P1 resets FillMode = SOLID.
============================================================================ */

#define SHELL_MODE_HOLOGRAPHIC
#define SHELL_MAX_BONES 2
#include "ForwardSpecialShell.fxh"
