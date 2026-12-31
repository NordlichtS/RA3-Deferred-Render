/* ============================================================================
BuildingsJapanTransparent.FX — Forward Facet-Fresnel Transparent Empire Shell
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  Pure-forward unlit translucent Empire building shell routed to RenderBin
  "Transparent" (zero G-Buffer pollution, zero shadows). Displays faction-tinted
  base color only, with alpha modulated by facet Fresnel (center = 0.5x normal
  alpha, grazing rim = 1.0x normal alpha).
- Completed:
  * Rebuilt from DXDecompiler findings of 326shaders/BuildingsJapanTransparent.fxo
    with unlit base color, GetFacetFresnelCheap() opacity control, ZWriteEnable =
    false, AlphaTestEnable = false, and empty _CreateShadowMap.
  * Restored OpacityOverride * VertexAlpha multiply dropped by the original PS.
- Planned:
  * Verify visual look and sorting behind water/decals in-game.
- Caveats:
  * Never declare ShroudTexture; never add Anisotropic samplers or _M/_L techniques.
  * Never reference OpacityOverride / RecolorColor / TintColor / etc. in pass
    RenderState or shader-array selector expressions (GT-42 / pSkipConstants).
============================================================================ */

#define SPECIAL_SAS_HEADER
#include "COMMON.FXH"
#include "DeferredUtil.fxh"

// ============================================================================
// Global SAS Header
// ============================================================================

int _SasGlobal : SasGlobal
<
    string UIWidget = "None";
    int3   SasVersion = int3(1, 0, 0);
    int    MaxSupportedInstancingMode = 1;
    int    MaxLocalLights = 0;
    string RenderBin = "Transparent";
> = 0;

// ============================================================================
// Material Globals & Samplers (Zero Anisotropy, MipMapLodBias = -1.0)
// ============================================================================

texture DiffuseTexture < string UIName = "DiffuseTexture"; string ResourceMapType = "Normal"; string TextureColorSpace = "Linear"; >;
sampler2D DiffuseTextureSampler < string Texture = "DiffuseTexture"; > = sampler_state
{
    Texture       = <DiffuseTexture>;
    MinFilter     = 2;
    MagFilter     = 2;
    MipFilter     = 2;
    MipMapLodBias = -1.0;
    AddressU      = 1;
    AddressV      = 1;
};

texture SpecMap < string UIName = "SpecMap(B=FactionMask)"; string ResourceMapType = "Normal"; string TextureColorSpace = "Linear"; >;
sampler2D SpecMapSampler < string Texture = "SpecMap"; > = sampler_state
{
    Texture       = <SpecMap>;
    MinFilter     = 2;
    MagFilter     = 2;
    MipFilter     = 2;
    MipMapLodBias = -1.0;
    AddressU      = 1;
    AddressV      = 1;
};

// Legacy W3X compatibility declaration (unused)
texture NormalMap < string UIName = "NormalMap(LegacyUnused)"; string ResourceMapType = "Normal"; >;
sampler2D NormalMapSampler < string Texture = "NormalMap"; > = sampler_state
{
    Texture   = <NormalMap>;
    MinFilter = 2;
    MagFilter = 2;
    MipFilter = 2;
    AddressU  = 1;
    AddressV  = 1;
};

bool DepthWriteEnable < string UIName = "DepthWriteEnable(Unused=false)"; > = false;
bool AlphaTestEnable  < string UIName = "AlphaTestEnable(Unused=false)"; >  = false;
bool CullingEnable    < string UIName = "CullingEnable"; >                  = true;

// ============================================================================
// Vertex Structures & 0/1-Bone Skinning (Position Only, No Tangent Frame)
// ============================================================================

struct VSInputJapanTrans
{
    float4 position0    : POSITION0;
    float4 blendindices : BLENDINDICES;
    float4 texcoord0    : TEXCOORD0;
    float4 color0       : COLOR0;
};

struct VSOutputJapanTrans
{
    float4 Position    : POSITION;
    float2 MainTexUV   : TEXCOORD0;
    float3 WorldPE     : TEXCOORD1;
    float  VertexAlpha : COLOR0;
};

VSOutputJapanTrans VS_JapanTransparent(VSInputJapanTrans i, uniform int BonePerVertex)
{
    VSOutputJapanTrans Out;
    float3 worldPos = float3(0, 0, 0);
    float  vAlpha   = i.color0.w;

    if (BonePerVertex == 0)
    {
        worldPos = mul(float4(i.position0.xyz, 1), World).xyz;
    }
    else
    {
        int    boneIdx  = (int)floor(i.blendindices.x) * 2;          // Safe even WorldBones index
        float4 boneQuat = WorldBones[boneIdx];
        float4 boneOff  = WorldBones[boneIdx + 1];
        worldPos        = QuaternionRotateVector(boneQuat, i.position0.xyz) + boneOff.xyz;
        vAlpha         *= boneOff.w;
    }

    Out.Position    = mul(float4(worldPos, 1), ViewProjection);
    Out.MainTexUV   = i.texcoord0.xy;
    Out.WorldPE     = worldPos - EyePosition;
    Out.VertexAlpha = vAlpha;
    return Out;
}

// ============================================================================
// Pixel Shader (Unlit Faction Base Color + Facet Fresnel Opacity)
// ============================================================================

float4 PS_JapanTransparent(VSOutputJapanTrans i) : COLOR
{
    float4 dif         = tex2D(DiffuseTextureSampler, i.MainTexUV);
    float  factionMask = tex2D(SpecMapSampler, i.MainTexUV).b;
    float3 baseSrgb    = ComputeBaseColorSrgbSmoothMask(dif.rgb, GetFactionColorSafe() * OBJ_FACTION_COLOR_BOOST, factionMask, OBJ_FACTION_MASK_THRESHOLD);
    float3 baseLin     = (baseSrgb * baseSrgb) * TintColor;          // Unlit Gamma 2.0 base color
    float  fresnel     = GetFacetFresnelCheap(i.WorldPE);            // 0 face-on -> ~1 grazing rim
    float  outAlpha    = saturate((dif.a * OpacityOverride * i.VertexAlpha) * lerp(0.5, 1.0, fresnel)); // Center = 0.5x normal alpha
    return float4(clamp(baseLin, 0.0, OBJ_PLIGHT_HDR_MAX), outAlpha);
}

// ============================================================================
// Shader Array & Techniques
// ============================================================================

int JapanTrans_VSchooserExpr()
{
    return clamp(NumJointsPerVertex, 0, 1);
}

VertexShader VS_JapanTrans_Arr[2] = {
    compile vs_3_0 VS_JapanTransparent(0),
    compile vs_3_0 VS_JapanTransparent(1)
};

technique Default
{
    pass p0
    {
        VertexShader     = VS_JapanTrans_Arr[ JapanTrans_VSchooserExpr() ];
        PixelShader      = compile ps_3_0 PS_JapanTransparent();
        FillMode         = SOLID;
        ZEnable          = true;
        ZFunc            = 4;
        ZWriteEnable     = false;
        CullMode         = (CullingEnable ? 2 : 1);
        AlphaTestEnable  = false;
        AlphaBlendEnable = true;
        SrcBlend         = 5;
        DestBlend        = 6;
        ColorWriteEnable = 15;
        StencilEnable    = false;
    }
}

technique _CreateShadowMap
{
}
