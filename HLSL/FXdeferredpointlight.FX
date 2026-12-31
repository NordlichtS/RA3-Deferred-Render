/* ============================================================================
FXdeferredpointlight.FX — Deferred Sphere Light Volume & WaterReflection Orb (SM 3.0)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  True 4-MRT deferred point light volume rendered in RenderBin = "StaticSort5"
  (between renderUnderwaterFirstPass and renderUnderwaterSecondPass).
  Uses a standard artist sphere mesh of radius slightly > 4.0, scaled in VS
  to OuterRadius (DeferredLight) or InnerRadius (WaterReflection soft glow orb).
- Completed:
  * Implemented 0/1-bone VS skinning (min(NumJointsPerVertex, 1)).
  * Implemented 5 DetailLevel pixel shaders (0=debug, 1=cheap ddx/ddy,
    2=Lambert RT0+RT2, 3=spec RT0..2, 4=PBR half-vector + Fresnel hue tint).
  * Enforced strictly ZERO clip()/texkill in all deferred PS variants (early return 0)
    to preserve Hardware Early-Z / Hi-Z with backface volume culling (ZFunc=GREATEREQUAL).
  * Added WaterReflection technique scaling sphere to InnerRadius with squared VS Fresnel.
  * Added empty 0-pass Default and _CreateShadowMap techniques for zero-cost safety.
- Planned:
  * Verify RH backface winding (CullMode=3 vs 2, OQ-20) and tune HDRMultiplier in-game.
  * Extract shared helpers into DeferredLocalLight.fxh when adding SpotLight/Projector.
- Caveats:
  * Read-only against Deferred.GBuffer0..2 & WW3D.DepthTexture; never modifies G-Buffer.
  * OpacityOverride (c1) is used only inside HLSL shader bodies (GT-42 pSkipConstants).
  * InnerRadius currently drives ONLY WaterReflection orb size; deferred attenuation uses
    asymmetric quartic Hermite over normalized OuterRadius distance [0, 1].
============================================================================ */

#define SPECIAL_SAS_HEADER
#define DEFERRED_NEED_GBUFFER_READ
#include "DeferredUtil.fxh"

int _SasGlobal : SasGlobal
<
    string UIWidget = "None";
    int3 SasVersion = int3(1, 0, 0);
    string RenderBin = "StaticSort5";
    int MaxSupportedInstancingMode = 1;
    int MaxLocalLights = 0;
> = 0;

// ============================================================================
// SAS Globals, Centralized Constants & Depth Sampler
// ============================================================================

float4x4 ViewI : ViewInverse;

static const float LOCAL_LIGHT_MESH_BASE_RADIUS    = 4.0;                  // Modeling sphere baseline radius (actual mesh slightly > 4.0)
static const float LOCAL_LIGHT_INV_BASE_RADIUS     = 1.0 / 4.0;            // Scale multiplier normalizing base radius 4.0 -> 1.0
static const float LOCAL_LIGHT_DIST_EPSILON        = 1.0 / 65536.0;        // Dyadic 2^-16 guard against zero distance division
static const float LOCAL_LIGHT_HALF_FADE_THRESHOLD = 1.0 / 64.0;           // Matches DeferredSunAmbient grazing |L+V|^2 clamp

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
// Artist Material Parameters (Aligned with RA3 / C&C4 Conventions)
// ============================================================================

float3 ColorEmissive
<
    string UIName = "ColorEmissive";
    string UIWidget = "Color";
> = float3(1.0, 1.0, 1.0);

float HDRMultiplier
<
    string UIName = "HDRMultiplier";
    string UIWidget = "Slider";
    float  UIMin = 0.0;
    float  UIMax = 64.0;
> = 1.0;

float InnerRadius
<
    string UIName = "InnerRadius(ReflectionOrb)";
    string UIWidget = "Slider";
    float  UIMin = 0.0;
    float  UIMax = 500.0;
> = 12.0;

float OuterRadius
<
    string UIName = "OuterRadius(LightRange)";
    string UIWidget = "Slider";
    float  UIMin = 1.0;
    float  UIMax = 1000.0;
> = 100.0;

bool UseRecolorColors
<
    string UIName = "UseRecolorColors(HouseColor)";
> = false;

int DetailLevel
<
    string UIName = "DetailLevel(0=debug/1=cheap/2=lambert/3=spec/4=pbr)";
    int    UIMin = 0;
    int    UIMax = 4;
> = 3;

// ============================================================================
// Shared Light Helpers (Zero clip() / texkill)
// ============================================================================

