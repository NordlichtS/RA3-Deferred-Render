/* ============================================================================
GpuParticleXY.FX — Ground-Aligned (XY Plane) GPU Particle Shader (SM 3.0)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  Renders ground-aligned particles in the XY plane by forwarding to GpuParticle.FX
  with FORCE_PARTICLES_INTO_XY_PLANE defined (billboarding and soft fade off).
- Completed:
  * Upgraded via GpuParticle.FX to vs_3_0 / ps_3_0, Gamma 2.0, ColorWriteEnable = 7.
- Planned:
  * None.
- Caveats:
  * None.
============================================================================ */

#define FORCE_PARTICLES_INTO_XY_PLANE
#include "GpuParticle.FX"
