/* ============================================================================
ObjectsAllied.fx — 3ds Max 9 & 2023 Forward Preview for Allied/Faction Objects
[ALLOW_INCLUDE: NO - Standalone 3ds Max Preview FX]

- Purpose:
  Forward-rendering viewport preview mimicking ObjectsAllied.FX (DeferredObjectBuilding.fxh)
  while exporting exact W3X material parameters (DiffuseTexture, EnvMult, SpecMap, NormalMap).
- Source References (zero cross-includes with main deferred workspace):
  * Material params, TBN sign negation, SpecMap mapping : ObjectsAllied.FX, DeferredObjectBuilding.fxh
  * Denoised faction mask, normal decoding              : DeferredUtil.fxh
  * Sun/ambient/IBL & output transform                  : DeferredSunAmbient.FX, PostFX_LookupTable.FX
  * Max 9/2023 bindings & PV_SwapTangentXY              : FXFXH/COMMON.FXH, FXFXH/PBRobj.fxh
- Compatibility:
  * Rigid matrix transform only (no bone skinning, no vertex color multiply).
  * Max 9 safe: zero loops, zero early returns, safe normalization.
  * Max 2023 safe: TextureColorSpace="Linear" and SRGBTexture=false on all samplers.
============================================================================ */

#include "MaxPreviewCommon.fxh"

// ============================================================================
// Exportable Material Parameters (exact match to DeferredObjectBuilding.fxh)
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

float EnvMult
<
    string UIName   = "EnvMult(Reflection)";
    string UIWidget = "Slider";
    float  UIMin    = 0.0;
    float  UIMax    = 1.0;
    float  UIStep   = 0.01;
> = 1.0;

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

// ============================================================================
// Vertex & Pixel Shaders
// ============================================================================

struct VSInputObjAllied
{
    float4 position  : POSITION;
    float4 normal    : NORMAL;
    float4 tangent   : TANGENT;
    float4 binormal  : BINORMAL;
    float2 texcoord0 : TEXCOORD0;
};

struct VSOutputObjAllied
{
    float4 Position  : POSITION;
    float2 TexCoord0 : TEXCOORD0;
    float3 WorldPos  : TEXCOORD1;
    float3 WorldN    : TEXCOORD2;
    float3 WorldT    : TEXCOORD3;
    float3 WorldB    : TEXCOORD4;
};

VSOutputObjAllied VS_ObjAlliedPreview(VSInputObjAllied i)
{
    VSOutputObjAllied Out;

    float3 maxTangent  = (PV_SwapTangentXY) ? (i.binormal.xyz) : (i.tangent.xyz);
    float3 maxBinormal = (PV_SwapTangentXY) ? (i.tangent.xyz)  : (i.binormal.xyz);

    Out.Position  = mul(i.position, MAXwvp);
    Out.TexCoord0 = i.texcoord0;
    Out.WorldPos  = mul(i.position, MAXworld).xyz;
    // Negated tangent & binormal matching DeferredObjectBuilding.fxh TBN sign convention
    Out.WorldN    = SafeNormalize(mul(i.normal.xyz, (float3x3)MAXworld), float3(0.0, 0.0, 1.0));
    Out.WorldT    = SafeNormalize(-mul(maxTangent,  (float3x3)MAXworld), float3(1.0, 0.0, 0.0));
    Out.WorldB    = SafeNormalize(-mul(maxBinormal, (float3x3)MAXworld), float3(0.0, 1.0, 0.0));
    return Out;
}

float4 PS_ObjAlliedPreview(VSOutputObjAllied i) : COLOR
{
    float4 dif = tex2D(DiffuseTextureSampler, i.TexCoord0);
    float4 spm = tex2D(SpecMapSampler,        i.TexCoord0);
    float4 nrm = tex2D(NormalMapSampler,      i.TexCoord0);

    float outAlpha = dif.a * PV_OpacityOverride;
    clip(outAlpha - COMMON_ALPHA_CUTOUT_REF);

    // Denoised faction mask (Ref: DeferredUtil.fxh, DeferredObjectBuilding.fxh)
    float3 baseSrgb = ComputeBaseColorSrgbSmoothMask(
        dif.rgb,
        GetPreviewFactionColor() * OBJ_FACTION_COLOR_BOOST,
        spm.b,
        OBJ_FACTION_MASK_THRESHOLD
    );

    // MapObjSpecMapToGBuffer (Ref: DeferredObjectBuilding.fxh: roughness from spm.r only; EnvMult scales spm.g)
    float perceptualRoughness = BackDerivePerceptualRoughness(spm.r);
    float metalness           = saturate(spm.g * EnvMult);
    float linearRoughness     = clamp(perceptualRoughness * perceptualRoughness, 1.0 / 16.0, 1.0);
    float specularity         = ComputePreviewSpecularity(baseSrgb, metalness, perceptualRoughness, 1.0);

    float3 worldNormal = ComputePreviewWorldNormal(nrm, i.WorldN, i.WorldT, i.WorldB, OBJ_BUMP_SCALE);
    float3 viewDir     = SafeNormalize(GetPreviewEyePos() - i.WorldPos, float3(0.0, 0.0, 1.0));
    float3 litLinear   = EvaluateDeferredLikeLighting(
        baseSrgb, worldNormal, i.WorldPos, viewDir, specularity, metalness, linearRoughness, false
    );

    return float4(ApplyPreviewOutputTransform(litLinear), saturate(outAlpha));
}

// ============================================================================
// Single Preview Technique
// ============================================================================

technique Default
{
    pass P0
    {
        VertexShader     = compile vs_3_0 VS_ObjAlliedPreview();
        PixelShader      = compile ps_3_0 PS_ObjAlliedPreview();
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
