/* ============================================================================
InfantryChronoRift.FX — StaticSort2 Infantry Chrono Rift Shell (0/1/2-Bone)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose: Pure-forward additive Chrono Rift shell for 0/1/2-bone infantry.
- Completed: Migrated directly to ForwardSpecialShell.fxh (include depth <= 2).
- Planned: Automatically inherits Chrono Rift updates from ForwardSpecialShell.fxh.
- Caveats: Never add to setDeferredGBufferOverrides.
============================================================================ */

#define SHELL_MODE_CHRONO_RIFT          // Required: selects POINT + SOLID Chrono Rift passes + _CreateDepthMap
#define SHELL_RENDER_BIN "StaticSort2"  // Required: forward Chrono Rift queue in _SasGlobal
#define SHELL_SUPPORT_2BONE             // Optional: enables 2-bone soft skinning VS array slot
#include "ForwardSpecialShell.fxh"
