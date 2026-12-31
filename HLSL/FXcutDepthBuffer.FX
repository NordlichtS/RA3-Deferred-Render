/* ============================================================================
FXcutDepthBuffer.FX — Strategy 0 Pit Cut & Water-Avoidance Stencil (SM 3.0)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  Cuts land pits into the D24S8 depth buffer and G-Buffer RT0..3 during G-Buffer
  generation (before Units/Structures) via dedicated RenderBin = "StaticSort_END",
  and supplies transient Stencil bit 2 (0x04) water-avoidance masks for
  DeferredUnderwater.FX and Ocean.FX / OceanNoVertexTexture.FX.
- Completed:
  * 0/1-bone VS skinning helper (min(NumJointsPerVertex, 1)).
  * Empty 0-pass Default technique at Index 0 to prevent un-overridden leakage.
  * MarkStencil (front CW, Z<=, CWE=0, set bit 2) & ClearStencil (zero bit 2 +
    ZFunc=NEVER state restore pass).
  * CutBackGBuffer (back CCW, Z>=, Stencil bit 2 == 4): pushes D24S8 & RT3,
    writes black RT0, matte non-sky RT1 (COMMON_MATID_GROUND_OBJECT), and inward
    flat face normal RT2 from screen derivatives to plug wall mesh gaps.
  * _CreateShadowMap (vs_2_0 / ps_2_0, 4-pass push + cleanup + state restore).
- Planned:
  * In-game verification: OQ-08 (selected pit building Outline bin check),
    shadow alignment, pit wall seams, flying unit occlusion, and water avoidance.
- Caveats:
  * NEVER use PixelShader = NULL with vs_3_0 (illegal in D3D9); always pair with
    1-slot ps_3_0 PS_Zero().
  * SCRAPE must unbind RT1..3 around MarkStencil/ClearStencil so ColorWriteEnable1..3
    remain 15.
  * OpacityOverride (c1) and other pSkipConstants globals are never used in pass
    state expressions.
============================================================================ */

#define SPECIAL_SAS_HEADER
#define FORBID_FACTION_COLOR
#include "DeferredUtil.fxh"

int _SasGlobal : SasGlobal
<
    string UIWidget = "None";
    int3 SasVersion = int3(1, 0, 0);
    string RenderBin = "StaticSort_END";
    int MaxSupportedInstancingMode = 1;
    int MaxLocalLights = 0;
> = 0;

// ============================================================================
// Vertex Transform Helper & Output Structs
// ============================================================================

// Transforms vertex position by 0-bone World matrix or 1-bone WorldBones skinning
float3 TransformCutVertex(float3 pos, float4 blendIndices, uniform bool hasSkin)
{
    if (hasSkin)
    {
        int    bi  = (int)floor(blendIndices.x) * 2;                     // Even-aligned bone pair index in WorldBones[128]
        float4 q   = WorldBones[bi];
        float4 off = WorldBones[bi + 1];
        return QuaternionRotateVector(q, pos) + off.xyz;
    }
    else
    {
        return mul(float4(pos, 1.0), World);
    }
}

struct VSOutCutBack
{
    float4 Position : POSITION;
    float3 WorldPE  : TEXCOORD0;
    float2 ClipZW   : TEXCOORD1;
};

struct VSOutCutShadow
{
    float4 Position : POSITION;
    float2 ClipZW   : TEXCOORD0;
};

// ============================================================================
// Vertex Shaders
// ============================================================================

float4 VS_CutPosOnly(
    float3       Position     : POSITION,
    float4       BlendIndices : BLENDINDICES,
    uniform bool hasSkin
) : POSITION
{
    float3 worldPos = TransformCutVertex(Position, BlendIndices, hasSkin);
    return mul(float4(worldPos, 1.0), ViewProjection);
}

VSOutCutBack VS_CutBackGBuffer(
    float3       Position     : POSITION,
    float4       BlendIndices : BLENDINDICES,
    uniform bool hasSkin
)
{
    VSOutCutBack Out;
    float3 worldPos = TransformCutVertex(Position, BlendIndices, hasSkin);
    Out.Position    = mul(float4(worldPos, 1.0), ViewProjection);
    Out.WorldPE     = worldPos - EyePosition;                            // Camera-relative ray for screen-derivative face normal
    Out.ClipZW      = Out.Position.zw;                                   // Preserve exact NDC depth for RT3
    return Out;
}

