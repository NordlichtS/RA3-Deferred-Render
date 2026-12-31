/* ============================================================================
MaxPreviewCommon.fxh — Shared 3ds Max 9 & 2023 Forward Preview Helpers (D3D9 SM 3.0)
[ALLOW_INCLUDE: YES - Standalone MAX_PREVIEW folder only; NEVER include from game HLSL]

- Purpose:
  Provides 3ds Max viewport bindings, preview-only (PV_*) controls, linear texture
  color-space conventions, manual Gamma/ToneMap output switching, and branchless /
  loop-free forward approximations of the project's deferred lighting model.
- Source References (mirrored algorithms, zero runtime cross-includes):
  * Max parser, ParamID, _3DSTexcoordMapping*, matrices : RA3U_Shaders/Common.fxh, FXFXH/COMMON.FXH
  * Unified ambient/accent & point light PV_*         : FXFXH/COMMON.FXH, FXFXH/PBRobj.fxh
  * Constants, DXT deadzone, Bayer4x4, PointLight     : COMMON.FXH, DeferredUtil.fxh
  * Parabolic sun spec, horizon blur, env Fresnel     : DeferredSunAmbient.FX
  * Rational HDR ToneMapping + Gamma 2.0 sRGB output  : PostFX_LookupTable.FX
- Optional Caller Defines (set before #include "MaxPreviewCommon.fxh"):
  * #define MAX_PREVIEW_NO_TANGENT       (omits PV_SwapTangentXY)
  * #define MAX_PREVIEW_NO_SCENE_LIGHTS  (omits sun/ambient/accent/point light PV_* & lighting math)
- Compatibility Notes:
  * 3ds Max 9 (legacy D3DX9 / FX compiler): strictly ZERO loops, ZERO early returns,
    no pow(x, 3), no round(), no tex2Dlod(), and unconditional ddx()/ddy() in callers.
  * 3ds Max 2023 (D3D9 viewport with Display Gamma): declare TextureColorSpace="Linear"
    and SRGBTexture=false on every sampler; keep PV_SRGB=false in Max 2023 and tick
    PV_SRGB=true in Max 9 (no viewport gamma post-process).
  * Every non-exported preview parameter carries both PV_ prefix and ExportValue=false.
============================================================================ */

#ifndef MAX_PREVIEW_COMMON_FXH
#define MAX_PREVIEW_COMMON_FXH

// ============================================================================
// 3ds Max Parser Header, UV Channel Mapping & Standard Matrices
// (Ref: RA3U_Shaders/Common.fxh, FXFXH/COMMON.FXH)
// ============================================================================

string ParamID = "0x1";
string DefaultParameterScopeBlock = "material";

int _3DSTexcoordMapping0 : Texcoord
<
    int    Texcoord   = 0;
    int    MapChannel = 1;
    string UIWidget   = "None";
> = 0;

int _3DSTexcoordMapping1 : Texcoord
<
    int    Texcoord   = 1;
    int    MapChannel = 2;
    string UIWidget   = "None";
> = 0;

float4x4 MAXwvp     : WorldViewProjection;
float4x4 MAXworld   : WORLD;
float4x4 MAXviewinv : VIEWINVERSE;

// ============================================================================
// Shared Compile-Time Constants (Ref: COMMON.FXH, DeferredUtil.fxh, DeferredSunAmbient.FX)
// ============================================================================

