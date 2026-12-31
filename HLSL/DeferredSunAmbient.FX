/* ============================================================================
DeferredSunAmbient.FX — LinearizeDepth, PBR/IBL Sun+Ambient Composite & Stencil Bit 2 Clear
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  Provides three fullscreen passes:
  1) LinearizeDepth: converts RT3 hardware NDC depth to View Space Z in WW3D.DepthTexture.
  2) Default: Hardware Early-Z (Z=1.0, GREATER) PBR/IBL Sun + Procedural Sky/Cloud + Shroud composite.
  3) ClearStencilBit2: clears hardware Stencil bit 2 across the fullscreen quad.
- Completed:
  * Removed 5-region debug preview split and GBUFFER_PREVIEW_CENTER_* constants.
  * Added WW3D.DepthTexture sampler and LinearizeDepth technique (reading RT3).
  * Switched MatID decoding to exact int equality (clips MatID==0 directly, fixing black sky).
  * Switched RT1.b to linear roughness directly, replaced GGX with parabolic specular + terminator cutoff,
    swapped ground/object shadow biases (0.5 vs 1.25), aligned TrilinearShadowPCF with FXFXH,
  * Added 4 lighting category multipliers, modularized helper functions, and optional
    ENV_CUSTOM cubemap environment reflection (Lanyi.EnvironmentTexture sampler always kept).
  * Routed envF0 to baseColorLinear * metalness for COMMON_MATID_COMMUNITY_PBR (MatID == 3).
  * Switched direct sun parabolic specular from R·L to per-pixel explicit N·H
    (rsqrt(halfLenSq + 1e-8) + saturate(dot(N, H))) with tunable
    DEFERRED_SUN_HALF_FADE_THRESHOLD = 1.0 / 64.0 grazing fade.
  * Fixed RH viewDir sign (normalize(-worldPosRelEye) -> Eye - worldPos, RH/LH-safe) and switched
    reflectDir to standard HLSL reflect(-viewDir, worldNormal), restoring dotVN, reflectDir R,
    Fresnel, and sun half-vector L+V; guarded ComputeReflectionCloudUV R.z & branch with
    DEFERRED_CLOUD_MIN_RZ; clamped EvaluateHorizonBlend sharpness >= 0.5; added ShadowMapSampler
    BorderColor 0xFFFFFFFF; replaced pow(x, 3) with explicit x * x * x.
  * Unified RT1.r face-on specular peak decode ([0, 16] linear via 4x scale),
    replaced terminatorMask with dotNL, fixed float3 sunF0 truncation via baseColorHue
    face-on tint + dotVH grazing white boost capped at 16.0, and unified skybox
    envF0 = baseColorLinear * metalness (no COMMON_MATID_COMMUNITY_PBR branch).
  * Updated style multipliers: SUN_DIFFUSE=1.0, SUN_SPEC=2.4, IRRADIANCE=0.5, SKYBOX=1.0.
- Planned:
  * Tune roughness/metalness/horizon blur constants after live in-game verification.
- Caveats:
  * Must be invoked via SCRAPE renderfullquad; never add double half-pixel offset.
  * Outputs linear HDR to FrameRenderTarget (tone mapping happens in PostFX_LookupTable).
============================================================================ */

// #define ENV_CUSTOM
// #define SHADOW_DARKEN_ENV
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
// Fullscreen SAS Parameters & Centralized Constants (dyadic / UNORM-aligned)
// ============================================================================

float4x4 ViewI       : ViewInverse;
float4x4 ProjectionI : ProjectionInverse;

float2 FrameBufferSize
<
    string UIWidget = "None";
    string SasBindAddress = "WW3D.FrameBufferSize";
> = float2(1920.0, 1080.0);

float2 MapCellSize
<
    string UIWidget = "None";
    string SasBindAddress = "Terrain.Map.CellSize";
> = float2(10.0, 10.0);

