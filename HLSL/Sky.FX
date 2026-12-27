/* ============================================================================
Sky.FX — Procedural / Cubemap Sky Background & Soft Distance Fade (SM 3.0)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  Renamed from Skybox.FX to Sky.FX for drop-in community mod compatibility
  while keeping internal technique routing controlled by ingame.scrapeo.
  1) Default: Drawn immediately AFTER DeferredSunAmbient with near-far-plane
     NDC depth (ZEnable=true, ZFunc=LESSEQUAL) for Hardware Early-Z rejection
     of foreground pixels and smooth alpha fade of distant geometry into sky.
  2) WaterReflection: Pre-fills the 512x512 reflection target with sea-water
     absorption tint and stretched cubic grazing Fresnel (no distance fade).
- Completed:
  * Renamed Skybox.FX -> Sky.FX and updated references in ingame.scrapeo.
  * Aligned ENV_CUSTOM cubemap blending with DeferredSunAmbient.FX:
    accentAvg * envCubeColor + AmbientLightColor (moved AmbientLightColor to PS).
  * Added ProjectionI-driven soft distance fade (SKY_FADE_START_RATIO..END_RATIO)
    with near-NDC-far Early-Z and strictly zero clip()/texkill in PS.
  * Disabled dynamic cloud pass p1 in BOTH Default and WaterReflection
    (CloudTextureSampler, VS_SkyCloud, PS_SkyCloud retained as backup).
- Planned:
  * Tune SKY_FADE_START_RATIO, SKY_FADE_END_RATIO, and SKY_REFL_ABSORPTION_TINT
    after live in-game verification.
- Caveats:
  * Must be invoked via SCRAPE renderfullquad; never add double half-pixel offset.
  * Never introduce clip() in PS_SkyBackground (would disable Hardware Early-Z).
============================================================================ */

// #define ENV_CUSTOM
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
// SAS Globals, Centralized Constants & Samplers
// ============================================================================

float4x4 ViewI       : ViewInverse;
float4x4 Projection  : Projection;
float4x4 ProjectionI : ProjectionInverse;

static const float3 SKY_REFL_ABSORPTION_TINT = float3(0.25, 0.45, 0.70); // Sea-water absorption tint darkening F90 and keeping deep blue
static const float  SKY_REFL_FRESNEL_STRETCH = 1.5;                      // Stretches 1-worldRay.z in VS so >=~42 deg rays clamp to 0 in PS
static const float  SKY_FADE_START_RATIO     = 0.75;                     // Starts soft sky fade at 75% of camera FarClip
static const float  SKY_FADE_END_RATIO       = 0.98;                     // Reaches full sky opacity before far-plane clip at 100%
static const float  SKY_CLOUD_HALF_EXTENT    = 2048.0;                   // Backup cloud quad half-width centered on EyePosition.xy
static const float  SKY_CLOUD_ALTITUDE       = 1024.0;                   // Backup fixed world Z elevation matching DeferredSunAmbient

texture CloudTexture
<
    string UIWidget = "None";
    string SasBindAddress = "Terrain.Cloud.Texture";
>;
sampler2D CloudTextureSampler
<
    string Texture = "CloudTexture";
    string UIWidget = "None";
    string SasBindAddress = "Terrain.Cloud.Texture";
> = sampler_state
{
    Texture   = <CloudTexture>;
    MinFilter = 2;
    MagFilter = 2;
    MipFilter = 2;
    AddressU  = 1;
    AddressV  = 1;
};

texture EnvironmentTexture
<
    string UIWidget = "None";
    string SasBindAddress = "Lanyi.EnvironmentTexture";
    string ResourceType = "Cube";
>;
samplerCUBE EnvironmentTextureSampler
<
    string Texture = "EnvironmentTexture";
    string SasBindAddress = "Lanyi.EnvironmentTexture";
    string ResourceType = "Cube";
> = sampler_state
{
    Texture   = <EnvironmentTexture>;
    MinFilter = 2;
    MagFilter = 2;
    MipFilter = 2;
    AddressU  = 3;
    AddressV  = 3;
    AddressW  = 3;
};

texture DepthTexture
<
    string UIWidget = "None";
    string SasBindAddress = "WW3D.DepthTexture";
>;
sampler2D DepthTextureSampler
<
    string Texture = "DepthTexture";
    string UIWidget = "None";
    string SasBindAddress = "WW3D.DepthTexture";
> = sampler_state
{
    Texture   = <DepthTexture>;
    MinFilter = 1;
    MagFilter = 1;
    MipFilter = 0;
    AddressU  = 3;
    AddressV  = 3;
};

// ============================================================================
// Pass 0: Procedural / ENV_CUSTOM Sky Background with Soft Distance Fade
// ============================================================================

