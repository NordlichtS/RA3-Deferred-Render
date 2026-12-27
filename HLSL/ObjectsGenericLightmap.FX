/* ============================================================================
ObjectsGenericLightmap.FX 鈥?LightMap Emissive + PointLight Objects
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose: Deferred neutral objects with TEXCOORD1 LightMap emissive + PointLight[8] LightPass.
- Completed: LightPass reads DecodeGBufferAlbedoLinear * lm^2 * 8.0 via OBJ_CUSTOM_EMISSIVE_HOOK
  (no TintColor/Shroud double-mul) and executes even inside neutral Props via DeferredPropEmissivePass.
- Planned: Align emissive/MatID handling with unified G-Buffer/PBR specification.
- Caveats: High-quality Default only; LightPass writes Stencil bit 2 (0x04).
============================================================================ */

#define FORBID_FACTION_COLOR
#define OBJ_CUSTOM_EMISSIVE_HOOK
#define OBJ_CUSTOM_DEFAULT_HOOK
#define OBJ_ENABLE_PROP_EMISSIVE

static const float LIGHTMAP_EMISSIVE_GAIN = 8.0;                    // Linear emissive intensity scale for LightMap

texture LightMap < string UIName = "LightMap"; >;
sampler2D LightMapSampler < string Texture = "LightMap"; > = sampler_state
{
    Texture = <LightMap>; MinFilter = 2; MagFilter = 2; MipFilter = 2; MipMapLodBias = -1.0; AddressU = 3; AddressV = 3;
};

// Evaluates squared LightMap emissive contribution in linear HDR space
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
    float3 lm = tex2D(LightMapSampler, mainTexUV.zw).rgb;          // Sample secondary UV LightMap
    return baseColorLinear * (lm * lm) * LIGHTMAP_EMISSIVE_GAIN;    // Decode Gamma 2.0 LightMap and scale to HDR
}

// Simplified forward Default override: adds squared LightMap emissive contribution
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
    float3 lm       = tex2D(LightMapSampler, mainTexUV.zw).rgb;     // Sample secondary UV LightMap
    emissiveLinear += (baseSrgb * baseSrgb) * (lm * lm) * LIGHTMAP_EMISSIVE_GAIN;
}

#include "DeferredObjectBuilding.fxh"
