/* ============================================================================
DeferredFrozen.fxh — Faceted Crystalline Frozen Family (No Vertex Normals, Always G-Buffer, Zero Emissive)
[ALLOW_INCLUDE: YES] (Include ONLY from *Frozen*.FX)

- Purpose:
  Unified deferred frozen shell library without vertex normals/tangents:
  derives flat facet normals via screen-space ddx/ddy and smooth ice shell
  transitions via GetFacetFresnelCheap. Always enters G-Buffer with zero emissive.
- Completed:
  * Isolated zero-normal Frozen variants from Objects/Buildings/BasicW3D.
  * Kept SpecMap inside !FORBID_FACTION_COLOR so fxc DCE eliminates unused sampling.
  * Removed all ShroudTexture sampling.
  * Replaced additive ice shell with linear-space alpha-blend LERP driven by
    2x2 Bayer dither cutout + squared Fresnel opacity & fractal bump scaling.
- Planned:
  * Fine-tune ice shell roughness/specularity against in-game PBR scenes.
- Caveats:
  * InfantryFrozen.FX sets FROZEN_SINGLE_TEXTURE, FROZEN_MAX_BONES 2, FROZEN_DISABLE_POINTLIGHT_LOOP.
  * Define FROZEN_GRAYSCALE_INNER before including to desaturate the inner layer (Building*Frozen.FX).
============================================================================ */

#ifndef DEFERRED_FROZEN_FXH
#define DEFERRED_FROZEN_FXH

#include "COMMON.FXH"

#if !defined(FROZEN_DISABLE_POINTLIGHT_LOOP)
    #define DEFERRED_NEED_GBUFFER_READ
#endif

#include "DeferredUtil.fxh"

// ============================================================================
// Family Feature Defaults & Centralized Constants
// ============================================================================

#ifndef FROZEN_MAX_BONES
#define FROZEN_MAX_BONES 1
#endif

#ifndef FROZEN_MAT_ID
    #if defined(FORBID_FACTION_COLOR)
        #define FROZEN_MAT_ID COMMON_MATID_FROZEN_NEUTRAL
    #else
        #define FROZEN_MAT_ID COMMON_MATID_FROZEN_FACTION
    #endif
#endif


#if defined(FROZEN_SINGLE_TEXTURE)   
static const float  FROZEN_FRACTAL_UV_SCALE      = 1.0 / 32.0; // Infantry  (vanilla BasicW3D.fxh 0.025)
#else  // world-XY projection scale
static const float  FROZEN_FRACTAL_UV_SCALE      = 1.0 / 64.0; // Objects Buildings  ( vanilla Objects.fxh 0.015)
#endif

static const float  FROZEN_FRACTAL_BUMP_SCALE    = 0.75;   // Max XY perturbation strength on normalized facet normal at grazing rim
static const float  FROZEN_FACTION_ICE_ATTEN     = 0.5;    // Dampens ice overlay on faction-colored regions in forward fallback
static const float  FROZEN_BASE_DARKEN           = 0.75;   // Slightly darkens inner layer RT0 while preserving hue
static const float3 FROZEN_SHELL_PBR             = float3(0.45, 0.2, 0.1); // Ice shell RT1 (spec 0.25x scale, metal, linearRoughness)
static const float3 FROZEN_BASE_PBR              = float3(0.25, 0.0, 0.2); // Inner layer RT1 (non-metallic, glossy wet armor)
static const float3 FROZEN_SHELL_COLOR_LINEAR    = float3(0.2, 0.4, 0.6); // Opaque ice shell linear albedo (LERP target, never additive)
static const float3 FROZEN_FWD_ICE_TINT          = float3(0.4, 0.6, 0.8); // Minimal forward WaterReflection ice tint (Gamma 2.0 sRGB)
static const float4 FROZEN_DITHER_THRESH         = float4(0.8, 0.6, 0.5, 0.7); // 2x2 Bayer thresholds: (0,0)=.x, (1,0)=.y, (0,1)=.z, (1,1)=.w


// ============================================================================
// Material Parameters & Samplers (Zero Anisotropy, MipMapLodBias = -1.0)
// ============================================================================

// Global engine-registered fractal ice normal map (vertical world-XY projection)
texture FractalNormalMap
<
    string UIWidget = "None";
    string SasBindAddress = "WW3D.FXDistortionFractal";
>;
sampler2D FractalNormalMapSampler
<
    string Texture = "FractalNormalMap";
    string SasBindAddress = "WW3D.FXDistortionFractal";
