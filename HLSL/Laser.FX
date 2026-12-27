/* ============================================================================
Laser.FX — Dual-Texture Additive Laser Beam Shader (SM 3.0)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  Unlit dual-scrolling laser beam shader with emissive tint and vertex opacity.
- Completed:
  * Migrated to SM 3.0 (vs_3_0 / ps_3_0) using COMMON.FXH fixed registers.
  * Converted color output to Gamma 2.0 (c * c) and removed ShroudTexture.
  * Fixed BUG-02 (explicit AlphaTestEnable = false, FillMode = SOLID, StencilEnable = false).
  * Set ColorWriteEnable = 7 to protect FrameRenderTarget alpha channel.
  * Dropped Default_M medium-LOD technique.
- Planned:
  * None.
- Caveats:
  * Preserves exact Texture1 / Texture2 / ColorEmissive names and SrcAlpha / One blend.
============================================================================ */

#include "COMMON.FXH"

// ============================================================================
// Material Parameters & Samplers (Zero Shroud)
// ============================================================================

texture Texture1
<
    string UIWidget = "None";
>;
sampler2D Texture1Sampler
<
    string Texture = "Texture1";
> = sampler_state
{
    Texture   = <Texture1>;
    MinFilter = Linear;
    MagFilter = Linear;
    MipFilter = Linear;
    AddressU  = Clamp;
    AddressV  = Wrap;
};

texture Texture2
<
    string UIWidget = "None";
>;
sampler2D Texture2Sampler
<
    string Texture = "Texture2";
> = sampler_state
{
    Texture   = <Texture2>;
    MinFilter = Linear;
    MagFilter = Linear;
    MipFilter = Linear;
    AddressU  = Clamp;
    AddressV  = Wrap;
};

float3 ColorEmissive
<
    string UIName = "ColorEmissive";
    string UIWidget = "Color";
> = float3(1.0, 1.0, 1.0);

// ============================================================================
// Vertex & Pixel Shaders (SM 3.0)
// ============================================================================

struct VSInput
{
    float3 Position : POSITION;
    float2 UV0      : TEXCOORD0;
    float2 UV1      : TEXCOORD1;
    float  Opacity  : COLOR0;
};

struct VSOutput
{
    float4 Position : POSITION;
    float2 UV0      : TEXCOORD0;
    float2 UV1      : TEXCOORD1;
    float  Opacity  : COLOR0;
};

VSOutput VS_Laser(VSInput Input)
{
    VSOutput Output;

    float3 worldPos = mul(float4(Input.Position, 1.0), World).xyz;
    Output.Position = mul(float4(worldPos, 1.0), ViewProjection);
    Output.UV0      = Input.UV0;
    Output.UV1      = Input.UV1;
    Output.Opacity  = Input.Opacity;

    return Output;
}

float4 PS_Laser(VSOutput Input) : COLOR0
{
    float4 texture1 = tex2D(Texture1Sampler, Input.UV0);
    float4 texture2 = tex2D(Texture2Sampler, Input.UV1);

    float4 color = texture1 * texture2;
    color.rgb   *= ColorEmissive;
    color.rgb   *= color.rgb;                                       // Gamma 2.0 sRGB -> Linear
    color.a     *= Input.Opacity;

    return color;
}

// ============================================================================
// Techniques
// ============================================================================

technique Default
{
    pass pass0
    {
        VertexShader = compile vs_3_0 VS_Laser();
        PixelShader  = compile ps_3_0 PS_Laser();

        FillMode         = SOLID;
        ZEnable          = true;
        ZWriteEnable     = false;
        ZFunc            = LessEqual;
        AlphaTestEnable  = false;
        AlphaBlendEnable = true;
        CullMode         = None;
        SrcBlend         = SrcAlpha;
        DestBlend        = One;
        ColorWriteEnable = 7;
        StencilEnable    = false;
    }
}