struct VSOutSkyBackground
{
    float4 Position               : POSITION;
    float4 AccentColorAndFresnelT : TEXCOORD0;
    float4 ScreenUVAndFade        : TEXCOORD1;
#ifdef ENV_CUSTOM
    float3 WorldRay               : TEXCOORD2;
#endif // ENV_CUSTOM
};

// Evaluates per-corner two-accent Half-Lambert average (without AmbientLightColor)
// Reconstructs viewRay from columns 0, 1, 3 of Projection to bypass oblique clip plane (0x5E06D0)
VSOutSkyBackground VS_SkyBackground(float3 Position : POSITION, float2 TexCoord : TEXCOORD0, uniform bool isWaterReflection)
{
    VSOutSkyBackground Out;

    float2 ndcCenter   = TexCoord * float2(2.0, -2.0) + float2(-1.0, 1.0); // Map UV [0, 1] to NDC [-1, 1]
    float  viewZ       = Projection._m23;                                  // -1.0 for RH perspective (w_clip = +1.0, never flips sign)
    float3 viewRay     = float3(
        (ndcCenter.x - viewZ * Projection._m20) / Projection._m00,
        (ndcCenter.y - viewZ * Projection._m21) / Projection._m11,
        viewZ
    );
    float3 worldRayRaw = mul(viewRay, (float3x3)ViewI);                    // Unnormalized outward World Space ray
    float3 worldRay    = normalize(worldRayRaw);                           // Unit outward World Space ray

    // Two-accent Half-Lambert average ONLY (AmbientLightColor is added in PS after optional cubemap multiply)
    float3 accentAvg   = 0.5 * (
        DirectionalLight[1].Color * (dot(worldRay, DirectionalLight[1].Direction) * 0.5 + 0.5) +
        DirectionalLight[2].Color * (dot(worldRay, DirectionalLight[2].Direction) * 0.5 + 0.5)
    );

    float fresnelT = 1.0;
    if (isWaterReflection)
    {
        Out.Position        = float4(Position.xy, 1.0, 1.0);               // Far-plane fullscreen quad (ZEnable=false)
        fresnelT            = 1.0 - worldRay.z * SKY_REFL_FRESNEL_STRETCH; // Intentionally allowed outside [0, 1] for PS clamp
        Out.ScreenUVAndFade = float4(TexCoord, 0.0, 0.0);
    }
    else
    {
        // Derive camera far clip from ProjectionI and project fade-start distance to near-far NDC depth for Early-Z
        float4 farView       = mul(float4(0, 0, 1, 1), ProjectionI);
        float  farDist       = abs(farView.z / farView.w);
        float  fadeStartDist = farDist * SKY_FADE_START_RATIO;
        float  fadeEndDist   = farDist * SKY_FADE_END_RATIO;
        float4 clipFade      = mul(float4(0, 0, -fadeStartDist, 1), Projection); // RH camera looks down -Z
        float  ndcFadeZ      = saturate(clipFade.z / clipFade.w);
        Out.Position         = float4(Position.xy, ndcFadeZ, 1.0);
        Out.ScreenUVAndFade  = float4(TexCoord, fadeStartDist, 1.0 / max(fadeEndDist - fadeStartDist, 1.0));
    }

    Out.AccentColorAndFresnelT = float4(accentAvg, fresnelT);
#ifdef ENV_CUSTOM
    Out.WorldRay               = worldRayRaw;                              // Exact unnormalized ray for PS texCUBElod
#endif // ENV_CUSTOM
    return Out;
}

// Outputs sky color (optional ENV_CUSTOM cubemap modulation) with zero clip() to keep Hardware Early-Z intact
float4 PS_SkyBackground(VSOutSkyBackground In, uniform bool isWaterReflection) : COLOR
{
    float3 skyColor = In.AccentColorAndFresnelT.rgb;
#ifdef ENV_CUSTOM
    float3 envCubeColor = texCUBElod(EnvironmentTextureSampler, float4(In.WorldRay, 0.0)).rgb; // Locked LOD 0 (no normalize / no gamma decode)
    skyColor            = skyColor * envCubeColor + AmbientLightColor;     // Match DeferredSunAmbient IBL modulation
#else
    skyColor           += AmbientLightColor;
#endif // ENV_CUSTOM

    if (isWaterReflection)
    {
        float t   = saturate(In.AccentColorAndFresnelT.w);
        skyColor *= SKY_REFL_ABSORPTION_TINT * pow(t, 3);
        return float4(skyColor, 1.0);
    }

    // Soft distance fade from distant geometry into sky background (empty sky reaches fadeAlpha = 1.0)
    float sceneDist = abs(tex2D(DepthTextureSampler, In.ScreenUVAndFade.xy).r);
    float fadeAlpha = smoothstep(0.0, 1.0, (sceneDist - In.ScreenUVAndFade.z) * In.ScreenUVAndFade.w);
    return float4(skyColor, fadeAlpha);
}

// ============================================================================
// Backup: Dynamic Cloud Plane (z = 1024, Multiplicative Blend — Currently Disabled)
// ============================================================================