> = sampler_state
{
    Texture = <FractalNormalMap>; MinFilter = 2; MagFilter = 2; MipFilter = 2; AddressU = 1; AddressV = 1;
};

#if defined(FROZEN_SINGLE_TEXTURE)

float3 ColorDiffuse < string UIName = "ColorDiffuse"; string UIWidget = "Color"; > = float3(1, 1, 1);
texture Texture_0 < string UIName = "Texture_0"; >;
sampler2D Texture_0Sampler < string Texture = "Texture_0"; > = sampler_state
{
    Texture = <Texture_0>; MinFilter = 2; MagFilter = 2; MipFilter = 2; MipMapLodBias = -1.0; AddressU = 1; AddressV = 1;
};

#else

texture DiffuseTexture < string UIName = "(BASE)DiffuseTexture"; string ResourceMapType = "Normal"; string TextureColorSpace = "Linear"; >;
sampler2D DiffuseTextureSampler < string Texture = "DiffuseTexture"; > = sampler_state
{
    Texture = <DiffuseTexture>; MinFilter = 2; MagFilter = 2; MipFilter = 2; MipMapLodBias = -1.0; AddressU = 1; AddressV = 1;
};

    #if !defined(FORBID_FACTION_COLOR)
texture SpecMap < string UIName = "(SPM)SpecMap"; string ResourceMapType = "Normal"; string TextureColorSpace = "Linear"; >;
sampler2D SpecMapSampler < string Texture = "SpecMap"; > = sampler_state
{
    Texture = <SpecMap>; MinFilter = 2; MagFilter = 2; MipFilter = 2; MipMapLodBias = -1.0; AddressU = 1; AddressV = 1;
};
    #endif

    #if defined(SUPPORT_DAMAGE_TEXTURE)
texture DamagedTexture < string UIName = "(DMG)DamagedTexture"; string ResourceMapType = "Normal"; string TextureColorSpace = "Linear"; >;
sampler2D DamagedTextureSampler < string Texture = "DamagedTexture"; > = sampler_state
{
    Texture = <DamagedTexture>; MinFilter = 2; MagFilter = 2; MipFilter = 2; MipMapLodBias = -1.0; AddressU = 1; AddressV = 1;
};
    #endif

#endif

// ============================================================================
// Position-Only Vertex Structures & Skinning (No Vertex Normals/Tangents)
// ============================================================================

struct VSInputFrozen
{
    float4 position0    : POSITION0;
#if (FROZEN_MAX_BONES >= 2)
    float4 position1    : POSITION1;
    float4 blendweight  : BLENDWEIGHT;
#endif
    int4   blendindices : BLENDINDICES;
    float4 texcoord0    : TEXCOORD0;
#if defined(SUPPORT_DAMAGE_TEXTURE)
    float4 texcoord1    : TEXCOORD1;
#endif
    float4 color0       : COLOR0;
};

struct VSOutputFrozenGBuffer
{
    float4 Position    : POSITION;
    float4 MainTexUV   : TEXCOORD0;
    float3 WorldPE     : TEXCOORD1;
    float2 ClipZW      : TEXCOORD2;
    float  VertexAlpha : COLOR0;
    float3 TintSrgb    : COLOR1;
};

struct VSOutputFrozenForward
{
    float4 Position    : POSITION;
    float4 MainTexUV   : TEXCOORD0;
    float3 WorldPE     : TEXCOORD1;
    float  VertexAlpha : COLOR0;
};

struct VSOutputFrozenLightPass
{
    float4 Position : POSITION;
    float3 WorldPE  : TEXCOORD0;
};

struct VSOutputFrozenShadow
{
    float4 Position    : POSITION;
    float2 ClipZW      : TEXCOORD0;
    float4 MainTexUV   : TEXCOORD1;
    float  VertexAlpha : COLOR0;
};

