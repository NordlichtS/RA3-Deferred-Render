/* ============================================================================
ObjectsTesla.FX 鈥?Opaque Tesla Shell (GBuffer + Hardware-Stencil LightPass)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose: Deferred opaque Tesla armor shell (base in GBuffer; Fresnel/arc emissive in LightPass).
- Completed: Migrated Tesla Fresnel/lightning ripple to OBJ_CUSTOM_EMISSIVE_HOOK.
- Planned: Align emissive arc & metallic base with unified G-Buffer/PBR spec.
- Caveats: #define OBJ_CUSTOM_EMISSIVE_HOOK, OBJ_CUSTOM_DEFAULT_HOOK; LightPass writes Stencil bit 2 (0x04).
============================================================================ */

#define OBJ_CUSTOM_EMISSIVE_HOOK
#define OBJ_CUSTOM_DEFAULT_HOOK

static const float  TESLA_CRACKLE_HZ      = 16.0;                   // Tesla lightning PRNG discrete tick rate (Hz)
static const float  TESLA_WAVE_INV_PERIOD = 1.0 / 16.0;             // Tesla bottom-to-top wave world-Z inverse period
static const float  TESLA_WAVE_SPEED      = 2.0;                    // Tesla upward wave travel speed
static const float3 TESLA_RIM_COLOR       = float3(0.20, 0.55, 2.00); // Tesla mild Fresnel shell rim HDR color
static const float3 TESLA_ARC_COLOR       = float3(0.45, 0.85, 2.40); // Tesla crackling lightning arc HDR color

// Evaluates bottom-to-top crackling lightning ripples and mild Fresnel shell rim
float3 ComputeObjCustomEmissive(
    float4 mainTexUV,
    float  vertexAlpha,
    float3 worldPos,
    float3 worldNormal,
    float3 viewDir,
    float3 baseColorLinear,
    float3 factionColor,
    float  timeSec
)
{
    float  fresnel   = 1.0 - abs(dot(worldNormal, viewDir));        // Grazing view-angle rim factor
    float  timeTick  = floor(timeSec * TESLA_CRACKLE_HZ);           // Discrete crackle tick in time
    float3 hashVec   = frac(float3(worldPos.z * 0.25, worldNormal.z, timeTick) * float3(0.1031, 0.1030, 0.0973)); // Hash seed
    hashVec         += dot(hashVec, hashVec.yzx + 33.33);           // Scramble hash components
    float  prng      = frac((hashVec.x + hashVec.y) * hashVec.z);   // Lightweight trig-free SM3 PRNG [0, 1)
    float  arcPhase  = frac(worldPos.z * TESLA_WAVE_INV_PERIOD - timeSec * TESLA_WAVE_SPEED + worldNormal.z * 0.25 + prng * 0.25); // Upward traveling phase
    float  arcShape  = saturate(1.0 - abs(arcPhase * 2.0 - 1.0) * 2.0); // Narrow symmetric pulse [0, 1]
    float  arcRipple = (arcShape * arcShape) * (0.5 + prng);        // Crackling intensity modulated by PRNG
    return TESLA_RIM_COLOR * (fresnel * fresnel) + TESLA_ARC_COLOR * (arcRipple * fresnel); // No double TintColor
}

// Simplified forward Default override: facet Fresnel rim + basic electric shimmer
void ModifyObjDefaultForward(
    float4       mainTexUV,
    float        vertexAlpha,
    float3       worldPE,
    float        facetFresnel,
    float3       factionColor,
    float        timeSec,
    inout float3 baseSrgb,
    inout float3 emissiveLinear
)
{
    float flash     = 0.5 + 0.5 * frac(timeSec * 4.0);              // Simple time shimmer (zero PRNG/viewDir)
    emissiveLinear += TESLA_RIM_COLOR * (facetFresnel + 0.25 * flash);
}

#include "DeferredObjectBuilding.fxh"
