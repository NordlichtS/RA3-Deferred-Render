/* ============================================================================
PostFX_LookupTable.FX — Dual-Layer Bloom Composite, Rational ToneMap & 3D LUT
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  Final fullscreen HDR->LDR composite: exposure, 1-tap LINEAR dual-layer bloom
  addition, parameterized rational tone mapping, and 3D LookupTexture grading.
- Completed:
  * Implemented ExposureLevel * Frame + (inner*1.5 + outer*2.5) * BloomIntensity,
    followed by lerp(saturate(sqrt(x)), x / (x + 0.25*A), B) (A=1.0, B=0.75 default) -> 3D LUT.
- Planned:
  * Tune POSTFX_TONEMAP_PIVOT_SCALE (A) and POSTFX_TONEMAP_ROLLOFF_BLEND (B) after PBR/IBL.
- Caveats:
  * High-quality techniques only (Default, DefaultBloom, ResolveOnly, ResolveOnlyBloom; no _M/_L).
  * Must maintain Linear HDR -> Bloom -> ToneMap -> sRGB 3D LUT order for map LUT compatibility.

References:
- D3D9 Linear Hardware Upsampling: Microsoft Learn (D3DTEXTUREFILTERTYPE),
  https://learn.microsoft.com/windows/win32/direct3d9/d3dtexturefiltertype
- Dual-Layer Temporal Bloom Composite & Single-Exposure Pipeline Order:
  RA3U_Shaders/PostFX_LookupTable.fx (Linear HDR -> Bloom -> Exposure -> ToneMap -> 3D LUT)
============================================================================ */

#define FORBID_FACTION_COLOR
#include "COMMON.FXH"

// ============================================================================
// Centralized ToneMapping & Bloom Composite Constants
// ============================================================================

static const float POSTFX_BLOOM_INNER_WEIGHT = 1.5;                                // Inner 256x256 bloom layer linear blend weight
static const float POSTFX_BLOOM_OUTER_WEIGHT = 2.5;                                // Outer 64x64 bloom layer linear blend weight

static const float POSTFX_LUT_SIZE           = 32.0;                               // Official RA3 3D Film LUT dimension (32x32x32)
static const float POSTFX_LUT_COORD_SCALE    = (POSTFX_LUT_SIZE - 1.0) / POSTFX_LUT_SIZE; // 31/32
static const float POSTFX_LUT_COORD_BIAS     = 0.5 / POSTFX_LUT_SIZE;              // 0.5/32

// ============================================================================
// Textures, Samplers & Vanilla SAS Parameters
// ============================================================================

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
    MipFilter = 0; // D3DTEXF_NONE
    AddressU  = 3; // D3DTADDRESS_CLAMP
    AddressV  = 3; // D3DTADDRESS_CLAMP
};

texture LookupTexture  //  Texture3D
<
    string UIWidget = "None";
    string SasBindAddress = "PostEffect.LookupTable.LookupTexture";
>;
sampler3D LookupTextureSampler
<
    string Texture = "LookupTexture";
    string UIWidget = "None";
    string SasBindAddress = "PostEffect.LookupTable.LookupTexture";
> = sampler_state
{
    Texture   = <LookupTexture>;
    MinFilter = 2; // D3DTEXF_LINEAR
    MagFilter = 2; // D3DTEXF_LINEAR
    MipFilter = 0; // D3DTEXF_NONE
    AddressU  = 3; // D3DTADDRESS_CLAMP
    AddressV  = 3; // D3DTADDRESS_CLAMP
    AddressW  = 3; // D3DTADDRESS_CLAMP
};

texture FilmTonemappingLookupTexture
<
    string UIWidget = "None";
    string SasBindAddress = "PostEffect.LookupTable.FilmTonemapping";
>;
sampler2D FilmTonemappingLookupSampler
<
    string Texture = "FilmTonemappingLookupTexture";
    string UIWidget = "None";
    string SasBindAddress = "PostEffect.LookupTable.FilmTonemapping";