VSOutCutShadow VS_CutShadow(
    float3       Position     : POSITION,
    float4       BlendIndices : BLENDINDICES,
    uniform bool hasSkin
)
{
    VSOutCutShadow Out;
    float3 worldPos = TransformCutVertex(Position, BlendIndices, hasSkin);
    Out.Position    = mul(float4(worldPos, 1.0), ViewProjection);
    Out.ClipZW      = Out.Position.zw;
    return Out;
}

// ============================================================================
// Pixel Shaders
// ============================================================================

// Minimal 1-slot dummy PS for stencil-only / state-restore passes (vs_3_0 forbids PS = NULL)
float4 PS_Zero() : COLOR
{
    return float4(0, 0, 0, 0);
}

// Backface pit-wall G-Buffer fallback: black RT0, matte non-sky RT1, inward flat normal RT2, pushed RT3
GBufferMRTOut PS_CutGBufferBack(VSOutCutBack In)
{
    float3 flatN = normalize(cross(ddy(In.WorldPE), ddx(In.WorldPE)));   // Right-handed geometric face normal (no NORMAL stream)
    if (dot(flatN, -In.WorldPE) < 0.0)
    {
        flatN = -flatN;                                                  // Flip normal inward to face camera inside pit
    }

    float ndcDepth = saturate(In.ClipZW.x / In.ClipZW.y);
    return EncodeGBufferStandard(
        float3(0, 0, 0),
        float3(0, 0, 0),
        flatN,
        0.0,
        0.0,
        1.0,
        EncodeGBufferMatID(COMMON_MATID_GROUND_OBJECT),
        ndcDepth
    );
}

float4 PS_CutShadowBack(VSOutCutShadow In) : COLOR
{
    return (In.ClipZW.x / In.ClipZW.y);
}

// ============================================================================
// Shader Arrays, Expression Selectors & Techniques
// ============================================================================

int CutDepth_VSExpr()
{
    return min(NumJointsPerVertex, 1);
}

VertexShader VS_CutPos_Arr[2] =
{
    compile vs_3_0 VS_CutPosOnly(false),
    compile vs_3_0 VS_CutPosOnly(true)
};

VertexShader VS_CutBack_Arr[2] =
{
    compile vs_3_0 VS_CutBackGBuffer(false),
    compile vs_3_0 VS_CutBackGBuffer(true)
};

VertexShader VS_CutShadow_Arr[2] =
{
    compile vs_2_0 VS_CutShadow(false),
    compile vs_2_0 VS_CutShadow(true)
};

// Empty Default prevents accidental draw contamination if submitted without override
technique Default
{
}

technique MarkStencil
{
    pass P0
    {
        VertexShader     = VS_CutPos_Arr[ CutDepth_VSExpr() ];
        PixelShader      = compile ps_3_0 PS_Zero();
        FillMode         = SOLID;
        CullMode         = 2;
        ZEnable          = true;
        ZWriteEnable     = false;
        ZFunc            = 4;
        AlphaTestEnable  = false;
        AlphaBlendEnable = false;
        ColorWriteEnable = 0;
        StencilEnable    = true;
        StencilFunc      = Always;
        StencilPass      = Replace;
        StencilFail      = Keep;
        StencilZFail     = Keep;
        StencilRef       = 4;
        StencilMask      = 4;
        StencilWriteMask = 4;
    }
}

technique CutBackGBuffer
{
    pass P0
    {
        VertexShader     = VS_CutBack_Arr[ CutDepth_VSExpr() ];
        PixelShader      = compile ps_3_0 PS_CutGBufferBack();
        FillMode         = SOLID;
        CullMode         = 3;
        ZEnable          = true;
        ZWriteEnable     = true;
        ZFunc            = 7;
        AlphaTestEnable  = false;
        AlphaBlendEnable = false;
        ColorWriteEnable = 15;
        ColorWriteEnable1 = 15;
        ColorWriteEnable2 = 15;
        ColorWriteEnable3 = 15;
        StencilEnable    = true;
        StencilFunc      = Equal;
        StencilPass      = Keep;
        StencilFail      = Keep;
        StencilZFail     = Keep;
        StencilRef       = 4;
        StencilMask      = 4;
        StencilWriteMask = 0;
    }
}

