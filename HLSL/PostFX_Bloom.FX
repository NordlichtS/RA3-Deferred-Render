/* ============================================================================
PostFX_Bloom.FX — Dual-Layer Temporal Kawase Bloom (256x256 + 64x64 FP16)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  Replaces vanilla 6-texture/11-pass bloom with 3-pass fixed-square FP16
  temporal Kawase bloom (256x256 inner update + 5-tap cross blur + 64x64 outer).
- Completed:
  * Implemented uniform 3x3 (9-tap) bilinear inner downsample + [0.5, 2.0] (1.0 pivot)
    C1 Bezier soft-knee (uncapped linear above 2.0), unbounded FP16 inner.a (>2.0) boost
    channel, 0.75/1.75 subpixel 8-tap Kawase blur, 5-tap subpixel cross blur
    (Work -> History, eliminating unblurred frame-1 squares), and 0.50/0.50 inner +
    0.75/0.25 outer OLD/NEW EMA history.
- Planned:
  * Verify in-game halo spread, resolution-switch history cleanliness, and Particle/Laser bloom.
- Caveats:
  * MUST be invoked with SCRAPE renderfullquad (not renderquad) to prevent 0.5px temporal drift.
  * Keep 0.75/1.75 subpixel offsets on 64x64 (integer 1/2 offsets cause 8-dot grid artifacts).
  * Preserve vanilla SAS primer variables (TextureSizeHigh/Medium/Low, etc.) for ResolveConstant.

References:
- Karis Anti-Flicker Weighting: Brian Karis (2013), "Tone Mapping",
  https://graphicrants.blogspot.com/2013/12/tone-mapping.html
- Quadratic Soft-Knee Extraction: Jorge Jimenez (SIGGRAPH 2014),
  "Next Generation Post Processing in Call of Duty: Advanced Warfare",
  https://www.iryoku.com/next-generation-post-processing-in-call-of-duty-advanced-warfare/
- Subpixel Kawase Blur: Masaki Kawase (GDC 2003); Marius Bjorge (ARM Mali, SIGGRAPH 2015),
  "Bandwidth-Efficient Rendering",
  https://community.arm.com/cfs-file/__key/communityserver-blogs-components-weblogfiles/00-00-00-20-66/siggraph2015_2D00_mmg_2D00_marius_2D00_notes.pdf
- Exponential Moving Average (EMA): https://en.wikipedia.org/wiki/Exponential_smoothing
- D3D9 Texture Filter Rules: Microsoft Learn (D3DTEXTUREFILTERTYPE),
  https://learn.microsoft.com/windows/win32/direct3d9/d3dtexturefiltertype
============================================================================ */

#define FORBID_FACTION_COLOR
#include "COMMON.FXH"

// ============================================================================
// Centralized Bloom Constants
// ============================================================================

static const float  BLOOM_INNER_RES             = 256.0;                // Fixed square inner bloom render target width/height
static const float  BLOOM_OUTER_RES             = 64.0;                 // Fixed square outer bloom render target width/height
static const float  BLOOM_INNER_INV_RES         = 1.0 / 256.0;          // Exact dyadic texel step for 256x256 layer
static const float  BLOOM_OUTER_INV_RES         = 1.0 / 64.0;           // Exact dyadic texel step for 64x64 layer

static const float  BLOOM_INNER_GRID_STEP       = (1.0 / 3.0) * BLOOM_INNER_INV_RES; 
// Uniform 3x3 grid step in 256x256 space (1/768)


static const float  BLOOM_KAWASE_DIAG_OFFSET    = 0.75;                 // Subpixel diagonal offset preventing 64x64 8-point grid artifacts
static const float  BLOOM_KAWASE_AXIS_OFFSET    = 1.75;                 // Subpixel axial offset for 8-tap Kawase kernel
static const float  BLOOM_KAWASE_DIAG_WEIGHT    = 2.0 / 12.0;           // Weight per diagonal tap (4 * 2/12 = 8/12)
static const float  BLOOM_KAWASE_AXIS_WEIGHT    = 1.0 / 12.0;           // Weight per axial tap (4 * 1/12 = 4/12)

