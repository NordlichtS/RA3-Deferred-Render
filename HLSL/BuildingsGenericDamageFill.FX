/* ============================================================================
BuildingsGenericDamageFill.FX 鈥?Building Damage Fill (Inverted PS Trigger + LightPass)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose: Deferred interior damage-fill mesh matching official dmg * (1 - VertexAlpha) cutout.
- Completed: Uses standard 1-pass Default (with official damage clip for water reflections)
  and G-Buffer damage mixing; 0-pass LightPass {} unless enabled by host.
- Planned: Inherits unified G-Buffer/PBR updates from DeferredCommon.fxh.
- Caveats: #define SUPPORT_DAMAGE_FILL & OBJ_EMPTY_LIGHTPASS; no _M/_L techniques.
============================================================================ */

#define FORBID_FACTION_COLOR
#define SUPPORT_DAMAGE_TEXTURE
#define SUPPORT_DAMAGE_FILL
#include "DeferredObjectBuilding.fxh"
