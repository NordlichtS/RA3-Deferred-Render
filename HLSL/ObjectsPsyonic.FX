/* ============================================================================
ObjectsPsyonic.FX — Yuriko Psyonic Lift Objects (GBuffer + LightPass)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  Deferred faction-recolored objects with blue-violet Fresnel rim glow driven
  by OpacityOverride (OpacityOverride does NOT fade or clip mesh alpha).
- Completed:
  * Ported from RA3U ObjectsPsyonic.fx using DeferredObjectBuilding.fxh.
  * Enabled OBJ_IGNORE_OPACITY_OVERRIDE_ALPHA so OpacityOverride scales glow only.
- Planned:
  * Tune PSYONIC_GLOW_COLOR intensity against PostFX_Bloom in-game.
- Caveats:
  * OpacityOverride is read inside HLSL PS bodies only (never in pass states/preshaders).
  * High-quality Default only; writes Stencil bit 2 (0x04).
============================================================================ */

#define SPECIAL_SAS_HEADER
#include "COMMON.FXH"

#define OBJ_IGNORE_OPACITY_OVERRIDE_ALPHA
#define OBJ_CUSTOM_EMISSIVE_HOOK
#define OBJ_CUSTOM_DEFAULT_HOOK
#define OBJ_ENABLE_PROP_EMISSIVE

static const float3 PSYONIC_GLOW_COLOR = float3(2.0, 2.0, 10.0); // Official RA3U psyonic rim HDR tint

// Evaluates psyonic Fresnel rim glow scaled by OpacityOverride in LightPass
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
    float omc = 1.0 - saturate(dot(viewDir, worldNormal));
    return pow(omc, 4) * PSYONIC_GLOW_COLOR * OpacityOverride; // No double TintColor
}

// Simplified forward Default override: facet Fresnel psyonic rim glow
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
    emissiveLinear += PSYONIC_GLOW_COLOR * (facetFresnel * facetFresnel * OpacityOverride);
}

#include "DeferredObjectBuilding.fxh"
