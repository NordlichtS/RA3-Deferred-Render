/* ============================================================================
Occlusion.FX — Behind-Building Unit Occlusion Tint (SM 3.0, Gamma 2.0)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  Marks occluded unit silhouettes in Stencil (_ClearStencil) and tints them
  with WW3D.FlatColor (_FillColor) onto FrameRenderTarget.
- Completed:
  * Upgraded to vs_3_0 / ps_3_0 with explicit FillMode = SOLID, AlphaTestEnable,
    and ColorWriteEnable = 7 on _FillColor (preserving FrameRenderTarget.a).
  * Converted WW3D.FlatColor.rgb from sRGB to Gamma 2.0 linear.
- Planned:
  * None.
- Caveats:
  * StencilMask, StencilWriteMask, and StencilRef are overridden at runtime
    by C++ renderBehindBuildingMarkers.
============================================================================ */

#define SPECIAL_SAS_HEADER
#define FORBID_FACTION_COLOR
#include "COMMON.FXH"

int _SasGlobal : SasGlobal
<
    string UIWidget = "None";
    int3 SasVersion = int3(1, 0, 0);
    int MaxSupportedInstancingMode = 1;
    int MaxLocalLights = 0;
> = 0;

// ============================================================================
// SAS Parameters & Shaders (SM 3.0)
// ============================================================================

float4 FlatColor
<
    string UIWidget = "None";
    string SasBindAddress = "WW3D.FlatColor";
> = float4(0.0, 0.0, 0.0, 0.0);

float4 VS_Occlusion(float3 Position : POSITION) : POSITION
{
    return float4(Position, 1.0);
}

float4 PS_Occlusion(void) : COLOR
{
    return float4(FlatColor.rgb * FlatColor.rgb, FlatColor.a); // Gamma 2.0 sRGB -> linear
}

// ============================================================================
// Techniques (_ClearStencil, _FillColor)
// ============================================================================

technique _ClearStencil
{
    pass P0
    {
        VertexShader     = compile vs_3_0 VS_Occlusion();
        PixelShader      = compile ps_3_0 PS_Occlusion();
        FillMode         = SOLID;
        ColorWriteEnable = 0;
        ZEnable          = true;
        ZFunc            = Never;
        ZWriteEnable     = false;
        CullMode         = None;
        StencilEnable    = true;
        StencilFunc      = Less;
        StencilPass      = Replace;
        StencilZFail     = Replace;
        StencilFail      = Zero;
        StencilMask      = 0; // Overridden by C++
        StencilWriteMask = 0; // Overridden by C++
        StencilRef       = 0; // Overridden by C++
        AlphaBlendEnable = false;
        AlphaTestEnable  = false;
    }
}

technique _FillColor
{
    pass P0
    {
        VertexShader     = compile vs_3_0 VS_Occlusion();
        PixelShader      = compile ps_3_0 PS_Occlusion();
        FillMode         = SOLID;
        ColorWriteEnable = 7;
        ZEnable          = false;
        ZWriteEnable     = false;
        CullMode         = None;
        StencilEnable    = true;
        StencilFunc      = Equal;
        StencilPass      = Keep;
        StencilZFail     = Keep;
        StencilFail      = Keep;
        StencilWriteMask = 0xffffffff;
        AlphaBlendEnable = true;
        SrcBlend         = SrcAlpha;
        DestBlend        = InvSrcAlpha;
        AlphaTestEnable  = false;
    }
}