// Transforms frozen position and bone opacity across 0/1/(2) bones
void TransformFrozenVertex(
    VSInputFrozen i,
    uniform int   BonePerVertex,
    out float3    outWorldPos,
    out float     outAlpha
)
{
    outAlpha = i.color0.w;

    if (BonePerVertex == 0)
    {
        outWorldPos = mul(float4(i.position0.xyz, 1.0), World).xyz;
    }
    else if (BonePerVertex == 1)
    {
        int    boneIdx  = i.blendindices.x * 2;          // Safe even index into WorldBones
        float4 boneQuat = WorldBones[boneIdx];
        float4 boneOff  = WorldBones[boneIdx + 1];
        outWorldPos     = QuaternionRotateVector(boneQuat, i.position0.xyz) + boneOff.xyz;
        outAlpha       *= boneOff.w;
    }
#if (FROZEN_MAX_BONES >= 2)
    else
    {
        int2   boneIdx = i.blendindices.xy * 2;         // Safe even bone pair indices
        float4 q0      = WorldBones[boneIdx.x];
        float4 off0    = WorldBones[boneIdx.x + 1];
        float4 q1      = WorldBones[boneIdx.y];
        float4 off1    = WorldBones[boneIdx.y + 1];
        float3 wp0     = QuaternionRotateVector(q0, i.position0.xyz) + off0.xyz;
        float3 wp1     = QuaternionRotateVector(q1, i.position1.xyz) + off1.xyz;
        outWorldPos    = wp0 * i.blendweight.x + wp1 * i.blendweight.y;
        outAlpha      *= (off0.w * i.blendweight.x + off1.w * i.blendweight.y);
    }
#endif
}

VSOutputFrozenGBuffer VS_FrozenGBuffer(VSInputFrozen i, uniform int BonePerVertex)
{
    VSOutputFrozenGBuffer Out;
    float3 worldPos;
    float  vAlpha;
    TransformFrozenVertex(i, BonePerVertex, worldPos, vAlpha);

    float4 clipPos  = mul(float4(worldPos, 1.0), ViewProjection);
    Out.Position    = clipPos;
    Out.ClipZW      = clipPos.zw;
#if defined(SUPPORT_DAMAGE_TEXTURE)
    Out.MainTexUV   = float4(i.texcoord0.xy, i.texcoord1.xy);
#else
    Out.MainTexUV   = float4(i.texcoord0.xy, 0.0, 0.0);
#endif
    Out.WorldPE     = worldPos - EyePosition;
    Out.VertexAlpha = vAlpha;
    Out.TintSrgb    = sqrt(max(TintColor, 0.0)) * 0.5;
    return Out;
}

VSOutputFrozenForward VS_FrozenForward(VSInputFrozen i, uniform int BonePerVertex)
{
    VSOutputFrozenForward Out;
    float3 worldPos;
    float  vAlpha;
    TransformFrozenVertex(i, BonePerVertex, worldPos, vAlpha);

    Out.Position    = mul(float4(worldPos, 1.0), ViewProjection);
#if defined(SUPPORT_DAMAGE_TEXTURE)
    Out.MainTexUV   = float4(i.texcoord0.xy, i.texcoord1.xy);
#else
    Out.MainTexUV   = float4(i.texcoord0.xy, 0.0, 0.0);
#endif
    Out.WorldPE     = worldPos - EyePosition;
    Out.VertexAlpha = vAlpha;
    return Out;
}

#if !defined(FROZEN_DISABLE_POINTLIGHT_LOOP)
VSOutputFrozenLightPass VS_FrozenLightPass(VSInputFrozen i, uniform int BonePerVertex)
{
    VSOutputFrozenLightPass Out;
    float3 worldPos;
    float  vAlpha;
    TransformFrozenVertex(i, BonePerVertex, worldPos, vAlpha);

    Out.Position = mul(float4(worldPos, 1.0), ViewProjection);
    Out.WorldPE  = worldPos - EyePosition;
    return Out;
}
#endif

VSOutputFrozenShadow VS_FrozenShadow(VSInputFrozen i, uniform int BonePerVertex)
{
    VSOutputFrozenShadow Out;
    float3 worldPos;
    float  vAlpha;
    TransformFrozenVertex(i, BonePerVertex, worldPos, vAlpha);

    Out.Position    = mul(float4(worldPos, 1), ViewProjection);
    Out.ClipZW      = Out.Position.zw;
#if defined(SUPPORT_DAMAGE_TEXTURE)
    Out.MainTexUV   = float4(i.texcoord0.xy, i.texcoord1.xy);
#else
    Out.MainTexUV   = float4(i.texcoord0.xy, 0, 0);
#endif
    Out.VertexAlpha = vAlpha;
    return Out;
}

// ============================================================================
// Pixel Shaders (Default, GBuffer Faceted Ice, LightPass, Shadow)
// ============================================================================

