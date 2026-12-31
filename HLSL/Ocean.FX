/* ============================================================================
Ocean.FX — Zero-Refraction Additive Water (vs_3_0 / ps_3_0)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  Renders additive (ONE/ONE) ocean water surface with dynamic/analytic waves,
  screen-space reflection, dual-layer sun specular, foam, and shadows.
- Completed:
  * Switched StaticDisplacementTextureSampler to 2x denser UV (0.005) with tex2Dbias (-2.0).
  * Implemented Vfar->Rfar->Rdown (k=0.5) reflection reprojection with C1 smoothstep
    R.z attenuation over [0, 1], D3D9 0.5-texel offset, no Y-flip + hardware CLAMP,
    separate reflection quadratic Schlick Fresnel (F0=0.5 on R·N) and sun Fresnel
    (F0=0.25 on saturate(dot(V_in, R))^6), dual sun specular (parabolic 1.25 core +
    (R·L)^8 0.25 trail), PCF2x2 +1.5 shadow bias fix, and single normal normalize.
  * Packed VS->PS into 6 unsplit TEXCOORDs (TEXCOORD0..5): moved dynamic wave normal
    finite-difference (WaveNormalXY), foamHeightGain, orthographic shadow UV,
    Blinn-Phong sun halfway vector (N·H, always enabled), and microfacet Fresnel base
    (1 - saturate(dot(V, H)), raised via PS pow) into VS_HIGH, saving 3
    DisplacementTexture fetches in PS_ULTRAHIGH.
  * Added OCEAN_SUN_HALF_FADE_THRESHOLD = 1.0 / 64.0 soft grazing fade on |L + V|^2
    and zero-NaN rsqrt normalization for sunHalfway.
  * Fixed near-camera 3D wave distortion & upward float: symmetric clamp on
    rawWaveDisp, separated XY (similar-triangle view-space depth + World mesh-span
    density) vs Z (dynamic EyePosition.z - baseWaterZ altitude + mesh density +
    near-plane fade) attenuation, removed pre-displacement isOutOfRange -1024 sink
    in favor of flattened hardware clipping, and used NaN-safe viewDir normalize.
  * Enabled Stencil bit 2 == 0 water-avoidance test (inherited by OceanNoVertexTexture.FX).
- Planned:
  * Pending in-game verification: near-camera ocean displacement & shore alignment.
  * Long-term: evaluate reusing idle 16-bit Alpha channel of WaterReflectionTexture.
- Caveats:
  * Shared source included by OceanNoVertexTexture.FX (#define DONT_DO_DYNAMIC_DISPLACEMENT);
    both DO_DYNAMIC_DISPLACEMENT and analytic fallback branches must compile cleanly.
============================================================================ */

#if !defined(DONT_DO_DYNAMIC_DISPLACEMENT)
#define DO_DYNAMIC_DISPLACEMENT
#endif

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
// Group A: Vanilla Hardcoded Constants (exact vanilla values noted)
// ============================================================================

static const float OCEAN_DISP_CLAMP_MAX       = 1.0 / 8.0;        // vanilla: 0.13 (hard limit preventing wave X/Y foldover)
static const float OCEAN_DISP_WORLD_SCALE     = 300.0;            // vanilla: 300.0 (world-space wave displacement multiplier)
static const float OCEAN_FOAM_WORLD_SCALE     = 300.0;            // vanilla: 300.0 (foam blend scale matching wave displacement)
static const float OCEAN_FOAM1_UV_SCALE       = 1.0 / 200.0;      // vanilla: 0.005 (Foam1Scalar UV multiplier)
static const float OCEAN_FOAM2_UV_SCALE       = 1.0 / 250.0;      // vanilla: 0.004 (Foam2Scalar UV multiplier)
static const float OCEAN_FOAM_ANIM_SPEED      = 1.0 / 90.0;       // vanilla: 0.011 (FoamSpeed * Time multiplier)
static const float OCEAN_FOAM_HEIGHT_SCALE    = 0.2;              // vanilla: 0.2 (height blend factor scaling foam intensity)
static const float OCEAN_FOAM_INTENSITY_MIN   = 1.0 / 40.0;       // vanilla: 0.025 (minimum ambient foam visibility floor)
static const float OCEAN_FOAM_INTENSITY_MAX   = 3.0;              // vanilla: 3.0 (maximum foam intensity clamp)
static const float OCEAN_NORMAL_UV_SCALE      = 1.0 / 400.0;      // vanilla: 0.0025 (overrides OctaveScalar, was 1/400)
static const float OCEAN_NORMAL_ANIM_SPEED    = 3.0 / 200.0;      // vanilla: 0.015 ( 1 / 66.6)
static const float OCEAN_NORMAL_DIV_ANGLE_RAD = radians(60);      // vanilla: radians(55.0) (overrides OctaveDivergenceAngle)
static const float OCEAN_WAVE_NORMAL_Z        = 0.01;             // vanilla: 0.01 (base Z before wave normal scaling)
static const float OCEAN_WAVE_NORMAL_SCALE    = 50.0;             // vanilla: 50.0 (dynamic wave slope amplification factor)
static const float OCEAN_STATIC_NORMAL_WEIGHT = 0.2;              // vanilla: 0.2 (static normal perturbation blend weight)
static const float OCEAN_SHADOW_DISTORT_SCALE = 1.0 / 128.0;      // vanilla: 0.01 (shadow UV perturbation strength)

