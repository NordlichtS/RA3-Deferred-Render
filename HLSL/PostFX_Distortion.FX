/* ============================================================================
PostFX_Distortion.FX — Deadzone-Clamped Screen-Space Distortion (SM 3.0)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  Replaces vanilla PostFX_Distortion.fx to eliminate full-screen ~0.5-1.2 px
  bilinear shift caused by UNORM8 neutral quantization (127/255 vs 128/255).
- Completed:
  * Uses deadzone shrinkage (1/128) on rawOffset so both 127/255 and 128/255
    clamp cleanly to exact 0.0 without changing ingame.scrapeo clear color.
  * Added single-sided blue-channel subpixel blur using tex2Dlod with independent
    conditional toggles: POSTFX_DISTORTION_ENABLE_X_BLUR (4-tap diagonal X-shape)
    and POSTFX_DISTORTION_ENABLE_CROSS_BLUR (4-tap axial +-shape). Both default to 1
    (full 8-tap Kawase blur); disabling either falls back to 4-tap, or 0/0 disables blur.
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
// Compile-Time Blur Ring Toggles (both default to 1 -> full 8-tap Kawase)
// ============================================================================

#ifndef POSTFX_DISTORTION_ENABLE_X_BLUR
#define POSTFX_DISTORTION_ENABLE_X_BLUR     1 // 4-tap diagonal (X-shape) blur ring (0 = off, 1 = on)
#endif
#ifndef POSTFX_DISTORTION_ENABLE_CROSS_BLUR
#define POSTFX_DISTORTION_ENABLE_CROSS_BLUR 1 // 4-tap axial (+-shape) blur ring (0 = off, 1 = on)
#endif

// ============================================================================
// Centralized Constants & Samplers
// ============================================================================

static const float POSTFX_DISTORTION_MAX_OFFSET     = 0.08;        // Vanilla max screen-space UV distortion offset
static const float POSTFX_DISTORTION_DEADZONE       = 1.0 / 128.0; // Clamps both 127/255 and 128/255 neutral noise to exact 0.0
static const float POSTFX_DISTORTION_BLUR_THRESHOLD = 1.0 / 256.0; // Minimum blue-channel blur mask to trigger blur
static const float POSTFX_DISTORTION_DIAG_OFFSET    = 0.75;        // Inner diagonal (X-shape) subpixel offset (Bloom-style Kawase)
static const float POSTFX_DISTORTION_AXIS_OFFSET    = 1.75;        // Outer axial (+-shape) subpixel offset (Bloom-style Kawase)
static const float POSTFX_DISTORTION_BLUR_SCALE     = 1.0;         // Overall variable blur radius multiplier (1.0 -> 0.75/1.75 px at blurMask = 1.0)

float2 FrameBufferSize
<
    string UIWidget = "None";
    string SasBindAddress = "WW3D.FrameBufferSize";
> = float2(1920.0, 1080.0);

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

// Applies deadzone-shrunk screen-space distortion offset and optional blue-channel blur
// (both toggles on = 8-tap Kawase; single toggle on = 4-tap X-shape or +-shape fallback; both off = no blur)
float4 PS_PostFXDistortion(VSOutput In) : COLOR
{
    float4 distSample = tex2D(DistortionOffsetSampler, In.TexCoord);
    float2 rawOffset  = distSample.rg * 2 - 1;
    float2 offset     = sign(rawOffset) * max(0, abs(rawOffset) - POSTFX_DISTORTION_DEADZONE);
    float2 warpedUV   = In.TexCoord + offset * POSTFX_DISTORTION_MAX_OFFSET;
    float4 center     = tex2D(FrameBufferSampler, warpedUV);

#if POSTFX_DISTORTION_ENABLE_X_BLUR || POSTFX_DISTORTION_ENABLE_CROSS_BLUR
    float blurMask = distSample.b;

    if (blurMask > POSTFX_DISTORTION_BLUR_THRESHOLD && (abs(offset.x) + abs(offset.y)) > 0.0)
    {
        float2 texelScale = (blurMask * POSTFX_DISTORTION_BLUR_SCALE) / FrameBufferSize;

#if POSTFX_DISTORTION_ENABLE_X_BLUR
        float2 diagOffset = POSTFX_DISTORTION_DIAG_OFFSET * texelScale;
        float4 diagSum    = tex2Dlod(FrameBufferSampler, float4(warpedUV + float2( diagOffset.x,  diagOffset.y), 0, 0))
                          + tex2Dlod(FrameBufferSampler, float4(warpedUV + float2(-diagOffset.x,  diagOffset.y), 0, 0))
                          + tex2Dlod(FrameBufferSampler, float4(warpedUV + float2( diagOffset.x, -diagOffset.y), 0, 0))
                          + tex2Dlod(FrameBufferSampler, float4(warpedUV + float2(-diagOffset.x, -diagOffset.y), 0, 0));
#endif

#if POSTFX_DISTORTION_ENABLE_CROSS_BLUR
        float2 axisOffset = POSTFX_DISTORTION_AXIS_OFFSET * texelScale;
        float4 axisSum    = tex2Dlod(FrameBufferSampler, float4(warpedUV + float2( axisOffset.x, 0), 0, 0))
                          + tex2Dlod(FrameBufferSampler, float4(warpedUV + float2(-axisOffset.x, 0), 0, 0))
                          + tex2Dlod(FrameBufferSampler, float4(warpedUV + float2(0,  axisOffset.y), 0, 0))
                          + tex2Dlod(FrameBufferSampler, float4(warpedUV + float2(0, -axisOffset.y), 0, 0));
#endif

#if POSTFX_DISTORTION_ENABLE_X_BLUR && POSTFX_DISTORTION_ENABLE_CROSS_BLUR
        center = center * 0.25 + diagSum * 0.125 + axisSum * 0.0625;
#elif POSTFX_DISTORTION_ENABLE_X_BLUR
        center = center * 0.25 + diagSum * 0.1875;
#else
        center = center * 0.25 + axisSum * 0.1875;
#endif
    }
#endif

    return center;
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