float4 PS_FrozenDefault(VSOutputFrozenForward i) : COLOR
{
    float  factionMask = 0;
    float3 baseSrgb    = 0;
#if defined(FROZEN_SINGLE_TEXTURE)
    baseSrgb           = tex2D(Texture_0Sampler, i.MainTexUV.xy).rgb * ColorDiffuse;
    #if defined(FROZEN_GRAYSCALE_INNER)
    baseSrgb           = dot(baseSrgb, COMMON_LUMA_WEIGHT).xxx;
    #endif
#else
    float4 dif      = tex2D(DiffuseTextureSampler, i.MainTexUV.xy);
    baseSrgb        = dif.rgb;
    #if defined(FROZEN_GRAYSCALE_INNER)
    baseSrgb        = dot(baseSrgb, COMMON_LUMA_WEIGHT).xxx;
    #endif
    #if !defined(FORBID_FACTION_COLOR)
    float4 spm      = tex2D(SpecMapSampler, i.MainTexUV.xy);
    factionMask     = saturate((spm.b - OBJ_FACTION_MASK_THRESHOLD) / (1.0 - OBJ_FACTION_MASK_THRESHOLD));
    baseSrgb       *= lerp(1, GetFactionColorSafe() , spm.b);
    #endif
    #if defined(SUPPORT_DAMAGE_TEXTURE)
    float4 dmg      = tex2D(DamagedTextureSampler, i.MainTexUV.zw);
    dmg             = lerp(dmg, float4(1, 1, 1, 1), i.VertexAlpha);
    clip(dif.a * dmg.a * OpacityOverride - COMMON_ALPHA_CUTOUT_REF);
    baseSrgb       *= dmg.rgb;
    #endif
#endif
    float  factionDamp = 1.0 - factionMask * FROZEN_FACTION_ICE_ATTEN;
    float  fresnel     = GetFacetFresnelCheap(i.WorldPE); //// 0 face-on -> 1 grazing
    float  iceWeight   = fresnel * factionDamp;
    return EvaluateDeferredForwardMinimalPS(
        lerp(baseSrgb * FROZEN_BASE_DARKEN, FROZEN_FWD_ICE_TINT, iceWeight), 
        i.WorldPE, OpacityOverride
    );
}

