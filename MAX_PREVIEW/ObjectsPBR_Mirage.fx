/* ============================================================================
ObjectsPBR_Mirage.fx — 3ds Max 9 & 2023 Lightweight Dynamic Mirage Preview
[ALLOW_INCLUDE: NO - Standalone 3ds Max Preview FX]

- Purpose:
  Unlit dynamic-effect preview matching HLSL/ObjectsPBR_Mirage.FX exportable
  material parameters. Displays flat faction-tinted DiffuseTexture + emissive
  when PV_OpacityOverride >= 0.985, and switches to animated stealth edge
  glow (triangle breath + facet Fresnel + scrolling StealthMaskTexture) below
  0.985. No PBR lighting math.
- Compatibility:
  * Rigid matrix transform only (no bone skinning).
  * Max 9 safe: zero loops, zero early returns, no pow(x, 3), no round(),
    no tex2Dlod(), unconditional ddx()/ddy().
  * Max 2023 safe: TextureColorSpace="Linear" and SRGBTexture=false on all samplers.
============================================================================ */

#define MAX_PREVIEW_NO_TANGENT
#define MAX_PREVIEW_NO_SCENE_LIGHTS
#include "MaxPreviewCommon.fxh"

float Time : TIME;

static const float MIRAGE_OPAQUE_THRESHOLD = 0.985;

// ============================================================================
// Exportable Material Parameters (exact match to HLSL/ObjectsPBR_Mirage.FX)
// ============================================================================

texture DiffuseTexture
<
    string UIName            = "DiffuseTexture";
    string ResourceMapType   = "Normal";
    string TextureColorSpace = "Linear";
>;
sampler2D DiffuseTextureSampler < string Texture = "DiffuseTexture"; > = sampler_state
{
    Texture       = <DiffuseTexture>;
    SRGBTexture   = false;
    MinFilter     = 2;
    MagFilter     = 2;
    MipFilter     = 2;
    MipMapLodBias = -1.0;
    AddressU      = Wrap;
    AddressV      = Wrap;
};

texture NormalMap : NormalMap
<
    string UIName            = "NormalMap(LegacyUnused)";
    string ResourceMapType   = "Normal";
    string TextureColorSpace = "Linear";
>;
sampler2D NormalMapSampler < string Texture = "NormalMap"; > = sampler_state
{
    Texture       = <NormalMap>;
    SRGBTexture   = false;
    MinFilter     = 2;
    MagFilter     = 2;
    MipFilter     = 2;
    MipMapLodBias = -1.0;
    AddressU      = Wrap;
    AddressV      = Wrap;
};

texture SpecMap
<
    string UIName            = "SpecMap";
    string ResourceMapType   = "Normal";
    string TextureColorSpace = "Linear";
>;
sampler2D SpecMapSampler < string Texture = "SpecMap"; > = sampler_state
{
    Texture       = <SpecMap>;
    SRGBTexture   = false;
    MinFilter     = 2;
    MagFilter     = 2;
    MipFilter     = 2;
    MipMapLodBias = -1.0;
    AddressU      = Wrap;
    AddressV      = Wrap;
};

texture StealthMaskTexture
<
    string UIName            = "StealthMaskTexture";
    string ResourceMapType   = "Normal";
    string TextureColorSpace = "Linear";
>;
sampler2D StealthMaskTextureSampler < string Texture = "StealthMaskTexture"; > = sampler_state
{
    Texture       = <StealthMaskTexture>;
    SRGBTexture   = false;
    MinFilter     = 2;
    MagFilter     = 2;
    MipFilter     = 2;
    MipMapLodBias = -1.0;
    AddressU      = Wrap;
    AddressV      = Wrap;
};

float NormalStrength
<
    string UIName   = "NormalStrength";
    string UIWidget = "Slider";
    float  UIMin    = -8.0;
    float  UIMax    = 8.0;
    float  UIStep   = 0.1;
> = 1.4;

float MinRoughness
<
    string UIName   = "MinRoughness";
    string UIWidget = "Slider";
    float  UIMin    = 0.0;
    float  UIMax    = 0.50;
    float  UIStep   = 0.01;
> = 0.2;

float EmissiveMultiplier
<
    string UIName   = "EmissiveMultiplier";
    string UIWidget = "Slider";
    float  UIMin    = -32.0;
    float  UIMax    = 32.0;
    float  UIStep   = 0.1;
> = 20.0;

float4 EdgeColor1
<
    string UIName   = "EdgeColor1";
    string UIWidget = "Color";
> = float4(0.1, 0.6, 1.0, 0.6);

float4 EdgeColor2
<
    string UIName   = "EdgeColor2";
    string UIWidget = "Color";
> = float4(0.1, 0.4, 1.0, 0.4);

float EdgeColorTransitionInterval
<
    string UIName = "EdgeColorTransitionInterval";
    float  UIMin  = 0.05;
    float  UIMax  = 16.0;
> = 1.5;

float4 MaskTexCoordTransform
<
    string UIName   = "MaskTexCoordTransform(SclXY/MoveZW)";
    string UIWidget = "Spinner";
    float  UIMin    = -10.0;
    float  UIMax    = 10.0;
> = float4(1.0, 1.0, 0.0, 0.0);

