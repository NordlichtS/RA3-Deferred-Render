/* ============================================================================
BuildingsCelestialBuildUp.fx — 3ds Max 9 & 2023 Lightweight BuildUp Preview
[ALLOW_INCLUDE: NO - Standalone 3ds Max Preview FX]

- Purpose:
  Unlit dynamic-effect preview matching HLSL/BuildingsCelestialBuildUp.FX
  exportable parameters. Reproduces the exact 0.5-width ramp along TEXCOORD1.y
  (MapChannel 2), coprime-divisor morphing horizontal stripe cutout, and narrow
  PV_RecolorColor * 8 glowing boundary over flat faction-tinted DiffuseTexture.
  No PBR lighting math.
- Preview Control:
  * PV_BuildDuration > 0: plays construction from 0 to PV_BuildDuration seconds,
    then remains solid at 1.0 (e.g. 10 = plays across 0..10s).
  * PV_BuildDuration <= 0: disables timed preview and uses PV_OpacityOverride.
- Compatibility:
  * Rigid matrix transform only (no bone skinning).
  * Max 9 safe: zero loops, zero early returns, no pow(x, 3), no round(),
    no tex2Dlod().
  * Max 2023 safe: TextureColorSpace="Linear" and SRGBTexture=false on all samplers.
============================================================================ */

#define MAX_PREVIEW_NO_TANGENT
#define MAX_PREVIEW_NO_SCENE_LIGHTS
#include "MaxPreviewCommon.fxh"

float Time : TIME;

static const float CELESTIAL_BAND_WIDTH   = 0.5;
static const float CELESTIAL_STRIPE_FREQ  = 96.0;
static const float CELESTIAL_STRIPE_SPEED = 2.5;
static const float CELESTIAL_EDGE_WIDTH   = 0.125;
static const float CELESTIAL_GLOW_GAIN    = 8.0;

// ============================================================================
// Exportable Material Parameters (match HLSL/BuildingsCelestialBuildUp.FX)
// ============================================================================

texture DiffuseTexture
<
    string UIName            = "DiffuseTexture";
    string ResourceMapType   = "Normal";
    string TextureColorSpace = "Linear";
>;
sampler2D DiffuseTextureSampler < string Texture = "DiffuseTexture"; > = sampler_state
{
    Texture       = <DiffuseTexture>;
    SRGBTexture   = false;
    MinFilter     = 2;
    MagFilter     = 2;
    MipFilter     = 2;
    MipMapLodBias = -1.0;
    AddressU      = Wrap;
    AddressV      = Wrap;
};

texture NormalMap : NormalMap
<
    string UIName            = "NormalMap(LegacyUnused)";
    string ResourceMapType   = "Normal";
    string TextureColorSpace = "Linear";
>;
sampler2D NormalMapSampler < string Texture = "NormalMap"; > = sampler_state
{
    Texture       = <NormalMap>;
    SRGBTexture   = false;
    MinFilter     = 2;
    MagFilter     = 2;
    MipFilter     = 2;
    MipMapLodBias = -1.0;
    AddressU      = Wrap;
    AddressV      = Wrap;
};

float EnvMult
<
    string UIName   = "EnvMult(Reflection)";
    string UIWidget = "Slider";
    float  UIMin    = 0.0;
    float  UIMax    = 1.0;
    float  UIStep   = 0.01;
> = 1.0;

texture SpecMap
<
    string UIName            = "SpecMap";
    string ResourceMapType   = "Normal";
    string TextureColorSpace = "Linear";
>;
sampler2D SpecMapSampler < string Texture = "SpecMap"; > = sampler_state
{
    Texture       = <SpecMap>;
    SRGBTexture   = false;
    MinFilter     = 2;
    MagFilter     = 2;
    MipFilter     = 2;
    MipMapLodBias = -1.0;
    AddressU      = Wrap;
    AddressV      = Wrap;
};

bool DepthWriteEnable < string UIName = "DepthWriteEnable"; > = true;
bool AlphaTestEnable  < string UIName = "AlphaTestEnable"; >  = false;
bool CullingEnable    < string UIName = "CullingEnable"; >    = true;

