/* ============================================================================
PostFX_Distortion.FX — Deadzone-Clamped Screen-Space Distortion (SM 3.0)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  Replaces vanilla PostFX_Distortion.fx to eliminate full-screen ~0.5-1.2 px
  bilinear shift caused by UNORM8 neutral quantization (127/255 vs 128/255).
- Completed:
  * Uses deadzone shrinkage (1/128) on rawOffset so both 127/255 and 128/255
    clamp cleanly to exact 0.0 without changing ingame.scrapeo clear color.
  * Explicit FillMode = SOLID and SM 3.0 Default / Default_M (empty Default_L).
- Planned:
  * Migrate DistortionOffsetTexture and all Distorter shaders to signed SNORM.
- Caveats:
  * Invoked by SCRAPE renderquad (already half-texel aligned in C++).
============================================================================ */

#define SPECIAL_SAS_HEADER
#define FORBID_FACTION_COLOR
#include "COMMON.FXH"

int _SasGlobal : SasGlobal
<
    string UIWidget = "None";
    int3 SasVersion = int3(1, 0, 0);
    int MaxLocalLights = 0;
> = 0;

// ============================================================================
// Centralized Constants & Samplers
// ============================================================================

static const float POSTFX_DISTORTION_MAX_OFFSET = 0.08;        // Vanilla max screen-space UV distortion offset
static const float POSTFX_DISTORTION_DEADZONE   = 1.0 / 128.0; // Clamps both 127/255 and 128/255 neutral noise to exact 0.0

texture FrameBufferTexture
<
    string UIWidget = "None";
    string SasBindAddress = "PostEffect.FrameBufferTexture";
>;
sampler2D FrameBufferSampler
<
    string Texture = "FrameBufferTexture";
    string UIWidget = "None";
    string SasBindAddress = "PostEffect.FrameBufferTexture";
> = sampler_state
{
    Texture   = <FrameBufferTexture>;
    MinFilter = 2; // D3DTEXF_LINEAR
    MagFilter = 2; // D3DTEXF_LINEAR
    MipFilter = 1; // D3DTEXF_POINT
    AddressU  = 3; // D3DTADDRESS_CLAMP
    AddressV  = 3; // D3DTADDRESS_CLAMP
};

texture DistortionOffsetTexture
<
    string UIWidget = "None";
    string SasBindAddress = "PostEffect.Distortion.DistortionOffsetTexture";
>;
sampler2D DistortionOffsetSampler
<
    string Texture = "DistortionOffsetTexture";
    string UIWidget = "None";
    string SasBindAddress = "PostEffect.Distortion.DistortionOffsetTexture";
> = sampler_state
{
    Texture   = <DistortionOffsetTexture>;
    MinFilter = 2; // D3DTEXF_LINEAR
    MagFilter = 2; // D3DTEXF_LINEAR
    MipFilter = 1; // D3DTEXF_POINT
    AddressU  = 3; // D3DTADDRESS_CLAMP
    AddressV  = 3; // D3DTADDRESS_CLAMP
};

// ============================================================================
// Vertex & Pixel Shaders (SM 3.0)
// ============================================================================

struct VSOutput
{
    float4 Position : POSITION;
    float2 TexCoord : TEXCOORD0;
};

// Passthrough fullscreen quad vertex shader aligned by SCRAPE renderquad
VSOutput VS_PostFXDistortion(float3 Position : POSITION, float2 TexCoord : TEXCOORD0)
{
    VSOutput Out;
    Out.Position = float4(Position.xy, 0.0, 1.0); // Engine renderquad pre-offsets XY by (-1/W, +1/H)
    Out.TexCoord = TexCoord;                    // Texel-center UV in [0, 1]
    return Out;
}

// Applies deadzone-shrunk screen-space distortion offset to prevent neutral UNORM8 blur
float4 PS_PostFXDistortion(VSOutput In) : COLOR
{
    float2 rawOffset = tex2D(DistortionOffsetSampler, In.TexCoord).rg * 2.0 - 1.0;
    float2 offset    = sign(rawOffset) * max(0.0, abs(rawOffset) - POSTFX_DISTORTION_DEADZONE);
    return tex2D(FrameBufferSampler, In.TexCoord + offset * POSTFX_DISTORTION_MAX_OFFSET);
}

// ============================================================================
// Techniques (Default, Default_M, empty Default_L)
// ============================================================================

technique Default
{
    pass P0
    {
        VertexShader     = compile vs_3_0 VS_PostFXDistortion();
        PixelShader      = compile ps_3_0 PS_PostFXDistortion();
        FillMode         = SOLID;
        ZEnable          = false;
        ZWriteEnable     = false;
        CullMode         = None;
        AlphaBlendEnable = false;
        AlphaTestEnable  = false;
        ColorWriteEnable = 15;
        StencilEnable    = false;
    }
}

technique Default_M
{
    pass P0
    {
        VertexShader     = compile vs_3_0 VS_PostFXDistortion();
        PixelShader      = compile ps_3_0 PS_PostFXDistortion();
        FillMode         = SOLID;
        ZEnable          = false;
        ZWriteEnable     = false;
        CullMode         = None;
        AlphaBlendEnable = false;
        AlphaTestEnable  = false;
        ColorWriteEnable = 15;
        StencilEnable    = false;
    }
}

technique Default_L
{
}
