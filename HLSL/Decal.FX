/* ============================================================================
Decal.FX — UI & Ground Decals (SM 3.0, Gamma 2.0, 5 Exact Techniques)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  Renders unlit emissive/UI ground decals (selection circles, build radii,
  ability indicators) into FrameRenderTarget without lighting or Shroud.
- Completed:
  * Upgraded all 5 vanilla techniques (Alpha, Add, Multiply, MergeStencilPass,
    MergeCombinePass) to vs_3_0 / ps_3_0 with explicit FillMode, AlphaTestEnable,
    StencilEnable, and ColorWriteEnable = 7 (0 on MergeStencilPass).
  * Converted RGB to Gamma 2.0 linear for Alpha, Add, Multiply, MergeCombinePass
    while keeping raw alpha for MergeStencilPass AlphaTest (0x60).
- Planned:
  * None.
- Caveats:
  * Uses Stencil bit 2 (0x04) for MergeStencilPass / MergeCombinePass after
    ClearDeferredLightStencil clears bit 2.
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
// Constants, Transforms & Samplers
// ============================================================================

static const float DECAL_Z_BIAS = - 1.0 / 4096.0;

float4x4 WorldViewProjection : WorldViewProjection;

texture BaseTexture
<
    string UIWidget = "None";
    string SasBindAddress = "Decal.BaseTexture";
>;
sampler2D BaseSampler
<
    string Texture = "BaseTexture";
    string UIWidget = "None";
    string SasBindAddress = "Decal.BaseTexture";
> = sampler_state
{
    Texture   = <BaseTexture>;
    AddressU  = 3; // Clamp
    AddressV  = 3; // Clamp
    MinFilter = 2; // Linear
    MagFilter = 2; // Linear
    MipFilter = 2; // Linear
};

texture MaskTexture
<
    string UIWidget = "None";
    string SasBindAddress = "Decal.MaskTexture";
>;
sampler2D MaskSampler
<
    string Texture = "MaskTexture";
    string UIWidget = "None";
    string SasBindAddress = "Decal.MaskTexture";
> = sampler_state
{
    Texture   = <MaskTexture>;
    AddressU  = 3; // Clamp
    AddressV  = 3; // Clamp
    MinFilter = 2; // Linear
    MagFilter = 2; // Linear
    MipFilter = 2; // Linear
};

// ============================================================================
// Vertex & Pixel Shaders (SM 3.0)
// ============================================================================

struct VSOutput
{
    float4 Position     : POSITION;
    float4 DiffuseColor : COLOR0;
    float2 BaseTexCoord : TEXCOORD0;
};

VSOutput VS_Decal(float3 Position : POSITION, float2 TexCoord0 : TEXCOORD0, float4 Color : COLOR0)
{
    VSOutput Out;
    Out.Position     = mul(float4(Position, 1.0), WorldViewProjection);
    Out.DiffuseColor = Color;
    Out.BaseTexCoord = TexCoord0;
    return Out;
}

float4 PS_Decal(VSOutput In) : COLOR
{
    float4 baseTex = tex2D(BaseSampler, In.BaseTexCoord);
    float3 srgb    = In.DiffuseColor.rgb * baseTex.rgb;
    return float4(srgb * srgb, In.DiffuseColor.a * baseTex.a); // Gamma 2.0 sRGB -> linear
}

float4 PS_DecalMask(VSOutput In) : COLOR
{
    return In.DiffuseColor * tex2D(MaskSampler, In.BaseTexCoord); // Raw alpha for AlphaTest 0x60
}

// ============================================================================
// Techniques (All 5 Exact Vanilla Modes Preserved)
// ============================================================================

technique Alpha
{
    pass P0
    {
        VertexShader     = compile vs_3_0 VS_Decal();
        PixelShader      = compile ps_3_0 PS_Decal();
        FillMode         = SOLID;
        ZEnable          = true;
        ZFunc            = LessEqual;
        ZWriteEnable     = false;
        CullMode         = None;
        AlphaBlendEnable = true;
        SrcBlend         = SrcAlpha;
        DestBlend        = InvSrcAlpha;
        AlphaTestEnable  = false;
        ColorWriteEnable = 7;
        StencilEnable    = false;
        DepthBias        = DECAL_Z_BIAS;
    }
}

technique Add
{
    pass P0
    {
        VertexShader     = compile vs_3_0 VS_Decal();
        PixelShader      = compile ps_3_0 PS_Decal();
        FillMode         = SOLID;
        ZEnable          = true;
        ZFunc            = LessEqual;
        ZWriteEnable     = false;
        CullMode         = None;
        AlphaBlendEnable = true;
        SrcBlend         = One;
        DestBlend        = One;
        AlphaTestEnable  = false;
        ColorWriteEnable = 7;
        StencilEnable    = false;
        DepthBias        = DECAL_Z_BIAS;
    }
}

technique Multiply
{
    pass P0
    {
        VertexShader     = compile vs_3_0 VS_Decal();
        PixelShader      = compile ps_3_0 PS_Decal();
        FillMode         = SOLID;
        ZEnable          = true;
        ZFunc            = LessEqual;
        ZWriteEnable     = false;
        CullMode         = CW;
        AlphaBlendEnable = true;
        SrcBlend         = Zero;
        DestBlend        = SrcColor;
        AlphaTestEnable  = false;
        ColorWriteEnable = 7;
        StencilEnable    = false;
        DepthBias        = DECAL_Z_BIAS;
    }
}

technique MergeStencilPass
{
    pass P0
    {
        VertexShader     = compile vs_3_0 VS_Decal();
        PixelShader      = compile ps_3_0 PS_DecalMask();
        FillMode         = SOLID;
        ZEnable          = true;
        ZFunc            = LessEqual;
        ZWriteEnable     = false;
        CullMode         = CW;
        ColorWriteEnable = 0;
        AlphaBlendEnable = true;
        SrcBlend         = Zero;
        DestBlend        = One;
        AlphaTestEnable  = true;
        AlphaFunc        = GreaterEqual;
        AlphaRef         = 0x60;
        StencilEnable    = true;
        StencilFunc      = Always;
        StencilPass      = Replace;
        StencilRef       = 0xff;
        StencilMask      = 0x4;
        StencilWriteMask = 0x4;
        StencilZFail     = Keep;
        StencilFail      = Keep;
        DepthBias        = DECAL_Z_BIAS;
    }
}

technique MergeCombinePass
{
    pass P0
    {
        VertexShader     = compile vs_3_0 VS_Decal();
        PixelShader      = compile ps_3_0 PS_Decal();
        FillMode         = SOLID;
        ZEnable          = true;
        ZFunc            = LessEqual;
        ZWriteEnable     = false;
        CullMode         = CW;
        AlphaBlendEnable = true;
        SrcBlend         = SrcAlpha;
        DestBlend        = InvSrcAlpha;
        ColorWriteEnable = 7;
        AlphaTestEnable  = true;
        AlphaFunc        = GreaterEqual;
        AlphaRef         = 0x60;
        StencilEnable    = true;
        StencilFunc      = NotEqual;
        StencilPass      = Keep;
        StencilRef       = 0xff;
        StencilMask      = 0x4;
        StencilWriteMask = 0x4;
        StencilZFail     = Keep;
        StencilFail      = Keep;
        DepthBias        = DECAL_Z_BIAS;
    }
}
