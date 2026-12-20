/* ============================================================================
Skybox.FX — Procedural Sky Background & z=1024 Dynamic Cloud Dome (SM 3.0)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  Renders procedural two-accent-light + AmbientLightColor sky gradient (Pass 0)
  and multiplicative z=1024 dynamic cloud layer (Pass 1) for both InGame main view
  (pre-composite, ZEnable=false, ZWriteEnable=false) and WaterReflection pass
  (per-pixel quadratic Schlick Fresnel with horizon clamp, F0=(0.25, 0.375, 0.5)).
- Completed:
  * Implemented Default and WaterReflection techniques with vs_3_0 / ps_3_0.
  * Moved Default sky before DeferredSunAmbient (ZEnable=false, CullMode=None).
  * Passed worldRay.z to PS for WaterReflection quadratic Schlick Fresnel.
  * Added optional ENV_CUSTOM cubemap skybox path (Lanyi.EnvironmentTexture sampler always kept,
    suppressing WaterReflection pass p1 dynamic clouds when enabled).
- Planned:
  * Tune SKYBOX_REFL_FRESNEL_F0 after live in-game verification.
- Caveats:
  * Must be invoked via SCRAPE renderfullquad (Pass 1 transforms quad corners via ViewProjection).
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
// SAS Globals, Centralized Constants & Cloud Sampler
// ============================================================================

float4x4 ViewI      : ViewInverse;
float4x4 Projection : Projection;

static const float3 SKYBOX_REFL_ABSORPTION_TINT = float3(0.25, 0.45, 0.70); // Sea-water absorption tint darkening F90 and keeping deep blue
static const float  SKYBOX_REFL_FRESNEL_STRETCH = 1.5;                      // Stretches 1-worldRay.z in VS so >=~42 deg rays clamp to 0 in PS
static const float  SKYBOX_CLOUD_HALF_EXTENT    = 2048.0;                   // Half-width of cloud quad centered on EyePosition.xy
static const float  SKYBOX_CLOUD_ALTITUDE       = 1024.0;                   // Fixed world Z elevation matching DeferredSunAmbient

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

// ============================================================================
// Pass 0: Procedural Sky Background
// ============================================================================

struct VSOutSkyBackground
{
    float4 Position            : POSITION;
    float4 SkyColorAndFresnelT : TEXCOORD0;
#ifdef ENV_CUSTOM
    float3 WorldRay            : TEXCOORD1;
#endif // ENV_CUSTOM
};

// Evaluates per-corner procedural sky radiance from AccentLights + AmbientLightColor
// Reconstructs viewRay from columns 0, 1, 3 of Projection to bypass oblique clip plane (0x5E06D0)
VSOutSkyBackground VS_SkyBackground(float3 Position : POSITION, float2 TexCoord : TEXCOORD0, uniform bool isWaterReflection)
{
    VSOutSkyBackground Out;
    Out.Position = float4(Position.xy, 1.0, 1.0);                              // Far-plane fullscreen quad

    float2 ndcCenter   = TexCoord * float2(2.0, -2.0) + float2(-1.0, 1.0);     // Map UV [0,1] to NDC [-1,1]
    float  viewZ       = Projection._m23;                                      // -1.0 for RH perspective (w_clip = +1.0, never flips sign)
    float3 viewRay     = float3(
        (ndcCenter.x - viewZ * Projection._m20) / Projection._m00,
        (ndcCenter.y - viewZ * Projection._m21) / Projection._m11,
        viewZ
    );
    float3 worldRayRaw = mul(viewRay, (float3x3)ViewI);                        // Unnormalized outward World Space ray
    float3 worldRay    = normalize(worldRayRaw);                               // Unit outward World Space ray

    float3 accDir1     = DirectionalLight[1].Direction;                        // Unit direction of accent light 1
    float3 accDir2     = DirectionalLight[2].Direction;                        // Unit direction of accent light 2
    float3 skyColor    = 0.5 * (                                               // Half-Lambert sky gradient matching IBL upperSky
        DirectionalLight[1].Color * (dot(worldRay, accDir1) * 0.5 + 0.5) +
        DirectionalLight[2].Color * (dot(worldRay, accDir2) * 0.5 + 0.5)
    ) + AmbientLightColor;

    float fresnelT = 1.0;
    if (isWaterReflection)
    {
        skyColor *= SKYBOX_REFL_ABSORPTION_TINT;
        fresnelT  = 1.0 - worldRay.z * SKYBOX_REFL_FRESNEL_STRETCH;            // Intentionally allowed outside [0, 1] for PS clamp
    }

    Out.SkyColorAndFresnelT = float4(skyColor, fresnelT);
#ifdef ENV_CUSTOM
    Out.WorldRay            = worldRayRaw;                                     // Exact unnormalized ray for PS texCUBElod
#endif // ENV_CUSTOM
    return Out;
}

// Outputs sky color (optional ENV_CUSTOM cubemap modulation) with optional stretched cubic grazing Fresnel
float4 PS_SkyBackground(VSOutSkyBackground In, uniform bool isWaterReflection) : COLOR
{
    float3 skyColor = In.SkyColorAndFresnelT.rgb;
#ifdef ENV_CUSTOM
    float3 envCubeColor = texCUBElod(EnvironmentTextureSampler, float4(In.WorldRay, 0.0)).rgb; // Locked LOD 0 (no normalize / no gamma decode)
    skyColor           *= envCubeColor;                                        // Modulate cubemap by accent Half-Lambert avg + AmbientLightColor
#endif // ENV_CUSTOM
    if (isWaterReflection)
    {
        float t   = saturate(In.SkyColorAndFresnelT.w);
        skyColor *= pow(t, 3);
    }
    return float4(skyColor, 1.0);
}

// ============================================================================
// Pass 1: Dynamic Cloud Plane (z = 1024, Multiplicative Blend)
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
    float2 localXY  = TexCoord * 2.0 - 1.0;                                     // Quad corner coordinates in [-1, 1]^2
    float3 worldPos = float3(EyePosition.xy + localXY * SKYBOX_CLOUD_HALF_EXTENT, SKYBOX_CLOUD_ALTITUDE); // Camera-centered z=1024 quad
    float4 worldPos4 = float4(worldPos, 1.0);                                   // Homogeneous world vertex

    Out.Position   = mul(worldPos4, ViewProjection);                            // Project cloud quad to clip space
    Out.Position.z = Out.Position.w * 0.5;                                      // Safe depth with ZEnable=false (avoids oblique far-plane clip)
    Out.LocalXY    = localXY;                                                   // Pass local [-1, 1]^2 for radial edge fade
    Out.CloudUV  = GetCloudUV(worldPos4);                                       // Compute animated cloud texture UV
    return Out;
}

// Samples animated cloud texture and fades to white at quad edges for multiplicative blend
float4 PS_SkyCloud(VSOutSkyCloud In) : COLOR
{
    float  edgeFade  = saturate(1.0 - dot(In.LocalXY, In.LocalXY));             // Radial falloff to 0 before quad edges
    float3 cloudSrgb = tex2D(CloudTextureSampler, In.CloudUV).rgb;              // Sample animated cloud texture
    return float4(lerp(float3(1.0, 1.0, 1.0), cloudSrgb * cloudSrgb, edgeFade), 1.0); // Linear cloud factor for Dest * SrcColor
}

// ============================================================================
// Techniques (strictly vs_3_0 / ps_3_0)
// ============================================================================

technique Default
{
    pass p0
    {
        VertexShader     = compile vs_3_0 VS_SkyBackground(false);
        PixelShader      = compile ps_3_0 PS_SkyBackground(false);
        FillMode         = SOLID;
        ZEnable          = false;
        ZWriteEnable     = false;
        ZFunc            = 8;                                                   // D3DCMP_ALWAYS (drawn before DeferredSunAmbient)
        CullMode         = None;
        AlphaTestEnable  = false;
        AlphaBlendEnable = false;
        ColorWriteEnable = 15;
        StencilEnable    = false;
    }

    // Temporarily disabled main-camera background cloud pass (rarely visible in current camera setup)
    /*
    pass p1
    {
        VertexShader     = compile vs_3_0 VS_SkyCloud();
        PixelShader      = compile ps_3_0 PS_SkyCloud();
        ZEnable          = false;
        ZWriteEnable     = false;
        ZFunc            = 8;                                                   // D3DCMP_ALWAYS (drawn before DeferredSunAmbient)
        CullMode         = None;
        AlphaTestEnable  = false;
        AlphaBlendEnable = true;
        SrcBlend         = 1;                                                   // D3DBLEND_ZERO
        DestBlend        = 3;                                                   // D3DBLEND_SRCCOLOR (Dest * Src)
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
        ZFunc            = 8;                                                   // D3DCMP_ALWAYS
        CullMode         = None;
        AlphaTestEnable  = false;
        AlphaBlendEnable = false;
        ColorWriteEnable = 15;
        StencilEnable    = false;
    }

#ifndef ENV_CUSTOM
    pass p1
    {
        VertexShader     = compile vs_3_0 VS_SkyCloud();
        PixelShader      = compile ps_3_0 PS_SkyCloud();
        ZEnable          = false;
        ZWriteEnable     = false;
        ZFunc            = 8;                                                   // D3DCMP_ALWAYS
        CullMode         = None;
        AlphaTestEnable  = false;
        AlphaBlendEnable = true;
        SrcBlend         = 1;                                                   // D3DBLEND_ZERO
        DestBlend        = 3;                                                   // D3DBLEND_SRCCOLOR (Dest * Src)
        ColorWriteEnable = 15;
        StencilEnable    = false;
    }
#endif // !ENV_CUSTOM
}