bool DepthWriteEnable < string UIName = "DepthWriteEnable"; > = true;
bool AlphaTestEnable  < string UIName = "AlphaTestEnable"; >  = false;
bool CullingEnable    < string UIName = "CullingEnable"; >    = true;

// Legacy W3X compatibility declarations (unused)
float ReflectionGamma   < string UIName = "ReflectionGamma(LegacyUnused)"; > = 1.3;
bool  UseSmoothSkinning < string UIName = "UseSmoothSkinning(LegacyUnused)"; > = false;
int   MipLevels         < string UIName = "MipLevels(LegacyUnused)"; int UIMin = 1; > = 8;

// ============================================================================
// Vertex & Pixel Shaders (Single Return, Zero Loops, Max 9 Safe)
// ============================================================================

struct VSInputMiragePV
{
    float4 position  : POSITION;
    float2 texcoord0 : TEXCOORD0;
};

struct VSOutputMiragePV
{
    float4 Position : POSITION;
    float4 TexCoord : TEXCOORD0; // xy: uv0, zw: scrolled StealthMaskTexture UV
    float3 WorldPE  : TEXCOORD1;
};

VSOutputMiragePV VS_MiragePreview(VSInputMiragePV i)
{
    VSOutputMiragePV Out;
    float3 worldPos = mul(i.position, MAXworld).xyz;
    Out.Position    = mul(i.position, MAXwvp);
    Out.TexCoord    = float4(
        i.texcoord0,
        i.texcoord0 * MaskTexCoordTransform.xy + frac(MaskTexCoordTransform.zw * Time)
    );
    Out.WorldPE     = worldPos - GetPreviewEyePos();
    return Out;
}

float4 PS_MiragePreview(VSOutputMiragePV i) : COLOR
{
    float4 dif = tex2D(DiffuseTextureSampler, i.TexCoord.xy);
    float4 spm = tex2D(SpecMapSampler, i.TexCoord.xy);

    // Unconditional ddx/ddy cheap facet Fresnel (safe against degenerate triangles)
    float  v2          = max(dot(i.WorldPE, i.WorldPE), 1.0e-4);
    float3 ddxV        = ddx(i.WorldPE);
    float3 ddyV        = ddy(i.WorldPE);
    float  surfScaleSq = max(dot(ddxV, ddxV) + dot(ddyV, ddyV), 1.0e-6);
    float2 gradV2      = float2(ddx(v2), ddy(v2));
    float  fresnel     = saturate(dot(gradV2, gradV2) / (4.0 * v2 * surfScaleSq));

    // Dynamic stealth glow (matches HLSL/ObjectsPBR_Mirage.FX)
    float  pulseT      = abs(frac(Time / max(EdgeColorTransitionInterval, 1.0 / 64.0)) * 2.0 - 1.0);
    float4 edgeCol     = lerp(
        float4(EdgeColor1.rgb * EdgeColor1.rgb, EdgeColor1.a),
        float4(EdgeColor2.rgb * EdgeColor2.rgb, EdgeColor2.a),
        pulseT
    );
    float  maskLin     = tex2D(StealthMaskTextureSampler, i.TexCoord.zw).r;
    maskLin           *= maskLin;
    float3 mirageRgb   = edgeCol.rgb * (1.0 + fresnel * 3.0) + maskLin;
    float  mirageAlpha = saturate((edgeCol.a * (1.0 + fresnel * 2.0) + maskLin) * saturate(PV_OpacityOverride * 8.0 - 0.5));

    // Unlit opaque fallback when PV_OpacityOverride >= 0.985
    float3 baseSrgb    = dif.rgb * lerp(float3(1.0, 1.0, 1.0), GetPreviewFactionColor() * OBJ_FACTION_COLOR_BOOST, spm.b);
    float3 baseLin     = baseSrgb * baseSrgb;
    float  emissiveM   = ((EmissiveMultiplier < 0.0) ? (1.0 - spm.a) : (spm.a));
    float3 opaqueLin   = baseLin * (1.0 + emissiveM * abs(EmissiveMultiplier));

    bool   isStealth   = (PV_OpacityOverride < MIRAGE_OPAQUE_THRESHOLD);
    float3 outLin      = ((isStealth) ? (mirageRgb) : (opaqueLin));
    float  outAlpha    = ((isStealth) ? (mirageAlpha) : (1.0));
    if (AlphaTestEnable && !isStealth)
    {
        clip(dif.a - COMMON_ALPHA_CUTOUT_REF);
    }

    return float4(ApplyPreviewOutputTransform(outLin), outAlpha);
}

// ============================================================================
// Single Preview Technique
// ============================================================================

technique Default
{
    pass p0
    {
        VertexShader     = compile vs_3_0 VS_MiragePreview();
        PixelShader      = compile ps_3_0 PS_MiragePreview();
        ZEnable          = true;
        ZFunc            = LessEqual;
        ZWriteEnable     = (PV_OpacityOverride >= 0.985);
        CullMode         = (CullingEnable ? 2 : 1);
        AlphaTestEnable  = false;
        AlphaBlendEnable = true;
        SrcBlend         = SrcAlpha;
        DestBlend        = InvSrcAlpha;
    }
}