// ============================================================================
// Preview-Only Build Duration Control (NEVER exported)
// ============================================================================

float PV_BuildDuration
<
    string UIName      = "PV_BuildDuration(sec,<=0=off)";
    string UIWidget    = "Spinner";
    float  UIMin       = -1.0;
    float  UIMax       = 120.0;
    float  UIStep      = 0.5;
    bool   ExportValue = false;
> = 10.0;

// ============================================================================
// Vertex & Pixel Shaders (Single Return, Zero Loops, Max 9 Safe)
// ============================================================================

struct VSInputCelestialPV
{
    float4 position  : POSITION;
    float2 texcoord0 : TEXCOORD0;
    float2 texcoord1 : TEXCOORD1;
};

struct VSOutputCelestialPV
{
    float4 Position  : POSITION;
    float4 MainTexUV : TEXCOORD0; // xy: uv0, zw: uv1 (MapChannel 2)
};

VSOutputCelestialPV VS_CelestialPreview(VSInputCelestialPV i)
{
    VSOutputCelestialPV Out;
    Out.Position  = mul(i.position, MAXwvp);
    Out.MainTexUV = float4(i.texcoord0, i.texcoord1);
    return Out;
}

float4 PS_CelestialPreview(VSOutputCelestialPV i) : COLOR
{
    float buildAlpha = ((PV_BuildDuration > 0.0)
        ? (saturate(Time / max(PV_BuildDuration, 1.0 / 256.0)))
        : (PV_OpacityOverride));

    // Exact match to EvaluateCelestialBuildUp() in HLSL/BuildingsCelestialBuildUp.FX
    float  uv1Y     = i.MainTexUV.w;
    float  bandRamp = saturate((uv1Y - 1.0) * (1.0 / CELESTIAL_BAND_WIDTH) + buildAlpha * (1.0 + 1.0 / CELESTIAL_BAND_WIDTH));
    float4 phase    = frac(
        (uv1Y * CELESTIAL_STRIPE_FREQ) / float4(2.0, 3.0, 5.0, 7.0) +
        (Time * CELESTIAL_STRIPE_SPEED) / float4(3.0, -5.0, 7.0, -2.0)
    );
    float4 tri      = abs(phase * 2.0 - 1.0);
    float  wave     = saturate(dot(tri, 0.25) * 1.5 - 0.25);
    float  thresh   = lerp(1.0 / 256.0, 255.0 / 256.0, wave);
    float  margin   = bandRamp - thresh;
    clip(margin);

    float4 dif      = tex2D(DiffuseTextureSampler, i.MainTexUV.xy);
    float4 spm      = tex2D(SpecMapSampler, i.MainTexUV.xy);
    if (AlphaTestEnable)
    {
        clip(dif.a - COMMON_ALPHA_CUTOUT_REF);
    }

    float3 factionCol = GetPreviewFactionColor();
    float3 baseSrgb   = ComputeBaseColorSrgbSmoothMask(dif.rgb, factionCol * OBJ_FACTION_COLOR_BOOST, spm.b, OBJ_FACTION_MASK_THRESHOLD);
    float  inBand     = saturate((1.0 - bandRamp) * 16.0);
    float  edgeMask   = saturate(1.0 - margin / CELESTIAL_EDGE_WIDTH) * inBand;
    float3 outLin     = baseSrgb * baseSrgb + factionCol * (CELESTIAL_GLOW_GAIN * edgeMask);
    return float4(ApplyPreviewOutputTransform(outLin), 1.0);
}

// ============================================================================
// Single Preview Technique
// ============================================================================

technique Default
{
    pass p0
    {
        VertexShader     = compile vs_3_0 VS_CelestialPreview();
        PixelShader      = compile ps_3_0 PS_CelestialPreview();
        ZEnable          = true;
        ZFunc            = LessEqual;
        ZWriteEnable     = (DepthWriteEnable);
        CullMode         = (CullingEnable ? 2 : 1);
        AlphaTestEnable  = false;
        AlphaBlendEnable = false;
    }
}
