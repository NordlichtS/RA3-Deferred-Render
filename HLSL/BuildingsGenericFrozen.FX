/* ============================================================================
BuildingsGenericFrozen.FX — Neutral Frozen Buildings (Damage Cutout + Flat-Normal Ice)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose: Deferred neutral frozen building shell with DamagedTexture cutout.
- Completed: Migrated to DeferredFrozen.fxh (zero vertex normals, zero Shroud).
- Planned: Align ice parameters with unified G-Buffer/PBR specification.
- Caveats: #define SUPPORT_DAMAGE_TEXTURE; always writes G-Buffer with zero emissive.
============================================================================ */

#define FORBID_FACTION_COLOR
#define SUPPORT_DAMAGE_TEXTURE
#define FROZEN_GRAYSCALE_INNER
#include "DeferredFrozen.fxh"