> = sampler_state
{
    Texture   = <FilmTonemappingLookupTexture>;
    MinFilter = 2; // D3DTEXF_LINEAR
    MagFilter = 2; // D3DTEXF_LINEAR
    MipFilter = 0; // D3DTEXF_NONE
    AddressU  = 3; // D3DTADDRESS_CLAMP
    AddressV  = 3; // D3DTADDRESS_CLAMP
};

texture BloomInnerTexture
<
    string UIWidget = "None";
    string SasBindAddress = "Deferred.BloomInner";
>;
sampler2D BloomInnerSampler
<
    string Texture = "BloomInnerTexture";
    string UIWidget = "None";
    string SasBindAddress = "Deferred.BloomInner";
> = sampler_state
{
    Texture   = <BloomInnerTexture>;
    MinFilter = 2; // D3DTEXF_LINEAR (1-tap hardware bilinear upsample)
    MagFilter = 2; // D3DTEXF_LINEAR
    MipFilter = 0; // D3DTEXF_NONE
    AddressU  = 3; // D3DTADDRESS_CLAMP
    AddressV  = 3; // D3DTADDRESS_CLAMP
};

texture BloomOuterTexture
<
    string UIWidget = "None";
    string SasBindAddress = "Deferred.BloomOuter";
>;
sampler2D BloomOuterSampler
<
    string Texture = "BloomOuterTexture";
    string UIWidget = "None";
    string SasBindAddress = "Deferred.BloomOuter";
> = sampler_state
{
    Texture   = <BloomOuterTexture>;
    MinFilter = 2; // D3DTEXF_LINEAR (1-tap hardware bilinear upsample)
    MagFilter = 2; // D3DTEXF_LINEAR
    MipFilter = 0; // D3DTEXF_NONE
    AddressU  = 3; // D3DTADDRESS_CLAMP
    AddressV  = 3; // D3DTADDRESS_CLAMP
};

float4 BlendFactor
<
    string UIWidget = "None";
    string SasBindAddress = "PostEffect.LookupTable.BlendFactor";
> = float4(1.0, 1.0, 1.0, 1.0);

float3 ExposureLevel
<
    string UIWidget = "None";
    string SasBindAddress = "PostEffect.LookupTable.ExposureLevel";
> = float3(1.0, 1.0, 1.0);

float BloomIntensity
<
    string UIWidget = "None";
    string SasBindAddress = "PostEffect.Bloom.Intensity";
> = 0.5;

// ============================================================================
// Vertex & Pixel Shaders (SM 3.0 Only)
// ============================================================================

struct VSOutput
{
    float4 Position : POSITION;
    float2 TexCoord : TEXCOORD0;
};

// Passthrough fullscreen quad vertex shader aligned by SCRAPE renderfullquad
VSOutput VS_PostFXLookupTable(float3 Position : POSITION, float2 TexCoord : TEXCOORD0)
{
    VSOutput Out;
    Out.Position = float4(Position.xy, 0.0, 1.0); // Engine renderfullquad pre-offsets XY by (-1/W, +1/H)
    Out.TexCoord = TexCoord;                    // Texel-center UV in [0, 1]
    return Out;
}

