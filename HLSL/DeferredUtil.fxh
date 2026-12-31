/* ============================================================================
DeferredUtil.fxh — Shared Pure Math, G-Buffer Packing & Optional PointLight[8]
[ALLOW_INCLUDE: YES] (Self-includes COMMON.FXH via include guard; callers defining
 SPECIAL_SAS_HEADER or DEFERRED_NEED_GBUFFER_READ should still define them before including)

- Purpose:
  Eliminates duplicated math, octahedron normal, Bayer dither, facet Fresnel,
  G-Buffer encode/decode, and optional PointLight[8] helpers across family headers.
- Completed:
  * Zero-sampler baseline: ShroudTexture is NEVER declared or sampled here.
  * Opt-in #ifdef DEFERRED_NEED_GBUFFER_READ guards FrameBufferSize & GBuffer0..2.
- Planned:
  * Add community PBR material decode helpers when MatID == 3 is introduced.
- Caveats:
  * Callers defining SPECIAL_SAS_HEADER must still #include "COMMON.FXH" first (or define it before this header).
  * Max #include depth across the repo remains <= 2.
============================================================================ */

#ifndef DEFERRED_UTIL_FXH
#define DEFERRED_UTIL_FXH

#include "COMMON.FXH"

// ============================================================================
// Shared Dyadic / UNORM-Aligned Constants (no constant register slots consumed)
// ============================================================================

static const float GBUFFER_RT0_ALBEDO_DECODE_SCALE = 2.0 * 255.0 / 256.0; // UNORM-aligned 2x sRGB decode scale (128/255 -> 1.0)
static const float GBUFFER_SPEC_ENCODE_SCALE       = 0.25;                // 1/4 sRGB encode scale for [0, 16] linear specPeak
static const float GBUFFER_SPEC_DECODE_SCALE       = 4.0;                 // 4x sRGB decode scale for [0, 16] linear specPeak
static const float GBUFFER_DIELECTRIC_F0_SRGB      = 0.5;                 // Smooth non-metal face-on F0 sRGB (linear 0.25)
static const float GBUFFER_SPEC_MIN_PERCEPTUAL_R   = 0.25;                // Perceptual roughness clamp (caps white linear peak at 16.0)
static const float OBJ_FACTION_MASK_THRESHOLD      = 0.0625;              // Dyadic 1/16 DXT noise floor for SpecMap.b faction mask
static const float OBJ_FACTION_COLOR_BOOST         = 1.2;                 // Faction tint boost factor in Gamma 2.0 sRGB albedo
static const float OBJ_BUMP_SCALE                  = 2.0;                 // Tangent-space XY normal map scale (implicit Z = 1.0)
static const float OBJ_PLIGHT_HDR_MAX              = 256.0;               // Safe FP16 upper bound for LightPass / forward fallback
static const float DEFERRED_OCT_EPSILON            = 1.0 / 65536.0;       // Dyadic 2^-16 guard against zero L1-norm division

// ============================================================================
// Pure Math, Normal Encoding & Ordered Bayer Dither Helpers
// ============================================================================

// Rotates a 3D vector by unit quaternion q = (x, y, z, w)
float3 QuaternionRotateVector(float4 q, float3 vec)
{
    float4 qVec = q.wwwx * vec.xyzx + q.yzxy * vec.zxyy;             // First half of quaternion sandwich product
    qVec.w      = -qVec.w;                                           // Negate scalar part for quaternion conjugate
    qVec       -= q.zxyz * vec.yzxz;                                 // Complete imaginary cross terms in q * v
    return q.www * qVec.xyz                                          // Reassemble rotated vector via (q * v) * q^-1
         - q.xyz * qVec.www
         + q.yzx * qVec.zxy
         - q.zxy * qVec.yzx;
}

// Decodes tangent-space XY normal map with 5-bit DXT deadzone snapping
float2 DecodeNormalMapXY(float2 encodedXY)
{
    const float deadzone5Bit = 9.0 / 256.0;                          // Snap 5-bit DXT neutral values (15/31, 16/31) to 0
    float2 signedXY = encodedXY * 2.0 - 1.0;                         // Remap [0, 1] UNORM sample to [-1, +1]
    return (abs(signedXY) < deadzone5Bit) ? (float2(0.0, 0.0)) : (signedXY);
}

