/* ============================================================================
BasicW3DSupportHDR.FX — Simple Material with HDRMultiplier
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  HDR-enabled variant of BasicW3D multiplying emissive/additive output by HDRMultiplier.
- Completed:
  * Migrated directly to DeferredBasicW3D.fxh with BASICW3D_SUPPORT_HDR (depth <= 2).
- Planned:
  * Automatically inherits unified G-Buffer/PBR updates from DeferredBasicW3D.fxh.
- Caveats:
  * Never nest another .FX include; include depth stays <= 2.
============================================================================ */

#define FORBID_FACTION_COLOR
#define BASICW3D_SUPPORT_HDR
#include "DeferredBasicW3D.fxh"
