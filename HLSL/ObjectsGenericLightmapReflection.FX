/* ============================================================================
ObjectsGenericLightmapReflection.FX — LightMap + Planar Reflection Puddles/Floors
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  Deferred neutral TerrainLikeGroundObject (MatID = 2) with TEXCOORD1 LightMap
  emissive, PointLight[8] LightPass, and Ocean-style mirrored planar reflection
  from Water.ReflectionTexture attenuated by slope (N.z), ray pitch (R.z),
  elevation offset from WaterLevel (200.0), and screen-edge margin.
- Completed:
  * Ported from RA3U ObjectsGenericLightmapReflection.fx to DeferredObjectBuilding.fxh.
  * Driven reflection Fresnel F0/F90 directly from G-Buffer RT1.g / RT1.r * 2.0.
  * Propagated VertexColor.rgb into TintSrgb (GBuffer) and reflection (LightPass).
- Planned:
  * Tune REFL_HEIGHT_MAX_DIFF and F90 floor in-game if any pure-puddle asset uses black SpecMap.
- Caveats:
  * NEVER sample Water.ReflectionTexture in Default (runs inside updateWaterReflection).
  * High-quality Default only; no ShroudTexture sampling; writes Stencil bit 2 (0x04).
============================================================================ */

#define SPECIAL_SAS_HEADER
#define FORBID_FACTION_COLOR
#include "COMMON.FXH"

#define OBJ_RENDER_BIN "TerrainLikeGroundObject"
#define OBJ_MAT_ID COMMON_MATID_GROUND_OBJECT
#define OBJ_USE_VERTEX_COLOR_RGB
#define OBJ_CUSTOM_EMISSIVE_GBUF_HOOK
#define OBJ_CUSTOM_DEFAULT_HOOK
#define OBJ_ENABLE_PROP_EMISSIVE

// ============================================================================
// Centralized Constants
// ============================================================================

static const float LIGHTMAP_EMISSIVE_GAIN = 8.0;            // Linear emissive intensity scale for LightMap
static const float REFL_WATER_LEVEL       = 200.0;          // Standard RA3 reflection plane elevation
static const float REFL_DIST_K            = 0.5;            // Reflection ray reprojection scale (matching Ocean.FX)
static const float REFL_RZ_FADE           = 1.0;            // Linear R.z step fade band [0, 1] (matching Ocean.FX)
static const float REFL_HALF_TEXEL        = 1.0 / 1024.0;   // D3D9 0.5-texel offset for 512x512 WaterReflectionTexture
static const float REFL_SLOPE_MIN_NZ      = 0.5;            // N.z <= 0.5 completely drops planar reflection
static const float REFL_SLOPE_FULL_NZ     = 0.9375;         // N.z >= 15/16 keeps full planar reflection
static const float REFL_HEIGHT_MAX_DIFF   = 32.0;           // |worldPos.z - 200.0| fade-out tolerance
static const float REFL_RAY_MIN_RZ        = 0.125;          // R.z <= 0 drops reflection; [0, 1/8] ramps in smoothly
static const float REFL_UV_EDGE_MARGIN    = 1.0 / 16.0;     // Fade margin inside [0, 1] avoiding CLAMP edge streaks
static const float REFL_MIN_CLIP_W        = 1.0 / 65536.0;  // Safe perspective divide guard for reprojected point

// ============================================================================
// Material & Water Reflection Samplers
// ============================================================================

texture LightMap < string UIName = "LightMap"; >;
sampler2D LightMapSampler < string Texture = "LightMap"; > = sampler_state
{
    Texture = <LightMap>; MinFilter = 2; MagFilter = 2; MipFilter = 2; MipMapLodBias = -1.0; AddressU = 3; AddressV = 3;
};

bool IsReflectionVisible
<
    string UIWidget = "None";
    string SasBindAddress = "Water.IsReflectionVisible";
> = false;

texture WaterReflectionTexture
<
    string UIWidget = "None";
    string SasBindAddress = "Water.ReflectionTexture";
