/* ============================================================================
Tracer.FX — Weapon Tracer Ribbon Shader (SM 3.0)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  Unlit world-space weapon tracer / streak shader supporting Additive and Alpha
  blending with animated UV transform.
- Completed:
  * Migrated to SM 3.0 (vs_3_0 / ps_3_0) using COMMON.FXH.
  * Converted Texture_0 sample to Gamma 2.0 (c * c) and added TRACER_COLOR_MULTIPLIER (8.0) on RGB.
  * Dropped distance Fog, ShroudTexture, and all _M / _L LOD techniques.
  * Set ColorWriteEnable = 7, FillMode = SOLID, AlphaTestEnable = false, StencilEnable = false.
- Planned:
  * None.
- Caveats:
  * Texture_0 uses AddressU/V = Clamp, so Time * TexCoordTransform_0.zw is not wrapped.
============================================================================ */

#include "COMMON.FXH"

// ============================================================================
// Constants, Material Parameters & Samplers (Zero Fog, Zero Shroud)
// ============================================================================

static const float TRACER_COLOR_MULTIPLIER = 8.0; // HDR brightness multiplier for RGB only

texture Texture_0
<
    string UIWidget = "None";
    string UIName = "Texture_0";
    string SasBindAddress = "WW3D.MiscTexture";
>;
sampler2D Texture_0Sampler
<
    string Texture = "Texture_0";
    string UIWidget = "None";
    string SasBindAddress = "WW3D.MiscTexture";
> = sampler_state
{
    Texture   = <Texture_0>;
    MinFilter = Linear;
    MagFilter = Linear;
    MipFilter = Linear;
    AddressU  = Clamp;
    AddressV  = Clamp;
};

float4 TexCoordTransform_0
<
    string UIName = "TexCoordTransform_0(UV0 Scl/Move)";
    string UIWidget = "Spinner";
    float  UIMin = -100.0;
    float  UIMax = 100.0;
> = float4(1.0, 1.0, 0.0, 0.0);

// ============================================================================
// Vertex & Pixel Shaders (SM 3.0)
// ============================================================================

struct VSOutput
{
    float4 Position     : POSITION;
    float4 DiffuseColor : COLOR0;
    float2 BaseTexCoord : TEXCOORD0;
};

VSOutput VS_Tracer(float3 Position : POSITION, float2 TexCoord0 : TEXCOORD0, float4 Color : COLOR)
{
    VSOutput Out;

    // Position is already in world space
    Out.Position     = mul(float4(Position, 1.0), ViewProjection);
    Out.DiffuseColor = Color;
    Out.BaseTexCoord = TexCoord0 * TexCoordTransform_0.xy + Time * TexCoordTransform_0.zw;

    return Out;
}

float4 PS_Tracer(VSOutput In) : COLOR
{
    float4 textureSample = tex2D(Texture_0Sampler, In.BaseTexCoord);
    textureSample.rgb   *= textureSample.rgb;                       // Gamma 2.0 sRGB -> Linear

    float4 color = In.DiffuseColor * textureSample;
    color.rgb   *= TRACER_COLOR_MULTIPLIER;

    return color;
}

// ============================================================================
// Techniques
// ============================================================================

technique Additive
{
    pass P0
    {
        VertexShader = compile vs_3_0 VS_Tracer();
        PixelShader  = compile ps_3_0 PS_Tracer();

        FillMode         = SOLID;
        AlphaBlendEnable = true;
        AlphaTestEnable  = false;
        CullMode         = None;
        ZEnable          = true;
        ZFunc            = LessEqual;
        ZWriteEnable     = false;
        SrcBlend         = One;
        DestBlend        = One;
        ColorWriteEnable = 7;
        StencilEnable    = false;
    }
}

technique Alpha
{
    pass P0
    {
        VertexShader = compile vs_3_0 VS_Tracer();
        PixelShader  = compile ps_3_0 PS_Tracer();

        FillMode         = SOLID;
        AlphaBlendEnable = true;
        AlphaTestEnable  = false;
        CullMode         = None;
        ZEnable          = true;
        ZFunc            = LessEqual;
        ZWriteEnable     = false;
        SrcBlend         = SrcAlpha;
        DestBlend        = InvSrcAlpha;
        ColorWriteEnable = 7;
        StencilEnable    = false;
    }
}