static const float DEFERRED_UNORM_DECODE_GAIN    = 2.0 * (255.0 / 256.0); // Restores 2x UNORM8 RT0 Gamma 2.0 with 255/256 alignment
static const float DEFERRED_SHADOW_DEPTH_SCALE   = 255.0;                 // Depth contrast multiplier matching FXFXH TrilinearShadowPCF
static const float DEFERRED_SHADOW_BIAS_GROUND   = 0.5;                   // PCF start bias for ground MatID (caster already lowered)
static const float DEFERRED_SHADOW_BIAS_OBJECT   = 1.25;                  // PCF start bias for non-ground objects (prevents self-shadowing)
static const float DEFERRED_HORIZON_BLUR_SCALE   = 1.0;                   // Calibrated procedural horizon transition scale, BIGGER = BLUR
static const float DEFERRED_CLOUD_ALTITUDE       = 1024.0;                // Fixed world Z altitude of dynamic reflection cloud plane
static const float DEFERRED_CLOUD_MIN_RZ         = 0.125;                 // Minimum reflection Z for cloud projection & fade-out floor
static const float DEFERRED_CLOUD_MIP_BIAS       = 2.5;                   // Log2 mip bias on perceptual roughness (<= ~0.177 -> 0, 1.0 -> 2.5)
static const float DEFERRED_ENV_MIP_BIAS         = 8.0;                   // Log2 mip bias for prefiltered cubemap (cmft 9 mips: 0..8)
static const float DEFERRED_SHROUD_GRID_EDGE     = 1.0 / 16.0;            // Shroud grid line
static const float DEFERRED_SHROUD_GRID_SIZE     = 30.0 * sqrt(2.0);      // Shroud grid size
static const float DEFERRED_HDR_CLAMP_MAX        = 128.0;                  // Safe FP16 upper bound for HDR output
static const float DEFERRED_SPEC_DECODE_SCALE    = 4.0;                   // 4x sRGB decode scale for [0, 16] linear face-on peak
static const float DEFERRED_SUN_WHITE_PEAK_MAX   = 16.0;                  // Grazing white peak cap matching [0, 16] RT1.r range

// Lighting category style multipliers (applied before final summation)
static const float DEFERRED_MULT_SUN_DIFFUSE     = 1.0;
static const float DEFERRED_MULT_SUN_SPEC        = 2.4;
static const float DEFERRED_MULT_IRRADIANCE      = 0.5;
static const float DEFERRED_MULT_SKYBOX          = 1.0;
static const float DEFERRED_SUN_HALF_FADE_THRESHOLD = 1.0 / 64.0;  // Soft grazing fade threshold on |L + V|^2 (theta_LV > ~172.8 deg)

// ============================================================================
// Inlined Math Helpers
// ============================================================================

// Decodes normalized World Space normal from [-1, +1]^2 octahedron coordinates
float3 DecodeOctahedronNormal(float2 encodedOct)
{
    float3 octNormal = float3(encodedOct.x, encodedOct.y, 1.0 - abs(encodedOct.x) - abs(encodedOct.y)); // L1 plane Z
    float  unfoldAmt = saturate(-octNormal.z);                                  // Mirror lower-hemisphere quadrants back
    octNormal.xy    += float2(
        (octNormal.x >= 0.0) ? (-unfoldAmt) : (unfoldAmt),
        (octNormal.y >= 0.0) ? (-unfoldAmt) : (unfoldAmt)
    );
    return normalize(octNormal);
}

// Reconstructs linear View Space Z from hardware NDC depth [0, 1] using ProjectionInverse
float ReconstructViewDepthFromHardwareZ(float hardwareNdcZ, float4x4 projInverse)
{
    float4 viewZW = mul(float4(0, 0, hardwareNdcZ, 1), projInverse);      // Transform NDC Z to View Space
    return viewZW.z / viewZW.w;
}

