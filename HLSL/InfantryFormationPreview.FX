/* ============================================================================
InfantryFormationPreview.FX — StaticSort1 Formation Preview Shell (0/1/2-Bone)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose: Pure-forward 0/1/2-bone formation preview shell (wireframe + facet Fresnel).
- Completed: Migrated to ForwardSpecialShell.fxh (0 textures, 0 vertex normals, 0 Shroud).
- Planned: Calibrate preview brightness against PostFX_Bloom in-game.
- Caveats: Stays in Forward StaticSort1; provides _CreateDepthMap; P1 resets FillMode = SOLID.
============================================================================ */

#define SHELL_MODE_FORMATION_PREVIEW
#define SHELL_MAX_BONES 2
#include "ForwardSpecialShell.fxh"