static const float  COMMON_ALPHA_CUTOUT_REF          = 0.375;                    // Standard RA3 0x60 AlphaTest threshold
static const float3 COMMON_LUMA_WEIGHT               = float3(5.0, 6.0, 5.0) / 16.0; // Dyadic luma weights
static const float  OBJ_FACTION_MASK_THRESHOLD       = 0.0625;                   // 1/16 DXT noise floor for SpecMap.b mask
static const float  OBJ_FACTION_COLOR_BOOST          = 1.2;                      // Faction tint boost in Gamma 2.0 sRGB
static const float  OBJ_BUMP_SCALE                   = 2.0;                      // Objects/Buildings normal XY scale (implicit Z=1)
static const float  DEFERRED_HORIZON_BLUR_SCALE      = 1.0;                      // Procedural horizon transition scale
static const float  DEFERRED_SPEC_ENCODE_SCALE       = 0.25;                     // 0.25x sRGB encode for [0, 16] linear peak
static const float  DEFERRED_SPEC_DECODE_SCALE       = 4.0;                      // 4x sRGB decode for [0, 16] linear peak
static const float  DEFERRED_DIELECTRIC_F0_SRGB      = 0.5;                      // Smooth non-metal face-on F0 sRGB (linear 0.25)
static const float  DEFERRED_SPEC_MIN_PERCEPTUAL_R   = 0.25;                     // Perceptual roughness clamp (white peak <= 16.0)
static const float  DEFERRED_SUN_WHITE_PEAK_MAX      = 16.0;                     // Grazing white ceiling matching RT1.r range
static const float  DEFERRED_MULT_SUN_DIFFUSE        = 1.0;                      // Direct sun diffuse multiplier (1.0x Lambert anchor)
static const float  DEFERRED_MULT_SUN_SPEC           = 2.4;                      // Direct sun specular multiplier
static const float  DEFERRED_MULT_IRRADIANCE         = 0.5;                      // Ambient diffuse multiplier
static const float  DEFERRED_MULT_SKYBOX             = 1.0;                      // Procedural skybox reflection multiplier
static const float  DEFERRED_SUN_HALF_FADE_THRESHOLD = 1.0 / 64.0;               // Grazing |L+V|^2 clamp matching DeferredSunAmbient.FX
static const float  DEFERRED_HDR_CLAMP_MAX           = 128.0;                    // Safe FP16 upper bound for linear HDR output

// ============================================================================
// Preview-Only Parameters (NEVER exported: PV_ prefix + bool ExportValue = false)
// ============================================================================

float3 PV_RecolorColor
<
    string UIName      = "PV_RecolorColor";
    string UIWidget    = "Color";
    bool   ExportValue = false;
> = float3(1.0, 1.0, 1.0);

float PV_OpacityOverride
<
    string UIName      = "PV_OpacityOverride";
    string UIWidget    = "Slider";
    float  UIMin       = 0.0;
    float  UIMax       = 1.0;
    float  UIStep      = 0.05;
    bool   ExportValue = false;
> = 1.0;

bool PV_ToneMap
<
    string UIName      = "PV_ToneMap";
    bool   ExportValue = false;
> = true;

// Tick true in 3ds Max 9 (no viewport gamma); leave false in 3ds Max 2023 when Display Gamma 2.2 is enabled.
bool PV_SRGB
<
    string UIName      = "PV_SRGB";
    bool   ExportValue = false;
> = false;

#ifndef MAX_PREVIEW_NO_TANGENT
// Ref: RA3_Shaders/Objects.fxh & RA3U_Shaders/Objects.fxh use float3x3(-worldBinormal, -worldTangent, worldNormal)
// without swapping tangent/binormal in 3ds Max (nxy.x * (-worldBinormal) + nxy.y * (-worldTangent) + worldNormal).
bool PV_SwapTangentXY
<
    string UIName      = "PV_SwapTangentXY";
    bool   ExportValue = false;
> = false;
#endif // MAX_PREVIEW_NO_TANGENT

#ifndef MAX_PREVIEW_NO_SCENE_LIGHTS
// Ref: FXFXH/COMMON.FXH — unified ambient/accent preview controls + interactive TargetLight / PointLight0
float3 PV_SunlightDirection : Direction
<
    string UIName      = "PV_SunlightDirection";
    string Object      = "TargetLight";
    string Space       = "World";
    int    refID       = 0;
    bool   ExportValue = false;
> = float3(0.62914, -0.34874, 0.69465);

float3 PV_SunlightColor : LIGHTCOLOR
<
    int    LightRef    = 0;
    string UIWidget    = "None";
    bool   ExportValue = false;
> = float3(1.0, 1.0, 1.0);

float3 PV_AmbientLightColor
<
    string UIName      = "PV_AmbientLightColor";
    string UIWidget    = "Color";
    bool   ExportValue = false;
> = float3(0.25, 0.25, 0.25);

float3 PV_AccentLightColor
<
    string UIName      = "PV_AccentLightColor";
    string UIWidget    = "Color";
    bool   ExportValue = false;
> = float3(0.45, 0.55, 0.70);

float3 PV_PointLightPos : POSITION
<
    string UIName      = "PV_PointLightPos";
    string Object      = "PointLight0";
    string Space       = "World";
    int    refID       = 1;
    bool   ExportValue = false;
