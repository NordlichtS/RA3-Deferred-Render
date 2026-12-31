/* ============================================================================
BasicW3D.fx — 3ds Max 9 & 2023 Forward Preview for BasicW3D Material
[ALLOW_INCLUDE: NO - Standalone 3ds Max Preview FX]

- Purpose:
  Forward-rendering viewport preview mimicking BasicW3D.FX (DeferredBasicW3D.fxh with
  opt-in UseRecolorColors desaturated tinting via Texture_0.a) while exporting exact
  W3X material parameters.
- Source References (zero cross-includes with main deferred workspace):
  * Material params, BlendMode routing, recolor rule    : BasicW3D.FX, DeferredBasicW3D.fxh
  * Sun/ambient/IBL & output transform                  : DeferredSunAmbient.FX, PostFX_LookupTable.FX
  * Max 9/2023 bindings                                 : FXFXH/COMMON.FXH
- Compatibility:
  * Rigid matrix transform only (no bone skinning, no vertex color multiply).
  * Max 9 safe: zero loops, zero early returns, safe normalization.
  * Max 2023 safe: TextureColorSpace="Linear" and SRGBTexture=false on Texture_0Sampler.
============================================================================ */

#define MAX_PREVIEW_NO_TANGENT
#include "MaxPreviewCommon.fxh"

// ============================================================================
// Exportable Material Parameters (exact match to DeferredBasicW3D.fxh)
// ============================================================================

float3 ColorAmbient
<
    string UIName   = "ColorAmbient";
    string UIWidget = "Color";
> = float3(1.0, 1.0, 1.0);

float3 ColorDiffuse
<
    string UIName   = "ColorDiffuse";
    string UIWidget = "Color";
> = float3(1.0, 1.0, 1.0);

float3 ColorSpecular
<
    string UIName   = "ColorSpecular";
    string UIWidget = "Color";
> = float3(0.0, 0.0, 0.0);

float3 ColorEmissive
<
    string UIName   = "ColorEmissive";
    string UIWidget = "Color";
> = float3(0.0, 0.0, 0.0);

/* Shininess disabled: roughness is back-derived from ColorSpecular (Ref: DeferredBasicW3D.fxh).
float Shininess
<
    string UIName   = "Shininess";
    string UIWidget = "Slider";
    float  UIMin    = 0.0;
    float  UIMax    = 100.0;
> = 1.0;
*/

// Retained to match DeferredBasicW3D.fxh declaration (unused in BasicW3D.FX math)
float HDRMultiplier
<
    string UIName   = "HDRMultiplier";
    string UIWidget = "Slider";
    float  UIMin    = 0.0;
    float  UIMax    = 100.0;
> = 1.0;

bool UseRecolorColors
<
    string UIName = "UseRecolorColors(House Color)";
> = false;

bool DepthWriteEnable
<
    string UIName = "DepthWriteEnable";
> = true;

bool AlphaTestEnable
<
    string UIName = "AlphaTestEnable";
> = false;

bool CullingEnable
<
    string UIName = "CullingEnable";
> = true;

int BlendMode
<
    string UIName = "BlendMode(0=opaque/1=alpha/2=add)";
    int    UIMin  = 0;
    int    UIMax  = 3;
> = 0;

texture Texture_0
<
    string UIName            = "Texture_0";
    string ResourceMapType   = "Normal";
    string TextureColorSpace = "Linear";
>;
sampler2D Texture_0Sampler
<
    string Texture = "Texture_0";
