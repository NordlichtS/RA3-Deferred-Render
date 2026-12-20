/* ============================================================================
ObjectsIronCurtain.FX 鈥?Opaque Iron Curtain Shell (GBuffer + Hardware-Stencil LightPass)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose: Deferred opaque Iron Curtain shell (faction-masked hull in GBuffer; red scan & deflection in LightPass).
- Completed: Migrated to OBJ_CUSTOM_GBUFFER_HOOK, OBJ_CUSTOM_EMISSIVE_HOOK, and OBJ_CUSTOM_DEFAULT_HOOK;
  shield deflection ripple runs in its own independent loop (decoupled from PointLight reflection loop).
- Planned: In-game visual validation of scan wave & PointLight shield deflection ripple.
- Caveats: LightPass writes Stencil bit 2 (0x04).
============================================================================ */

#define SPECIAL_SAS_HEADER
#include "COMMON.FXH"

#define OBJ_CUSTOM_GBUFFER_HOOK
#define OBJ_CUSTOM_EMISSIVE_HOOK
#define OBJ_CUSTOM_DEFAULT_HOOK

static const float  IC_FACTION_MASK_THRESHOLD = 0.0625;             // Dyadic 1/16 DXT noise floor for SpecMap.b faction mask
static const float  IC_SPECULARITY            = 0.5;                // Iron Curtain hull specularity (0.5 -> linear specPeak = 1.0)
static const float  IC_ROUGHNESS              = 0.25;               // Iron Curtain hull perceptual roughness
static const float  IC_SCAN_SPEED             = 0.75;               // Iron Curtain vertical scan wave speed
static const float  IC_SCAN_INV_PERIOD        = 1.0 / 24.0;         // Iron Curtain scan wave world-Z inverse period
static const float3 IC_SCAN_COLOR             = float3(1.5, 0.06, 0.03); // Iron Curtain red scanning wave HDR color
static const float  IC_SHIELD_RING_OUTER      = 16.0;               // Iron Curtain weapon-deflection ripple outer radius
static const float  IC_SHIELD_RING_INNER      = 8.0;                // Iron Curtain weapon-deflection ripple inner radius
static const float  IC_SHIELD_RING_INV_WIDTH  = 0.125;              // 1.0 / (16.0 - 8.0) ripple falloff slope
static const float  IC_SHIELD_RING_GAIN       = 2.5;                // Iron Curtain deflection ripple brightness multiplier

// Restricts G-Buffer albedo to faction-masked hull and overrides Iron Curtain PBR roughness/specularity
void ModifyObjGBufferMaterial(
    float3       difRgb,
    float4       spm,
    float3       factionColor,
    inout float3 baseSrgb,
    inout float  specularity,
    inout float  pseudoMetalness,
    inout float  roughness
)
{
    float cleanMask = saturate((spm.b - IC_FACTION_MASK_THRESHOLD) / (1.0 - IC_FACTION_MASK_THRESHOLD)); // Isolate faction-colored hull mask
    baseSrgb        = difRgb * factionColor * cleanMask;            // Black outside faction mask; faction tint inside
    specularity     = IC_SPECULARITY;                               // Metallic-red shield specularity
    pseudoMetalness = 0.0;                                          // Dielectric shield shell response
    roughness       = IC_ROUGHNESS;                                 // Smooth specular highlight
}

// Evaluates top-to-bottom red scanning wave along World Space Z + independent PointLight shield deflection ripple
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
    float  scanPhase  = frac(timeSec * IC_SCAN_SPEED + worldPos.z * IC_SCAN_INV_PERIOD); // Downward sawtooth phase
    float  scanWave   = pow(scanPhase, 4);                          // Quartic leading-edge wave
    float3 result     = IC_SCAN_COLOR * scanWave;                   // Red Iron Curtain scan wave (no double TintColor)

    int lightCount = min(8, NumPointLights);
    for (int itpl = 0; itpl < lightCount; itpl++)
    {
        float dist = length(PointLight[itpl].Position - worldPos);  // World-space distance to weapon PointLight
        if (dist <= IC_SHIELD_RING_OUTER)
        {
            float shieldRing = saturate((dist - IC_SHIELD_RING_INNER) * IC_SHIELD_RING_INV_WIDTH); // Outer-to-inner ring falloff
            result          += PointLight[itpl].Color * (shieldRing * IC_SHIELD_RING_GAIN); // Spherical deflection ripple
        }
    }
    return result;
}

// Simplified forward Default override: darkened hull with basic pulsing red flash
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
    baseSrgb       *= 0.25;                                         // Darkened Iron Curtain silhouette
    float pulse     = frac(timeSec * IC_SCAN_SPEED);                // Simple repeating scan pulse
    emissiveLinear += IC_SCAN_COLOR * (0.35 + 0.65 * (pulse * pulse));
}

#include "DeferredObjectBuilding.fxh"