// Evaluates 2x2 bilinear hardware-offset PCF shadow visibility (aligned with FXFXH TrilinearShadowPCF)
float TrilinearShadowPCF(sampler2D shadowSampler, float3 shadowUV, float4 sm4, float shadowBias)
{
    float4 samples;
    samples.x = tex2Dlod(shadowSampler, float4(shadowUV.xy,          0, 0)).x; // LU (0, 0)
    samples.y = tex2Dlod(shadowSampler, float4(shadowUV.xy + sm4.yz, 0, 0)).x; // LD (0, w)
    samples.z = tex2Dlod(shadowSampler, float4(shadowUV.xy + sm4.zx, 0, 0)).x; // RU (w, 0)
    samples.w = tex2Dlod(shadowSampler, float4(shadowUV.xy + sm4.zw, 0, 0)).x; // RD (w, w)

    float2 fracUV = frac(shadowUV.xy / sm4.w);                                     // Sub-texel bilinear fraction
    float4 lit    = saturate((samples - shadowUV.z) * DEFERRED_SHADOW_DEPTH_SCALE + shadowBias);
    float2 bLR    = lerp(lit.xy, lit.zw, fracUV.x);                                // Interpolate horizontally
    return lerp(bLR.x, bLR.y, fracUV.y);                                           // Interpolate vertically
}

// Evaluates parabolic sun specular lobe on per-pixel half-vector N·H and outputs V·H for grazing Fresnel
float EvaluateParabolicSunSpec(float3 worldNormal, float3 viewDir, float3 sunDir, float invRoughness, out float outDotVH)
{
    float3 halfRaw     = sunDir + viewDir;                                      // Unnormalized sun halfway vector
    float  halfLenSq   = dot(halfRaw, halfRaw);                                 // |L + V|^2 = 2 * (1 + L·V)
    halfLenSq = max(halfLenSq, DEFERRED_SUN_HALF_FADE_THRESHOLD) ;  // both G term and avoid zero divison 
    float3 halfWayVec  = halfRaw * rsqrt(halfLenSq);                     // Reuse halfLenSq; prevents IEEE-754 0*INF=NaN
    float  dotNH       = saturate(dot(worldNormal, halfWayVec));                   // One-sided half-vector cosine (never abs())
    outDotVH           = saturate(dot(viewDir, halfWayVec));                       // Half-vector view cosine for sun grazing Fresnel
    float  specOOA     = invRoughness * invRoughness;           // Parabolic slope 1 / alpha^2 (matches GGX width at theta = alpha)
    float  lobe        = saturate(dotNH * specOOA + 1 - specOOA);
    return pow( lobe, 3);                          // Soft cubic tail (integer pow will become mult in compiler)
}

// Computes animated direct-light ground cloud shadow UV at world position
float2 ComputeDirectCloudUV(float4 worldPos4)
{
    float4 cloudMul = worldPos4.xyzz * Cloud.WorldPositionMultiplier_XYZZ;
    return cloudMul.xy - cloudMul.zw + Cloud.CurrentOffsetUV;
}

// Projects view reflection ray R from pixelCloudUV onto fixed z = DEFERRED_CLOUD_ALTITUDE cloud plane
float2 ComputeReflectionCloudUV(float2 pixelCloudUV, float3 worldPos, float3 reflectDir)
{
    float  cloudHeight = DEFERRED_CLOUD_ALTITUDE - worldPos.z;
    float4 rProj       = reflectDir.xyzz * Cloud.WorldPositionMultiplier_XYZZ;
    return pixelCloudUV + (rProj.xy - rProj.zw) * (cloudHeight / max(reflectDir.z, DEFERRED_CLOUD_MIN_RZ));
}

// Evaluates linear-roughness-scaled horizon transition factor reusing invRoughness = 1 / linearRoughness
float EvaluateHorizonBlend(float reflectDirZ, float invRoughness)
{
    float horizonSharp = reflectDirZ * invRoughness / DEFERRED_HORIZON_BLUR_SCALE ;
    return smoothstep(0, 1, (horizonSharp * 0.5 + 0.5));
} // max rough 1.0 -> inv rough 1.0 -> sharpness 0.5 -> RZ[-1,+1] * 0.5 + 0.5 -> [0, 1]

// Evaluates Half-Lambert average of DirectionalLight[1..2] plus AmbientLightColor
float3 EvaluateAccentLightAverage(float3 dir)
{
    return 0.5 * (
        DirectionalLight[1].Color * (dot(dir, DirectionalLight[1].Direction) * 0.5 + 0.5) +
        DirectionalLight[2].Color * (dot(dir, DirectionalLight[2].Direction) * 0.5 + 0.5)
    ) + AmbientLightColor;
}

