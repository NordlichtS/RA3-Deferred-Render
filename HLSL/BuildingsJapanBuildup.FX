/* ============================================================================
BuildingsJapanBuildup.FX 鈥?Empire Nanocore Buildup Scanline
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose: Deferred Empire nanocore construction scanline clip + emissive edge LightPass.
- Completed: Moved scanline edge glow out of DeferredCommon.fxh into OBJ_CUSTOM_EMISSIVE_HOOK.
- Planned: Align emissive/MatID handling with unified G-Buffer/PBR specification.
- Caveats: #define SUPPORT_JAPAN_BUILDUP (cutout only) + OBJ_CUSTOM_EMISSIVE_HOOK; high-quality Default only.
============================================================================ */

#define SUPPORT_JAPAN_BUILDUP
#define OBJ_CUSTOM_EMISSIVE_HOOK
#define OBJ_CUSTOM_DEFAULT_HOOK

static const float JAPAN_BUILDUP_EDGE_SHARPNESS = 64.0;             // Scanline UV.y glow falloff sharpness
static const float JAPAN_BUILDUP_EMISSIVE_GAIN  = 16.0;              // Linear HDR glow gain for construction scanline

// Evaluates Empire nanocore construction scanline faction-color edge glow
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
    float scanline = 1.0 - vertexAlpha;                             // Current construction scanline V coordinate
    float edgeGlow = saturate(1.0 - abs(mainTexUV.y - scanline) * JAPAN_BUILDUP_EDGE_SHARPNESS); // Narrow band around scanline
    return (factionColor * factionColor) * (edgeGlow * JAPAN_BUILDUP_EMISSIVE_GAIN); // Gamma 2.0 -> linear HDR glow
}

// Simplified forward Default override: emits construction scanline edge glow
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
    float scanline  = 1.0 - vertexAlpha;                            // Current construction scanline V coordinate
    float edgeGlow  = saturate(1.0 - abs(mainTexUV.y - scanline) * JAPAN_BUILDUP_EDGE_SHARPNESS);
    emissiveLinear += (factionColor * factionColor) * (edgeGlow * JAPAN_BUILDUP_EMISSIVE_GAIN);
}

#include "DeferredObjectBuilding.fxh"