// Encodes World Space normal into [-1, +1]^2 octahedron coordinates (Cigolle et al. 2014)
float2 EncodeOctahedronNormal(float3 normal)
{
    float  invL1Norm  = 1.0 / max(dot(abs(normal), float3(1, 1, 1)), DEFERRED_OCT_EPSILON); // Parallel L1 reciprocal
    float  foldAmount = max(-normal.z, 0.0);                         // Non-zero only on lower hemisphere (z < 0)
    float2 foldOffset = float2(                                      // Fold lower hemisphere quadrants across diagonal edges
        (normal.x >= 0.0) ? (foldAmount) : (-foldAmount),
        (normal.y >= 0.0) ? (foldAmount) : (-foldAmount)
    );
    return (normal.xy + foldOffset) * invL1Norm;                     // Project onto L1 diamond in [-1, +1]^2
}

// Decodes normalized World Space normal from [-1, +1]^2 octahedron coordinates
float3 DecodeOctahedronNormal(float2 encodedOct)
{
    float3 octNormal = float3(encodedOct.x, encodedOct.y, 1.0 - abs(encodedOct.x) - abs(encodedOct.y)); // L1 plane Z
    float  unfoldAmt = saturate(-octNormal.z);                       // Mirror lower-hemisphere quadrants back
    octNormal.xy    += float2(
        (octNormal.x >= 0.0) ? (-unfoldAmt) : (unfoldAmt),
        (octNormal.y >= 0.0) ? (-unfoldAmt) : (unfoldAmt)
    );
    return normalize(octNormal);
}

// Computes canonical 4x4 ordered Bayer dither threshold in [1/32, 31/32] (Bayer 1973)
float ComputeBayer4x4(float2 vpos)
{
    float2 bit0 = step(0.25,  frac(vpos * 0.5));                     // Extract bit 0 of non-negative integer VPOS
    float2 bit1 = step(0.375, frac(vpos * 0.25));                    // Extract bit 1 with +-0.125 safety margin
    float4 bits = float4(abs(bit0.x - bit0.y), bit0.y, abs(bit1.x - bit1.y), bit1.y);
    return dot(bits, float4(8.0, 4.0, 2.0, 1.0) / 16.0) + (0.5 / 16.0); // Center threshold in [1/32, 31/32]
}

// Computes canonical 2x2 ordered Bayer dither threshold in {1/8, 3/8, 5/8, 7/8}
float ComputeBayer2x2(float2 vpos)
{
    float2 b = step(0.25, frac(vpos * 0.5));                         // Bit 0 of integer VPOS.xy (0 or 1)
    return (abs(b.x - b.y) * 2.0 + b.y) * 0.25 + 0.125;
}

// Computes cheap zero-rsqrt facet Fresnel sin^2(theta)/(1 + cos^2(theta)) from screen derivatives
float GetFacetFresnelCheap(float3 worldPE)
{
    float  v2          = dot(worldPE, worldPE);                      // Squared camera-to-pixel distance
    float3 ddxV        = ddx(worldPE);                               // Screen-X position derivative along surface
    float3 ddyV        = ddy(worldPE);                               // Screen-Y position derivative along surface
    float  surfScaleSq = dot(ddxV, ddxV) + dot(ddyV, ddyV);          // Squared surface area scale per pixel
    float2 gradV2      = float2(ddx(v2), ddy(v2));                   // Screen-space gradient of squared distance
    return saturate(dot(gradV2, gradV2) / (4.0 * v2 * surfScaleSq)); // 0 face-on -> ~1 grazing (no rsqrt)
}

// Computes Gamma 2.0 sRGB albedo with denoised faction tinting (zero PS squaring)
float3 ComputeBaseColorSrgbSmoothMask(float3 diffuseSample, float3 factionColor, float factionMask, float maskThreshold)
{
    float cleanMask = saturate((factionMask - maskThreshold) / (1.0 - maskThreshold)); // Suppress DXT noise floor
    return diffuseSample * lerp(1, factionColor, cleanMask);
}

// Returns active faction tint color or neutral white when FORBID_FACTION_COLOR is set
float3 GetFactionColorSafe()
{
#ifdef FORBID_FACTION_COLOR
    return float3(1, 1, 1);
#else
    return (HasRecolorColors) ? (RecolorColor) : (float3(1, 1, 1));
#endif
}

// Transforms tangent-space normal sample (5-bit DXT deadzone, implicit Z = 1.0) to unnormalized World Space normal
// (Skip per-pixel normalize: EncodeOctahedronNormal divides by L1 norm downstream)
float3 ComputeObjWorldNormal(float4 nrmSample, float3 worldN, float3 worldT, float3 worldB)
{
    float2 nxy = DecodeNormalMapXY(nrmSample.xy);                    // Decode tangent XY with 5-bit DXT deadzone
    return worldN + (nxy.x * worldB + nxy.y * worldT) * OBJ_BUMP_SCALE; // Implicit Z = 1.0 (no sqrt/normalize)
}

