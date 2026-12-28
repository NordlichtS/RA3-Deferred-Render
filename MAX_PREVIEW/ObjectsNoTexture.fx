/* ============================================================================
ObjectsNoTexture.fx — 3ds Max 9 & 2023 Forward Preview for Textureless PBR Objects
[ALLOW_INCLUDE: NO - Standalone 3ds Max Preview FX]

- Purpose:
  Forward-rendering viewport preview mimicking ObjectsNoTexture.FX (MatID == 3, zero textures)
  while exporting exact W3X material parameters.
- Source References (zero cross-includes with main deferred workspace):
  * Material params, GetEffectiveColors, FacetNormal, specularity : ObjectsNoTexture.FX
  * Sun/ambient/IBL (isCommunityPBR=true) & output transform      : DeferredSunAmbient.FX, PostFX_LookupTable.FX
  * Max 9/2023 bindings                                           : FXFXH/COMMON.FXH
- Compatibility:
  * Rigid matrix transform only (no bone skinning, no vertex color multiply).
  * Max 9 safe: zero loops, zero early returns, ddx()/ddy() evaluated unconditionally.
============================================================================ */

#define MAX_PREVIEW_NO_TANGENT
#include "MaxPreviewCommon.fxh"

static const float PBR_SPEC_PEAK_SRGB_SCALE = 0.35;        // Ref: ObjectsNoTexture.FX
static const float PBR_MIN_LINEAR_ROUGHNESS = 1.0 / 256.0; // Ref: ObjectsNoTexture.FX

// ============================================================================
// Exportable Material Parameters (exact match to ObjectsNoTexture.FX)
// ============================================================================

float3 ColorDiffuse
<
    string UIName   = "ColorDiffuse";
    string UIWidget = "Color";
> = float3(1.0, 1.0, 1.0);

float3 ColorEmissive
<
    string UIName   = "ColorEmissive";
    string UIWidget = "Color";
> = float3(0.0, 0.0, 0.0);

float MinRoughness
<
    string UIName   = "MinRoughness";
    string UIWidget = "Slider";
    float  UIMin    = 0.0;
    float  UIMax    = 1.0;
    float  UIStep   = 0.01;
> = 0.2;

float Metalness
<
    string UIName   = "Metalness";
    string UIWidget = "Slider";
    float  UIMin    = 0.0;
    float  UIMax    = 1.0;
    float  UIStep   = 0.01;
> = 0.0;

// Reserved tunable parameter: intentionally unused in math (matches ObjectsNoTexture.FX)
float FresnelMult
<
    string UIName   = "FresnelMult";
    string UIWidget = "Slider";
    float  UIMin    = 0.0;
    float  UIMax    = 1.0;
    float  UIStep   = 0.01;
> = 1.0;

float SpecularMult
<
    string UIName   = "SpecularMult";
    string UIWidget = "Slider";
    float  UIMin    = 0.0;
    float  UIMax    = 4.0;
    float  UIStep   = 0.05;
> = 1.0;

bool FacetNormal
<
    string UIName = "FacetNormal";
> = false;

bool DeferredLightPass
<
    string UIName = "DeferredLightPass";
> = true;

bool UseRecolorColors
<
    string UIName = "UseRecolorColors";
> = false;

bool AlphaTestEnable
<
    string UIName = "AlphaTestEnable";
> = false;

bool CullingEnable
<
    string UIName = "CullingEnable";
> = true;

bool DepthWriteEnable
<
    string UIWidget = "None";
> = true;

// ============================================================================
// Vertex & Pixel Shaders
// ============================================================================

struct VSInputObjNoTex
{
    float4 position : POSITION;
    float4 normal   : NORMAL;
};

struct VSOutputObjNoTex
{
    float4 Position : POSITION;
    float3 WorldPos : TEXCOORD0;
    float3 WorldPE  : TEXCOORD1;
    float3 WorldN   : TEXCOORD2;
};

VSOutputObjNoTex VS_ObjNoTexPreview(VSInputObjNoTex i)
{
    VSOutputObjNoTex Out;
    float3 worldPos = mul(i.position, MAXworld).xyz;
    Out.Position    = mul(i.position, MAXwvp);
    Out.WorldPos    = worldPos;
    Out.WorldPE     = worldPos - GetPreviewEyePos();
    Out.WorldN      = SafeNormalize(mul(i.normal.xyz, (float3x3)MAXworld), float3(0.0, 0.0, 1.0));
    return Out;
}

float4 PS_ObjNoTexPreview(VSOutputObjNoTex i) : COLOR
{
    // Unconditional screen-space derivatives BEFORE any branch (Max 9 safe)
    float3 flatN   = SafeNormalize(cross(ddy(i.WorldPE), ddx(i.WorldPE)), float3(0.0, 0.0, 1.0));
    float3 smoothN = SafeNormalize(i.WorldN, float3(0.0, 0.0, 1.0));

    float3 worldNormal = (FacetNormal) ? (flatN) : (smoothN);
    if (FacetNormal || (!CullingEnable))
    {
        worldNormal = (dot(worldNormal, -i.WorldPE) < 0.0) ? (-worldNormal) : (worldNormal);
    }

    // Effective colors: bare PV_RecolorColor (no boost), raw unlinearized ColorEmissive (Ref: ObjectsNoTexture.FX)
    float3 baseSrgb = ColorDiffuse;
    float3 emissive = ColorEmissive;
    if (UseRecolorColors)
    {
        baseSrgb = dot(ColorDiffuse,  COMMON_LUMA_WEIGHT) * PV_RecolorColor;
        emissive = dot(ColorEmissive, COMMON_LUMA_WEIGHT) * PV_RecolorColor;
    }

    float linearRoughness = max(MinRoughness * MinRoughness, PBR_MIN_LINEAR_ROUGHNESS);
    float specularity     = (PBR_SPEC_PEAK_SRGB_SCALE / linearRoughness) * SpecularMult;
    float3 viewDir        = SafeNormalize(-i.WorldPE, float3(0.0, 0.0, 1.0));

    float3 litLinear = EvaluateDeferredLikeLighting(
        baseSrgb, worldNormal, i.WorldPos, viewDir, specularity, Metalness, linearRoughness, true
    );
    float3 activeEmissive = (DeferredLightPass) ? (emissive) : (float3(0.0, 0.0, 0.0));

    return float4(ApplyPreviewOutputTransform(litLinear + activeEmissive), saturate(PV_OpacityOverride));
}

// ============================================================================
// Single Preview Technique
// ============================================================================

technique Default
{
    pass P0
    {
        VertexShader     = compile vs_3_0 VS_ObjNoTexPreview();
        PixelShader      = compile ps_3_0 PS_ObjNoTexPreview();
        FillMode         = SOLID;
        ZEnable          = true;
        ZFunc            = LessEqual;
        ZWriteEnable     = (DepthWriteEnable);
        CullMode         = (CullingEnable ? 2 : 1); // 2=D3DCULL_CW, 1=D3DCULL_NONE
        AlphaTestEnable  = (AlphaTestEnable);
        AlphaFunc        = GreaterEqual;
        AlphaRef         = 0x60;
        AlphaBlendEnable = (PV_OpacityOverride < 0.99);
        SrcBlend         = SrcAlpha;
        DestBlend        = InvSrcAlpha;
    }
}