// Resolves linear HDR scene + optional dual-layer Bloom, maps to sRGB [0,1], and applies optional 3D LUT
float4 PS_PostFXLookupTable(VSOutput In, uniform bool applyLUT, uniform bool applyBloom) : COLOR
{
    float2 uv = In.TexCoord;

    // 1. Sample linear HDR framebuffer and apply ExposureLevel once (Bloom already applied ExposureLevel at extraction)
    float3 color = max(0.0, tex2D(FrameBufferSampler, uv).rgb * ExposureLevel); // Clamp negative FP16 garbage

    // 2. Additive dual-layer Bloom composite in linear HDR space before ToneMapping
    if (applyBloom)
    {
        float3 bloomInner = tex2D(BloomInnerSampler, uv).rgb;                  // 1-tap hardware LINEAR upsample of 256x256
        float3 bloomOuter = tex2D(BloomOuterSampler, uv).rgb;                  // 1-tap hardware LINEAR upsample of 64x64
        color += (bloomInner * POSTFX_BLOOM_INNER_WEIGHT + bloomOuter * POSTFX_BLOOM_OUTER_WEIGHT) * BloomIntensity; // Accumulate HDR glow
    }

    // 3. Parallel Tone Mapping candidates (unused variables are dead-code-stripped by fxc /O2)
    float3 tmVanilla      = color * (6.0 + color) / (1.0 + 6.0 * color);           // Vanilla RA3 TONEMAPPER 2 (white = 6.0)
    float3 tmRolloff      = color / (color + 0.25);                                // Rational HDR roll-off tangent to sqrt at 0.25
    float3 tmSqrt         = sqrt(color);                                           // Unclamped Gamma 2.0 (allows hard clip > 1.0)
    float3 tmSaturateSqrt = saturate(tmSqrt);                                      // Clamped Gamma 2.0 reference

    color = saturate(tmSaturateSqrt * 0.375 + tmRolloff * 0.625);

    // 4. Optional vanilla 3D color-grading LUT aligned to 32x32x32 texel centers [0.5/32, 31.5/32]
    if (applyLUT)
    {
        float3 lutUVW     = color.rgb * POSTFX_LUT_COORD_SCALE + POSTFX_LUT_COORD_BIAS;
        float3 tableColor = tex3D(LookupTextureSampler, lutUVW).rgb;               // Sample 3D map LUT aligned to texel centers
        color = lerp(color, tableColor, BlendFactor.x);                            // Blend graded output by map BlendFactor.x
    }

    return float4(color, 1.0);
}

// ============================================================================
// Techniques (Default, DefaultBloom, ResolveOnly, ResolveOnlyBloom)
// ============================================================================

technique Default
{
    pass P0
    {
        VertexShader = compile vs_3_0 VS_PostFXLookupTable();
        PixelShader  = compile ps_3_0 PS_PostFXLookupTable(true, false);

        ZEnable          = false;
        ZWriteEnable     = false;
        ZFunc            = 4;
        CullMode         = None;
        FillMode         = SOLID;
        AlphaBlendEnable = false;
        SrcBlend         = 2;
        DestBlend        = 1;
        AlphaTestEnable  = false;
        StencilEnable    = false;
    }
}

technique DefaultBloom
{
    pass P0
    {
        VertexShader = compile vs_3_0 VS_PostFXLookupTable();
        PixelShader  = compile ps_3_0 PS_PostFXLookupTable(true, true);

        ZEnable          = false;
        ZWriteEnable     = false;
        ZFunc            = 4;
        CullMode         = None;
        FillMode         = SOLID;
        AlphaBlendEnable = false;
        SrcBlend         = 2;
        DestBlend        = 1;
        AlphaTestEnable  = false;
        StencilEnable    = false;
    }
}

technique ResolveOnly
{
    pass P0
    {
        VertexShader = compile vs_3_0 VS_PostFXLookupTable();
        PixelShader  = compile ps_3_0 PS_PostFXLookupTable(false, false);

        ZEnable          = false;
        ZWriteEnable     = false;
        ZFunc            = 4;
        CullMode         = None;
        FillMode         = SOLID;
        AlphaBlendEnable = false;
        SrcBlend         = 2;
        DestBlend        = 1;
        AlphaTestEnable  = false;
        StencilEnable    = false;
    }
}

technique ResolveOnlyBloom
{
    pass P0
    {
        VertexShader = compile vs_3_0 VS_PostFXLookupTable();
        PixelShader  = compile ps_3_0 PS_PostFXLookupTable(false, true);

        ZEnable          = false;
        ZWriteEnable     = false;
        ZFunc            = 4;
        CullMode         = None;
        FillMode         = SOLID;
        AlphaBlendEnable = false;
        SrcBlend         = 2;
        DestBlend        = 1;
        AlphaTestEnable  = false;
        StencilEnable    = false;
    }
}