> = float3(0.0, 0.0, 40.0);

float3 PV_PointLightColor : LIGHTCOLOR
<
    int    LightRef    = 1;
    string UIWidget    = "None";
    bool   ExportValue = false;
> = float3(0.0, 0.0, 0.0);

float PV_PointLightRange
<
    string UIName      = "PV_PointLightRange";
    string UIWidget    = "Slider";
    float  UIMin       = 0.0;
    float  UIMax       = 800.0;
    float  UIStep      = 10.0;
    bool   ExportValue = false;
> = 100.0;
#endif // MAX_PREVIEW_NO_SCENE_LIGHTS

// ============================================================================
// Pure Math & Texture Helpers (single return, zero loops, Max 9 safe)
// ============================================================================

// Guards against zero-length vectors (e.g. unmapped tangents or degenerate triangles)
float3 SafeNormalize(float3 v, float3 fallback)
{
    float lenSq = dot(v, v);
    return (lenSq > 1.0e-8) ? (v * rsqrt(lenSq)) : (fallback);
}

float3 GetPreviewEyePos()
{
    return MAXviewinv[3].xyz;
}

float3 GetPreviewFactionColor()
{
    return PV_RecolorColor;
}

// Decodes tangent-space XY normal map with 5-bit DXT deadzone snapping (Ref: DeferredUtil.fxh)
float2 DecodeNormalMapXY(float2 encodedXY)
{
    const float deadzone5Bit = 9.0 / 256.0;
    float2 signedXY = encodedXY * 2.0 - 1.0;
    return (abs(signedXY) < deadzone5Bit) ? (float2(0.0, 0.0)) : (signedXY);
}

// Canonical 4x4 ordered Bayer dither threshold in [1/32, 31/32] (Ref: DeferredUtil.fxh)
float ComputeBayer4x4(float2 vpos)
{
    float2 bit0 = step(0.25,  frac(vpos * 0.5));
    float2 bit1 = step(0.375, frac(vpos * 0.25));
    float4 bits = float4(abs(bit0.x - bit0.y), bit0.y, abs(bit1.x - bit1.y), bit1.y);
    return dot(bits, float4(8.0, 4.0, 2.0, 1.0) / 16.0) + (0.5 / 16.0);
}

// Gamma 2.0 sRGB albedo with denoised faction mask (Ref: DeferredUtil.fxh)
float3 ComputeBaseColorSrgbSmoothMask(float3 diffuseSample, float3 factionColor, float factionMask, float maskThreshold)
{
    float cleanMask = saturate((factionMask - maskThreshold) / (1.0 - maskThreshold));
    return diffuseSample * lerp(float3(1.0, 1.0, 1.0), factionColor, cleanMask);
}

// Tangent-space normal perturbation with implicit Z = 1.0 (Ref: DeferredUtil.fxh)
float3 ComputePreviewWorldNormal(float4 nrmSample, float3 worldN, float3 worldT, float3 worldB, float bumpScale)
{
    float3 unitN = SafeNormalize(worldN, float3(0.0, 0.0, 1.0));
    float2 nxy   = DecodeNormalMapXY(nrmSample.xy);
    return SafeNormalize(unitN + (nxy.x * worldB + nxy.y * worldT) * bumpScale, unitN);
}

// Rational ToneMapping & manual Gamma 2.0 sRGB output switch (Ref: PostFX_LookupTable.FX)
float3 ApplyPreviewOutputTransform(float3 linearColor)
{
    float3 c              = max(linearColor, 0.0);
    float3 tmRolloff      = c / (c + 0.25);
    float3 tmSaturateSqrt = saturate(sqrt(c));
    float3 tmSrgb         = saturate(tmSaturateSqrt * 0.25 + tmRolloff * 0.75);
    float3 outToneMapped  = (PV_SRGB) ? (tmSrgb) : (tmSrgb * tmSrgb);
    float3 outRaw         = (PV_SRGB) ? (tmSaturateSqrt) : (c);
    return (PV_ToneMap) ? (outToneMapped) : (outRaw);
}

// ============================================================================
// Mirrored Deferred Lighting Evaluation (Forward, Single-Pass, Zero Loops)
// (Ref: DeferredSunAmbient.FX, DeferredUtil.fxh)
// ============================================================================

