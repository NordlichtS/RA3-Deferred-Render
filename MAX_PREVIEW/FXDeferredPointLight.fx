/* ============================================================================
FXDeferredPointLight.fx — 3ds Max 9 & 2023 Wireframe Radius Preview
[ALLOW_INCLUDE: NO - Standalone 3ds Max Preview FX]

- Purpose:
  Non-shaded wireframe sphere preview visualizing OuterRadius (light volume) and
  InnerRadius (WaterReflection glow orb) relative to the standard radius-4.0 mesh,
  while exporting exact W3X material parameters for FXDeferredPointLight.FX.
- Source References (zero cross-includes with main deferred workspace):
  * Material params, radius-4.0 scale, linear color math : FXDeferredPointLight.FX
  * Wireframe MAXPREV convention                         : FXFXH/FXdeferredpointlight.FX
- Compatibility:
  * Rigid matrix transform only (no bone skinning).
  * Max 9 safe: zero loops, zero early returns.
============================================================================ */

#define MAX_PREVIEW_NO_TANGENT
#define MAX_PREVIEW_NO_SCENE_LIGHTS
#include "MaxPreviewCommon.fxh"

static const float LOCAL_LIGHT_INV_BASE_RADIUS = 1.0 / 4.0; // Ref: FXDeferredPointLight.FX baseline sphere radius 4.0

// ============================================================================
// Exportable Material Parameters (exact match to FXDeferredPointLight.FX)
// ============================================================================

float3 ColorEmissive
<
    string UIName   = "ColorEmissive";
    string UIWidget = "Color";
> = float3(1.0, 1.0, 1.0);

float HDRMultiplier
<
    string UIName   = "HDRMultiplier";
    string UIWidget = "Slider";
    float  UIMin    = 0.0;
    float  UIMax    = 64.0;
> = 1.0;

float InnerRadius
<
    string UIName   = "InnerRadius(ReflectionOrb)";
    string UIWidget = "Slider";
    float  UIMin    = 0.0;
    float  UIMax    = 500.0;
> = 12.0;

float OuterRadius
<
    string UIName   = "OuterRadius(LightRange)";
    string UIWidget = "Slider";
    float  UIMin    = 1.0;
    float  UIMax    = 1000.0;
> = 100.0;

bool UseRecolorColors
<
    string UIName = "UseRecolorColors(HouseColor)";
> = false;

int DetailLevel
<
    string UIName = "DetailLevel(0=debug/1=cheap/2=lambert/3=spec/4=pbr)";
    int    UIMin  = 0;
    int    UIMax  = 4;
> = 3;

// ============================================================================
// Preview-Only Toggle (never exported)
// ============================================================================

bool PV_ShowInnerRadius
<
    string UIName      = "PV_ShowInnerRadius";
    bool   ExportValue = false;
> = true;

// ============================================================================
// Shared Helper, Vertex & Pixel Shaders
// ============================================================================

// Mirrors ComputeLightColorLinear in FXDeferredPointLight.FX
float3 ComputePreviewLightColorLinear()
{
    float3 linearColor = ColorEmissive * ColorEmissive;
    if (UseRecolorColors)
    {
        linearColor = dot(linearColor, COMMON_LUMA_WEIGHT) * (PV_RecolorColor * PV_RecolorColor);
    }
    return linearColor * (HDRMultiplier * PV_OpacityOverride);
}

float4 VS_PointLightOuter(float3 Position : POSITION) : POSITION
{
    float4 scaledPos = float4(Position * (OuterRadius * LOCAL_LIGHT_INV_BASE_RADIUS), 1.0);
    return mul(scaledPos, MAXwvp);
}

float4 VS_PointLightInner(float3 Position : POSITION) : POSITION
{
    bool   showOrb   = (PV_ShowInnerRadius && (InnerRadius > 0.0));
    float4 scaledPos = float4(Position * (InnerRadius * LOCAL_LIGHT_INV_BASE_RADIUS), 1.0);
    float4 clipPos   = mul(scaledPos, MAXwvp);
    return (showOrb) ? (clipPos) : (float4(0.0, 0.0, -2.0, 1.0));
}

float4 PS_PointLightOuter() : COLOR
{
    float3 outColor = ApplyPreviewOutputTransform(ComputePreviewLightColorLinear());
    return float4(outColor, 1.0);
}

float4 PS_PointLightInner() : COLOR
{
    // Slightly dimmer warm tint so InnerRadius wireframe is visually distinct from OuterRadius
    float3 innerLinear = ComputePreviewLightColorLinear() * float3(0.5, 0.5, 0.5);
    float3 outColor    = ApplyPreviewOutputTransform(innerLinear);
    return float4(outColor, 1.0);
}

// ============================================================================
// Single Preview Technique (Pass 0 = OuterRadius, Pass 1 = InnerRadius)
// ============================================================================

technique Default
{
    pass pOuter
    {
        VertexShader     = compile vs_3_0 VS_PointLightOuter();
        PixelShader      = compile ps_3_0 PS_PointLightOuter();
        FillMode         = WIREFRAME;
        ZEnable          = true;
        ZFunc            = LessEqual;
        ZWriteEnable     = true;
        CullMode         = None;
        AlphaTestEnable  = false;
        AlphaBlendEnable = false;
    }

    pass pInner
    {
        VertexShader     = compile vs_3_0 VS_PointLightInner();
        PixelShader      = compile ps_3_0 PS_PointLightInner();
        FillMode         = WIREFRAME;
        ZEnable          = true;
        ZFunc            = LessEqual;
        ZWriteEnable     = false;
        CullMode         = None;
        AlphaTestEnable  = false;
        AlphaBlendEnable = true;
        SrcBlend         = One;
        DestBlend        = One;
    }
}