> = sampler_state
{
    Texture       = <Texture_0>;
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

struct VSInputBasicW3D
{
    float4 position  : POSITION;
    float4 normal    : NORMAL;
    float2 texcoord0 : TEXCOORD0;
};

struct VSOutputBasicW3D
{
    float4 Position  : POSITION;
    float2 TexCoord0 : TEXCOORD0;
    float3 WorldPos  : TEXCOORD1;
    float3 WorldN    : TEXCOORD2;
};

VSOutputBasicW3D VS_BasicW3DPreview(VSInputBasicW3D i)
{
    VSOutputBasicW3D Out;
    float4 clipPos = mul(i.position, MAXwvp);
    Out.Position   = (BlendMode == 3) ? (float4(0.0, 0.0, -2.0, 1.0)) : (clipPos); // Hide reserved BlendMode == 3
    Out.TexCoord0  = i.texcoord0;
    Out.WorldPos   = mul(i.position, MAXworld).xyz;
    Out.WorldN     = SafeNormalize(mul(i.normal.xyz, (float3x3)MAXworld), float3(0.0, 0.0, 1.0));
    return Out;
}

float4 PS_BasicW3DPreview(VSOutputBasicW3D i, float2 vpos : VPOS) : COLOR
{
    float4 tex = tex2D(Texture_0Sampler, i.TexCoord0);

    // BasicW3D.FX: opt-in UseRecolorColors desaturates masked pixels before tinting
    bool   recolorActive = UseRecolorColors;
    float3 recolorSrgb   = lerp(
        tex.rgb,
        dot(tex.rgb, COMMON_LUMA_WEIGHT) * (PV_RecolorColor * OBJ_FACTION_COLOR_BOOST),
        tex.a
    );
    float3 baseSrgb = (recolorActive) ? (recolorSrgb) : (tex.rgb);
    float  texAlpha = (recolorActive) ? (1.0) : (tex.a);

    bool isDeferred = (BlendMode == 0) || ((BlendMode == 1) && DepthWriteEnable);
    bool isDither   = (BlendMode == 1) && DepthWriteEnable;

    if (isDither)
    {
        clip(texAlpha * PV_OpacityOverride - ComputeBayer4x4(vpos));
    }
    else if (isDeferred && recolorActive)
    {
        clip(PV_OpacityOverride - COMMON_ALPHA_CUTOUT_REF);
    }
    else if (AlphaTestEnable)
    {
        clip(texAlpha * PV_OpacityOverride - COMMON_ALPHA_CUTOUT_REF);
    }

    float3 worldNormal = SafeNormalize(i.WorldN, float3(0.0, 0.0, 1.0));
    float3 viewDir     = SafeNormalize(GetPreviewEyePos() - i.WorldPos, float3(0.0, 0.0, 1.0));

    // Deferred-like path (MapBasicW3DMaterialToGBuffer, Ref: DeferredBasicW3D.fxh)
    float  specSrgb            = sqrt(saturate(dot(ColorSpecular, COMMON_LUMA_WEIGHT)));
    float  perceptualRoughness = BackDerivePerceptualRoughness(specSrgb);
    float  linearRoughness     = perceptualRoughness * perceptualRoughness;
    float  specularity         = saturate(0.375 * specSrgb);
    float3 baseSrgbEff     = baseSrgb * sqrt(max(ColorDiffuse, 0.0));
    float3 baseLinear      = baseSrgb * baseSrgb;
    float3 deferredLit     = EvaluateDeferredLikeLighting(
        baseSrgbEff, worldNormal, i.WorldPos, viewDir, specularity, 0.0, linearRoughness, false
    ) + max(ColorEmissive * baseLinear, 0.0);

    // Forward path for (DW=0, BM=1) alpha and BM=2 additive (Ref: DeferredBasicW3D.fxh)
    float3 sunDir     = SafeNormalize(PV_SunlightDirection, float3(0.0, 0.0, 1.0));
    float3 accentAvg  = PV_AccentLightColor * (worldNormal.z * 0.5 + 0.5);
    float3 forwardLit = max(
        (ColorEmissive + PV_AmbientLightColor * ColorAmbient + accentAvg * ColorDiffuse
         + PV_SunlightColor * ColorDiffuse * saturate(dot(worldNormal, sunDir))) * baseLinear,
        0.0
    );

    float3 litLinear = (isDeferred) ? (deferredLit) : (forwardLit);
    float  outAlpha  = (isDeferred) ? (1.0) : (saturate(texAlpha * PV_OpacityOverride));
    return float4(ApplyPreviewOutputTransform(litLinear), outAlpha);
}

// ============================================================================
// Single Preview Technique
// ============================================================================

technique Default
{
    pass P0
    {
        VertexShader     = compile vs_3_0 VS_BasicW3DPreview();
        PixelShader      = compile ps_3_0 PS_BasicW3DPreview();
        FillMode         = SOLID;
        ZEnable          = true;
        ZFunc            = LessEqual;
        ZWriteEnable     = ((BlendMode == 2) ? false : DepthWriteEnable);
        CullMode         = (CullingEnable ? 2 : 1); // 2=D3DCULL_CW, 1=D3DCULL_NONE
        AlphaTestEnable  = false;
        AlphaBlendEnable = ((BlendMode == 2) || ((BlendMode == 1) && (!DepthWriteEnable)));
        SrcBlend         = ((BlendMode == 2) ? 2 : 5); // 2=D3DBLEND_ONE, 5=D3DBLEND_SRCALPHA
        DestBlend        = ((BlendMode == 2) ? 2 : 6); // 2=D3DBLEND_ONE, 6=D3DBLEND_INVSRCALPHA
    }
}
