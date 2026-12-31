/* ============================================================================
LaserDistortion.FX — Laser Screen-Space Refraction Distorter (SM 3.0)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  Renders distortion laser beams into A8R8G8B8 DistortionOffsetTexture via
  renderDistortionLasers with dual scrolling normal maps.
- Completed:
  * Upgraded from Default_M (SM 2.0) to vs_3_0 / ps_3_0 technique Default.
  * Fixed BUG-08 (ZWriteEnable = false) and BUG-02 (AlphaTestEnable = false).
  * Removed MaxAnisotropy = 8, ShroudTexture sampling, and Default_L technique.
  * Outputs UNORM RG offset (normal.xy * 0.5 + 0.5), B distortion-scaled blur
    tag (DISTORT_LASER_BLUR_TAG * saturate(|x| + |y|)), and A distortion opacity
    with ColorWriteEnable = 15.
- Planned:
  * Migrate DistortionOffsetTexture and all Distorter shaders to signed SNORM.
- Caveats:
  * Invoked directly by SCRAPE renderDistortionLasers (no RenderBin override).
============================================================================ */

#define FORBID_FACTION_COLOR
#include "COMMON.FXH"

// ============================================================================
// Centralized Constants, Matrices & Samplers (Zero Anisotropy/Shroud)
// ============================================================================

static const float DISTORT_LASER_BLUR_TAG = 0.25; // Blue-channel blur strength tag in [0, 1]

float4x4 View : View;

texture Texture1
<
    string UIWidget = "None";
>;
sampler2D Texture1Sampler
<
    string Texture = "Texture1";
    string UIWidget = "None";
> = sampler_state
{
    Texture   = <Texture1>;
    MinFilter = 2; // D3DTEXF_LINEAR
    MagFilter = 2; // D3DTEXF_LINEAR
    MipFilter = 2; // D3DTEXF_LINEAR
    AddressU  = 1; // D3DTADDRESS_WRAP
    AddressV  = 1; // D3DTADDRESS_WRAP
};

texture Texture2
<
    string UIWidget = "None";
>;
sampler2D Texture2Sampler
<
    string Texture = "Texture2";
    string UIWidget = "None";
> = sampler_state
{
    Texture   = <Texture2>;
    MinFilter = 2; // D3DTEXF_LINEAR
    MagFilter = 2; // D3DTEXF_LINEAR
    MipFilter = 2; // D3DTEXF_LINEAR
    AddressU  = 1; // D3DTADDRESS_WRAP
    AddressV  = 1; // D3DTADDRESS_WRAP
};

// ============================================================================
// Vertex & Pixel Shaders (SM 3.0)
// ============================================================================

struct VSInputLaserDistort
{
    float3 Position : POSITION;
    float3 Normal   : NORMAL;
    float3 Tangent  : TANGENT;
    float3 Binormal : BINORMAL;
    float2 UV0      : TEXCOORD0;
    float2 UV1      : TEXCOORD1;
};

struct VSOutputLaserDistort
{
    float4   Position           : POSITION;
    float2   UV0                : TEXCOORD0;
    float2   UV1                : TEXCOORD1;
    float3x3 TangentToViewSpace : TEXCOORD2;
};

VSOutputLaserDistort VS_LaserDistortion(VSInputLaserDistort Input)
{
    VSOutputLaserDistort Output;

    float3 worldPosition = mul(float4(Input.Position, 1.0), World).xyz;
    float3 worldNormal   = normalize(mul(Input.Normal,   (float3x3)World));
    float3 worldTangent  = normalize(mul(Input.Tangent,  (float3x3)World));
    float3 worldBinormal = normalize(mul(Input.Binormal, (float3x3)World));

    Output.Position = mul(float4(worldPosition, 1.0), ViewProjection);

    float3x3 tangentToWorldSpace = float3x3(-worldBinormal, -worldTangent, worldNormal);
    Output.TangentToViewSpace    = mul(tangentToWorldSpace, (float3x3)View);

    Output.UV0 = Input.UV0;
    Output.UV1 = Input.UV1;
    return Output;
}

float4 PS_LaserDistortion(VSOutputLaserDistort Input) : COLOR
{
    float4 normal1 = tex2D(Texture1Sampler, Input.UV0);
    float4 normal2 = tex2D(Texture2Sampler, Input.UV1);

    float3 bumpNormal1 = normal1.xyz * 2.0 - 1.0;
    float3 bumpNormal2 = normal2.xyz * 2.0 - 1.0;
    float3 bumpNormal  = normalize(bumpNormal1 + bumpNormal2);

    float3 normal  = mul(bumpNormal, Input.TangentToViewSpace);
    float  alpha   = normal1.w * normal2.w;
    float  blurTag = DISTORT_LASER_BLUR_TAG * saturate(abs(normal.x) + abs(normal.y));

    return float4(normal.xy * 0.5 + 0.5, blurTag, alpha);
}

// ============================================================================
// Technique: Default (SM 3.0)
// ============================================================================

technique Default
{
    pass P0
    {
        VertexShader     = compile vs_3_0 VS_LaserDistortion();
        PixelShader      = compile ps_3_0 PS_LaserDistortion();
        FillMode         = SOLID;
        ZEnable          = true;
        ZFunc            = 4; // D3DCMP_LESSEQUAL
        ZWriteEnable     = false;
        CullMode         = None;
        AlphaBlendEnable = true;
        SrcBlend         = SrcAlpha;
        DestBlend        = InvSrcAlpha;
        AlphaTestEnable  = false;
        ColorWriteEnable = 15;
        StencilEnable    = false;
    }
}