// ============================================================================
// Samplers: Shroud, Cloud, EnvironmentTexture, ShadowMap, DepthTexture, and G-Buffer RT0..RT3
// ============================================================================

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

texture ShroudTexture
<
    string UIWidget = "None";
    string SasBindAddress = "Terrain.Shroud.Texture";
>;
sampler2D ShroudTextureSampler
<
    string Texture = "ShroudTexture";
    string SasBindAddress = "Terrain.Shroud.Texture";
> = sampler_state
{
    Texture   = <ShroudTexture>;
    MinFilter = 2;
    MagFilter = 2;
    MipFilter = 0;
    AddressU  = 3;
    AddressV  = 3;
};

texture CloudTexture
<
    string UIWidget = "None";
    string SasBindAddress = "Terrain.Cloud.Texture";
>;
sampler2D CloudTextureSampler
<
    string Texture = "CloudTexture";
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

texture ShadowMap
<
    string UIWidget = "None";
    string SasBindAddress = "Sas.Shadow[0].ShadowMap";
>;
sampler2D ShadowMapSampler
<
    string Texture = "ShadowMap";
    string SasBindAddress = "Sas.Shadow[0].ShadowMap";
> = sampler_state
{
    Texture     = <ShadowMap>;
    MinFilter   = 1;
    MagFilter   = 1;
    MipFilter   = 0;
    AddressU    = 4;
    AddressV    = 4;
    BorderColor = 0xFFFFFFFF;
};

texture DepthTexture
<
    string UIWidget = "None";
    string SasBindAddress = "WW3D.DepthTexture";
>;
sampler2D DepthTextureSampler
<
    string Texture = "DepthTexture";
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

texture GBuffer0Tex
<
    string UIWidget = "None";
    string SasBindAddress = "Deferred.GBuffer0";
>;
sampler2D GBuffer0Sampler
<
    string Texture = "GBuffer0Tex";
    string SasBindAddress = "Deferred.GBuffer0";
> = sampler_state
{
    Texture   = <GBuffer0Tex>;
    MinFilter = 1;
    MagFilter = 1;
    MipFilter = 0;
    AddressU  = 3;
    AddressV  = 3;
};

texture GBuffer1Tex
<
    string UIWidget = "None";
    string SasBindAddress = "Deferred.GBuffer1";
>;
sampler2D GBuffer1Sampler
<
    string Texture = "GBuffer1Tex";
    string SasBindAddress = "Deferred.GBuffer1";
> = sampler_state
{
    Texture   = <GBuffer1Tex>;
    MinFilter = 1;
    MagFilter = 1;
    MipFilter = 0;
    AddressU  = 3;
    AddressV  = 3;
};

texture GBuffer2Tex
<
    string UIWidget = "None";
    string SasBindAddress = "Deferred.GBuffer2";
>;
sampler2D GBuffer2Sampler
<
    string Texture = "GBuffer2Tex";
    string SasBindAddress = "Deferred.GBuffer2";
> = sampler_state
{
    Texture   = <GBuffer2Tex>;
    MinFilter = 1;
    MagFilter = 1;
    MipFilter = 0;
    AddressU  = 3;
    AddressV  = 3;
};

// Retained exclusively for technique LinearizeDepth
texture GBuffer3Tex
<
    string UIWidget = "None";
    string SasBindAddress = "Deferred.GBuffer3";
>;
sampler2D GBuffer3Sampler
<
    string Texture = "GBuffer3Tex";
    string SasBindAddress = "Deferred.GBuffer3";
> = sampler_state
{
    Texture   = <GBuffer3Tex>;
    MinFilter = 1;
    MagFilter = 1;
    MipFilter = 0;
    AddressU  = 3;
    AddressV  = 3;
};

// ============================================================================
// LinearizeDepth Pass (RT3 Hardware NDC Z -> WW3D.DepthTexture View Space Z)
// ============================================================================

struct VSOutLinearizeDepth
{
    float4 Position : POSITION;
    float2 ScreenUV : TEXCOORD0;
};

