/* ============================================================================
InfantryFormationPreview.FX — StaticSort1 Formation Preview Shell (0/1/2-Bone)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose: Pure-forward 0/1/2-bone formation preview shell using relative-world 45-degree oblique 3D cubic grid and fast large-interval vertical scanline (no grid scroll, no faction color).
- Completed: Wired to unified VS_HoloGrid / PS_HoloGrid in ForwardSpecialShell.fxh with FORBID_FACTION_COLOR.
- Planned: Calibrate preview brightness and scanline speed against PostFX_Bloom in-game.
- Caveats: Stays in Forward StaticSort1; provides _CreateDepthMap; ZFunc = 2 (LESS, no equal).
============================================================================ */

#define FORBID_FACTION_COLOR            // Required: formation preview cannot receive valid RecolorColor
#define SHELL_MODE_FORMATION_PREVIEW    // Required: selects PS_FormationPreview (scanline + edge CA) + _CreateDepthMap
#define SHELL_RENDER_BIN "StaticSort1"  // Required: forward formation preview queue in _SasGlobal
#define SHELL_SUPPORT_2BONE             // Optional: enables 2-bone soft skinning VS array slot for infantry
#include "ForwardSpecialShell.fxh"