// ============================================================================
// Group B: Rewrite-Added Constants (not present in vanilla Ocean.fx)
// ============================================================================

static const float OCEAN_DISP_NEAR_MARGIN     = 32.0;             // View-space depth deadzone (> camera near plane) where wave offset is 0
static const float OCEAN_DISP_DEPTH_REF       = 256.0;            // View-space depth span for similar-triangle XY horizontal wave scaling
static const float OCEAN_DISP_Z_NEAR_FADE     = 64.0;             // View-space depth span beyond near margin for smooth Z near-plane fade
static const float OCEAN_MESH_SPAN_REF        = 512.0;            // Minimum World XY span for full displacement (compensates dense mesh & 21-texel blur shrinkage)
static const float OCEAN_EYE_HEIGHT_MIN       = 32.0;             // Camera height above base water plane below which vertical Z waves are fully flattened
static const float OCEAN_EYE_HEIGHT_REF       = 192.0;            // Camera height above base water plane at which vertical Z waves reach full amplitude
static const float OCEAN_REFL_DIST_K          = 0.5;              // Reflection ray reprojection length scale (must <1)
static const float OCEAN_REFL_RZ_FADE         = 1.0;              // Linear R.z fade band [0, 1] (can be 0.5)
static const float OCEAN_REFL_HALF_TEXEL      = 1.0 / 1024.0;     // D3D9 0.5-texel center offset for 512x512 WaterReflectionTexture
static const float OCEAN_REFL_FRESNEL_F0      = 0.5;              // Quadratic Schlick F0 for WaterReflectionTexture (on dot(R, Nn))
static const float OCEAN_SHADOW_DEPTH_SCALE   = 256.0;            // PCF shadow depth contrast multiplier
static const float OCEAN_SHADOW_START_BIAS    = 0.5;              // PCF shadow start bias
static const float OCEAN_SUN_FRESNEL_F0       = 0.125;             // Sun specular Fresnel F0
static const int   OCEAN_SUN_FRESNEL_POW      = 3;                // Sun specular Fresnel exponent on dotVH
static const float OCEAN_SPEC_INNER_OOA       = 32 ;              // Sharp sun specular core cutoff !!! N.H microfacet
static const float OCEAN_SPEC_INNER_GAIN      = 1.5;             // Sharp parabolic sun specular core peak intensity
static const int   OCEAN_SPEC_OUTER_POW       = 8;                // Wide sun specular trail exponent on saturate(R·L)
static const float OCEAN_SPEC_OUTER_GAIN      = 0.25;             // Wide sun specular trail peak intensity
static const float OCEAN_SUN_HALF_FADE_THRESHOLD = 1.0 / 64.0;      // Soft grazing fade threshold on |L + V|^2 (theta_LV > ~172.8 deg)

