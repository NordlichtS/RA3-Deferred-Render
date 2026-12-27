/* ============================================================================
Trail.FX — Particle Ribbon Trail Shader (SM 3.0, Self-Contained)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  World-space particle trail shader driven by ExpressionEvaluator = "Particle"
  (SrcBlend / DestBlend / AlphaTestEnable assigned dynamically by engine).
- Completed:
  * Self-contained against COMMON.FXH (zero dependency on ForwardParticle.fxh).
  * Migrated to SM 3.0 (vs_3_0 / ps_3_0).
  * Added Gamma 2.0 (c * c) on DiffuseTexture and removed Fog & ShroudTexture.
  * Set ColorWriteEnable = 7, FillMode = SOLID, StencilEnable = false.
- Planned:
  * None.
- Caveats:
  * Does not override AlphaTestEnable in pass0 because ExpressionEvaluator="Particle"
    sets AlphaTestEnable dynamically per particle draw type.
============================================================================ */

#include "COMMON.FXH"

// ============================================================================
// Samplers (Zero Fog, Zero Shroud)
// ============================================================================

texture DiffuseTexture
<
    string UIWidget = "None";
    string SasBindAddress = "Particle.Draw.Texture";
>;
sampler2D DiffuseTextureSampler
<
    string Texture = "DiffuseTexture";
    string UIWidget = "None";
    string SasBindAddress = "Particle.Draw.Texture";
> = sampler_state
{
    Texture   = <DiffuseTexture>;
    MinFilter = Linear;
    MagFilter = Linear;
    MipFilter = Linear;
    AddressU  = Clamp;
    AddressV  = Clamp;
};

// ============================================================================
// Vertex & Pixel Shaders (SM 3.0)
// ============================================================================

struct VSInput
{
    float3 Position        : POSITION;
    float4 Color           : COLOR0;
    float2 DiffuseTexCoord : TEXCOORD0;
};

struct VSOutput
{
    float4 Position        : POSITION;
    float4 Color           : COLOR0;
    float2 DiffuseTexCoord : TEXCOORD0;
};

VSOutput VS_Trail(VSInput Input)
{
    VSOutput Output;

    // Input Position is already in world space
    Output.Position        = mul(float4(Input.Position, 1.0), ViewProjection);
    Output.Color           = Input.Color;
    Output.DiffuseTexCoord = Input.DiffuseTexCoord;

    return Output;
}

float4 PS_Trail(VSOutput Input) : COLOR
{
    float4 diffuseTexture = tex2D(DiffuseTextureSampler, Input.DiffuseTexCoord);
    diffuseTexture.rgb   *= diffuseTexture.rgb;                     // Gamma 2.0 sRGB -> Linear

    return diffuseTexture * Input.Color;
}

// ============================================================================
// Techniques
// ============================================================================

technique Default
{
    pass pass0
    <
        string ExpressionEvaluator = "Particle";
    >
    {
        VertexShader = compile vs_3_0 VS_Trail();
        PixelShader  = compile ps_3_0 PS_Trail();

        FillMode         = SOLID;
        ZEnable          = true;
        ZWriteEnable     = false;
        ZFunc            = LessEqual;
        CullMode         = None;
        AlphaBlendEnable = true;
        AlphaFunc        = GreaterEqual;
        AlphaRef         = 0x60;
        ColorWriteEnable = 7;
        StencilEnable    = false;
    }
}