// ============================================================================
// G-Buffer Struct, Encoding, Decoding & Minimal Forward Fallback (No Shroud)
// ============================================================================

struct GBufferMRTOut
{
    float4 RT0 : COLOR0; // A8R8G8B8: RGB = saturate(BaseSrgb * TintSrgb), A = 1.0 (2x UNORM-aligned Gamma 2.0)
    float4 RT1 : COLOR1; // A8R8G8B8: R = Specularity, G = PseudoMetalness, B = LinearRoughness, A = MatID / 255.0
    float4 RT2 : COLOR2; // G16R16:   RG = Octahedron WorldNormal * 0.5 + 0.5, B = 0, A = 1.0
    float4 RT3 : COLOR3; // R32F:     R = NDC depth (ClipPos.z / ClipPos.w)
};

// Packs surface attributes into 4-MRT G-Buffer channels (zero PS sqrt)
GBufferMRTOut EncodeGBufferStandard(
    float3 baseSrgb,
    float3 tintSrgb,
    float3 worldNormal,
    float  specularity,
    float  pseudoMetalness,
    float  roughness,
    float  matIdEncoded,
    float  ndcDepth
)
{
    GBufferMRTOut output;
    float3 encodedAlbedo = saturate(baseSrgb * tintSrgb);            // Encode 2x UNORM-aligned dynamic range in Gamma 2.0
    float2 octNormal     = EncodeOctahedronNormal(worldNormal) * 0.5 + 0.5; // Map [-1, 1]^2 to [0, 1]^2

    output.RT0 = float4(encodedAlbedo, 1.0);                         // RT0 (A8R8G8B8)
    output.RT1 = float4(saturate(specularity), saturate(pseudoMetalness), saturate(roughness), matIdEncoded); // RT1 (A8R8G8B8)
    output.RT2 = float4(octNormal, 0.0, 1.0);                        // RT2 (G16R16)
    output.RT3 = float4(saturate(ndcDepth), 0.0, 0.0, 1.0);          // RT3 (R32F)
    return output;
}

// Decodes linear-space albedo [0, ~4] from RT0 2x UNORM-aligned Gamma 2.0 encoding
float3 DecodeGBufferAlbedoLinear(float4 rt0)
{
    float3 srgb = rt0.rgb * GBUFFER_RT0_ALBEDO_DECODE_SCALE;         // Scale 8-bit UNORM [0, 1] so 128/255 -> 1.0
    return srgb * srgb;                                              // Convert Gamma 2.0 sRGB to linear [0, ~4]
}

// Decodes PBR material properties directly from G-Buffer RT1 (RT1.r in [0, 16] linear, RT1.b stores linearRoughness)
void DecodeGBufferMaterial(
    float4    rt1,
    out float specPeak,
    out float metalness,
    out float linearRoughness
)
{
    float s         = rt1.r * GBUFFER_SPEC_DECODE_SCALE; // Remap 0.25-scaled face-on specularity sRGB [0, 1] to [0, 4]
    specPeak        = s * s;                             // Convert Gamma 2.0 specularity to linear face-on peak [0, 16]
    metalness       = rt1.g;                             // Direct UNORM metalness [0, 1]
    linearRoughness = (rt1.b * 255.0 + 1.0) / 256.0;     // Non-zero linear roughness in [1/256, 1.0]
}

// Analytic inverse perceptual roughness from [0, 1] sRGB specular input (S=0 -> p=1.0, S=1 -> p=0.25)
float BackDerivePerceptualRoughness(float specSrgb)
{
    return 1.0 / (1.0 + 3.0 * saturate(specSrgb));
}