// Outputs fullscreen quad at Z=0 with texel-centered screen UVs for RT3 depth conversion
VSOutLinearizeDepth VS_LinearizeDepth(float3 Position : POSITION, float2 TexCoord : TEXCOORD0)
{
    VSOutLinearizeDepth Out;
    Out.Position = float4(Position.xy, 0, 1);                              // Near-plane quad (ZEnable=false)
    Out.ScreenUV = TexCoord;                                                    // Texel-aligned UV from renderfullquad
    return Out;
}

// Converts hardware NDC depth in RT3 to linear View Space Z
float4 PS_LinearizeDepth(VSOutLinearizeDepth In) : COLOR
{
    float ndcZ  = tex2D(GBuffer3Sampler, In.ScreenUV).r;                        // Sample hardware NDC depth from RT3
    float viewZ = ReconstructViewDepthFromHardwareZ(ndcZ, ProjectionI);         // Reconstruct linear View Space Z
    return float4(viewZ, viewZ, viewZ, 1.0);                                    // Broadcast ViewZ to all RGB channels
}

// ============================================================================
// Main Composite Vertex Shader (Far-Plane Z=1.0 for Hardware Early-Z)
// ============================================================================

struct VSOutput
{
    float4 Position    : POSITION;
    float2 ScreenUV    : TEXCOORD0;
    float3 WorldEyeDir : TEXCOORD1;
};

// Outputs far-plane quad (Z=1.0) for Hardware Early-Z (GREATER) and precomputes unit View-Z eye ray
VSOutput DefaultVS(float3 Position : POSITION, float2 TexCoord : TEXCOORD0)
{
    VSOutput Out;
    Out.Position = float4(Position.xy, 1, 1);                              // Exact far plane for Hardware Early-Z
    Out.ScreenUV = TexCoord;                                                    // Texel-centered UV from renderfullquad

    float2 ndcCenter              = TexCoord * float2(2, -2) + float2(-1, 1); // Map UV [0,1] to NDC [-1,1]
    float4 screenFarPlanePosition = float4(ndcCenter, 1, 1);                // Far-plane clip point
    float4 viewFarPlanePosition4  = mul(screenFarPlanePosition, ProjectionI);   // Transform to homogeneous View Space
    float3 viewFarPlanePosition   = viewFarPlanePosition4.xyz / viewFarPlanePosition4.w; // Dehomogenize View Space point
    float3 viewEyeDir             = viewFarPlanePosition / viewFarPlanePosition.z; // RH viewZ < 0 flips ray: ViewZ == +1.0 (surface -> camera)
    Out.WorldEyeDir               = mul(viewEyeDir, (float3x3)ViewI);           // World ray pointing surface -> camera (+V)
    return Out;
}

// ============================================================================
// Main Composite Pixel Shader: Parabolic Sun + Procedural Sky/Cloud IBL + Shroud
// ============================================================================