// Evaluates 2x2 bilinear hardware-offset PCF shadow visibility (aligned with FXFXH TrilinearShadowPCF)
float TrilinearShadowPCF(sampler2D shadowSampler, float3 shadowUV, float4 sm4)
{
    float4 samples;
    samples.x = tex2Dlod(shadowSampler, float4(shadowUV.xy,          0.0, 0.0)).x; // LU (0, 0)
    samples.y = tex2Dlod(shadowSampler, float4(shadowUV.xy + sm4.yz, 0.0, 0.0)).x; // LD (0, w)
    samples.z = tex2Dlod(shadowSampler, float4(shadowUV.xy + sm4.zx, 0.0, 0.0)).x; // RU (w, 0)
    samples.w = tex2Dlod(shadowSampler, float4(shadowUV.xy + sm4.zw, 0.0, 0.0)).x; // RD (w, w)

    float2 fracUV = frac(shadowUV.xy / sm4.w);
    float4 lit    = saturate((samples - shadowUV.z) * OCEAN_SHADOW_DEPTH_SCALE + OCEAN_SHADOW_START_BIAS);
    float2 bLR    = lerp(lit.xy, lit.zw, fracUV.x);
    return lerp(bLR.x, bLR.y, fracUV.y);
}

// ============================================================================
// Material & SAS Parameters (exact vanilla W3X Ocean binding names)
// ============================================================================

float DisplacementTextureSize
<
    string UIWidget = "None";
    string SasBindAddress = "Water.DisplacementTextureSize";
> = 1024.0;

// --- Active Editable Parameters (consumed in VS_HIGH) ---
float FoamHeight            < string UIName = "FoamHeight";        string UIWidget = "Slider"; float UIMax = 25;  float UIMin = -25; float UIStep = 0.1;   > = 0.0;
float FoamBlend             < string UIName = "FoamBlend";         string UIWidget = "Slider"; float UIMax = 25;  float UIMin = 0.1; float UIStep = 0.1;   > = 1.0;
float Foam1Scalar           < string UIName = "Foam1Scalar";            string UIWidget = "Slider"; float UIMax = 50;  float UIMin = 0;   float UIStep = 0.01;  > = 1.0;
float Foam2Scalar           < string UIName = "Foam2Scalar";            string UIWidget = "Slider"; float UIMax = 50;  float UIMin = 0;   float UIStep = 0.01;  > = 1.0;
float FoamSpeed             < string UIName = "FoamSpeed";              string UIWidget = "Slider"; float UIMax = 50;  float UIMin = -50; float UIStep = 0.01;  > = 1.0;
float OctaveSpeed           < string UIName = "OctaveSpeed";            string UIWidget = "Slider"; float UIMax = 50;  float UIMin = 0;   float UIStep = 0.01;  > = 1.0;
float OctaveDivergenceSpeed < string UIName = "OctaveDivergenceSpeed"; string UIWidget = "Slider"; float UIMax = 10;  float UIMin = 0;   float UIStep = 0.001; > = 0.0;

// --- Vanilla-Bypassed / Unused Editable Parameters (kept for W3X binding compatibility) ---
float4 MaterialColorDiffuse < string UIName = "MaterialColorDiffuse";  string UIWidget = "Color"; > = float4(1, 1, 1, 0);       // Unused in PS_ULTRAHIGH
float OctaveScalar          < string UIName = "OctaveScalar";            string UIWidget = "Slider"; float UIMax = 50;  float UIMin = 0;   float UIStep = 0.01;  > = 1.0;  // Overwritten by 0.0025 in vanilla VS_HIGH/VS_MEDIUM
float OctaveDivergenceAngle < string UIName = "OctaveDivergenceAngle"; string UIWidget = "Slider"; float UIMax = 180; float UIMin = 0;   float UIStep = 0.5;   > = 55.0; // Overwritten by 55.0 in vanilla VS_HIGH/VS_MEDIUM
float WaveAmplitude         < string UIName = "WaveAmplitude";          string UIWidget = "Slider"; float UIMax = 3;   float UIMin = 0;   float UIStep = 0.1;   > = 3.0;  // Unused dead parameter in vanilla Ocean.fx
float WaveFrequency         < string UIName = "WaveFrequency";          string UIWidget = "Slider"; float UIMax = 6;   float UIMin = 0;   float UIStep = 0.01;  > = 0.2;  // Unused dead parameter in vanilla Ocean.fx

#define NWAVES 3
struct WaveSetup
{
    float  frequency;
    float  amplitude;
    float  phase;
    float2 direction;
};
WaveSetup wave[NWAVES] =
{
    { 0.10, 1.0, 1.0, float2( 0.2, -0.7) },
    { 0.25, 0.5, 0.5, float2(-1.0, -0.7) },
    { 0.15, 0.5, 1.5, float2(-1.0,  0.2) }
};