GBufferMRTOut PS_FrozenGBuffer(VSOutputFrozenGBuffer i, float2 vpos : VPOS)
{
    float  ndcDepth    = i.ClipZW.x / i.ClipZW.y;
    float  factionMask = 0;
    float3 baseSrgb    = 0;
#if defined(FROZEN_SINGLE_TEXTURE)
    clip(i.VertexAlpha * OpacityOverride - COMMON_ALPHA_CUTOUT_REF); // Bone-alpha cutout for skinned infantry
    baseSrgb = tex2D(Texture_0Sampler, i.MainTexUV.xy).rgb * ColorDiffuse;
    #if defined(FROZEN_GRAYSCALE_INNER)
    baseSrgb = dot(baseSrgb, COMMON_LUMA_WEIGHT).xxx;
    #endif
#else
    float4 dif   = tex2D(DiffuseTextureSampler, i.MainTexUV.xy);
    float  alpha = dif.a * OpacityOverride;
    #if defined(SUPPORT_DAMAGE_TEXTURE)
    float4 dmg = tex2D(DamagedTextureSampler, i.MainTexUV.zw);
    dmg        = lerp(dmg, float4(1, 1, 1, 1), i.VertexAlpha);
    alpha     *= dmg.a;
    #else
    alpha     *= i.VertexAlpha;
    #endif
    clip(alpha - COMMON_ALPHA_CUTOUT_REF);

    float3 innerRgb = dif.rgb;
    #if defined(FROZEN_GRAYSCALE_INNER)
    innerRgb        = dot(innerRgb, COMMON_LUMA_WEIGHT).xxx;
    #endif
    #if !defined(FORBID_FACTION_COLOR)
    float4 spm      = tex2D(SpecMapSampler, i.MainTexUV.xy);
    factionMask     = saturate((spm.b - OBJ_FACTION_MASK_THRESHOLD) / (1.0 - OBJ_FACTION_MASK_THRESHOLD));
    baseSrgb        = innerRgb * lerp(1, GetFactionColorSafe(), factionMask);
    #else
    baseSrgb        = innerRgb;
    #endif

    #if defined(SUPPORT_DAMAGE_TEXTURE)
    baseSrgb *= dmg.rgb;
    #endif
#endif

    // Normalized screen-space faceted normal facing camera
    float3 viewDir = normalize(-i.WorldPE);
    float3 flatN   = normalize(cross(ddy(i.WorldPE), ddx(i.WorldPE)));
    float  flatNV  = dot(flatN, viewDir); //center 1 side 0
    flatN          = (flatNV < 0.0) ? (-flatN) : (flatN);
    flatNV         = saturate(abs(flatNV));                          // Clamp to [0, 1] against FP overshoot

    // 2x2 Bayer ordered dither creating crystalline crack holes + Fresnel^2 ice opacity ramp
    float2 p2          = step(0.25, frac(vpos * 0.5));
    float  ditherThres = lerp(
        lerp(FROZEN_DITHER_THRESH.x, FROZEN_DITHER_THRESH.y, p2.x),
        lerp(FROZEN_DITHER_THRESH.z, FROZEN_DITHER_THRESH.w, p2.x),
        p2.y
    );
    float  effNV      = saturate(flatNV + factionMask * 0.5 ); //center 1 side 0 , faction bigger
    //bool   isIceShell = (effNV < ditherThres); // think side smaller than dither gate = is ice shell
    float  shellAlpha = (effNV < ditherThres) ? (1 - effNV * effNV) : (0); //center 0 side 1, more side
    //    float  shellAlpha = (isIceShell) ? (lerp(FROZEN_ICE_MIN_ALPHA, 1.0, fresnelSq)) : (0.0);


    // Direct XY perturbation from vertically projected global FXDistortionFractal (weak in center, strong at rim, 0 in cracks)
    float3 worldPos  = i.WorldPE + EyePosition;
    float2 fracXY    = tex2D(FractalNormalMapSampler, worldPos.xy * FROZEN_FRACTAL_UV_SCALE).xy * 2.0 - 1.0;
    float3 outNormal = flatN + float3(fracXY * (FROZEN_FRACTAL_BUMP_SCALE * shellAlpha), 0.0);

    // Linear-space alpha-blend LERP between inner layer and outer ice shell (zero additive blowout)
    float3 innerSrgb   = baseSrgb * FROZEN_BASE_DARKEN;
    float3 innerLinear = innerSrgb * innerSrgb;
    float3 outLinear   = lerp(innerLinear, FROZEN_SHELL_COLOR_LINEAR, shellAlpha);
    float3 outSrgb     = sqrt(max(outLinear, 0.0));
    float3 outPBR      = lerp(FROZEN_BASE_PBR, FROZEN_SHELL_PBR, shellAlpha);

    return EncodeGBufferStandard(
        outSrgb, i.TintSrgb, outNormal, outPBR.x, outPBR.y, outPBR.z, EncodeGBufferMatID(FROZEN_MAT_ID), ndcDepth
    );
}

#if !defined(FROZEN_DISABLE_POINTLIGHT_LOOP)
float4 PS_FrozenLightPass(VSOutputFrozenLightPass i, float2 vpos : VPOS) : COLOR
{
    if (NumPointLights <= 0)
    {
        return float4(0, 0, 0, 0);                 // Zero clip() so Hardware Stencil bit 2 is ALWAYS written
    }
    float2 uv      = (vpos + 0.5) / FrameBufferSize;
    float3 ptLight = EvaluateDeferredPointLights(uv, i.WorldPE);
    return float4(clamp(ptLight, 0.0, OBJ_PLIGHT_HDR_MAX), 1.0);
}
#endif

float4 PS_FrozenShadow(VSOutputFrozenShadow i) : COLOR
{
#if defined(FROZEN_SINGLE_TEXTURE)
    clip(i.VertexAlpha * OpacityOverride - COMMON_ALPHA_CUTOUT_REF);
#elif defined(SUPPORT_DAMAGE_TEXTURE)
    float4 dmg   = tex2D(DamagedTextureSampler, i.MainTexUV.zw);
    dmg          = lerp(dmg, float4(1, 1, 1, 1), i.VertexAlpha);
    float  alpha = tex2D(DiffuseTextureSampler, i.MainTexUV.xy).a * dmg.a * OpacityOverride;
    clip(alpha - COMMON_ALPHA_CUTOUT_REF);
#endif
    return (i.ClipZW.x / i.ClipZW.y);
}

// ============================================================================
// Shader Arrays & Techniques
// ============================================================================

int Frozen_VSchooserExpr()
{
    return clamp(NumJointsPerVertex, 0, FROZEN_MAX_BONES);
}