float4 PS_DeferredSunAmbient(VSOutput In) : COLOR
{
    float2 uv = In.ScreenUV;                                                    // Screen UV in [0, 1] (+Y Down)

    // Sample G-Buffer RT0..RT2 and linearized ViewZ from WW3D.DepthTexture
    float4 rt0   = tex2D(GBuffer0Sampler, uv);                                  // RT0 (A8R8G8B8): Base color (2x Gamma 2.0)
    float4 rt1   = tex2D(GBuffer1Sampler, uv);                                  // RT1 (A8R8G8B8): SpecPeak, Metalness, LinearRoughness, MatID
    float4 rt2   = tex2D(GBuffer2Sampler, uv);                                  // RT2 (G16R16): Octahedron WorldNormal in RG
    float  viewZ = tex2D(DepthTextureSampler, uv).r;                            // Linear View Space Z from LinearizeDepth

    // Decode exact integer MatID from COMMON.FXH registry; clip only sky/unwritten pixels (0)
    int matId = DecodeGBufferMatID(rt1.a);
    if (matId == COMMON_MATID_SKY)
    {
        clip(-1);
    }

    // Decode linear base albedo, PBR material channels, and octahedron WorldNormal
    float3 srgb            = rt0.rgb * DEFERRED_UNORM_DECODE_GAIN;              // Rescale 2x UNORM8 RT0 with 255/256 alignment
    float3 baseColorLinear = srgb * srgb;                                       // Convert Gamma 2.0 albedo to linear [0, 4)
    float  s               = rt1.r * DEFERRED_SPEC_DECODE_SCALE;                // Remap 0.25x face-on spec sRGB [0, 1] to [0, 4]
    float  specPeak        = s * s;                                             // Linear face-on specular peak [0, 16]
    float  metalness       = rt1.g ; // smoothstep(0, 1, rt1.g);                       // Smooth-shaped metalness mask [0, 1]
    float  linearRoughness = (rt1.b * 255 + 1) / 256.0;                     // Non-zero linear roughness in [1/256, 1.0]
    float  invRoughness    = 1.0 / linearRoughness;                             // Smoothness reciprocal reused for spec & horizon blur
    float3 worldNormal     = DecodeOctahedronNormal(rt2.rg * 2 - 1);        // Unfold G16R16 octahedron WorldNormal

    // Reconstruct WorldPos, ViewDir, ReflectDir, and 1/64-normalized BaseColorHue
    float3 worldPosRelEye = viewZ * In.WorldEyeDir;                             // Camera-relative World Space offset
    float3 worldPos       = ViewI[3].xyz + worldPosRelEye;                      // Absolute World Space position
    float4 worldPos4      = float4(worldPos, 1.0);                              // Homogeneous world position
    float3 viewDir        = normalize(-worldPosRelEye);                         // Unit vector surface -> camera (Eye - worldPos, RH/LH-safe)
    float  dotVN          = saturate(dot(worldNormal, viewDir));                // Clamped view cosine
    float3 reflectDir     = reflect(-viewDir, worldNormal);                     // Standard HLSL view reflection ray R
    float3 baseColorHue   = (baseColorLinear * 63 + 1) / dot(float4(baseColorLinear, 1), float4(21, 21, 21, 1));

    // Evaluate Sun shadow (TrilinearShadowPCF with ground MatID bias) and ground cloud shadow
    float3 sunDir         = DirectionalLight[0].Direction;                      // Unit vector toward primary sun
    float3 sunColor       = DirectionalLight[0].Color;                          // Primary directional light HDR color
    float  dotNL          = saturate(dot(worldNormal, sunDir));                 // Clamped Lambert cosine for diffuse & sun spec

    bool   isGround       = ((matId == COMMON_MATID_TERRAIN) || (matId == COMMON_MATID_GROUND_OBJECT));
    float  shadowVis      = 1.0;

    if (HasShadow)
    {
        float  shadowBias = (isGround)                                          // Select ground vs object bias via exact int equality
                          ? (DEFERRED_SHADOW_BIAS_GROUND)
                          : (DEFERRED_SHADOW_BIAS_OBJECT);
        float4 shadowClip = mul(worldPos4, ShadowMapWorldToShadow);             // Project world point into shadow clip space
        float3 shadowUV   = shadowClip.xyz / shadowClip.w;                      // Perspective divide to shadow UV + depth
        shadowVis         = TrilinearShadowPCF(                                 // Evaluate FXFXH-aligned 2x2 PCF visibility
            ShadowMapSampler,
            shadowUV,
            Shadowmap_Zero_Zero_OneOverMapSize_OneOverMapSize,
            shadowBias
        );
        sunColor *= shadowVis;                                                  // Attenuate sun by shadow visibility
    }

    float2 pixelCloudUV = ComputeDirectCloudUV(worldPos4);                      // Animated ground cloud shadow UV
    float3 cloudSrgb    = tex2D(CloudTextureSampler, pixelCloudUV).rgb;         // Sample cloud attenuation map
    sunColor           *= cloudSrgb * cloudSrgb;                                // Convert cloud sample to linear (Gamma 2.0)

    // Evaluate Direct Sun diffuse + Fresnel-boosted parabolic specular (dotNL attenuation replaces hard terminatorMask)
    float3 diffuseAlbedo  = baseColorLinear * (1.0 - metalness);                // Dielectric diffuse albedo
    float  dotVH;
    float  sunSpecLobe    = EvaluateParabolicSunSpec(worldNormal, viewDir, sunDir, invRoughness, dotVH);
    float3 sunFaceOnPeak  = specPeak * lerp(1.0, baseColorHue, metalness);      // Restore metal hue without altering face-on brightness
    float  sunGrazing     = 1.0 - max(dotVH, linearRoughness);                  // Roughness clamps grazing Fresnel boost
    float  whitePeak      = min(invRoughness, DEFERRED_SUN_WHITE_PEAK_MAX);     // Pure-white grazing ceiling capped at 16.0
    float3 sunFresnelPeak = lerp(sunFaceOnPeak, max(sunFaceOnPeak, whitePeak), pow(sunGrazing, 3));
    float3 sunDiffuse     = diffuseAlbedo * (sunColor * dotNL);                 // Direct sun diffuse contribution (1.0x Lambert anchor)
    float3 sunSpec        = sunSpecLobe * sunFresnelPeak * (sunColor * dotNL);  // Direct sun specular contribution

    // Evaluate procedural ambient diffuse irradiance from AccentLights + AmbientLightColor
    float3 irradiance     = EvaluateAccentLightAverage(worldNormal);
    float3 ambientDiffuse = diffuseAlbedo * irradiance;                         // Ambient diffuse contribution

    // Evaluate optional shadowed sun-aligned darkening (reuses parabolic sunSpecLobe; applies to all env paths)
    float  skyShadowFactor  = 1.0;                                              // Default 1 (no shadow darkening when SHADOW_DARKEN_ENV is off)
#ifdef SHADOW_DARKEN_ENV
    skyShadowFactor         = 1.0 - (1.0 - shadowVis) * sunSpecLobe;            // Attenuate accent sky when shadowed & aligned with sun lobe
#endif // SHADOW_DARKEN_ENV

    // Evaluate ambient specular base + mutually exclusive ENV_CUSTOM cubemap vs dynamic cloud detail
    float3 upperSky         = EvaluateAccentLightAverage(reflectDir);           // Two-accent Half-Lambert avg + AmbientLightColor
    float3 shadowedUpperSky = lerp(AmbientLightColor, upperSky, skyShadowFactor);
    float  horizonMix       = EvaluateHorizonBlend(reflectDir.z, invRoughness); // Roughness-scaled horizon smoothstep
    float3 envColor         = lerp(AmbientLightColor, shadowedUpperSky, horizonMix); // Base/ground ambient specular (retains shadow darkening)

    bool   allowEnvDetail   = (!isGround) && (matId != COMMON_MATID_BASIC_NEUTRAL); // Exclude ground & BasicW3D neutral from cubemap/cloud detail
#ifdef ENV_CUSTOM
    if (allowEnvDetail)
    {
        float  envMip       = log2(linearRoughness) + DEFERRED_ENV_MIP_BIAS;    // cmft prefiltered cubemap (9 mips: 0..8)
        float3 envCubeColor = texCUBElod(EnvironmentTextureSampler, float4(reflectDir, envMip)).rgb; // Raw cubemap (no gamma decode)
        envColor            = envCubeColor * shadowedUpperSky;                  // Attenuate only accent lights; floor stays envCubeColor * AmbientLightColor
    }
#else // !ENV_CUSTOM
    if (allowEnvDetail && (reflectDir.z > DEFERRED_CLOUD_MIN_RZ))
    {
        float2 refCloudUV   = ComputeReflectionCloudUV(pixelCloudUV, worldPos, reflectDir); // Intersect R with z=1024 cloud plane
        float  cloudFade    = saturate((reflectDir.z - DEFERRED_CLOUD_MIN_RZ) * 2);         // Fade out R.z in [0.625 -> 0.125]
        float  cloudMip     = log2(linearRoughness) + DEFERRED_CLOUD_MIP_BIAS;              // Equivalent to log2(sqrt(linearRoughness)) + bias
        float3 refCloudSrgb = tex2Dlod(CloudTextureSampler, float4(refCloudUV, 0, cloudMip)).rgb;
        envColor           *= lerp(1, refCloudSrgb * refCloudSrgb, cloudFade);
    }
#endif // ENV_CUSTOM

    float  grazing      = 1.0 - max(dotVN, linearRoughness);
    // Grazing term clamped by roughness, simulates G term
    float3 envF0        = baseColorLinear * metalness;                          // Skybox rule: dielectric F0=0, metal F0=live RT0 baseColorLinear
    float3 envFresnel   = lerp(envF0, 1.0, pow(grazing, 3));
    // Schlick grazing approx (integer pow will become mult in compiler)
    float3 ambientSpec  = envColor * envFresnel;                                // Ambient specular contribution

    // Apply Shroud + grid mask
    float2 tileFrac        = frac(worldPos.xy / DEFERRED_SHROUD_GRID_SIZE);     // Normalized tile coordinates
    float  gridMask        = (min(tileFrac.x, tileFrac.y) < DEFERRED_SHROUD_GRID_EDGE) ? (1.0) : (0.0);
    float2 shroudUV        = (worldPos4.xy + Shroud.ScaleUV_OffsetUV.zw) * Shroud.ScaleUV_OffsetUV.xy;
    float3 shroudColor     = tex2D(ShroudTextureSampler, shroudUV).rgb;         // Sample fog-of-war shroud
    float3 effectiveShroud = lerp(shroudColor, float3(1, 1, 1), gridMask);// Preserve crisp tile grid lines in shroud

    // Multiply each lighting category by its style multiplier before summing
    float3 totalLight = sunDiffuse     * DEFERRED_MULT_SUN_DIFFUSE
                      + sunSpec        * DEFERRED_MULT_SUN_SPEC
                      + ambientDiffuse * DEFERRED_MULT_IRRADIANCE
                      + ambientSpec    * DEFERRED_MULT_SKYBOX;
    float3 litColor   = clamp(totalLight * effectiveShroud, 0, DEFERRED_HDR_CLAMP_MAX);
    float3 finalColor = (matId == COMMON_MATID_UNLIT) ? (baseColorLinear) : (litColor);
    return float4(finalColor, 1.0);
}