// Encodes face-on sRGB specular peak into RT1.r (0.25x scale -> [0, 16] linear peak on decode)
float ComputeGBufferSpecularity(
    float3 baseSrgb,
    float  metalness,
    float  perceptualRoughness,
    float  kSpecStyleSrgb
)
{
    float clampedP         = max(saturate(perceptualRoughness), GBUFFER_SPEC_MIN_PERCEPTUAL_R); // Cap white peak at 16.0
    float smoothness       = 1.0 - saturate(perceptualRoughness);                               // 0 at max roughness -> pure Lambert
    float dielectricF0Srgb = GBUFFER_DIELECTRIC_F0_SRGB * smoothness;                           // Non-metal F0: 0.5 sRGB -> 0.0
    float metalLumaSrgb    = saturate(dot(baseSrgb, COMMON_LUMA_WEIGHT));                       // Metal F0: base color sRGB luma
    float f0Srgb           = lerp(dielectricF0Srgb, metalLumaSrgb, saturate(metalness));        // Unified face-on F0 sRGB
    float lobePeakSrgb     = 1.0 / clampedP;                                                    // Linear lobe peak = 1 / p^2
    return saturate(lobePeakSrgb * f0Srgb * kSpecStyleSrgb * GBUFFER_SPEC_ENCODE_SCALE);
}

// Evaluates simplified forward diffuse irradiance: sun full-Lambert + 2 accent half-Lambert average + AmbientLightColor
float3 EvaluateSimpleForwardDiffuseLight(float3 worldNormal)
{
    float  sunNdotL  = saturate(dot(worldNormal, DirectionalLight[0].Direction)); // Sun full-Lambert cosine
    float3 fillLight = 0.5 * (                                                    // Average of 2 half-Lambert accent lights
        DirectionalLight[1].Color * (dot(worldNormal, DirectionalLight[1].Direction) * 0.5 + 0.5) +
        DirectionalLight[2].Color * (dot(worldNormal, DirectionalLight[2].Direction) * 0.5 + 0.5)
    );
    return DirectionalLight[0].Color * sunNdotL + fillLight + AmbientLightColor;
}

// Evaluates flat-normal diffuse forward shading + optional emissive for WaterReflection (zero Shroud sampling)
float4 EvaluateDeferredForwardMinimalPS(float3 baseColorSrgb, float3 worldPE, float alpha, float3 emissiveLinear)
{
    float3 flatN = normalize(cross(ddy(worldPE), ddx(worldPE)));     // Right-handed outward facet normal
    if (dot(flatN, -worldPE) < 0.0)
    {
        flatN = -flatN;
    }

    float3 baseLinear = baseColorSrgb * baseColorSrgb;
    float3 lit        = baseLinear * EvaluateSimpleForwardDiffuseLight(flatN) + emissiveLinear;
    return float4(clamp(lit, 0.0, OBJ_PLIGHT_HDR_MAX), alpha);
}

// Evaluates flat-normal diffuse forward shading for WaterReflection (zero emissive, zero Shroud sampling)
float4 EvaluateDeferredForwardMinimalPS(float3 baseColorSrgb, float3 worldPE, float alpha)
{
    return EvaluateDeferredForwardMinimalPS(baseColorSrgb, worldPE, alpha, float3(0, 0, 0));
}

// ============================================================================
// Opt-In G-Buffer Point-Sampling & Deferred PointLight[8] Accumulation
// ============================================================================

#ifdef DEFERRED_NEED_GBUFFER_READ

float2 FrameBufferSize
<   string UIWidget = "None";
    string SasBindAddress = "WW3D.FrameBufferSize"; > = float2(1920.0, 1080.0);

texture GBuffer0Tex
<   string UIWidget = "None";
    string SasBindAddress = "Deferred.GBuffer0"; >;
sampler2D GBuffer0Sampler
<   string Texture = "GBuffer0Tex";
    string UIWidget = "None";
    string SasBindAddress = "Deferred.GBuffer0"; > = sampler_state
{
    Texture   = <GBuffer0Tex>;
    MinFilter = 1;
    MagFilter = 1;
    MipFilter = 0;
    AddressU  = 3;
    AddressV  = 3;
};

texture GBuffer1Tex
<   string UIWidget = "None";
    string SasBindAddress = "Deferred.GBuffer1"; >;
sampler2D GBuffer1Sampler
<   string Texture = "GBuffer1Tex";
    string UIWidget = "None";
    string SasBindAddress = "Deferred.GBuffer1"; > = sampler_state
{
    Texture   = <GBuffer1Tex>;
    MinFilter = 1;
    MagFilter = 1;
    MipFilter = 0;
    AddressU  = 3;
    AddressV  = 3;
};

texture GBuffer2Tex
<   string UIWidget = "None";
    string SasBindAddress = "Deferred.GBuffer2"; >;
sampler2D GBuffer2Sampler
<   string Texture = "GBuffer2Tex";
    string UIWidget = "None";
    string SasBindAddress = "Deferred.GBuffer2"; > = sampler_state
{
    Texture   = <GBuffer2Tex>;
    MinFilter = 1;
    MagFilter = 1;
    MipFilter = 0;
    AddressU  = 3;
    AddressV  = 3;
};