#if (FROZEN_MAX_BONES >= 2)
VertexShader VS_FrozenGBuffer_Arr[3] = { compile vs_3_0 VS_FrozenGBuffer(0), compile vs_3_0 VS_FrozenGBuffer(1), compile vs_3_0 VS_FrozenGBuffer(2) };
VertexShader VS_FrozenFwd_Arr[3]     = { compile vs_3_0 VS_FrozenForward(0), compile vs_3_0 VS_FrozenForward(1), compile vs_3_0 VS_FrozenForward(2) };
VertexShader VS_FrozenShadow_Arr[3]  = { compile vs_2_0 VS_FrozenShadow(0),  compile vs_2_0 VS_FrozenShadow(1),  compile vs_2_0 VS_FrozenShadow(2) };
    #if !defined(FROZEN_DISABLE_POINTLIGHT_LOOP)
VertexShader VS_FrozenLight_Arr[3]   = { compile vs_3_0 VS_FrozenLightPass(0), compile vs_3_0 VS_FrozenLightPass(1), compile vs_3_0 VS_FrozenLightPass(2) };
    #endif
#else
VertexShader VS_FrozenGBuffer_Arr[2] = { compile vs_3_0 VS_FrozenGBuffer(0), compile vs_3_0 VS_FrozenGBuffer(1) };
VertexShader VS_FrozenFwd_Arr[2]     = { compile vs_3_0 VS_FrozenForward(0), compile vs_3_0 VS_FrozenForward(1) };
VertexShader VS_FrozenShadow_Arr[2]  = { compile vs_2_0 VS_FrozenShadow(0),  compile vs_2_0 VS_FrozenShadow(1) };
    #if !defined(FROZEN_DISABLE_POINTLIGHT_LOOP)
VertexShader VS_FrozenLight_Arr[2]   = { compile vs_3_0 VS_FrozenLightPass(0), compile vs_3_0 VS_FrozenLightPass(1) };
    #endif
#endif

technique Default
{
    pass P0
    {
        VertexShader     = VS_FrozenFwd_Arr[ Frozen_VSchooserExpr() ];
        PixelShader      = compile ps_3_0 PS_FrozenDefault();
        FillMode         = SOLID;
        ZEnable          = true; ZFunc = 4; ZWriteEnable = true; CullMode = 2;
        AlphaTestEnable  = false; AlphaBlendEnable = true; SrcBlend = 5; DestBlend = 6; ColorWriteEnable = 15;
        StencilEnable    = false;
    }
}

technique GBuffer
{
    pass P0
    {
        VertexShader     = VS_FrozenGBuffer_Arr[ Frozen_VSchooserExpr() ];
        PixelShader      = compile ps_3_0 PS_FrozenGBuffer();
        FillMode         = SOLID;
        ZEnable          = true; ZFunc = 4; ZWriteEnable = true; CullMode = 2;
        AlphaTestEnable  = false; AlphaBlendEnable = false; ColorWriteEnable = 15; ColorWriteEnable1 = 15;
        // StencilEnable intentionally omitted: C++ renderUnits/renderStructures writes bits 0..1, 3..6, 7 and resets StencilEnable=0
    }
}

#if defined(FROZEN_DISABLE_POINTLIGHT_LOOP)
technique LightPass
{
}
#else
technique LightPass
{
    pass P0
    {
        VertexShader     = VS_FrozenLight_Arr[ Frozen_VSchooserExpr() ];
        PixelShader      = compile ps_3_0 PS_FrozenLightPass();
        ZEnable          = true; ZFunc = 3; ZWriteEnable = false; CullMode = 2;
        AlphaTestEnable  = false; AlphaBlendEnable = true; SrcBlend = 2; DestBlend = 2; ColorWriteEnable = 15;
        StencilEnable    = true; StencilFunc = Always; StencilPass = Replace; StencilFail = Keep; StencilZFail = Keep;
        StencilRef       = 4; StencilMask = 4; StencilWriteMask = 4;
    }
}
#endif

technique PropEmissive
{
}

technique Skip
{
}

technique _CreateShadowMap
{
    pass P0
    {
        VertexShader     = VS_FrozenShadow_Arr[ Frozen_VSchooserExpr() ];
        PixelShader      = compile ps_2_0 PS_FrozenShadow();
        ZEnable          = true; ZFunc = 4; ZWriteEnable = true; CullMode = 2;
        AlphaTestEnable  = false; AlphaBlendEnable = false; ColorWriteEnable = 15;
        StencilEnable    = false;
    }
}

#endif // DEFERRED_FROZEN_FXH