#ifndef MAX_PREVIEW_NO_SCENE_LIGHTS

// Analytic inverse perceptual roughness from [0, 1] sRGB specular input (Ref: DeferredUtil.fxh)
float BackDerivePerceptualRoughness(float specSrgb)
{
    return 1.0 / (1.0 + 3.0 * saturate(specSrgb));
}

// Encodes face-on sRGB specular peak into RT1.r [0, 16] linear range (Ref: DeferredUtil.fxh)
float ComputePreviewSpecularity(
    float3 baseSrgb,
    float  metalness,
    float  perceptualRoughness,
    float  kSpecStyleSrgb
)
{
    float clampedP         = max(saturate(perceptualRoughness), DEFERRED_SPEC_MIN_PERCEPTUAL_R);
    float smoothness       = 1.0 - saturate(perceptualRoughness);
    float dielectricF0Srgb = DEFERRED_DIELECTRIC_F0_SRGB * smoothness;
    float metalLumaSrgb    = saturate(dot(baseSrgb, COMMON_LUMA_WEIGHT));
    float f0Srgb           = lerp(dielectricF0Srgb, metalLumaSrgb, saturate(metalness));
    float lobePeakSrgb     = 1.0 / clampedP;
    return saturate(lobePeakSrgb * f0Srgb * kSpecStyleSrgb * DEFERRED_SPEC_ENCODE_SCALE);
}

// Parabolic sun specular lobe on explicit half-vector N·H + V·H output (Ref: DeferredSunAmbient.FX)
float EvaluateParabolicSunSpec(float3 worldNormal, float3 viewDir, float3 sunDir, float invRoughness, out float outDotVH)
{
    float3 halfRaw    = sunDir + viewDir;
    float  halfLenSq  = max(dot(halfRaw, halfRaw), DEFERRED_SUN_HALF_FADE_THRESHOLD);
    float3 halfWayVec = halfRaw * rsqrt(halfLenSq);
    float  dotNH      = saturate(dot(worldNormal, halfWayVec));
    outDotVH          = saturate(dot(viewDir, halfWayVec));
    float  specOOA    = invRoughness * invRoughness;
    float  lobe       = saturate(dotNH * specOOA + (1.0 - specOOA));
    return (lobe * lobe * lobe);
}

// Branchless single preview point light with asymmetric quartic Hermite falloff (Ref: DeferredUtil.fxh)
float3 EvaluatePreviewPointLight(
    float3 diffuseAlbedo,
    float  specPeak,
    float3 worldNormal,
    float3 reflectDir,
    float  specOOA,
    float3 worldPos
)
{
    float  safeRange  = max(PV_PointLightRange, 1.0e-4);
    float  rangeValid = (PV_PointLightRange > 1.0e-4) ? (1.0) : (0.0);
    float3 plVec      = PV_PointLightPos - worldPos;
    float3 plRelative = plVec / safeRange;
    float  plDistSq   = dot(plRelative, plRelative);
    float  plDist     = sqrt(max(plDistSq, 1.0e-8));
    float  inRange    = (plDist <= 1.0) ? (1.0) : (0.0);
    float3 plDir      = SafeNormalize(plVec, float3(0.0, 0.0, 1.0));
    float  plTilt     = dot(plDir, worldNormal);
    float  litMask    = rangeValid * inRange * ((plTilt > 0.0) ? (1.0) : (0.0));
    float  plRem      = saturate(1.0 - plDist);
    float  decay      = (plRem * plRem * plRem) * (1.0 + 3.0 * saturate(plDist));
    float  plLobe     = saturate(dot(reflectDir, plDir) * specOOA + (1.0 - specOOA));
    float3 plAtten    = PV_PointLightColor * (decay * litMask);
    return plAtten * (diffuseAlbedo * max(plTilt, 0.0) + specPeak * (plLobe * plLobe));
}