static const float  BLOOM_KNEE_START_SCALE      = 2.0;                  // Scales c_exp to match P0(0.5,0)-P1(1.0,0)-P2(2.0,1.0) Bezier knee
static const float  BLOOM_KNEE_LINEAR_PIVOT     = 1.0;                  // Asymptotic linear cutoff pivot (c_exp - 1.0)
static const float  BLOOM_ALPHA_MASK_THRESHOLD  = 2.0;                  // Exposed channel threshold marking ultra-bright VFX in inner.a
static const float  BLOOM_ALPHA_MASK_SCALE      = 0.25;                 // Unclamped FP16 slope above 2.0 stored in inner.a

static const float  BLOOM_CROSS_ARM_OFFSET      = 1.25 * BLOOM_INNER_INV_RES; // 1.25-texel axial cross offset on 256x256 (0.75*±1 + 0.25*±2)
static const float  BLOOM_CROSS_CENTER_WEIGHT   = 1.0 / 3.0;            // Center weight for 5-tap inner cross blur
static const float  BLOOM_CROSS_ARM_WEIGHT      = 1.0 / 6.0;            // Per-arm weight (1/3 + 4 * 1/6 = 1.0)

static const float  BLOOM_INNER_OLD_WEIGHT      = 0.50;                 // Inner layer temporal history weight (snappier response)
static const float  BLOOM_INNER_NEW_WEIGHT      = 0.50;                 // Inner layer current frame weight
static const float  BLOOM_OUTER_OLD_WEIGHT      = 0.75;                 // Outer layer temporal history weight (stronger retention)
static const float  BLOOM_OUTER_NEW_WEIGHT      = 0.25;                 // Outer layer current frame weight

static const float  BLOOM_OUTER_BOOST_BASE      = 0.5;                  // Base outer layer weight for mild highlights (inner.a = 0)
static const float  BLOOM_OUTER_BOOST_GAIN      = 1.0;                  // Unclamped linear gain per unit FP16 inner.a
// note that both layer's add weight is in PostFX_LookupTable.FX , not here.

// ============================================================================
// Textures, Samplers & Vanilla SAS Primer Parameters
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
    MinFilter = 2; // D3DTEXF_LINEAR (hardware 2x2 bilinear on 1-MIP RT)
    MagFilter = 2; // D3DTEXF_LINEAR
    MipFilter = 0; // D3DTEXF_NONE
    AddressU  = 3; // D3DTADDRESS_CLAMP
    AddressV  = 3; // D3DTADDRESS_CLAMP
};

texture SourceTexture
<
    string UIWidget = "None";
    string SasBindAddress = "PostEffect.Bloom.SourceTexture";
>;
sampler2D SourceTextureSampler
<
    string Texture = "SourceTexture";
    string UIWidget = "None";
    string SasBindAddress = "PostEffect.Bloom.SourceTexture";
> = sampler_state
{
    Texture   = <SourceTexture>;
    MinFilter = 2; // D3DTEXF_LINEAR
    MagFilter = 2; // D3DTEXF_LINEAR
    MipFilter = 0; // D3DTEXF_NONE
    AddressU  = 3; // D3DTADDRESS_CLAMP
    AddressV  = 3; // D3DTADDRESS_CLAMP
};

texture BloomInnerHistoryTexture
<
    string UIWidget = "None";
    string SasBindAddress = "Deferred.BloomInnerHistory";
>;
sampler2D BloomInnerHistorySampler
<
    string Texture = "BloomInnerHistoryTexture";
    string SasBindAddress = "Deferred.BloomInnerHistory";
> = sampler_state
{
    Texture   = <BloomInnerHistoryTexture>;
    MinFilter = 2; // D3DTEXF_LINEAR
    MagFilter = 2; // D3DTEXF_LINEAR
    MipFilter = 0; // D3DTEXF_NONE
    AddressU  = 3; // D3DTADDRESS_CLAMP
    AddressV  = 3; // D3DTADDRESS_CLAMP
};

texture BloomOuterHistoryTexture
<
    string UIWidget = "None";
    string SasBindAddress = "Deferred.BloomOuterHistory";
>;
sampler2D BloomOuterHistorySampler
<
    string Texture = "BloomOuterHistoryTexture";
    string SasBindAddress = "Deferred.BloomOuterHistory";
> = sampler_state
{
    Texture   = <BloomOuterHistoryTexture>;
    MinFilter = 2; // D3DTEXF_LINEAR
    MagFilter = 2; // D3DTEXF_LINEAR
    MipFilter = 0; // D3DTEXF_NONE
    AddressU  = 3; // D3DTADDRESS_CLAMP
    AddressV  = 3; // D3DTADDRESS_CLAMP
};

