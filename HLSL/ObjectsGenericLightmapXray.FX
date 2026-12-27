/* ============================================================================
ObjectsGenericLightmapXray.FX — LightMap + Screen-Space 2x2 Dither X-Ray Objects
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  RA3 1.12-compatible deferred replacement for RA3U ObjectsGenericLightmapXray.fx
  (drops unsupported PartiallyTransparentWall RenderBin and WW3D.FXXrayMask).
- Completed:
  * Enabled OBJ_SUPPORT_XRAY (NDC circle r <= 0.25 clear, r >= 0.5 opaque,
    2x2 ordered Bayer dither, zero distance protection) and OBJ_NO_CAST_SHADOWS.
  * Preserved LightMap emissive via OBJ_CUSTOM_EMISSIVE_HOOK (no TintColor/Shroud double-mul).
- Planned:
  * Verify wall transparency feel and LightMap intensity in-game.
- Caveats:
  * High-quality Default only; writes Stencil bit 2 (0x04); no _M/_L techniques.
============================================================================ */

#define FORBID_FACTION_COLOR
#define OBJ_SUPPORT_XRAY
#define OBJ_NO_CAST_SHADOWS
#define OBJ_CUSTOM_EMISSIVE_HOOK
#define OBJ_CUSTOM_DEFAULT_HOOK
#define OBJ_ENABLE_PROP_EMISSIVE

static const float LIGHTMAP_EMISSIVE_GAIN = 8.0; // Linear emissive intensity scale for LightMap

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
    float3 lm = tex2D(LightMapSampler, mainTexUV.zw).rgb;
    return baseColorLinear * (lm * lm) * LIGHTMAP_EMISSIVE_GAIN;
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
    float3 lm       = tex2D(LightMapSampler, mainTexUV.zw).rgb;
    emissiveLinear += (baseSrgb * baseSrgb) * (lm * lm) * LIGHTMAP_EMISSIVE_GAIN;
}

#include "DeferredObjectBuilding.fxh"