// Evaluates loop-hoisted parabolic PointLight[8] accumulation from pre-sampled G-Buffer RT0/RT1
float3 EvaluateDeferredPointLightsFromGBuffer(
    float4 rt0,
    float4 rt1,
    float3 worldNormal,
    float3 worldPE,
    float3 viewDir
)
{
    if (NumPointLights <= 0)
    {
        return float3(0, 0, 0);
    }

    float3 baseColorLinear = DecodeGBufferAlbedoLinear(rt0);         // Decode 2x UNORM-aligned Gamma 2.0 albedo
    float  specPeak;
    float  metalness;
    float  linearRoughness;
    DecodeGBufferMaterial(rt1, specPeak, metalness, linearRoughness);

    float3 diffuseAlbedo    = baseColorLinear * (1.0 - metalness);   // Metallic diffuse energy conservation
    float  nDotV            = saturate(dot(worldNormal, viewDir));
    float3 reflectDir       = 2.0 * nDotV * worldNormal - viewDir;   // View reflection vector for R.L specular lobe
    float  specOOA          = 1.0 / (linearRoughness * linearRoughness); // Parabolic cosine fit slope 1 / alpha^2
    float  oneMinusSpecOOA  = 1.0 - specOOA;                          // Hoisted MAD bias for parabolic specular lobe
    float3 worldPos         = worldPE + EyePosition;

    float3 plDiffLight = float3(0, 0, 0);
    float3 plSpecLight = float3(0, 0, 0);
    int    lightCount  = min(8, NumPointLights);
    for (int itpl = 0; itpl < lightCount; itpl++)
    {
        float3 plPos      = PointLight[itpl].Position - worldPos;         // Surface-to-light vector
        float3 plColor    = PointLight[itpl].Color;                       // Point light HDR color
        float  plRangeMax = PointLight[itpl].Range_Inner_Outer.y;         // Outer cutoff radius

        float3 plRelative = plPos / plRangeMax;                           // Normalize into unit-radius light space
        float  plDist     = length(plRelative);                           // Normalized distance in [0..1]
        if (plDist > 1.0)
        {
            continue;                                                     // Skip pixels outside light radius
        }

        float3 plDir      = plRelative / plDist;                          // Unit light direction in radius space
        float  plTilt     = dot(plDir, worldNormal);                      // Lambert cosine
        if (plTilt <= 0.0)
        {
            continue;                                                     // Skip back-facing pixels
        }

        float  plLobe     = saturate(dot(reflectDir, plDir) * specOOA + oneMinusSpecOOA); // Parabolic specular lobe
        float  plRem      = 1.0 - plDist;                                 // Remaining normalized distance to outer boundary
        float  decay      = pow(plRem, 3.0) * (1.0 + 3.0 * plDist);       // Asymmetric quartic Hermite: (1-d)^3 * (1+3d)
        float3 plAtten    = plColor * decay;                              // Distance-attenuated incident light color

        plDiffLight      += plAtten * plTilt;                             // Diffuse irradiance weighted by Lambert
        plSpecLight      += plAtten * (plLobe * plLobe);                  // Distance-attenuated squared specular lobe (gated by plTilt > 0)
    }

    return plDiffLight * diffuseAlbedo + plSpecLight * specPeak;          // Multiply albedo & specPeak once outside loop
}

// Evaluates deferred PointLight[8] accumulation from G-Buffer RT0..RT2 (zero clip() for Early-Z)
float3 EvaluateDeferredPointLights(float2 uv, float3 worldPE)
{
    if (NumPointLights <= 0)
    {
        return float3(0, 0, 0);
    }

    float4 rt0         = tex2Dlod(GBuffer0Sampler, float4(uv, 0.0, 0.0));
    float4 rt1         = tex2Dlod(GBuffer1Sampler, float4(uv, 0.0, 0.0));
    float4 rt2         = tex2Dlod(GBuffer2Sampler, float4(uv, 0.0, 0.0));
    float3 worldNormal = DecodeOctahedronNormal(rt2.rg * 2.0 - 1.0);
    float3 viewDir     = normalize(-worldPE);

    return EvaluateDeferredPointLightsFromGBuffer(rt0, rt1, worldNormal, worldPE, viewDir);
}

#endif // DEFERRED_NEED_GBUFFER_READ

#endif // DEFERRED_UTIL_FXH