// Evaluates linear HDR light color with optional faction tint and engine OpacityOverride
float3 ComputeLightColorLinear(float boneAlpha)
{
    float3 linearColor = ColorEmissive * ColorEmissive;                    // Gamma 2.0 sRGB -> linear
    if (UseRecolorColors && HasRecolorColors)
    {
        linearColor = dot(linearColor, COMMON_LUMA_WEIGHT) * (RecolorColor * RecolorColor); // Desaturate & modulate by linear faction color
    }
    return linearColor * (HDRMultiplier * OpacityOverride * boneAlpha);
}

// Evaluates asymmetric quartic Hermite attenuation over normalized distance in [0, 1]
float EvaluateAsymmetricHermite(float plDist)
{
    float plRem = 1.0 - plDist;
    return pow(plRem, 3) * (1.0 + 3.0 * plDist);
}

// ============================================================================
// Vertex Shaders (0-Bone Rigid & 1-Bone Skinning)
// ============================================================================

struct VSOutDeferredLight
{
    float4 Position          : POSITION;
    float3 WorldPE           : TEXCOORD0;
    float3 LightCenterRelEye : TEXCOORD1;
    float3 LightColorLinear  : TEXCOORD2;
};

VSOutDeferredLight VS_DeferredPointLight(
    float3 Position     : POSITION,
    float4 BlendIndices : BLENDINDICES,
    uniform bool hasSkin
)
{
    VSOutDeferredLight Out;
    float3 scaledPos   = Position * (OuterRadius * LOCAL_LIGHT_INV_BASE_RADIUS);
    float3 worldPos    = float3(0, 0, 0);
    float3 lightCenter = float3(0, 0, 0);
    float  boneAlpha   = 1.0;

    if (hasSkin)
    {
        int    bi  = (int)floor(BlendIndices.x) * 2;
        float4 q   = WorldBones[bi];
        float4 off = WorldBones[bi + 1];
        worldPos    = QuaternionRotateVector(q, scaledPos) + off.xyz;
        lightCenter = off.xyz;
        boneAlpha   = off.w;
    }
    else
    {
        worldPos    = mul(float4(scaledPos, 1.0), World);
        lightCenter = World[3];
    }

    Out.Position          = mul(float4(worldPos, 1.0), ViewProjection);
    Out.WorldPE           = worldPos - EyePosition;                        // Camera-relative ray for linear depth reconstruction
    Out.LightCenterRelEye = lightCenter - EyePosition;                     // Camera-relative sphere center
    Out.LightColorLinear  = ComputeLightColorLinear(boneAlpha);
    return Out;
}

struct VSOutReflectionLight
{
    float4 Position     : POSITION;
    float4 ColorAndFade : TEXCOORD0;
};

VSOutReflectionLight VS_ReflectionPointLight(
    float3 Position     : POSITION,
    float4 BlendIndices : BLENDINDICES,
    uniform bool hasSkin
)
{
    VSOutReflectionLight Out;
    float3 scaledPos = Position * (InnerRadius * LOCAL_LIGHT_INV_BASE_RADIUS);
    float3 worldPos  = float3(0, 0, 0);
    float3 worldN    = float3(0, 0, 1);
    float  boneAlpha = 1.0;

    if (hasSkin)
    {
        int    bi  = (int)floor(BlendIndices.x) * 2;
        float4 q   = WorldBones[bi];
        float4 off = WorldBones[bi + 1];
        worldPos  = QuaternionRotateVector(q, scaledPos) + off.xyz;
        worldN    = normalize(QuaternionRotateVector(q, Position));        // Radial sphere normal avoids low-poly facet seams
        boneAlpha = off.w;
    }
    else
    {
        worldPos = mul(float4(scaledPos, 1.0), World);
        worldN   = normalize(mul(Position, (float3x3)World));              // Radial sphere normal avoids low-poly facet seams
    }

    float3 viewDir    = normalize(EyePosition - worldPos);
    float  centerFade = saturate(dot(worldN, viewDir));                    // Bright at orb center, dark toward silhouette rim
    Out.Position      = mul(float4(worldPos, 1.0), ViewProjection);
    Out.ColorAndFade  = float4(ComputeLightColorLinear(boneAlpha), centerFade);
    return Out;
}

// ============================================================================
// Pixel Shaders — STRICTLY ZERO clip() / texkill (Preserve Hardware Early-Z)
// ============================================================================

