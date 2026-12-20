/* ============================================================================
ObjectsFrozen.FX — Neutral Frozen Objects (Position-only VS + PS Flat-Normal Ice)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose: Deferred neutral frozen shell (ps_3_0 ddx/ddy flat-normal faceted ice).
- Completed: Migrated to DeferredFrozen.fxh (zero vertex normals, zero Shroud).
- Planned: Align ice parameters with unified G-Buffer/PBR specification.
- Caveats: Always writes G-Buffer with zero emissive; LightPass writes Stencil bit 2.
============================================================================ */

#define FORBID_FACTION_COLOR
#include "DeferredFrozen.fxh"