// Evaluates forward PBR/IBL lighting mirroring DeferredSunAmbient.FX + DeferredUtil.fxh
float3 EvaluateDeferredLikeLighting(
    float3 baseSrgb,
    float3 worldNormal,
    float3 worldPos,
    float3 viewDir,
    float  specularity,
    float  metalness,
    float  linearRoughness,
    bool   isCommunityPBR
)
{
    // Mirror G-Buffer RT1 UNORM clamping & decoding ([0, 16] linear face-on peak)
    float  rt1R         = saturate(specularity);
    float  s            = rt1R * DEFERRED_SPEC_DECODE_SCALE;
    float  specPeak     = s * s;
    float  m            = saturate(metalness);
    float  alpha        = max(saturate(linearRoughness), 1.0 / 256.0);
    float  invRoughness = 1.0 / alpha;

    // Gamma 2.0 linear base color & 1/64-normalized hue tint (Ref: DeferredSunAmbient.FX)
    float3 baseColorLinear = baseSrgb * baseSrgb;
    float3 baseColorHue    = (baseColorLinear * 63.0 + 1.0) / dot(float4(baseColorLinear, 1.0), float4(21.0, 21.0, 21.0, 1.0));
    float3 diffuseAlbedo   = baseColorLinear * (1.0 - m);

    float  dotVN      = saturate(dot(worldNormal, viewDir));
    float3 reflectDir = reflect(-viewDir, worldNormal);

    // Direct sun diffuse + Fresnel-boosted parabolic N·H specular (Ref: DeferredSunAmbient.FX)
    float3 sunDir         = SafeNormalize(PV_SunlightDirection, float3(0.0, 0.0, 1.0));
    float  dotNL          = saturate(dot(worldNormal, sunDir));
    float  dotVH;
    float  sunSpecLobe    = EvaluateParabolicSunSpec(worldNormal, viewDir, sunDir, invRoughness, dotVH);
    float3 sunFaceOnPeak  = specPeak * lerp(float3(1.0, 1.0, 1.0), baseColorHue, m);
    float  sunGrazing     = 1.0 - max(dotVH, alpha);
    float  sunGrazing3    = sunGrazing * sunGrazing * sunGrazing;
    float  whitePeak      = min(invRoughness, DEFERRED_SUN_WHITE_PEAK_MAX);
    float3 sunFresnelPeak = lerp(sunFaceOnPeak, max(sunFaceOnPeak, whitePeak), sunGrazing3);
    float3 sunDiffuse     = diffuseAlbedo * (PV_SunlightColor * dotNL);
    float3 sunSpec        = sunSpecLobe * sunFresnelPeak * (PV_SunlightColor * dotNL);

    // Unified ambient diffuse & procedural skybox reflection (Ref: FXFXH unified ambient + DeferredSunAmbient.FX)
    float3 irradiance     = PV_AmbientLightColor + PV_AccentLightColor * (worldNormal.z * 0.5 + 0.5);
    float3 ambientDiffuse = diffuseAlbedo * irradiance;
    float3 upperSky       = PV_AmbientLightColor + PV_AccentLightColor * (reflectDir.z * 0.5 + 0.5);
    float  horizonSharp   = (reflectDir.z * invRoughness) / DEFERRED_HORIZON_BLUR_SCALE;
    float  horizonMix     = smoothstep(0.0, 1.0, horizonSharp * 0.5 + 0.5);
    float3 envColor       = lerp(PV_AmbientLightColor, upperSky, horizonMix);

    // Grazing Fresnel (unified skybox rule: dielectric F0=0, metal F0=baseColorLinear)
    float  grazing     = 1.0 - max(dotVN, alpha);
    float  grazing3    = grazing * grazing * grazing;
    float3 envF0       = baseColorLinear * m;
    float3 envFresnel  = lerp(envF0, float3(1.0, 1.0, 1.0), grazing3);
    float3 ambientSpec = envColor * envFresnel;

    // Single interactive preview point light
    float  specOOA     = invRoughness * invRoughness;
    float3 pointLight  = EvaluatePreviewPointLight(diffuseAlbedo, specPeak, worldNormal, reflectDir, specOOA, worldPos);

    float3 totalLight = sunDiffuse     * DEFERRED_MULT_SUN_DIFFUSE
                      + sunSpec        * DEFERRED_MULT_SUN_SPEC
                      + ambientDiffuse * DEFERRED_MULT_IRRADIANCE
                      + ambientSpec    * DEFERRED_MULT_SKYBOX
                      + pointLight;

    return clamp(totalLight, 0.0, DEFERRED_HDR_CLAMP_MAX);
}

#endif // MAX_PREVIEW_NO_SCENE_LIGHTS

#endif // MAX_PREVIEW_COMMON_FXH