// Reconstructs camera-relative world position and OuterRadius-normalized relative light vector
void ReconstructLightRay(
    VSOutDeferredLight In,
    float2             uv,
    out float3         worldPosRelEye,
    out float3         plRelative,
    out float          plDistSq
)
{
    float sceneViewZ = tex2Dlod(DepthTextureSampler, float4(uv, 0.0, 0.0)).x;
    float rayViewZ   = dot(In.WorldPE, ViewI[2].xyz);
    worldPosRelEye   = In.WorldPE * (sceneViewZ / rayViewZ);
    plRelative       = (In.LightCenterRelEye - worldPosRelEye) / max(OuterRadius, LOCAL_LIGHT_DIST_EPSILON);
    plDistSq         = dot(plRelative, plRelative);
}

// DetailLevel 0: Debug bounding volume vs OuterRadius falloff & rim visualization
float4 PS_PointLight_Debug(VSOutDeferredLight In, float2 vpos : VPOS) : COLOR
{
    float2 uv = (vpos + 0.5) / FrameBufferSize;
    float3 worldPosRelEye;
    float3 plRelative;
    float  plDistSq;
    ReconstructLightRay(In, uv, worldPosRelEye, plRelative, plDistSq);

    if (plDistSq >= 1.0)
    {
        return float4(0.0, 0.02, 0.06, 0.0);                               // Faint tint showing bounding-mesh overdraw margin
    }

    float plDist = sqrt(plDistSq);
    float decay  = EvaluateAsymmetricHermite(plDist);
    float rim    = (plDist > 0.95) ? (1.0) : (0.0);
    return float4(decay * In.LightColorLinear + rim * float3(0.0, 0.5, 0.25), 0.0);
}

// DetailLevel 1: Cheap ddx/ddy pseudo-normal terminator test + RT0 albedo only (no normalize, no RT1/RT2)
float4 PS_PointLight_Cheap(VSOutDeferredLight In, float2 vpos : VPOS) : COLOR
{
    float2 uv = (vpos + 0.5) / FrameBufferSize;
    float3 worldPosRelEye;
    float3 plRelative;
    float  plDistSq;
    ReconstructLightRay(In, uv, worldPosRelEye, plRelative, plDistSq);

    // Evaluate screen-space derivatives BEFORE any branch (zero divergent quad artifacts, zero normalize)
    float3 pseudoN = cross(ddy(worldPosRelEye), ddx(worldPosRelEye));
    if ((plDistSq >= 1.0) || (dot(plRelative, pseudoN) <= 0.0))
    {
        return float4(0, 0, 0, 0);
    }

    float4 rt0             = tex2Dlod(GBuffer0Sampler, float4(uv, 0.0, 0.0));
    float3 baseColorLinear = DecodeGBufferAlbedoLinear(rt0);
    float  decay           = EvaluateAsymmetricHermite(sqrt(plDistSq));
    return float4(baseColorLinear * (In.LightColorLinear * decay), 0.0);
}

// DetailLevel 2: Lambert diffuse reading RT0, RT2, Depth (skips RT1)
float4 PS_PointLight_Lambert(VSOutDeferredLight In, float2 vpos : VPOS) : COLOR
{
    float2 uv = (vpos + 0.5) / FrameBufferSize;
    float3 worldPosRelEye;
    float3 plRelative;
    float  plDistSq;
    ReconstructLightRay(In, uv, worldPosRelEye, plRelative, plDistSq);

    if (plDistSq >= 1.0)
    {
        return float4(0, 0, 0, 0);
    }

    float4 rt2         = tex2Dlod(GBuffer2Sampler, float4(uv, 0.0, 0.0));
    float3 worldNormal = DecodeOctahedronNormal(rt2.rg * 2.0 - 1.0);
    float  plDist      = sqrt(plDistSq);
    float3 plDir       = plRelative / max(plDist, LOCAL_LIGHT_DIST_EPSILON);
    float  dotNL       = dot(plDir, worldNormal);
    if (dotNL <= 0.0)
    {
        return float4(0, 0, 0, 0);
    }

    float4 rt0             = tex2Dlod(GBuffer0Sampler, float4(uv, 0.0, 0.0));
    float3 baseColorLinear = DecodeGBufferAlbedoLinear(rt0);
    float  decay           = EvaluateAsymmetricHermite(plDist);
    return float4(baseColorLinear * (In.LightColorLinear * (decay * dotNL)), 0.0);
}