float2 SourceTextureSize
<
    string UIWidget = "None";
    string SasBindAddress = "PostEffect.Bloom.SourceTextureSize";
> = float2(1920, 1080);

float2 TargetTextureSize
<
    string UIWidget = "None";
    string SasBindAddress = "PostEffect.Bloom.TargetTextureSize";
> = float2(256, 256);

float BloomIntensity
<
    string UIWidget = "None";
    string SasBindAddress = "PostEffect.Bloom.Intensity";
> = 0.5;

float3 ExposureLevel
<
    string UIWidget = "None";
    string SasBindAddress = "PostEffect.LookupTable.ExposureLevel";
> = float3(1, 1, 1);

// Note: Preserved vanilla SAS primer declarations so SCRAPE ResolveConstant knows type/dimensions.
float2 TextureSizeHigh
<
    string UIWidget = "None";
    string SasBindAddress = "PostEffect.Bloom.TextureSizeHigh";
> = float2(0.0, 0.0);

float2 TextureSizeMedium
<
    string UIWidget = "None";
    string SasBindAddress = "PostEffect.Bloom.TextureSizeMedium";
> = float2(0.0, 0.0);

float2 TextureSizeLow
<
    string UIWidget = "None";
    string SasBindAddress = "PostEffect.Bloom.TextureSizeLow";
> = float2(0.0, 0.0);

int SurfaceFormat
<
    string UIWidget = "None";
    string SasBindAddress = "PostEffect.Bloom.SurfaceFormat";
> = 1; // SURFACE_FORMAT_A8R8G8B8

int TextureFormat
<
    string UIWidget = "None";
    string SasBindAddress = "PostEffect.Bloom.TextureFormat";
> = 1; // SURFACE_FORMAT_A8R8G8B8

// ============================================================================
// Math Helpers & Fullscreen Vertex Shader
// ============================================================================

struct VSOutput
{
    float4 Position : POSITION;
    float2 TexCoord : TEXCOORD0;
};

// Passthrough fullscreen quad vertex shader aligned by SCRAPE renderfullquad
VSOutput VS_PostFXBloom(float3 Position : POSITION, float2 TexCoord : TEXCOORD0)
{
    VSOutput Out;
    Out.Position = float4(Position.xy, 0.0, 1.0); // Engine renderfullquad pre-offsets XY by (-1/W, +1/H)
    Out.TexCoord = TexCoord;                    // Texel-center UV in [0, 1]
    return Out;
}

// Computes maximum RGB channel scalar for hue-preserving clamping and alpha tagging
float MaxChannel3(float3 rgb)
{
    return max(rgb.g, max(rgb.r, rgb.b));
}

// Applies uncapped C1 quadratic Bezier soft-knee [0.5, 2.0] (linear above 2.0) and tracks peak exposed RGB
float3 ExtractBloomExcess(float3 rawSample, inout float3 ioMaxExposed)
{
    float3 cExp  = max(0.0, rawSample) * ExposureLevel;                   // Apply linear exposure once during bloom extraction
    ioMaxExposed = max(ioMaxExposed, cExp);                               // Track peak exposed channel for >2.0 FP16 VFX tag
    float3 kneeT = saturate(sqrt(max(cExp * BLOOM_KNEE_START_SCALE, 1.0)) - 1.0); // Exact Bezier parameter t in [0,1] for [0.5, 2.0]
    return max(kneeT * kneeT, cExp - BLOOM_KNEE_LINEAR_PIVOT);            // C1 smooth at 0.5/2.0, strictly uncapped linear above 2.0
}