// ============================================================================
// Samplers (WaterRefractionTexture intentionally omitted for undistorted underwater geometry)
// ============================================================================

texture ShadowMap
<   string UIWidget = "None";
    string SasBindAddress = "Sas.Shadow[0].ShadowMap"; >;
sampler2D ShadowMapSampler
<   string Texture = "ShadowMap";
    string SasBindAddress = "Sas.Shadow[0].ShadowMap"; > = sampler_state
{
    Texture   = <ShadowMap>;
    MinFilter = 1;
    MagFilter = 1;
    MipFilter = 0;
    AddressU  = 3;
    AddressV  = 3;
};

texture StaticDisplacementTexture
<   string UIWidget = "None";
    string SasBindAddress = "Water.StaticDisplacementTexture"; >;
sampler2D StaticDisplacementTextureSampler
<   string Texture = "StaticDisplacementTexture";
    string SasBindAddress = "Water.StaticDisplacementTexture"; > = sampler_state
{
    Texture   = <StaticDisplacementTexture>;
    MinFilter = 2;
    MagFilter = 2;
    MipFilter = 2;
    AddressU  = 1;
    AddressV  = 1;
    MIPMAPLODBIAS = -2 ;
};

texture WaterReflectionTexture
<   string UIWidget = "None";
    string SasBindAddress = "Water.ReflectionTexture"; >;
sampler2D WaterReflectionTextureSampler
<   string Texture = "WaterReflectionTexture";
    string SasBindAddress = "Water.ReflectionTexture"; > = sampler_state
{
    Texture   = <WaterReflectionTexture>;
    MinFilter = 2;
    MagFilter = 2;
    MipFilter = 0;
    AddressU  = 3;
    AddressV  = 3;
};

texture Foam < string UIName = "Foam(FoamMap)"; >;
sampler2D FoamSampler 
<   string Texture = "Foam"; 
    string UIName = "FoamSampler(FoamMap)"; > = sampler_state
{
    Texture   = <Foam>;
    MinFilter = 2;
    MagFilter = 2;
    MipFilter = 2;
    AddressU  = 1;
    AddressV  = 1;
};

texture DisplacementTexture
<   string UIWidget = "None";
    string SasBindAddress = "Water.DisplacementTexture"; >;
sampler2D DisplacementTextureSampler
<   string Texture = "DisplacementTexture";
    string SasBindAddress = "Water.DisplacementTexture"; > = sampler_state
{
    Texture   = <DisplacementTexture>;
    MinFilter = 2;
    MagFilter = 2;
    MipFilter = 1;
    AddressU  = 3;
    AddressV  = 3;
};

// ============================================================================
// Vertex & Pixel Shaders (vs_3_0 / ps_3_0)
// ============================================================================

struct VSOutputHigh
{
    float4 Position           : POSITION;
    float4 FoamTexCoords      : TEXCOORD0; // xy: foam1 UV, zw: foam2 UV
    float4 nDispTexCoords     : TEXCOORD1; // xy: static normal UV1, zw: static normal UV2
    float4 ShadowUV_FoamGain  : TEXCOORD2; // xyz: orthographic shadow UV/depth, w: foamHeightGain
    float4 SunHalfway_Fresnel : TEXCOORD3; // xyz: unit sun halfway H, w: 1 - saturate(dot(V, H))
    float3 WorldPosition      : TEXCOORD4; // xyz: worldPosition
    float2 WaveNormalXY       : TEXCOORD5; // xy: dynamic wave nRaw.xy
};

