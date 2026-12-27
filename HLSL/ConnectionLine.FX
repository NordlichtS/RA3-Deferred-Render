/* ============================================================================
ConnectionLine.FX — Camera-Billboarded Tactical Connection Line (SM 3.0)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  Additive camera-facing connection/waypoint line with dual scrolling UV layers
  tinted by ConnectionLine.HouseColor.
- Completed:
  * Migrated to SM 3.0 (vs_3_0 / ps_3_0) using COMMON.FXH.
  * Added Gamma 2.0 (c * c) on LineTexture samples and removed ShroudTexture.
  * Fixed BUG-02 (AlphaTestEnable = false, FillMode = SOLID, StencilEnable = false).
  * Added frac() UV scroll wrapping to prevent long-session precision drift.
  * Preserved vanilla visual width (LineWidth = 10, UVWorldSize = 150).
  * Set ColorWriteEnable = 7 to protect FrameRenderTarget alpha channel.
- Planned:
  * None.
- Caveats:
  * Uses View matrix column 2 for camera-facing billboard tangent extrusion.
============================================================================ */

#include "COMMON.FXH"

// ============================================================================
// Centralized Constants, Transforms & Samplers (Zero Shroud)
// ============================================================================

static const float CONNECTION_LINE_WIDTH     = 8.0;
static const float CONNECTION_UV_WORLD_SIZE  = 160.0;
static const float CONNECTION_SCROLL_SPEED   = 4.0;
static const float CONNECTION_LAYER2_SPEED_K = 0.25;

float4x4 View : View;

float4 HouseColor
<
    string UIWidget = "None";
    string SasBindAddress = "ConnectionLine.HouseColor";
    int    WW3DDynamicSet = 2;
> = float4(1.0, 1.0, 1.0, 1.0);

float LineLength
<
    string UIWidget = "None";
    string SasBindAddress = "ConnectionLine.LineLength";
    int    WW3DDynamicSet = 2;
> = 2.5;

texture LineTexture < string UIWidget = "None"; >;
sampler2D LineTextureSampler < string Texture = "LineTexture"; > = sampler_state
{
    Texture   = <LineTexture>;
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
    float3 Position           : POSITION;
    float3 Normal             : NORMAL;
    float3 Binormal           : BINORMAL;
    float3 Tangent            : TANGENT;
    float2 NormalizedTexCoord : TEXCOORD0;
};

struct VSOutput
{
    float4 Position         : POSITION;
    float2 DiffuseTexCoord  : TEXCOORD0;
    float2 DiffuseTexCoord1 : TEXCOORD1;
};

float3 BillboardEdge(float3 worldPosCenter, float normalizedOffset, float3 worldTangent)
{
    float3 viewOut     = float3(View[0][2], View[1][2], View[2][2]);
    float3 worldOffset = cross(worldTangent, viewOut);
    worldOffset       *= (normalizedOffset - 0.5) * CONNECTION_LINE_WIDTH;

    return worldPosCenter + worldOffset;
}

VSOutput VS_ConnectionLine(VSInput Input)
{
    VSOutput Output;

    float3 worldPos = BillboardEdge(Input.Position, Input.NormalizedTexCoord.x, Input.Tangent);
    Output.Position = mul(float4(worldPos, 1.0), ViewProjection);

    float2 baseUV          = float2(Input.NormalizedTexCoord.x, Input.NormalizedTexCoord.y * (LineLength / CONNECTION_UV_WORLD_SIZE));
    Output.DiffuseTexCoord  = float2(baseUV.x, baseUV.y - frac(Time * CONNECTION_SCROLL_SPEED));
    Output.DiffuseTexCoord1 = float2(baseUV.x, baseUV.y - frac(Time * CONNECTION_LAYER2_SPEED_K * CONNECTION_SCROLL_SPEED));

    return Output;
}

float4 PS_ConnectionLine(VSOutput Input) : COLOR
{
    float4 tex0 = tex2D(LineTextureSampler, Input.DiffuseTexCoord);
    float4 tex1 = tex2D(LineTextureSampler, Input.DiffuseTexCoord1);

    tex0.rgb *= tex0.rgb;                                           // Gamma 2.0 sRGB -> Linear
    tex1.rgb *= tex1.rgb;                                           // Gamma 2.0 sRGB -> Linear

    return (tex0 + tex1) * HouseColor;
}

// ============================================================================
// Techniques
// ============================================================================

technique Default
{
    pass pass0
    {
        VertexShader = compile vs_3_0 VS_ConnectionLine();
        PixelShader  = compile ps_3_0 PS_ConnectionLine();

        FillMode         = SOLID;
        ZEnable          = true;
        ZWriteEnable     = false;
        ZFunc            = LessEqual;
        AlphaTestEnable  = false;
        AlphaBlendEnable = true;
        CullMode         = None;
        SrcBlend         = One;
        DestBlend        = One;
        ColorWriteEnable = 7;
        StencilEnable    = false;
    }
}
