/* ============================================================================
ObjectsPBR.fx — 3ds Max 9 & 2023 Forward Preview for Community Standard PBR Objects
[ALLOW_INCLUDE: NO - Standalone 3ds Max Preview FX]

- Purpose:
  Forward-rendering viewport preview mimicking ObjectsPBR.FX (MatID == 3 / Community PBR)
  while exporting exact W3X material parameters (DiffuseTexture, SpecMap, NormalMap,
  BumpScale, MinRoughness, EmissiveMultiplier, AlphaTestEnable).
- Source References (zero cross-includes with main deferred workspace):
  * Material params, reverse-derived specPeak, Bayer dither, emissive : ObjectsPBR.FX
  * Normal decoding, Bayer 4x4 helper                                 : DeferredUtil.fxh
  * Sun/ambient/IBL (isCommunityPBR=true) & output transform          : DeferredSunAmbient.FX, PostFX_LookupTable.FX
  * Max 9/2023 bindings & PV_SwapTangentXY                            : FXFXH/COMMON.FXH, FXFXH/PBRobj.fxh
- Compatibility:
  * Rigid matrix transform only (no bone skinning, no vertex color multiply).
  * Max 9 safe: zero loops, zero early returns, safe normalization.
  * Max 2023 safe: TextureColorSpace="Linear" and SRGBTexture=false on all samplers.
============================================================================ */

#include "MaxPreviewCommon.fxh"

static const float PBR_SPEC_PEAK_SRGB_SCALE = 0.35; // Ref: ObjectsPBR.FX parabolic lobe hemisphere integral
static const float PBR_DIELECTRIC_F0_SRGB   = 0.5;  // Ref: ObjectsPBR.FX smooth dielectric sRGB F0

// ============================================================================
// Exportable Material Parameters (exact match to ObjectsPBR.FX)
// ============================================================================

texture DiffuseTexture
<
    string UIName            = "(BASE)DiffuseTexture";
    string ResourceMapType   = "Normal";
    string TextureColorSpace = "Linear";
>;
sampler2D DiffuseTextureSampler
<
    string Texture = "DiffuseTexture";
> = sampler_state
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

texture SpecMap
<
    string UIName            = "(SPM)SpecMap";
    string ResourceMapType   = "Normal";
    string TextureColorSpace = "Linear";
>;
sampler2D SpecMapSampler
<
    string Texture = "SpecMap";
> = sampler_state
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

texture NormalMap : NormalMap
<
    string UIName            = "(NRM)NormalMap";
    string ResourceMapType   = "Normal";
    string TextureColorSpace = "Linear";
>;
sampler2D NormalMapSampler
<
    string Texture = "NormalMap";
> = sampler_state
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

float BumpScale
<
    string UIName   = "BumpScale(NRM)";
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
> = 0.0;

bool AlphaTestEnable
<
    string UIName = "AlphaTestEnable";
> = false;

// ============================================================================
// Vertex & Pixel Shaders
// ============================================================================

struct VSInputObjPBR
{
    float4 position  : POSITION;
    float4 normal    : NORMAL;
    float4 tangent   : TANGENT;
    float4 binormal  : BINORMAL;
    float2 texcoord0 : TEXCOORD0;
};

struct VSOutputObjPBR
{
    float4 Position  : POSITION;
    float2 TexCoord0 : TEXCOORD0;
    float3 WorldPos  : TEXCOORD1;
    float3 WorldN    : TEXCOORD2;
    float3 WorldT    : TEXCOORD3;
    float3 WorldB    : TEXCOORD4;
};