VSOutputHigh VS_HIGH(float2 PositionXY : POSITION)
{
    VSOutputHigh Out;
    float3 baseWorldPos  = mul(float4(PositionXY, 0.0, 1.0), World).xyz;
    float  baseWaterZ    = baseWorldPos.z;
    float3 worldPosition = baseWorldPos;

    // Evaluate World XY basis spans per-vertex (anti-preshader-hoist) to track mesh & DisplacementTexture world density
    float  spanStep         = PositionXY.x * 0.0001 + 1.0;
    float2 meshVecX         = (mul(float4(PositionXY + float2(spanStep, 0.0), 0.0, 1.0), World).xy - baseWorldPos.xy) / spanStep;
    float2 meshVecY         = (mul(float4(PositionXY + float2(0.0, spanStep), 0.0, 1.0), World).xy - baseWorldPos.xy) / spanStep;
    float  meshSpan         = min(length(meshVecX), length(meshVecY));
    float  meshDensityScale = saturate(meshSpan / OCEAN_MESH_SPAN_REF);

    // Pre-transform base water plane vertex for similar-triangle view-space depth scaling
    float4 preClipPos     = mul(float4(baseWorldPos, 1.0), ViewProjection);
    float  depthPastNear  = preClipPos.w - OCEAN_DISP_NEAR_MARGIN;
    float  xyDepthScale   = saturate(depthPastNear / OCEAN_DISP_DEPTH_REF);
    float  xyScale        = xyDepthScale * meshDensityScale;

    // Flatten vertical Z waves by camera height above dynamic water plane + mesh density + near-plane fade
    // (eyeAboveWater uses per-vertex baseWaterZ so fxc never hoists skip-list EyePosition into preshader)
    float  eyeAboveWater  = EyePosition.z - baseWaterZ;
    float  zHeightScale   = saturate((eyeAboveWater - OCEAN_EYE_HEIGHT_MIN) / (OCEAN_EYE_HEIGHT_REF - OCEAN_EYE_HEIGHT_MIN));
    float  zNearFade      = saturate(depthPastNear / OCEAN_DISP_Z_NEAR_FADE);
    float  zScale         = zHeightScale * meshDensityScale * zNearFade;

    float foam1Scale  = Foam1Scalar * OCEAN_FOAM1_UV_SCALE;
    float foam2Scale  = Foam2Scalar * OCEAN_FOAM2_UV_SCALE;
    float foamAnim    = FoamSpeed * Time * OCEAN_FOAM_ANIM_SPEED;
    float2 foamUV1    = baseWorldPos.xy * foam1Scale + float2( foamAnim, 0.0);
    float2 foamUV2    = baseWorldPos.xy * foam2Scale + float2(-foamAnim, 0.0);

    float  octScale   = OCEAN_NORMAL_UV_SCALE;
    float  octAnim    = OctaveSpeed * Time * OCEAN_NORMAL_ANIM_SPEED;
    float2 octBaseUV  = baseWorldPos.xy * octScale;
    float  sinA       = 0.0;
    float  cosA       = 0.0;
    sincos(OCEAN_NORMAL_DIV_ANGLE_RAD, sinA, cosA);
    float2x2 uvRotate = { cosA, -sinA, sinA, cosA };
    float2 nDispDiv   = mul(octBaseUV, uvRotate);
    float2 nDispInv   = mul(octBaseUV, transpose(uvRotate));
    nDispDiv.x       += octAnim + octAnim * OctaveDivergenceSpeed;
    nDispInv.x       += octAnim - octAnim * OctaveDivergenceSpeed;

    float2 dispUV = float2(PositionXY.x, 1.0 - PositionXY.y);
#if defined(DO_DYNAMIC_DISPLACEMENT)
    float  invDispSize  = 1.0 / max(DisplacementTextureSize, 1.0);
    float3 rawWaveDisp  = tex2Dlod(DisplacementTextureSampler, float4(dispUV, 0.0, 0.0)).xyz;
    float  heightCenter = rawWaveDisp.z;
    float  heightX      = tex2Dlod(DisplacementTextureSampler, float4(dispUV + float2(invDispSize, 0.0), 0.0, 0.0)).z;
    float  heightY      = tex2Dlod(DisplacementTextureSampler, float4(dispUV + float2(0.0, invDispSize), 0.0, 0.0)).z;
    float2 waveNormalXY = float2(heightX - heightCenter, heightY - heightCenter) * OCEAN_WAVE_NORMAL_SCALE;

    float3 waveDisp     = clamp(rawWaveDisp, -OCEAN_DISP_CLAMP_MAX, OCEAN_DISP_CLAMP_MAX);
    waveDisp.x         *= -1.0;
    worldPosition.xy   += waveDisp.xy * (OCEAN_DISP_WORLD_SCALE * xyScale);
    worldPosition.z    += waveDisp.z  * (OCEAN_DISP_WORLD_SCALE * zScale);
#else
    float  waveHeightWorld = 0.0;
    float2 waveSlope       = float2(0.0, 0.0);
    for (int i = 0; i < NWAVES; i++)
    {
        float phaseArg   = dot(wave[i].direction, baseWorldPos.xy) * wave[i].frequency + Time * wave[i].phase;
        float sinVal     = 0.0;
        float cosVal     = 0.0;
        sincos(phaseArg, sinVal, cosVal);
        float waveValue  = wave[i].amplitude * sinVal;
        waveHeightWorld += max(waveValue, 0.0);
        waveSlope       += wave[i].direction * (wave[i].amplitude * wave[i].frequency * cosVal);
    }
    worldPosition.z    += waveHeightWorld * zScale; //height only
    float  heightCenter = waveHeightWorld / OCEAN_FOAM_WORLD_SCALE;
    float2 waveNormalXY = -waveSlope * (OCEAN_WAVE_NORMAL_Z * OCEAN_WAVE_NORMAL_SCALE);
#endif

    float  foamScale      = OCEAN_FOAM_WORLD_SCALE / FoamBlend;
    float  foamOffset     = (-FoamHeight / FoamBlend) - 1.0;
    float  heightBlend    = heightCenter * foamScale + foamOffset;
    float  foamHeightGain = clamp(heightBlend * OCEAN_FOAM_HEIGHT_SCALE, OCEAN_FOAM_INTENSITY_MIN, OCEAN_FOAM_INTENSITY_MAX);

    float4 shadowClip     = mul(float4(worldPosition, 1.0), ShadowMapWorldToShadow);
    float3 shadowUV       = shadowClip.xyz / shadowClip.w;

    float3 toEye         = EyePosition - worldPosition;
    float3 viewDir       = toEye * rsqrt(dot(toEye, toEye) + 1e-8);
    float3 sunHalfRaw    = viewDir + DirectionalLight[0].Direction;
    float3 sunHalfway    = sunHalfRaw * rsqrt(dot(sunHalfRaw, sunHalfRaw) + 1e-8);
    float  oneMinusVdotH = 1.0 - saturate(dot(viewDir, sunHalfway));

    Out.Position              = mul(float4(worldPosition, 1.0), ViewProjection);
    Out.FoamTexCoords         = float4(foamUV1, foamUV2);
    Out.nDispTexCoords        = float4(nDispDiv, nDispInv);
    Out.ShadowUV_FoamGain     = float4(shadowUV, foamHeightGain);
    Out.SunHalfway_Fresnel    = float4(sunHalfway, oneMinusVdotH);
    Out.WorldPosition         = worldPosition;
    Out.WaveNormalXY          = waveNormalXY;
    return Out;
}