// DetailLevel 3: Reflection-vector parabolic specular reading RT0..RT2 + Depth (metalness darkens diffuse only)
float4 PS_PointLight_Spec(VSOutDeferredLight In, float2 vpos : VPOS) : COLOR
{
    float2 uv = (vpos + 0.5) / FrameBufferSize;
    float3 worldPosRelEye;
    float3 plRelative;
    float  plDistSq;
    ReconstructLightRay(In, uv, worldPosRelEye, plRelative, plDistSq);

    if (plDistSq >= 1.0)
    {
        return float4(0, 0, 0, 0);
    }

    float4 rt1   = tex2Dlod(GBuffer1Sampler, float4(uv, 0.0, 0.0));
    int    matId = DecodeGBufferMatID(rt1.a);
    if ((matId == COMMON_MATID_SKY) || (matId == COMMON_MATID_UNLIT))
    {
        return float4(0, 0, 0, 0);
    }

    float4 rt2         = tex2Dlod(GBuffer2Sampler, float4(uv, 0.0, 0.0));
    float3 worldNormal = DecodeOctahedronNormal(rt2.rg * 2.0 - 1.0);
    float  plDist      = sqrt(plDistSq);
    float3 plDir       = plRelative / max(plDist, LOCAL_LIGHT_DIST_EPSILON);
    float  dotNL       = dot(plDir, worldNormal);
    if (dotNL <= 0.0)
    {
        return float4(0, 0, 0, 0);
    }

    float  specPeak;
    float  metalness;
    float  linearRoughness;
    DecodeGBufferMaterial(rt1, specPeak, metalness, linearRoughness);

    float4 rt0             = tex2Dlod(GBuffer0Sampler, float4(uv, 0.0, 0.0));
    float3 baseColorLinear = DecodeGBufferAlbedoLinear(rt0);
    float3 diffuseAlbedo   = baseColorLinear * (1.0 - metalness);          // Metalness darkens diffuse only
    float3 viewDir         = normalize(-worldPosRelEye);
    float  nDotV           = saturate(dot(worldNormal, viewDir));
    float3 reflectDir      = 2.0 * nDotV * worldNormal - viewDir;          // View reflection vector for R.L specular lobe
    float  specOOA         = 1.0 / (linearRoughness * linearRoughness);    // Parabolic slope 1 / alpha^2
    float  plLobe          = saturate(dot(reflectDir, plDir) * specOOA + (1.0 - specOOA));
    float3 plAtten         = In.LightColorLinear * EvaluateAsymmetricHermite(plDist);

    return float4(plAtten * (diffuseAlbedo * dotNL + specPeak * (plLobe * plLobe)), 0.0);
}

// DetailLevel 4: Half-vector parabolic specular + Fresnel hue saturation (unified across non-sky/unlit MatIDs)
float4 PS_PointLight_PBR(VSOutDeferredLight In, float2 vpos : VPOS) : COLOR
{
    float2 uv = (vpos + 0.5) / FrameBufferSize;
    float3 worldPosRelEye;
    float3 plRelative;
    float  plDistSq;
    ReconstructLightRay(In, uv, worldPosRelEye, plRelative, plDistSq);

    if (plDistSq >= 1.0)
    {
        return float4(0, 0, 0, 0);
    }

    float4 rt1   = tex2Dlod(GBuffer1Sampler, float4(uv, 0.0, 0.0));
    int    matId = DecodeGBufferMatID(rt1.a);
    if ((matId == COMMON_MATID_SKY) || (matId == COMMON_MATID_UNLIT))
    {
        return float4(0, 0, 0, 0);
    }

    float4 rt2         = tex2Dlod(GBuffer2Sampler, float4(uv, 0.0, 0.0));
    float3 worldNormal = DecodeOctahedronNormal(rt2.rg * 2.0 - 1.0);
    float  plDist      = sqrt(plDistSq);
    float3 plDir       = plRelative / max(plDist, LOCAL_LIGHT_DIST_EPSILON);
    float  dotNL       = dot(plDir, worldNormal);
    if (dotNL <= 0.0)
    {
        return float4(0, 0, 0, 0);
    }

    float  specPeak;
    float  metalness;
    float  linearRoughness;
    DecodeGBufferMaterial(rt1, specPeak, metalness, linearRoughness);

    float4 rt0             = tex2Dlod(GBuffer0Sampler, float4(uv, 0.0, 0.0));
    float3 baseColorLinear = DecodeGBufferAlbedoLinear(rt0);
    float3 diffuseAlbedo   = baseColorLinear * (1.0 - metalness);          // Metallic diffuse energy conservation
    float3 baseColorHue    = (baseColorLinear * 63.0 + 1.0) / dot(float4(baseColorLinear, 1.0), float4(21.0, 21.0, 21.0, 1.0));
    float3 faceOnPeak      = specPeak * lerp(1.0, baseColorHue, metalness);// Restore metal hue without changing face-on brightness

    // Per-pixel half-vector parabolic specular lobe matching DeferredSunAmbient.FX
    float3 viewDir     = normalize(-worldPosRelEye);
    float3 halfRaw     = plDir + viewDir;
    float  halfLenSq   = max(dot(halfRaw, halfRaw), LOCAL_LIGHT_HALF_FADE_THRESHOLD);
    float3 halfWayVec  = halfRaw * rsqrt(halfLenSq);
    float  dotNH       = saturate(dot(worldNormal, halfWayVec));
    float  dotVH       = saturate(dot(viewDir, halfWayVec));
    float  invRough    = 1.0 / linearRoughness;
    float  specOOA     = invRough * invRough;
    float  lobe        = saturate(dotNH * specOOA + (1.0 - specOOA));
    float  specTerm    = pow(lobe, 3);
    float  plGrazing   = 1.0 - max(dotVH, linearRoughness);
    float  whitePeak   = min(invRough, 16.0);
    float3 fresnelPeak = lerp(faceOnPeak, max(faceOnPeak, whitePeak), pow(plGrazing, 3));
    float3 plAtten     = In.LightColorLinear * EvaluateAsymmetricHermite(plDist);

    return float4(plAtten * dotNL * (diffuseAlbedo + specTerm * fresnelPeak), 0.0);
}

