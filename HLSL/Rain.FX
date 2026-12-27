/* ============================================================================
Rain.FX — World-Box Weather Rain Shader (SM 3.0)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  Screen-space overlay rain streak particles wrapped within a world-space box.
- Completed:
  * Migrated to SM 3.0 (vs_3_0 / ps_3_0) using COMMON.FXH.
  * Converted DiffuseTexture to Gamma 2.0 (c * c) and removed ShroudTexture.
  * Fixed BUG-02 (AlphaTestEnable = false, FillMode = SOLID, StencilEnable = false).
  * Fixed BUG-12 (applied WindStrength to rain streak horizontal slant).
  * Set ColorWriteEnable = 7 to protect FrameRenderTarget alpha channel.
  * Dropped Default_M medium-LOD technique.
- Planned:
  * None.
- Caveats:
  * Preserves ZEnable = false so rain renders as a screen-space weather layer.
============================================================================ */

#include "COMMON.FXH"

// ============================================================================
// Transforms, Parameters & Samplers (Zero Shroud)
// ============================================================================

float4x4 View       : View;
float4x4 Projection : Projection;

float RainBoxHeight
<
    string UIName = "RainBoxHeight";
    float  UIMin = 0.0;
    float  UIMax = 10000.0;
> = 200.0;

float MinWidth
<
    string UIName = "MinWidth";
    float  UIMin = 0.0;
    float  UIMax = 10000.0;
> = 0.5;

float MaxWidth
<
    string UIName = "MaxWidth";
    float  UIMin = 0.0;
    float  UIMax = 10000.0;
> = 1.5;

float MinHeight
<
    string UIName = "MinHeight";
    float  UIMin = 0.0;
    float  UIMax = 10000.0;
> = 5.0;

float MaxHeight
<
    string UIName = "MaxHeight";
    float  UIMin = 0.0;
    float  UIMax = 10000.0;
> = 15.0;

float MinSpeed
<
    string UIName = "MinSpeed";
    float  UIMin = 0.0;
    float  UIMax = 10000.0;
> = 50.0;

float MaxSpeed
<
    string UIName = "MaxSpeed";
    float  UIMin = 0.0;
    float  UIMax = 10000.0;
> = 150.0;

float MinAlpha
<
    string UIName = "MinAlpha";
    float  UIMin = 0.0;
    float  UIMax = 1.0;
> = 0.1;

float MaxAlpha
<
    string UIName = "MaxAlpha";
    float  UIMin = 0.0;
    float  UIMax = 1.0;
> = 0.5;

float WindStrength
<
    string UIName = "WindStrength";
    float  UIMin = 0.0;
    float  UIMax = 10000.0;
> = 1.0;

texture DiffuseTexture < string UIName = "DiffuseTexture"; >;
sampler2D DiffuseTextureSampler < string Texture = "DiffuseTexture"; > = sampler_state
{
    Texture   = <DiffuseTexture>;
    MinFilter = Linear;
    MagFilter = Linear;
    MipFilter = Linear;
    AddressU  = Wrap;
    AddressV  = Wrap;
};

// ============================================================================
// Vertex & Pixel Shaders (SM 3.0)
// ============================================================================

struct VSInput
{
    float3 Position                              : POSITION;
    float4 Width_Height_Speed_Alpha_Interpolants : COLOR0;
    float2 DiffuseTexCoord                       : TEXCOORD0;
};

struct VSOutput
{
    float4 Position        : POSITION;
    float4 Color           : COLOR0;
    float2 DiffuseTexCoord : TEXCOORD0;
};

VSOutput VS_Rain(VSInput Input)
{
    VSOutput Out;

    float width  = lerp(MinWidth,  MaxWidth,  Input.Width_Height_Speed_Alpha_Interpolants.x);
    float height = lerp(MinHeight, MaxHeight, Input.Width_Height_Speed_Alpha_Interpolants.y);
    float speed  = lerp(MinSpeed,  MaxSpeed,  Input.Width_Height_Speed_Alpha_Interpolants.z);
    float alpha  = lerp(MinAlpha,  MaxAlpha,  Input.Width_Height_Speed_Alpha_Interpolants.w);

    // Wrap falling raindrop center vertically inside the rain box
    float3 worldPosCenter = mul(float4(Input.Position, 1.0), World).xyz;
    worldPosCenter.z     -= speed * Time;
    worldPosCenter.z      = RainBoxHeight + fmod(worldPosCenter.z, RainBoxHeight);

    // Apply vertical streak height and wind slant (BUG-12 fix)
    float2 normalizedOffset = Input.DiffuseTexCoord * -0.5;
    worldPosCenter.z       += height * normalizedOffset.y;
    worldPosCenter.x       += WindStrength * normalizedOffset.y;

    // Transform into view space and apply horizontal streak width
    float3 vertexViewPos = mul(float4(worldPosCenter, 1.0), View).xyz;
    vertexViewPos.x     += width * normalizedOffset.x;

    Out.Position        = mul(float4(vertexViewPos, 1.0), Projection);
    Out.DiffuseTexCoord = Input.DiffuseTexCoord;
    Out.Color           = float4(1.0, 1.0, 1.0, alpha);

    return Out;
}

float4 PS_Rain(VSOutput Input) : COLOR
{
    float4 diffuseTexture = tex2D(DiffuseTextureSampler, Input.DiffuseTexCoord);
    diffuseTexture.rgb   *= diffuseTexture.rgb;                     // Gamma 2.0 sRGB -> Linear

    return Input.Color * diffuseTexture;
}

// ============================================================================
// Techniques
// ============================================================================

technique Default
{
    pass pass0
    {
        VertexShader = compile vs_3_0 VS_Rain();
        PixelShader  = compile ps_3_0 PS_Rain();

        FillMode         = SOLID;
        ZEnable          = false;
        ZWriteEnable     = false;
        ZFunc            = LessEqual;
        AlphaTestEnable  = false;
        AlphaBlendEnable = true;
        CullMode         = None;
        SrcBlend         = SrcAlpha;
        DestBlend        = InvSrcAlpha;
        ColorWriteEnable = 7;
        StencilEnable    = false;
    }
}