// Samples 8-tap subpixel Kawase kernel (0.75 / 1.75) on a square history texture (uncapped)
float3 SampleKawase8Tap(sampler2D historySampler, float2 uv, float invRes)
{
    float  d = BLOOM_KAWASE_DIAG_OFFSET * invRes;                         // Inner diagonal ring offset (0.75 texel)
    float  a = BLOOM_KAWASE_AXIS_OFFSET * invRes;                         // Outer axial ring offset (1.75 texel)

    float3 diagSum = 0.0;
    diagSum += tex2D(historySampler, uv + float2(-d, -d)).rgb;            // Top-left diagonal tap
    diagSum += tex2D(historySampler, uv + float2( d, -d)).rgb;            // Top-right diagonal tap
    diagSum += tex2D(historySampler, uv + float2(-d,  d)).rgb;            // Bottom-left diagonal tap
    diagSum += tex2D(historySampler, uv + float2( d,  d)).rgb;            // Bottom-right diagonal tap

    float3 axisSum = 0.0;
    axisSum += tex2D(historySampler, uv + float2(-a, 0.0)).rgb;           // Left axial tap
    axisSum += tex2D(historySampler, uv + float2( a, 0.0)).rgb;           // Right axial tap
    axisSum += tex2D(historySampler, uv + float2(0.0, -a)).rgb;           // Top axial tap
    axisSum += tex2D(historySampler, uv + float2(0.0,  a)).rgb;           // Bottom axial tap

    float3 blurred = diagSum * BLOOM_KAWASE_DIAG_WEIGHT + axisSum * BLOOM_KAWASE_AXIS_WEIGHT; // Normalized 12-part weighted average
    return max(0.0, blurred);                                             // Guard against negative FP16 garbage (no upper cap)
}

// ============================================================================
// Pixel Shaders: 9+8 = 17 texld Inner, 5 texld Cross Blur & 4+8 = 12 texld Outer Uncapped Bloom
// ============================================================================

// Pass 1 (256x256): Uniform 3x3 9-tap extraction on FrameBuffer + 8-tap Kawase blur on InnerHistory = 17 texld
float4 PS_TemporalBloomInnerUpdate(VSOutput In) : COLOR
{
    float2 uv = In.TexCoord;
    float  s  = BLOOM_INNER_GRID_STEP;

    float3 sumExcess  = 0.0;
    float3 maxExposed = 0.0;

    // Uniform 3x3 bilinear grid tiling the 256x256 cell on PostEffect.FrameBufferTexture
    sumExcess += ExtractBloomExcess(tex2D(FrameBufferSampler, uv + float2(-s, -s)).rgb, maxExposed); // Tap 1
    sumExcess += ExtractBloomExcess(tex2D(FrameBufferSampler, uv + float2( 0, -s)).rgb, maxExposed); // Tap 2
    sumExcess += ExtractBloomExcess(tex2D(FrameBufferSampler, uv + float2( s, -s)).rgb, maxExposed); // Tap 3
    sumExcess += ExtractBloomExcess(tex2D(FrameBufferSampler, uv + float2(-s,  0)).rgb, maxExposed); // Tap 4
    sumExcess += ExtractBloomExcess(tex2D(FrameBufferSampler, uv                 ).rgb, maxExposed); // Tap 5
    sumExcess += ExtractBloomExcess(tex2D(FrameBufferSampler, uv + float2( s,  0)).rgb, maxExposed); // Tap 6
    sumExcess += ExtractBloomExcess(tex2D(FrameBufferSampler, uv + float2(-s,  s)).rgb, maxExposed); // Tap 7
    sumExcess += ExtractBloomExcess(tex2D(FrameBufferSampler, uv + float2( 0,  s)).rgb, maxExposed); // Tap 8
    sumExcess += ExtractBloomExcess(tex2D(FrameBufferSampler, uv + float2( s,  s)).rgb, maxExposed); // Tap 9

    float3 currentInput = sumExcess * (1.0 / 9.0);                        // Equal-weight 9-tap average (uncapped)
    float  ultraBrightA = max(0.0, (MaxChannel3(maxExposed) - BLOOM_ALPHA_MASK_THRESHOLD) * BLOOM_ALPHA_MASK_SCALE); // Unclamped FP16 >2.0 tag

    // 8-tap subpixel Kawase blur on Deferred.BloomInnerHistory and snappy EMA blend (0.50 / 0.50)
    float3 blurredHistory = SampleKawase8Tap(BloomInnerHistorySampler, uv, BLOOM_INNER_INV_RES); // Taps 10..17
    float3 blendedRgb     = BLOOM_INNER_OLD_WEIGHT * blurredHistory + BLOOM_INNER_NEW_WEIGHT * currentInput;

    return float4(blendedRgb, ultraBrightA);
}

