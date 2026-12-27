/* ============================================================================
Outlines.FX — Selection & Hover Object Outlines (SM 3.0, Gamma 2.0)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  Fills stencil-masked outline regions into OutlineTextureFill, runs a 4-tap
  box blur into OutlineTexture, and composites the halo onto FrameRenderTarget
  around the stenciled object silhouette.
- Completed:
  * Upgraded all active techniques to vs_3_0 / ps_3_0 with explicit FillMode,
    AlphaTestEnable, and ColorWriteEnable hygiene (fixes BUG-02).
  * Fixed BUG-29: PS_Blur_Box scales RGB only by OutlineIntensity, preserving
    soft alpha halo falloff.
  * Converted outline sRGB colors to Gamma 2.0 linear before HDR compositing.
- Planned:
  * None.
- Caveats:
  * Relies on SCRAPE renderquad half-texel alignment in C++ (GT-41).
  * Stencil bits 0..1 (0x03 mask) are reserved for unit/structure outlines.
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
// Stencil Bitmasks, Constants & Sampler
// ============================================================================

#define STENCIL_BITS_SELECTED     0x1
#define STENCIL_BITS_HOVER_SELECT 0x2
#define STENCIL_BITS_HOVER_ATTACK 0x3

static const float  TEXEL_DISTANCE_FROM_CENTER      = 1.5;
static const float  OUTLINE_INTENSITY               = 5.0;
static const float3 OUTLINE_SELECTED_COLOR_SRGB     = float3(1.0, 0.713, 0.0);
static const float3 OUTLINE_HOVER_SELECT_COLOR_SRGB = float3(1.0, 1.0, 1.0);
static const float3 OUTLINE_HOVER_ATTACK_COLOR_SRGB = float3(1.0, 0.0, 0.0);

texture PostEffectOutlineTexture
<
    string UIWidget = "None";
    string SasBindAddress = "WW3D.Outline.Texture";
>;
sampler2D PostEffectOutlineSampler
<
    string Texture = "PostEffectOutlineTexture";
    string UIWidget = "None";
    string SasBindAddress = "WW3D.Outline.Texture";
> = sampler_state
{
    Texture   = <PostEffectOutlineTexture>;
    MinFilter = 2; // Linear
    MagFilter = 2; // Linear
    MipFilter = 1; // Point
    AddressU  = 3; // Clamp
    AddressV  = 3; // Clamp
};

float2 FrameBufferSize
<
    string UIWidget = "None";
    string SasBindAddress = "WW3D.FrameBufferSize";
> = float2(1920.0, 1080.0);

// ============================================================================
// Stencil Fill Passes (Gamma 2.0 Linear Color into OutlineTextureFill)
// ============================================================================

float4 VS_OutlineFill(float3 Position : POSITION) : POSITION
{
    return float4(Position, 1.0);
}

float4 PS_OutlineSelected(void) : COLOR
{
    return float4(OUTLINE_SELECTED_COLOR_SRGB * OUTLINE_SELECTED_COLOR_SRGB, 1.0);
}

float4 PS_OutlineHoverSelect(void) : COLOR
{
    return float4(OUTLINE_HOVER_SELECT_COLOR_SRGB * OUTLINE_HOVER_SELECT_COLOR_SRGB, 1.0);
}

float4 PS_OutlineHoverAttack(void) : COLOR
{
    return float4(OUTLINE_HOVER_ATTACK_COLOR_SRGB * OUTLINE_HOVER_ATTACK_COLOR_SRGB, 1.0);
}

// ============================================================================
// 4-Tap Box Blur Pass (BUG-29 Fixed: Scale RGB Only)
// ============================================================================

struct VSOutBlurBox
{
    float4 Position          : POSITION;
    float2 Coord             : TEXCOORD0;
    float4 NegX_PosX_NegY_PosY : TEXCOORD1;
};

VSOutBlurBox VS_OutlineBlurBox(float3 Position : POSITION, float2 TexCoord : TEXCOORD0)
{
    VSOutBlurBox Out = (VSOutBlurBox)0;
    Out.Position = float4(Position, 1.0);

    float2 texelStep = TEXEL_DISTANCE_FROM_CENTER / FrameBufferSize;
    Out.NegX_PosX_NegY_PosY = float4(-texelStep.x, texelStep.x, -texelStep.y, texelStep.y);
    Out.Coord = TexCoord;
    return Out;
}

float4 PS_OutlineBlurBox(VSOutBlurBox In) : COLOR
{
    float4 color  = tex2D(PostEffectOutlineSampler, In.Coord + In.NegX_PosX_NegY_PosY.xz);
    color        += tex2D(PostEffectOutlineSampler, In.Coord + In.NegX_PosX_NegY_PosY.xw);
    color        += tex2D(PostEffectOutlineSampler, In.Coord + In.NegX_PosX_NegY_PosY.yz);
    color        += tex2D(PostEffectOutlineSampler, In.Coord + In.NegX_PosX_NegY_PosY.yw);
    color        *= 0.25;
    color.rgb    *= OUTLINE_INTENSITY; // BUG-29 fix: boost RGB only, preserve soft alpha edge
    return color;
}

// ============================================================================
// Stencil Composite Pass (DrawWithStencil)
// ============================================================================

struct VSOutDrawWithStencil
{
    float4 Position : POSITION;
    float2 TexCoord : TEXCOORD0;
};

VSOutDrawWithStencil VS_OutlineDrawWithStencil(float3 Position : POSITION, float2 TexCoord : TEXCOORD0)
{
    VSOutDrawWithStencil Out;
    Out.Position = float4(Position, 1.0);
    Out.TexCoord = TexCoord;
    return Out;
}

float4 PS_OutlineDrawWithStencil(float2 TexCoord : TEXCOORD0) : COLOR
{
    return tex2D(PostEffectOutlineSampler, TexCoord);
}

// ============================================================================
// Techniques (vs_3_0 / ps_3_0)
// ============================================================================

technique FillSelected
{
    pass P0
    {
        VertexShader     = compile vs_3_0 VS_OutlineFill();
        PixelShader      = compile ps_3_0 PS_OutlineSelected();
        FillMode         = SOLID;
        ZEnable          = false;
        ZWriteEnable     = false;
        CullMode         = None;
        AlphaBlendEnable = false;
        AlphaTestEnable  = false;
        ColorWriteEnable = 15;
        StencilEnable    = true;
        StencilFunc      = Equal;
        StencilPass      = Keep;
        StencilZFail     = Keep;
        StencilFail      = Keep;
        StencilMask      = STENCIL_BITS_SELECTED;
        StencilRef       = STENCIL_BITS_SELECTED;
    }
}

technique FillHoverSelect
{
    pass P0
    {
        VertexShader     = compile vs_3_0 VS_OutlineFill();
        PixelShader      = compile ps_3_0 PS_OutlineHoverSelect();
        FillMode         = SOLID;
        ZEnable          = false;
        ZWriteEnable     = false;
        CullMode         = None;
        AlphaBlendEnable = false;
        AlphaTestEnable  = false;
        ColorWriteEnable = 15;
        StencilEnable    = true;
        StencilFunc      = Equal;
        StencilPass      = Keep;
        StencilZFail     = Keep;
        StencilFail      = Keep;
        StencilMask      = STENCIL_BITS_HOVER_SELECT;
        StencilRef       = STENCIL_BITS_HOVER_SELECT;
    }
}

technique FillHoverAttack
{
    pass P0
    {
        VertexShader     = compile vs_3_0 VS_OutlineFill();
        PixelShader      = compile ps_3_0 PS_OutlineHoverAttack();
        FillMode         = SOLID;
        ZEnable          = false;
        ZWriteEnable     = false;
        CullMode         = None;
        AlphaBlendEnable = false;
        AlphaTestEnable  = false;
        ColorWriteEnable = 15;
        StencilEnable    = true;
        StencilFunc      = Equal;
        StencilPass      = Keep;
        StencilZFail     = Keep;
        StencilFail      = Keep;
        StencilMask      = STENCIL_BITS_HOVER_ATTACK;
        StencilRef       = STENCIL_BITS_HOVER_ATTACK;
    }
}

technique BlurBox
{
    pass P0
    {
        VertexShader     = compile vs_3_0 VS_OutlineBlurBox();
        PixelShader      = compile ps_3_0 PS_OutlineBlurBox();
        FillMode         = SOLID;
        ZEnable          = false;
        ZWriteEnable     = false;
        CullMode         = None;
        StencilEnable    = false;
        AlphaBlendEnable = false;
        AlphaTestEnable  = false;
        ColorWriteEnable = 15;
    }
}

technique DrawWithStencil
{
    pass P0
    {
        VertexShader     = compile vs_3_0 VS_OutlineDrawWithStencil();
        PixelShader      = compile ps_3_0 PS_OutlineDrawWithStencil();
        FillMode         = SOLID;
        ZEnable          = false;
        ZWriteEnable     = false;
        CullMode         = None;
        StencilEnable    = true;
        StencilFunc      = Equal;
        StencilPass      = Keep;
        StencilZFail     = Keep;
        StencilFail      = Keep;
        StencilMask      = 0x3;
        StencilRef       = 0;
        AlphaBlendEnable = true;
        SrcBlend         = SrcAlpha;
        DestBlend        = InvSrcAlpha;
        AlphaTestEnable  = false;
        ColorWriteEnable = 7;
    }
}