// ============================================================================
// Stencil Bit 2 Clear Pass (Fullquad, Zero Color Write)
// ============================================================================

float4 VS_ClearStencilBit2(float3 Position : POSITION) : POSITION
{
    return float4(Position.xy, 0, 1);
}

float4 PS_ClearStencilBit2() : COLOR
{
    return float4(0, 0, 0, 0);
}

// ============================================================================
// Techniques (strictly vs_3_0 / ps_3_0)
// ============================================================================

technique Default
{
    pass p0
    {
        VertexShader     = compile vs_3_0 DefaultVS();
        PixelShader      = compile ps_3_0 PS_DeferredSunAmbient();
        FillMode            = SOLID;
        ZEnable             = true;
        ZWriteEnable        = false;
        ZFunc               = 5;    // D3DCMP_GREATER: Hardware Early-Z skips sky (Z == 1.0)
        DepthBias           = 0;
        SlopeScaleDepthBias = 0;
        CullMode         = None;
        AlphaTestEnable  = false;
        AlphaBlendEnable = false;
        ColorWriteEnable = 15;
        StencilEnable    = false;
    }
}

technique LinearizeDepth
{
    pass p0
    {
        VertexShader     = compile vs_3_0 VS_LinearizeDepth();
        PixelShader      = compile ps_3_0 PS_LinearizeDepth();
        FillMode         = SOLID;
        ZEnable          = false;
        ZWriteEnable     = false;
        CullMode         = None;
        AlphaTestEnable  = false;
        AlphaBlendEnable = false;
        ColorWriteEnable = 15;
        StencilEnable    = false;
    }
}

technique ClearStencilBit2
{
    pass p0
    {
        VertexShader     = compile vs_3_0 VS_ClearStencilBit2();
        PixelShader      = compile ps_3_0 PS_ClearStencilBit2();
        FillMode         = SOLID;
        ZEnable          = false;
        ZWriteEnable     = false;
        CullMode         = None;
        AlphaTestEnable  = false;
        AlphaBlendEnable = false;
        ColorWriteEnable = 0;
        StencilEnable    = true;
        StencilFunc      = Always;
        StencilPass      = Zero;
        StencilFail      = Keep;
        StencilZFail     = Keep;
        StencilRef       = 0;
        StencilMask      = 4;
        StencilWriteMask = 4;
    }
}