struct VSOutSkyCloud
{
    float4 Position : POSITION;
    float2 LocalXY  : TEXCOORD0;
    float2 CloudUV  : TEXCOORD1;
};

// Projects renderfullquad corners onto z=1024 world cloud plane centered at camera XY
VSOutSkyCloud VS_SkyCloud(float3 Position : POSITION, float2 TexCoord : TEXCOORD0)
{
    VSOutSkyCloud Out;
    float2 localXY   = TexCoord * 2.0 - 1.0;                               // Quad corner coordinates in [-1, 1]^2
    float3 worldPos  = float3(EyePosition.xy + localXY * SKY_CLOUD_HALF_EXTENT, SKY_CLOUD_ALTITUDE); // Camera-centered z=1024 quad
    float4 worldPos4 = float4(worldPos, 1.0);                              // Homogeneous world vertex

    Out.Position   = mul(worldPos4, ViewProjection);                       // Project cloud quad to clip space
    Out.Position.z = Out.Position.w * 0.5;                                 // Safe depth with ZEnable=false (avoids oblique far-plane clip)
    Out.LocalXY    = localXY;                                              // Pass local [-1, 1]^2 for radial edge fade
    Out.CloudUV    = GetCloudUV(worldPos4);                                // Compute animated cloud texture UV
    return Out;
}

// Samples animated cloud texture and fades to white at quad edges for multiplicative blend
float4 PS_SkyCloud(VSOutSkyCloud In) : COLOR
{
    float  edgeFade  = saturate(1.0 - dot(In.LocalXY, In.LocalXY));        // Radial falloff to 0 before quad edges
    float3 cloudSrgb = tex2D(CloudTextureSampler, In.CloudUV).rgb;         // Sample animated cloud texture
    return float4(lerp(1, cloudSrgb * cloudSrgb, edgeFade), 1.0);          // Linear cloud factor for Dest * SrcColor
}

// ============================================================================
// Techniques (strictly vs_3_0 / ps_3_0; dynamic cloud pass p1 disabled in both)
// ============================================================================

technique Default
{
    pass p0
    {
        VertexShader     = compile vs_3_0 VS_SkyBackground(false);
        PixelShader      = compile ps_3_0 PS_SkyBackground(false);
        FillMode         = SOLID;
        ZEnable          = true;
        ZWriteEnable     = false;
        ZFunc            = 4;                                              // D3DCMP_LESSEQUAL (Early-Z skips foreground)
        CullMode         = None;
        AlphaTestEnable  = false;
        AlphaBlendEnable = true;
        SrcBlend         = 5;                                              // D3DBLEND_SRCALPHA
        DestBlend        = 6;                                              // D3DBLEND_INVSRCALPHA
        ColorWriteEnable = 15;
        StencilEnable    = false;
    }

    // Dynamic cloud rendering disabled (kept as backup)
    /*
    pass p1
    {
        VertexShader     = compile vs_3_0 VS_SkyCloud();
        PixelShader      = compile ps_3_0 PS_SkyCloud();
        FillMode         = SOLID;
        ZEnable          = false;
        ZWriteEnable     = false;
        ZFunc            = 8;                                              // D3DCMP_ALWAYS
        CullMode         = None;
        AlphaTestEnable  = false;
        AlphaBlendEnable = true;
        SrcBlend         = 1;                                              // D3DBLEND_ZERO
        DestBlend        = 3;                                              // D3DBLEND_SRCCOLOR (Dest * Src)
        ColorWriteEnable = 15;
        StencilEnable    = false;
    }
    */
}

technique WaterReflection
{
    pass p0
    {
        VertexShader     = compile vs_3_0 VS_SkyBackground(true);
        PixelShader      = compile ps_3_0 PS_SkyBackground(true);
        FillMode         = SOLID;
        ZEnable          = false;
        ZWriteEnable     = false;
        ZFunc            = 8;                                              // D3DCMP_ALWAYS
        CullMode         = None;
        AlphaTestEnable  = false;
        AlphaBlendEnable = false;
        ColorWriteEnable = 15;
        StencilEnable    = false;
    }

    // Dynamic cloud rendering disabled in WaterReflection too (kept as backup)
    /*
    pass p1
    {
        VertexShader     = compile vs_3_0 VS_SkyCloud();
        PixelShader      = compile ps_3_0 PS_SkyCloud();
        FillMode         = SOLID;
        ZEnable          = false;
        ZWriteEnable     = false;
        ZFunc            = 8;                                              // D3DCMP_ALWAYS
        CullMode         = None;
        AlphaTestEnable  = false;
        AlphaBlendEnable = true;
        SrcBlend         = 1;                                              // D3DBLEND_ZERO
        DestBlend        = 3;                                              // D3DBLEND_SRCCOLOR (Dest * Src)
        ColorWriteEnable = 15;
        StencilEnable    = false;
    }
    */
}