// WaterReflection orb PS: squares VS Fresnel for soft center-bright / rim-dark reflection glow
float4 PS_ReflectionPointLight(VSOutReflectionLight In) : COLOR
{
    float softGlow = In.ColorAndFade.w * In.ColorAndFade.w;
    return float4(In.ColorAndFade.rgb * softGlow, 1.0);
}

// ============================================================================
// Shader Arrays, Expression Selectors & Techniques (strictly vs_3_0 / ps_3_0)
// ============================================================================

int LocalLight_VSExpr()
{
    return min(NumJointsPerVertex, 1);
}

int LocalLight_PSExpr()
{
    return min(max(DetailLevel, 0), 4);
}

VertexShader VS_DeferredPointLight_Arr[2] =
{
    compile vs_3_0 VS_DeferredPointLight(false),
    compile vs_3_0 VS_DeferredPointLight(true)
};

VertexShader VS_ReflectionPointLight_Arr[2] =
{
    compile vs_3_0 VS_ReflectionPointLight(false),
    compile vs_3_0 VS_ReflectionPointLight(true)
};

PixelShader PS_DeferredPointLight_Arr[5] =
{
    compile ps_3_0 PS_PointLight_Debug(),
    compile ps_3_0 PS_PointLight_Cheap(),
    compile ps_3_0 PS_PointLight_Lambert(),
    compile ps_3_0 PS_PointLight_Spec(),
    compile ps_3_0 PS_PointLight_PBR()
};

// Empty Default prevents accidental G-Buffer/Editor/forward contamination
technique Default
{
}

technique DeferredLight
{
    pass P0
    {
        VertexShader     = VS_DeferredPointLight_Arr[ LocalLight_VSExpr() ];
        PixelShader      = PS_DeferredPointLight_Arr[ LocalLight_PSExpr() ];
        FillMode         = SOLID;
        ZEnable          = true;
        ZWriteEnable     = false;
        ZFunc            = 7;                                              // D3DCMP_GREATEREQUAL (backface volume Early-Z)
        CullMode         = 3;                                              // D3DCULL_CCW (verify RH backface winding via OQ-20)
        AlphaTestEnable  = false;
        AlphaBlendEnable = true;
        SrcBlend         = 2;                                              // D3DBLEND_ONE
        DestBlend        = 2;                                              // D3DBLEND_ONE
        ColorWriteEnable = 15;
        StencilEnable    = false;
    }
}

technique WaterReflection
{
    pass P0
    {
        VertexShader     = VS_ReflectionPointLight_Arr[ LocalLight_VSExpr() ];
        PixelShader      = compile ps_3_0 PS_ReflectionPointLight();
        FillMode         = SOLID;
        ZEnable          = true;
        ZWriteEnable     = false;
        ZFunc            = 4;                                              // D3DCMP_LESSEQUAL
        CullMode         = 2;                                              // D3DCULL_CW (front face of InnerRadius glow orb)
        AlphaTestEnable  = false;
        AlphaBlendEnable = true;
        SrcBlend         = 2;                                              // D3DBLEND_ONE
        DestBlend        = 2;                                              // D3DBLEND_ONE
        ColorWriteEnable = 15;
        StencilEnable    = false;
    }
}

technique _CreateShadowMap
{
}