>;
sampler2D WaterReflectionTextureSampler
<
    string Texture = "WaterReflectionTexture";
    string UIWidget = "None";
    string SasBindAddress = "Water.ReflectionTexture";
> = sampler_state
{
    Texture   = <WaterReflectionTexture>;
    MinFilter = 2;
    MagFilter = 2;
    MipFilter = 0;
    AddressU  = 3;
    AddressV  = 3;
};

// Evaluates LightMap emissive + Ocean-style planar reflection modulated by G-Buffer RT1.rg & VertexColor.rgb
float3 ComputeObjCustomEmissiveGBuf(
    float4 mainTexUV,
    float4 vertexColor,
    float3 worldPos,
    float3 worldNormal,
    float3 viewDir,
    float3 baseColorLinear,
    float4 rt1,
    float3 factionColor,
    float  timeSec
)
{
    float3 lm          = tex2D(LightMapSampler, mainTexUV.zw).rgb;
    float3 outEmissive = baseColorLinear * (lm * lm) * LIGHTMAP_EMISSIVE_GAIN;

    // Mirror virtual reflection target across z = REFL_WATER_LEVEL (matches Ocean.FX at z == 200)
    float3 Vfar      = worldPos - EyePosition;                                             // Eye -> surface ray
    float3 Rfar      = reflect(Vfar, worldNormal);                                         // Unnormalized reflection ray
    float3 R         = normalize(Rfar);                                                    // Unit reflection direction
    float  reflFadeT = saturate(R.z / REFL_RZ_FADE) * REFL_DIST_K;                         // Pull back smoothly as R.z -> 0
    float3 Q         = worldPos + reflFadeT * Rfar;                                        // Approximate reflected point
    float3 Rdown     = float3(Q.xy, 2.0 * REFL_WATER_LEVEL - Q.z);                         // Mirror across z = 200 plane
    float4 Rclip     = mul(float4(Rdown, 1.0), ViewProjection);
    float2 Rndc      = Rclip.xy / max(Rclip.w, REFL_MIN_CLIP_W);
    float2 Rtexuv    = Rndc * 0.5 + 0.5 + REFL_HALF_TEXEL;                                 // No Y flip + 512x512 half-texel

    // Smooth fade weights: slope N.z, elevation offset, ray pitch R.z, and UV border margin
    float slopeWeight  = smoothstep(REFL_SLOPE_MIN_NZ, REFL_SLOPE_FULL_NZ, worldNormal.z);
    float heightWeight = 1.0 - saturate(abs(worldPos.z - REFL_WATER_LEVEL) / REFL_HEIGHT_MAX_DIFF);
    float rayWeight    = smoothstep(0.0, REFL_RAY_MIN_RZ, R.z);
    float edgeDist     = min(min(Rtexuv.x, 1.0 - Rtexuv.x), min(Rtexuv.y, 1.0 - Rtexuv.y));
    float uvWeight     = (Rclip.w > 0.0) ? (smoothstep(0.0, REFL_UV_EDGE_MARGIN, edgeDist)) : (0.0);
    float reflMask     = slopeWeight * heightWeight * rayWeight * uvWeight;

    if (IsReflectionVisible && (reflMask > 0.0))
    {
        float  f0          = rt1.g;                                                        // Pseudo-metalness drives F0
        float  f90         = saturate(rt1.r * 4.0);                                        // Specularity (0.25x encoded) drives F90
        float  omc         = 1.0 - saturate(dot(viewDir, worldNormal));
        float  reflF       = lerp(f0, f90, pow(omc, 3));                                   // Cubic Schlick Fresnel (F0 -> F90)
        float3 vtxLinear   = vertexColor.rgb * vertexColor.rgb;                            // Gamma 2.0 vertex mask
        float3 reflColor   = tex2Dlod(WaterReflectionTextureSampler, float4(Rtexuv, 0.0, 0.0)).rgb;
        outEmissive       += reflColor * (reflF * reflMask * vtxLinear);
    }

    return outEmissive;
}

// Simplified forward Default override: LightMap only (no WaterReflectionTexture self-sampling)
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