technique ClearStencil
{
    pass P0
    {
        VertexShader     = VS_CutPos_Arr[ CutDepth_VSExpr() ];
        PixelShader      = compile ps_3_0 PS_Zero();
        FillMode         = SOLID;
        CullMode         = 2;
        ZEnable          = false;
        ZWriteEnable     = false;
        ZFunc            = 4;
        AlphaTestEnable  = false;
        AlphaBlendEnable = false;
        ColorWriteEnable = 0;
        StencilEnable    = true;
        StencilFunc      = Always;
        StencilPass      = Zero;
        StencilFail      = Keep;
        StencilZFail     = Keep;
        StencilRef       = 0;
        StencilMask      = 4;
        StencilWriteMask = 4;
    }

    // State-restore pass (ZFunc = NEVER -> 0 pixels pass; resets ColorWriteEnable and StencilEnable)
    pass P1
    {
        VertexShader     = VS_CutPos_Arr[ CutDepth_VSExpr() ];
        PixelShader      = compile ps_3_0 PS_Zero();
        FillMode         = SOLID;
        CullMode         = 2;
        ZEnable          = true;
        ZWriteEnable     = false;
        ZFunc            = 1;
        AlphaTestEnable  = false;
        AlphaBlendEnable = false;
        ColorWriteEnable = 15;
        StencilEnable    = false;
    }
}

technique _CreateShadowMap
{
    pass P0
    {
        VertexShader     = VS_CutShadow_Arr[ CutDepth_VSExpr() ];
        PixelShader      = compile ps_2_0 PS_Zero();
        FillMode         = SOLID;
        CullMode         = 2;
        ZEnable          = true;
        ZWriteEnable     = false;
        ZFunc            = 4;
        AlphaTestEnable  = false;
        AlphaBlendEnable = false;
        ColorWriteEnable = 0;
        StencilEnable    = true;
        StencilFunc      = Always;
        StencilPass      = Replace;
        StencilFail      = Keep;
        StencilZFail     = Keep;
        StencilRef       = 4;
        StencilMask      = 4;
        StencilWriteMask = 4;
    }

    pass P1
    {
        VertexShader     = VS_CutShadow_Arr[ CutDepth_VSExpr() ];
        PixelShader      = compile ps_2_0 PS_CutShadowBack();
        FillMode         = SOLID;
        CullMode         = 3;
        ZEnable          = true;
        ZWriteEnable     = true;
        ZFunc            = 7;
        AlphaTestEnable  = false;
        AlphaBlendEnable = false;
        ColorWriteEnable = 15;
        StencilEnable    = true;
        StencilFunc      = Equal;
        StencilPass      = Zero;
        StencilFail      = Keep;
        StencilZFail     = Zero;
        StencilRef       = 4;
        StencilMask      = 4;
        StencilWriteMask = 4;
    }

    pass P2
    {
        VertexShader     = VS_CutShadow_Arr[ CutDepth_VSExpr() ];
        PixelShader      = compile ps_2_0 PS_Zero();
        FillMode         = SOLID;
        CullMode         = 2;
        ZEnable          = false;
        ZWriteEnable     = false;
        AlphaTestEnable  = false;
        AlphaBlendEnable = false;
        ColorWriteEnable = 0;
        StencilEnable    = true;
        StencilFunc      = Always;
        StencilPass      = Zero;
        StencilFail      = Keep;
        StencilZFail     = Keep;
        StencilRef       = 0;
        StencilMask      = 4;
        StencilWriteMask = 4;
    }

    // State-restore pass (ZFunc = NEVER -> 0 pixels pass; resets ColorWriteEnable and StencilEnable)
    pass P3
    {
        VertexShader     = VS_CutShadow_Arr[ CutDepth_VSExpr() ];
        PixelShader      = compile ps_2_0 PS_Zero();
        FillMode         = SOLID;
        CullMode         = 2;
        ZEnable          = true;
        ZWriteEnable     = false;
        ZFunc            = 1;
        AlphaTestEnable  = false;
        AlphaBlendEnable = false;
        ColorWriteEnable = 15;
        StencilEnable    = false;
    }
}