float4 PS_ULTRAHIGH(VSOutputHigh In, uniform bool hasShadow) : COLOR
{
    float3 worldPosition = In.WorldPosition;

    float3 foamSamp = tex2D(FoamSampler, In.FoamTexCoords.xy).rgb;
    foamSamp       *= tex2D(FoamSampler, In.FoamTexCoords.zw).rgb;

    // Sample 2x denser static normal perturbation with negative mip bias
    float3 staticDisp = tex2D(StaticDisplacementTextureSampler, In.nDispTexCoords.xy).xyz * 2 - 1;
    staticDisp       += tex2D(StaticDisplacementTextureSampler, In.nDispTexCoords.zw).xyz * 2 - 1;

    // Combine VS-interpolated dynamic wave slope and fine static displacement into unit surface normal
    float3 nRaw = float3(In.WaveNormalXY, OCEAN_WAVE_NORMAL_Z * OCEAN_WAVE_NORMAL_SCALE);
    float3 Nn   = normalize(nRaw + staticDisp * OCEAN_STATIC_NORMAL_WEIGHT);

    // Reproject reflection point with linear k attenuation as R.z -> 0 (prevents grazing jump & foldover)
    float3 Vfar      = worldPosition - EyePosition;                                  // Unnormalized eye-to-water ray
    float3 Rfar      = reflect(Vfar, Nn);                                            // Unnormalized reflected ray (|Rfar| == |Vfar|)
    float3 R         = normalize(Rfar);                                              // Unit reflection direction
    float  reflFadeT = saturate(R.z / OCEAN_REFL_RZ_FADE) * OCEAN_REFL_DIST_K;
    // Linear ramp [0, 1] over R.z in [0, 1] (tunable to [0, 0.5]) ; k -> 0 at R.z <= 0
    float3 Rdown     = worldPosition + reflFadeT * float3(Rfar.xy , -Rfar.z);      // Mirrored virtual target (falls back to worldPosition at R.z <= 0)
    float4 Rclip     = mul(float4(Rdown, 1.0), ViewProjection);                      // Project mirrored target into main clip space
    float2 Rndc      = Rclip.xy / Rclip.w;
    float2 Rtexuv    = Rndc * 0.5 + 0.5 + OCEAN_REFL_HALF_TEXEL;                   // D3D9 texel-center UV (no Y flip: reflection Up is inverted)
    // NOTE: WaterReflectionTexture (A16B16G16R16F) 16-bit alpha channel is currently unused; revisit in future pass.
    float3 reflColor = tex2D(WaterReflectionTextureSampler, Rtexuv).rgb;

    // Per-pixel quadratic Schlick Fresnel for WaterReflectionTexture (F0 = 0.5)
    float rDotN       = saturate(dot(R, Nn));
    float omc         = 1.0 - rDotN;
    float reflFresnel = lerp(OCEAN_REFL_FRESNEL_F0, 1.0, omc * omc);

    // Microfacet sun Fresnel:  pow(1 - saturate(dot(V, H)), 3)
    float sunFresnel  = lerp(OCEAN_SUN_FRESNEL_F0, 1.0, pow(In.SunHalfway_Fresnel.w, OCEAN_SUN_FRESNEL_POW));

    float  shadowVis = 1.0;
    if (hasShadow)
    {
        float3 shadowUV = In.ShadowUV_FoamGain.xyz + float3(Nn.xy * OCEAN_SHADOW_DISTORT_SCALE, 0.0);
        shadowVis = TrilinearShadowPCF(
            ShadowMapSampler,
            shadowUV,
            Shadowmap_Zero_Zero_OneOverMapSize_OneOverMapSize
        );
    }

    // Dual-layer sun specular (Blinn-Phong N·H): sharp parabolic core (peak 1.25) + wide trail (peak 0.25)
    float  specDist   = dot(Nn, In.SunHalfway_Fresnel.xyz); // Dense water mesh: skip PS normalize(H)
    float  specOOA    = 16 ; // OCEAN_SPEC_INNER_OOA ;
    float  specInner  = saturate(specDist * specOOA - specOOA + 1);
    // float  specOuter  = pow(saturate(specDist), OCEAN_SPEC_OUTER_POW);
    float  sunSpec     = pow(specInner , 4); //LONGER TAIL ON NH
    // (specInner * OCEAN_SPEC_INNER_GAIN + specOuter * OCEAN_SPEC_OUTER_GAIN) ;
    float3 sunlightSpec   = DirectionalLight[0].Color * OCEAN_SPEC_INNER_GAIN * sunSpec * sunFresnel * shadowVis;

    foamSamp         *= foamSamp;
    foamSamp         *= In.ShadowUV_FoamGain.w * DirectionalLight[0].Color;

    float3 surfaceAdditive = (reflColor * reflFresnel) + foamSamp + sunlightSpec;
    return float4(surfaceAdditive, 1.0);
}

PixelShader PS_WaterShadowMap_Array[2] =
{
    compile ps_3_0 PS_ULTRAHIGH(false),
    compile ps_3_0 PS_ULTRAHIGH(true)
};

// ============================================================================
// Techniques (High-quality only, Additive ONE/ONE without refraction, vs_3_0 / ps_3_0)
// ============================================================================

technique Default
{
    pass P0
    {
        VertexShader     = compile vs_3_0 VS_HIGH();
        PixelShader      = (PS_WaterShadowMap_Array[HasShadow]);
        FillMode         = SOLID;
        ZEnable          = true;
        ZFunc            = 4;
        ZWriteEnable     = false;
        CullMode         = 2;
        AlphaTestEnable  = false;
        AlphaBlendEnable = true;
        SrcBlend         = 2;
        DestBlend        = 2;
        ColorWriteEnable = 15;
        StencilEnable    = true;
        StencilFunc      = Equal;
        StencilPass      = Keep;
        StencilFail      = Keep;
        StencilZFail     = Keep;
        StencilRef       = 0;
        StencilMask      = 4;
        StencilWriteMask = 0;
    }
}