// Pass 1b (256x256): 5-tap subpixel cross blur (Work -> History) filtering RGBA simultaneously = 5 texld
float4 PS_TemporalBloomInnerCrossBlur(VSOutput In) : COLOR
{
    float2 uv = In.TexCoord;
    float  o  = BLOOM_CROSS_ARM_OFFSET;

    float4 center = tex2D(SourceTextureSampler, uv);                      // Tap 1: center pixel
    float4 armSum = 0.0;
    armSum += tex2D(SourceTextureSampler, uv + float2(-o, 0.0));          // Tap 2: left arm
    armSum += tex2D(SourceTextureSampler, uv + float2( o, 0.0));          // Tap 3: right arm
    armSum += tex2D(SourceTextureSampler, uv + float2(0.0, -o));          // Tap 4: top arm
    armSum += tex2D(SourceTextureSampler, uv + float2(0.0,  o));          // Tap 5: bottom arm

    return max(0.0, center * BLOOM_CROSS_CENTER_WEIGHT + armSum * BLOOM_CROSS_ARM_WEIGHT);
}

// Pass 2 (64x64): Uniform 2x2 4-tap downsample on BloomInner (SourceTexture) + 8-tap Kawase blur on OuterHistory = 12 texld
float4 PS_TemporalBloomOuterUpdate(VSOutput In) : COLOR
{
    float2 uv = In.TexCoord;

    // 4-tap box downsample of 256x256 inner layer modulated by unclamped FP16 alpha boost (0.5 + 1.0 * inner.a)
    float4 s0 = tex2D(SourceTextureSampler, uv + float2(-BLOOM_INNER_INV_RES, -BLOOM_INNER_INV_RES)); // Tap 1: top-left 2x2 block
    float4 s1 = tex2D(SourceTextureSampler, uv + float2( BLOOM_INNER_INV_RES, -BLOOM_INNER_INV_RES)); // Tap 2: top-right 2x2 block
    float4 s2 = tex2D(SourceTextureSampler, uv + float2(-BLOOM_INNER_INV_RES,  BLOOM_INNER_INV_RES)); // Tap 3: bottom-left 2x2 block
    float4 s3 = tex2D(SourceTextureSampler, uv + float2( BLOOM_INNER_INV_RES,  BLOOM_INNER_INV_RES)); // Tap 4: bottom-right 2x2 block

    float3 b0 = max(0.0, s0.rgb) * (BLOOM_OUTER_BOOST_BASE + BLOOM_OUTER_BOOST_GAIN * max(0.0, s0.a)); // Uncapped FP16 VFX energy boost
    float3 b1 = max(0.0, s1.rgb) * (BLOOM_OUTER_BOOST_BASE + BLOOM_OUTER_BOOST_GAIN * max(0.0, s1.a)); // Uncapped FP16 VFX energy boost
    float3 b2 = max(0.0, s2.rgb) * (BLOOM_OUTER_BOOST_BASE + BLOOM_OUTER_BOOST_GAIN * max(0.0, s2.a)); // Uncapped FP16 VFX energy boost
    float3 b3 = max(0.0, s3.rgb) * (BLOOM_OUTER_BOOST_BASE + BLOOM_OUTER_BOOST_GAIN * max(0.0, s3.a)); // Uncapped FP16 VFX energy boost

    float3 currentInput   = (b0 + b1 + b2 + b3) * 0.25;                   // Equal-weight 4-tap average into 64x64 (uncapped)

    // 8-tap subpixel Kawase blur (0.75 / 1.75) on Deferred.BloomOuterHistory and strong-retention EMA blend (0.75 / 0.25)
    float3 blurredHistory = SampleKawase8Tap(BloomOuterHistorySampler, uv, BLOOM_OUTER_INV_RES); // Taps 5..12
    float3 blendedRgb     = BLOOM_OUTER_OLD_WEIGHT * blurredHistory + BLOOM_OUTER_NEW_WEIGHT * currentInput;

    return float4(blendedRgb, 1.0);
}

// ============================================================================
// Techniques (SM 3.0 Only, Explicit D3D9 RenderStates)
// ============================================================================

technique TemporalBloomInnerUpdate
{
    pass P0
    {
        VertexShader = compile vs_3_0 VS_PostFXBloom();
        PixelShader  = compile ps_3_0 PS_TemporalBloomInnerUpdate();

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

technique TemporalBloomInnerCrossBlur
{
    pass P0
    {
        VertexShader = compile vs_3_0 VS_PostFXBloom();
        PixelShader  = compile ps_3_0 PS_TemporalBloomInnerCrossBlur();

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

technique TemporalBloomOuterUpdate
{
    pass P0
    {
        VertexShader = compile vs_3_0 VS_PostFXBloom();
        PixelShader  = compile ps_3_0 PS_TemporalBloomOuterUpdate();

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