VSOutputObjPBR VS_ObjPBRPreview(VSInputObjPBR i)
{
    VSOutputObjPBR Out;

    float3 maxTangent  = (PV_SwapTangentXY) ? (i.binormal.xyz) : (i.tangent.xyz);
    float3 maxBinormal = (PV_SwapTangentXY) ? (i.tangent.xyz)  : (i.binormal.xyz);

    Out.Position  = mul(i.position, MAXwvp);
    Out.TexCoord0 = i.texcoord0;
    Out.WorldPos  = mul(i.position, MAXworld).xyz;
    // Negated tangent & binormal matching ObjectsPBR.FX TBN sign convention
    Out.WorldN    = SafeNormalize(mul(i.normal.xyz, (float3x3)MAXworld), float3(0.0, 0.0, 1.0));
    Out.WorldT    = SafeNormalize(-mul(maxTangent,  (float3x3)MAXworld), float3(1.0, 0.0, 0.0));
    Out.WorldB    = SafeNormalize(-mul(maxBinormal, (float3x3)MAXworld), float3(0.0, 1.0, 0.0));
    return Out;
}

float4 PS_ObjPBRPreview(VSOutputObjPBR i, float2 vpos : VPOS) : COLOR
{
    float4 dif = tex2D(DiffuseTextureSampler, i.TexCoord0);
    float4 spm = tex2D(SpecMapSampler,        i.TexCoord0);
    float4 nrm = tex2D(NormalMapSampler,      i.TexCoord0);

    float outAlpha = dif.a * PV_OpacityOverride;
    if (AlphaTestEnable)
    {
        clip(outAlpha - ComputeBayer4x4(vpos)); // Ref: ObjectsPBR.FX 4x4 ordered Bayer dither
    }

    // Standard linear faction tint lerp (no mask threshold denoising, Ref: ObjectsPBR.FX)
    float3 baseSrgb = dif.rgb * lerp(
        float3(1.0, 1.0, 1.0),
        GetPreviewFactionColor() * OBJ_FACTION_COLOR_BOOST,
        spm.b
    );

    float3 worldNormal = ComputePreviewWorldNormal(nrm, i.WorldN, i.WorldT, i.WorldB, BumpScale);
    float3 viewDir     = SafeNormalize(GetPreviewEyePos() - i.WorldPos, float3(0.0, 0.0, 1.0));

    // Exact ObjectsPBR.FX roughness & reverse-derived specularity calculation
    float perceptualRoughness = lerp(1.0, MinRoughness, spm.r);
    float linearRoughness     = max(perceptualRoughness * perceptualRoughness, 1.0 / 256.0);
    float metalness           = spm.g;
    float baseSpecSrgb        = PBR_SPEC_PEAK_SRGB_SCALE / linearRoughness;
    float dielectricF0        = PBR_DIELECTRIC_F0_SRGB * (1.0 - perceptualRoughness);
    float metalLumaSrgb       = saturate(dot(baseSrgb, COMMON_LUMA_WEIGHT));
    float specularity         = baseSpecSrgb * lerp(dielectricF0, metalLumaSrgb, metalness);

    float3 litLinear = EvaluateDeferredLikeLighting(
        baseSrgb, worldNormal, i.WorldPos, viewDir, specularity, metalness, linearRoughness, true
    );

    // Optional linear emissive (negative EmissiveMultiplier inverts SpecMap.a, Ref: ObjectsPBR.FX)
    float  emissiveMask   = (EmissiveMultiplier < 0.0) ? (1.0 - spm.a) : (spm.a);
    float3 emissiveLinear = (baseSrgb * baseSrgb) * (emissiveMask * abs(EmissiveMultiplier));

    return float4(ApplyPreviewOutputTransform(litLinear + emissiveLinear), saturate(outAlpha));
}

// ============================================================================
// Single Preview Technique
// ============================================================================

technique Default
{
    pass P0
    {
        VertexShader     = compile vs_3_0 VS_ObjPBRPreview();
        PixelShader      = compile ps_3_0 PS_ObjPBRPreview();
        FillMode         = SOLID;
        ZEnable          = true;
        ZFunc            = LessEqual;
        ZWriteEnable     = true;
        CullMode         = CW;
        AlphaTestEnable  = false;
        AlphaBlendEnable = (PV_OpacityOverride < 0.99);
        SrcBlend         = SrcAlpha;
        DestBlend        = InvSrcAlpha;
    }
}
