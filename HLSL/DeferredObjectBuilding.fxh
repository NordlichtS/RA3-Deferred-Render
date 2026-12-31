/* ============================================================================
DeferredObjectBuilding.fxh — Multi-Texture Tangent-Frame Objects & Buildings Family
[ALLOW_INCLUDE: YES] (Include ONLY from Objects* / Buildings* / NormalMapped.FX)

- Purpose:
  Deferred multi-texture PBR G-Buffer + hardware-stencil LightPass library for
  0/1-bone objects and buildings with full N/T/B tangent frames, optional
  Damage/Buildup/Macro/Custom hooks, and compile-time PointLight[8] loop toggle.
- Completed:
  * Stripped all single-texture, Tree/TreeSway, Frozen, 2-bone, and Shroud code.
  * Added #ifdef OBJ_DISABLE_POINTLIGHT_LOOP (e.g. ObjectsAlliedTread.FX).
  * Converted style macros to static const and extracted MapObjSpecMapToGBuffer
    helper next to the top-of-file style constants (PS per-texel mapping).
- Planned:
  * Evaluate optional AlphaTestEnable preshader specialization for Early-Z optimization.
- Caveats:
  * Any .FX using #define OBJ_CUSTOM_VS (ObjectsAlliedTread.FX) must set Out.TintSrgb.
  * Never declare ShroudTexture; never add Anisotropic samplers or _M/_L techniques.
============================================================================ */

#ifndef DEFERRED_OBJECT_BUILDING_FXH
#define DEFERRED_OBJECT_BUILDING_FXH

#define SPECIAL_SAS_HEADER
#include "COMMON.FXH"

#if !defined(OBJ_DISABLE_POINTLIGHT_LOOP)
    #define OBJ_ENABLE_POINTLIGHT_LOOP
    #define DEFERRED_NEED_GBUFFER_READ
#elif defined(OBJ_ENABLE_SPECMAP_EMISSIVE) && !defined(OBJ_NO_SPECMAP)
    #define DEFERRED_NEED_GBUFFER_READ
#endif

#include "DeferredUtil.fxh"

// ============================================================================
// Family Feature Defaults & Centralized Constants
// ============================================================================

#ifndef OBJ_MAX_BONES
#define OBJ_MAX_BONES 1
#endif

#ifndef OBJ_MAT_ID
    #if defined(FORBID_FACTION_COLOR)
        #define OBJ_MAT_ID COMMON_MATID_OBJECT_NEUTRAL
    #else
        #define OBJ_MAT_ID COMMON_MATID_OBJECT_FACTION
    #endif
#endif

static const float OBJ_DEFAULT_K_SPECULAR        = 1.0;         // Default SpecMap specular scale
static const float OBJ_DEFAULT_MIN_ROUGHNESS     = 1.0 / 16.0;  // Default linear roughness floor (0.25^2)
static const float OBJ_DEFAULT_MAX_ROUGHNESS     = 1.0;         // Default linear roughness ceiling at spm.r == 0
static const float OBJ_FALLBACK_SPECULARITY      = 0.125;       // Fallback RT1.r when OBJ_NO_SPECMAP is defined (matches p=0.5 under 0.25x scale)
static const float OBJ_FALLBACK_LINEAR_ROUGHNESS = 0.25;        // Fallback linear roughness when OBJ_NO_SPECMAP is defined
static const float OBJ_SPECMAP_EMISSIVE_GAIN     = 4.0;         // Linear HDR emissive gain for inverted SpecMap.a ((1.0 - spm.a) * gain)

// Maps Objects/Buildings SpecMap (R=smoothness/roughness, G*EnvMult=metalness) to G-Buffer RT1 channels
void MapObjSpecMapToGBuffer(
    float3    baseSrgb,
    float4    spm,
    float     envMult,
    float     kSpecular,
    float     minRoughness,
    float     maxRoughness,
    out float outSpecularity,
    out float outPseudoMetalness,
    out float outLinearRoughness
)
{
    float perceptualRoughness = BackDerivePerceptualRoughness(spm.r);
    outPseudoMetalness        = saturate(spm.g * envMult);
    outLinearRoughness        = clamp(perceptualRoughness * perceptualRoughness, minRoughness, maxRoughness);
    outSpecularity            = ComputeGBufferSpecularity(baseSrgb, outPseudoMetalness, perceptualRoughness, kSpecular);
}   // Roughness derived strictly from spm.r (ignores spm.g); EnvMult scales spm.g metalness only

#if defined(OBJ_ENABLE_POINTLIGHT_LOOP) || defined(OBJ_CUSTOM_EMISSIVE_HOOK) || defined(OBJ_CUSTOM_EMISSIVE_GBUF_HOOK) || (defined(SUPPORT_DAMAGE_TEXTURE) && !defined(SUPPORT_DAMAGE_FILL)) || (defined(OBJ_ENABLE_SPECMAP_EMISSIVE) && !defined(OBJ_NO_SPECMAP))
    #define OBJ_HAS_LIGHTPASS
#endif

// ============================================================================
// Global SAS Header
// ============================================================================

int _SasGlobal : SasGlobal
<
    string UIWidget = "None";
    int3   SasVersion = int3(1, 0, 0);
    int    MaxSupportedInstancingMode = 1;
#if defined(OBJ_ENABLE_POINTLIGHT_LOOP)
    int    MaxLocalLights = 8;
#else
    int    MaxLocalLights = 0;
#endif
#ifdef OBJ_RENDER_BIN
    string RenderBin = OBJ_RENDER_BIN;
#endif
> = 0;

// ============================================================================
// Multi-Texture Material Samplers (Zero Anisotropy, MipMapLodBias = -1.0)
// ============================================================================

texture DiffuseTexture < string UIName = "(BASE)DiffuseTexture"; string ResourceMapType = "Normal"; string TextureColorSpace = "Linear"; >;
sampler2D DiffuseTextureSampler < string Texture = "DiffuseTexture"; > = sampler_state
{
    Texture = <DiffuseTexture>; MinFilter = 2; MagFilter = 2; MipFilter = 2; MipMapLodBias = -1.0; AddressU = 1; AddressV = 1;
};

#if !defined(OBJ_NO_SPECMAP)
float EnvMult < string UIName = "EnvMult(Reflection)"; string UIWidget = "Slider"; float UIMin = 0.0; float UIMax = 1.0; float UIStep = 0.01; > = 1.0;

texture SpecMap < string UIName = "(SPM)SpecMap"; string ResourceMapType = "Normal"; string TextureColorSpace = "Linear"; >;
sampler2D SpecMapSampler < string Texture = "SpecMap"; > = sampler_state
{
    Texture = <SpecMap>; MinFilter = 2; MagFilter = 2; MipFilter = 2; MipMapLodBias = -1.0; AddressU = 1; AddressV = 1;
};
#endif

texture NormalMap < string UIName = "(NRM)NormalMap"; string ResourceMapType = "Normal"; >;
sampler2D NormalMapSampler < string Texture = "NormalMap"; > = sampler_state
{
    Texture = <NormalMap>; MinFilter = 2; MagFilter = 2; MipFilter = 2; MipMapLodBias = -1.0; AddressU = 1; AddressV = 1;
};

#if defined(SUPPORT_DAMAGE_TEXTURE)
texture DamagedTexture < string UIName = "(DMG)DamagedTexture"; string ResourceMapType = "Normal"; string TextureColorSpace = "Linear"; >;
sampler2D DamagedTextureSampler < string Texture = "DamagedTexture"; > = sampler_state
{
    Texture = <DamagedTexture>; MinFilter = 2; MagFilter = 2; MipFilter = 2; MipMapLodBias = -1.0; AddressU = 1; AddressV = 1;
};
#endif

#if defined(SUPPORT_TERRAIN_MACRO)
float2 MapCellSize
<   string UIWidget = "None";
    string SasBindAddress = "Terrain.Map.CellSize"; > = float2(10.0, 10.0);

texture MacroSampler < string UIWidget = "None"; string SasBindAddress = "Terrain.MacroTexture"; >;
sampler2D MacroSamplerSampler
<   string Texture = "MacroSampler";
    string UIWidget = "None";
    string SasBindAddress = "Terrain.MacroTexture"; > = sampler_state
{
    Texture = <MacroSampler>; MinFilter = 2; MagFilter = 2; MipFilter = 2; AddressU = 1; AddressV = 1;
};
#endif

// ============================================================================
// Vertex Structures & 0/1-Bone Tangent-Frame Skinning
// ============================================================================

struct VSInputObj
{
    float4 position0    : POSITION0;
    float4 normal0      : NORMAL0;
    float4 tangent0     : TANGENT0;
    float4 binormal0    : BINORMAL0;
    int4   blendindices : BLENDINDICES;
    float4 texcoord0    : TEXCOORD0;
    float4 texcoord1    : TEXCOORD1;
    float4 color0       : COLOR0;
};

struct VSOutputObjGBuffer
{
    float4 Position    : POSITION;
    float4 MainTexUV   : TEXCOORD0;
    float3 WorldPE     : TEXCOORD1;
    float3 WorldN      : TEXCOORD2;
    float3 WorldT      : TEXCOORD3;
    float3 WorldB      : TEXCOORD4;
    float2 ClipZW      : TEXCOORD5;
    float  VertexAlpha : COLOR0;
    float3 TintSrgb    : COLOR1;
};

struct VSOutputObjLightPass
{
    float4 Position    : POSITION;
    float4 MainTexUV   : TEXCOORD0;
    float3 WorldPE     : TEXCOORD1;
#if defined(OBJ_USE_VERTEX_COLOR_RGB)
    float4 VertexColor : COLOR0;
#else
    float  VertexAlpha : COLOR0;
#endif
};

struct VSOutputObjForward
{
    float4 Position    : POSITION;
    float4 MainTexUV   : TEXCOORD0;
    float3 WorldPE     : TEXCOORD1;
    float  VertexAlpha : COLOR0;
};

struct VSOutputObjShadow
{
    float4 Position    : POSITION;
    float2 ClipZW      : TEXCOORD0;
    float4 MainTexUV   : TEXCOORD1;
    float  VertexAlpha : COLOR0;
};

// Transforms 0/1-bone vertex position, optional N/T/B tangent frame, and bone opacity
void TransformObjVertex(
    VSInputObj   i,
    uniform int  BonePerVertex,
    uniform bool computeTangentFrame,
    out float3   outWorldPos,
    out float3   outWorldN,
    out float3   outWorldT,
    out float3   outWorldB,
    out float    outAlpha
)
{
    outWorldN = float3(0.0, 0.0, 1.0);
    outWorldT = float3(0, 0, 0);
    outWorldB = float3(0, 0, 0);
    outAlpha  = i.color0.w;

    if (BonePerVertex == 0)
    {
        outWorldPos = mul(float4(i.position0.xyz, 1.0), World).xyz; // Rigid transform via fixed World c124..c126
        if (computeTangentFrame)
        {
            outWorldN = mul(i.normal0.xyz,    (float3x3)World);
            outWorldT = -mul(i.tangent0.xyz,  (float3x3)World);      // Negated tangent matching vanilla Objects.fxh TBN sign
            outWorldB = -mul(i.binormal0.xyz, (float3x3)World);      // Negated binormal matching vanilla Objects.fxh TBN sign
        }
    }
    else
    {
        int    boneIdx  = i.blendindices.x * 2;          // Safe even index into WorldBones
        float4 boneQuat = WorldBones[boneIdx];
        float4 boneOff  = WorldBones[boneIdx + 1];
        outWorldPos     = QuaternionRotateVector(boneQuat, i.position0.xyz) + boneOff.xyz;
        outAlpha       *= boneOff.w;
        if (computeTangentFrame)
        {
            outWorldN = QuaternionRotateVector(boneQuat, i.normal0.xyz);
            outWorldT = -QuaternionRotateVector(boneQuat, i.tangent0.xyz);
            outWorldB = -QuaternionRotateVector(boneQuat, i.binormal0.xyz);
        }
    }
}

// Standard G-Buffer Vertex Shader
VSOutputObjGBuffer VS_ObjGBuffer(VSInputObj i, uniform int BonePerVertex)
{
    VSOutputObjGBuffer Out;
    float3 worldPos;
    float  vAlpha;
    TransformObjVertex(i, BonePerVertex, true, worldPos, Out.WorldN, Out.WorldT, Out.WorldB, vAlpha);

    float4 clipPos  = mul(float4(worldPos, 1.0), ViewProjection);  // Bit-exact clip depth matching LightPass
    Out.Position    = clipPos;
    Out.ClipZW      = clipPos.zw;
    Out.MainTexUV   = float4(i.texcoord0.xy, i.texcoord1.xy);
    Out.WorldPE     = worldPos - EyePosition;
    Out.VertexAlpha = vAlpha;
#if defined(OBJ_USE_VERTEX_COLOR_RGB)
    Out.TintSrgb    = sqrt(max(TintColor * i.color0.rgb, 0.0)) * 0.5; // Fold vertex color RGB & 0.5 * sqrt(TintColor)
#else
    Out.TintSrgb    = sqrt(max(TintColor, 0.0)) * 0.5;               // Precompute UNORM-aligned 0.5 * sqrt(TintColor)
#endif
    return Out;
}

// Standard LightPass Vertex Shader (position-only)
VSOutputObjLightPass VS_ObjLightPass(VSInputObj i, uniform int BonePerVertex)
{
    VSOutputObjLightPass Out;
    float3 worldPos;
    float3 dummyN, dummyT, dummyB;
    float  vAlpha;
    TransformObjVertex(i, BonePerVertex, false, worldPos, dummyN, dummyT, dummyB, vAlpha);

    Out.Position    = mul(float4(worldPos, 1.0), ViewProjection);    // Bit-exact clip depth matching GBuffer
    Out.MainTexUV   = float4(i.texcoord0.xy, i.texcoord1.xy);
    Out.WorldPE     = worldPos - EyePosition;
#if defined(OBJ_USE_VERTEX_COLOR_RGB)
    Out.VertexColor = float4(i.color0.rgb, vAlpha);
#else
    Out.VertexAlpha = vAlpha;
#endif
    return Out;
}

// Standard Minimal Forward Vertex Shader (WaterReflection fallback, position-only, zero Shroud)
VSOutputObjForward VS_ObjForwardMinimal(VSInputObj i, uniform int BonePerVertex)
{
    VSOutputObjForward Out;
    float3 worldPos;
    float3 dummyN, dummyT, dummyB;
    float  vAlpha;
    TransformObjVertex(i, BonePerVertex, false, worldPos, dummyN, dummyT, dummyB, vAlpha);

    Out.Position    = mul(float4(worldPos, 1.0), ViewProjection);
    Out.MainTexUV   = float4(i.texcoord0.xy, i.texcoord1.xy);
    Out.WorldPE     = worldPos - EyePosition;
    Out.VertexAlpha = vAlpha;
    return Out;
}

// Standard ShadowMap Vertex Shader (vs_2_0, position-only)
VSOutputObjShadow VS_ObjShadow(VSInputObj i, uniform int BonePerVertex)
{
    VSOutputObjShadow Out;
    float3 worldPos;
    float3 dummyN, dummyT, dummyB;
    float  vAlpha;
    TransformObjVertex(i, BonePerVertex, false, worldPos, dummyN, dummyT, dummyB, vAlpha);

    Out.Position    = mul(float4(worldPos, 1.0), ViewProjection);
    Out.ClipZW      = Out.Position.zw;
    Out.MainTexUV   = float4(i.texcoord0.xy, i.texcoord1.xy);
    Out.VertexAlpha = vAlpha;
    return Out;
}

// ============================================================================
// Pixel Shaders (Default, GBuffer, LightPass, ShadowMap)
// ============================================================================

// Evaluates Multi-Texture minimal forward pass (zero clip/texkill, zero Shroud)
float4 PS_ObjDefault(VSOutputObjForward i) : COLOR
{
    float4 dif            = tex2D(DiffuseTextureSampler, i.MainTexUV.xy);
    float3 outColor       = dif.rgb;
    float3 emissiveLinear = float3(0, 0, 0);
#if !defined(OBJ_NO_SPECMAP) && (!defined(FORBID_FACTION_COLOR) || defined(OBJ_ENABLE_SPECMAP_EMISSIVE))
    float4 spm      = tex2D(SpecMapSampler, i.MainTexUV.xy);
    #if !defined(FORBID_FACTION_COLOR)
    outColor       *= lerp(1, GetFactionColorSafe() * OBJ_FACTION_COLOR_BOOST, spm.b);
    #endif
#endif
#if defined(SUPPORT_DAMAGE_FILL)
    float4 dmg      = tex2D(DamagedTextureSampler, i.MainTexUV.zw);
    float  alpha    = dif.a * OpacityOverride * dmg.a * (1.0 - i.VertexAlpha);
    clip(alpha - COMMON_ALPHA_CUTOUT_REF);
    outColor       *= dmg.rgb;
#elif defined(SUPPORT_DAMAGE_TEXTURE)
    float4 dmg      = tex2D(DamagedTextureSampler, i.MainTexUV.zw);
    dmg             = lerp(dmg, float4(1, 1, 1, 1), i.VertexAlpha);
    float  alpha    = dif.a * OpacityOverride * dmg.a;
    clip(alpha - COMMON_ALPHA_CUTOUT_REF);
    outColor       *= dmg.rgb;
    // Burnt damage edge emissive temporarily disabled
    // float  burnEdge = (dmg.a < COMMON_ALPHA_CUTOUT_REF) ? (0.0) : (saturate(0.8 - dmg.a));
    // emissiveLinear += float3(burnEdge * 2.0, 0.0, 0.0);
#elif defined(SUPPORT_JAPAN_BUILDUP)
    float buildMask = (i.MainTexUV.y > (1.0 - i.VertexAlpha)) ? (1.0) : (0.0);
    clip(dif.a * OpacityOverride * buildMask - COMMON_ALPHA_CUTOUT_REF);
#endif
#if defined(SUPPORT_TERRAIN_MACRO)
    float3 worldP   = i.WorldPE + EyePosition;
    outColor       *= tex2D(MacroSamplerSampler, worldP.xy / (MapCellSize * 64.0)).rgb;
#endif
#if defined(OBJ_ENABLE_SPECMAP_EMISSIVE) && !defined(OBJ_NO_SPECMAP)
    emissiveLinear += (outColor * outColor) * ((1.0 - spm.a) * OBJ_SPECMAP_EMISSIVE_GAIN);
#endif
#ifdef OBJ_CUSTOM_DEFAULT_HOOK
    float facetFresnel = GetFacetFresnelCheap(i.WorldPE);
    ModifyObjDefaultForward(i.MainTexUV, i.VertexAlpha, i.WorldPE, facetFresnel, GetFactionColorSafe(), Time, outColor, emissiveLinear);
#endif
#if defined(OBJ_IGNORE_OPACITY_OVERRIDE_ALPHA)
    float defaultAlpha = 1.0;
#else
    float defaultAlpha = OpacityOverride;
#endif
    return EvaluateDeferredForwardMinimalPS(outColor, i.WorldPE, defaultAlpha, emissiveLinear);
}

// Evaluates Multi-Texture 4-MRT G-Buffer output with optional style and material hooks
GBufferMRTOut PS_ObjGBuffer(
    VSOutputObjGBuffer i
#if defined(OBJ_SUPPORT_XRAY)
    , float2 vpos : VPOS
#endif
)
{
    float ndcDepth        = i.ClipZW.x / i.ClipZW.y;
    float specularity     = OBJ_FALLBACK_SPECULARITY;
    float pseudoMetalness = 0.0;
    float roughness       = OBJ_FALLBACK_LINEAR_ROUGHNESS;

    float kSpecular    = OBJ_DEFAULT_K_SPECULAR;
    float minRoughness = OBJ_DEFAULT_MIN_ROUGHNESS;
    float maxRoughness = OBJ_DEFAULT_MAX_ROUGHNESS;
#ifdef OBJ_CUSTOM_STYLE_HOOK
    ModifyObjStyleConst(kSpecular, minRoughness, maxRoughness);
#endif

    float4 dif = tex2D(DiffuseTextureSampler, i.MainTexUV.xy);
#if !defined(OBJ_NO_SPECMAP)
    float4 spm = tex2D(SpecMapSampler, i.MainTexUV.xy);
#elif defined(OBJ_CUSTOM_GBUFFER_HOOK)
    float4 spm = float4(0, 0, 0, 0);
#endif

#if defined(OBJ_IGNORE_OPACITY_OVERRIDE_ALPHA)
    float alpha = dif.a;
#else
    float alpha = dif.a * OpacityOverride;
#endif
#if defined(SUPPORT_DAMAGE_FILL)
    float4 dmg = tex2D(DamagedTextureSampler, i.MainTexUV.zw);
    alpha     *= dmg.a * (1.0 - i.VertexAlpha);
#elif defined(SUPPORT_DAMAGE_TEXTURE)
    float4 dmg = tex2D(DamagedTextureSampler, i.MainTexUV.zw);
    dmg        = lerp(dmg, float4(1, 1, 1, 1), i.VertexAlpha);
    alpha     *= dmg.a;
#elif defined(SUPPORT_JAPAN_BUILDUP)
    float buildMask = (i.MainTexUV.y > (1.0 - i.VertexAlpha)) ? (1.0) : (0.0);
    alpha          *= buildMask;
#else
    alpha          *= i.VertexAlpha;
#endif

    clip(alpha - COMMON_ALPHA_CUTOUT_REF);

#if defined(OBJ_SUPPORT_XRAY)
    // Screen-space NDC circle X-Ray mask (pure transparent r <= 0.25, pure opaque r >= 0.5, no distance protection)
    float2 xrayNdc     = ((vpos + 0.5) / FrameBufferSize) * 2.0 - 1.0;
    float  xrayOpacity = saturate(length(xrayNdc) * 4.0 - 1.0);
    clip(xrayOpacity - ComputeBayer2x2(vpos));
#endif

    float3 baseSrgb = dif.rgb;
#if !defined(OBJ_NO_SPECMAP) && !defined(FORBID_FACTION_COLOR)
    baseSrgb        = ComputeBaseColorSrgbSmoothMask(dif.rgb, GetFactionColorSafe() * OBJ_FACTION_COLOR_BOOST, spm.b, OBJ_FACTION_MASK_THRESHOLD);
#endif

#if defined(SUPPORT_TERRAIN_MACRO)
    float3 worldP = i.WorldPE + EyePosition;
    baseSrgb     *= tex2D(MacroSamplerSampler, worldP.xy / (MapCellSize * 64.0)).rgb;
#endif

#if defined(SUPPORT_DAMAGE_TEXTURE)
    baseSrgb *= dmg.rgb;
#endif

#if !defined(OBJ_NO_SPECMAP)
    MapObjSpecMapToGBuffer(baseSrgb, spm, EnvMult, kSpecular, minRoughness, maxRoughness, specularity, pseudoMetalness, roughness);
    #if defined(SUPPORT_DAMAGE_TEXTURE)
    specularity    *= (dmg.r * dmg.g * dmg.b);
    #endif
#endif

#ifdef OBJ_CUSTOM_GBUFFER_HOOK
    ModifyObjGBufferMaterial(dif.rgb, spm, GetFactionColorSafe() * OBJ_FACTION_COLOR_BOOST, baseSrgb, specularity, pseudoMetalness, roughness);
#endif

    // Write linear roughness directly to G-Buffer RT1.b
    float4 nrm         = tex2D(NormalMapSampler, i.MainTexUV.xy);
    float3 worldNormal = ComputeObjWorldNormal(nrm, i.WorldN, i.WorldT, i.WorldB);
    return EncodeGBufferStandard(
        baseSrgb, i.TintSrgb, worldNormal, specularity, pseudoMetalness, roughness, EncodeGBufferMatID(OBJ_MAT_ID), ndcDepth
    );
}

#if !defined(OBJ_NO_CAST_SHADOWS)
    #if defined(SUPPORT_DAMAGE_TEXTURE) || defined(SUPPORT_JAPAN_BUILDUP)
float4 PS_ObjShadowCutout(VSOutputObjShadow i) : COLOR
{
#if defined(OBJ_IGNORE_OPACITY_OVERRIDE_ALPHA)
    float alpha = tex2D(DiffuseTextureSampler, i.MainTexUV.xy).a;
#else
    float alpha = tex2D(DiffuseTextureSampler, i.MainTexUV.xy).a * OpacityOverride;
#endif
        #if defined(SUPPORT_DAMAGE_FILL)
    float4 dmg = tex2D(DamagedTextureSampler, i.MainTexUV.zw);
    alpha     *= dmg.a * (1.0 - i.VertexAlpha);
        #elif defined(SUPPORT_DAMAGE_TEXTURE)
    float4 dmg = tex2D(DamagedTextureSampler, i.MainTexUV.zw);
    dmg        = lerp(dmg, float4(1, 1, 1, 1), i.VertexAlpha);
    alpha     *= dmg.a;
        #elif defined(SUPPORT_JAPAN_BUILDUP)
    float buildMask = (i.MainTexUV.y > (1.0 - i.VertexAlpha)) ? (1.0) : (0.0);
    alpha          *= buildMask;
        #endif
    clip(alpha - COMMON_ALPHA_CUTOUT_REF);
    return (i.ClipZW.x / i.ClipZW.y);
}
    #else
float4 PS_ObjShadowOpaque(VSOutputObjShadow i) : COLOR
{
    return (i.ClipZW.x / i.ClipZW.y);
}
    #endif
#endif

#if defined(OBJ_HAS_LIGHTPASS)
// Evaluates hardware-stencil LightPass (optional emissive + conditional PointLight[8], zero clip())
float4 PS_ObjLightPass(VSOutputObjLightPass i, float2 vpos : VPOS) : COLOR
{
    #if defined(OBJ_ENABLE_POINTLIGHT_LOOP) || (defined(OBJ_ENABLE_SPECMAP_EMISSIVE) && !defined(OBJ_NO_SPECMAP))
    float2 uv = (vpos + 0.5) / FrameBufferSize;
    #endif

    #if defined(OBJ_CUSTOM_EMISSIVE_GBUF_HOOK) && defined(OBJ_ENABLE_POINTLIGHT_LOOP)
    float4 rt0             = tex2Dlod(GBuffer0Sampler, float4(uv, 0.0, 0.0));
    float4 rt1             = tex2Dlod(GBuffer1Sampler, float4(uv, 0.0, 0.0));
    float4 rt2             = tex2Dlod(GBuffer2Sampler, float4(uv, 0.0, 0.0));
    float3 worldNormal     = DecodeOctahedronNormal(rt2.rg * 2.0 - 1.0);
    float3 viewDir         = normalize(-i.WorldPE);
    float3 worldPos        = i.WorldPE + EyePosition;
    float3 baseColorLinear = DecodeGBufferAlbedoLinear(rt0);
        #if defined(OBJ_USE_VERTEX_COLOR_RGB)
    float4 vtxColor        = i.VertexColor;
        #else
    float4 vtxColor        = float4(1.0, 1.0, 1.0, i.VertexAlpha);
        #endif
    float3 emissive        = ComputeObjCustomEmissiveGBuf(i.MainTexUV, vtxColor, worldPos, worldNormal, viewDir, baseColorLinear, rt1, GetFactionColorSafe(), Time);
    float3 ptLight         = EvaluateDeferredPointLightsFromGBuffer(rt0, rt1, worldNormal, i.WorldPE, viewDir);
    return float4(clamp(emissive + ptLight, 0.0, OBJ_PLIGHT_HDR_MAX), 1.0);
    #elif defined(OBJ_CUSTOM_EMISSIVE_HOOK) && defined(OBJ_ENABLE_POINTLIGHT_LOOP)
    float4 rt0             = tex2Dlod(GBuffer0Sampler, float4(uv, 0.0, 0.0));
    float4 rt1             = tex2Dlod(GBuffer1Sampler, float4(uv, 0.0, 0.0));
    float4 rt2             = tex2Dlod(GBuffer2Sampler, float4(uv, 0.0, 0.0));
    float3 worldNormal     = DecodeOctahedronNormal(rt2.rg * 2.0 - 1.0);
    float3 viewDir         = normalize(-i.WorldPE);
    float3 worldPos        = i.WorldPE + EyePosition;
    float3 baseColorLinear = DecodeGBufferAlbedoLinear(rt0);
    float3 emissive        = ComputeObjCustomEmissive(i.MainTexUV, i.VertexAlpha, worldPos, worldNormal, viewDir, baseColorLinear, GetFactionColorSafe(), Time);
    float3 ptLight         = EvaluateDeferredPointLightsFromGBuffer(rt0, rt1, worldNormal, i.WorldPE, viewDir);
    return float4(clamp(emissive + ptLight, 0.0, OBJ_PLIGHT_HDR_MAX), 1.0);
    #elif defined(OBJ_CUSTOM_EMISSIVE_HOOK)
    float3 viewDir  = normalize(-i.WorldPE);
    float3 worldPos = i.WorldPE + EyePosition;
    float3 emissive = ComputeObjCustomEmissive(i.MainTexUV, i.VertexAlpha, worldPos, float3(0.0, 0.0, 1.0), viewDir, float3(1, 1, 1), GetFactionColorSafe(), Time);
    return float4(clamp(emissive, 0.0, OBJ_PLIGHT_HDR_MAX), 1.0);
    // Burnt damage edge emissive temporarily disabled; fall through to standard PointLight / Stencil bit 2 path
    /*
    #elif defined(SUPPORT_DAMAGE_TEXTURE) && !defined(SUPPORT_DAMAGE_FILL)
    float4 dmg      = (i.VertexAlpha < COMMON_ALPHA_CUTOUT_REF) ? (tex2D(DamagedTextureSampler, i.MainTexUV.zw)) : (float4(1, 1, 1, 1));
    float  burnEdge = (dmg.a < COMMON_ALPHA_CUTOUT_REF) ? (0.0) : (saturate(0.8 - dmg.a));
    float3 emissive = float3(burnEdge * 2.0, 0.0, 0.0);
        #if defined(OBJ_ENABLE_POINTLIGHT_LOOP)
    float3 ptLight  = EvaluateDeferredPointLights(uv, i.WorldPE);
    return float4(clamp(emissive + ptLight, 0.0, OBJ_PLIGHT_HDR_MAX), 1.0);
        #else
    return float4(clamp(emissive, 0.0, OBJ_PLIGHT_HDR_MAX), 1.0);
        #endif
    */
    #elif defined(OBJ_ENABLE_SPECMAP_EMISSIVE) && !defined(OBJ_NO_SPECMAP)
    float4 rt0             = tex2Dlod(GBuffer0Sampler, float4(uv, 0.0, 0.0));
    float3 baseColorLinear = DecodeGBufferAlbedoLinear(rt0);
    float  emissiveMask    = 1.0 - tex2D(SpecMapSampler, i.MainTexUV.xy).a;
    float3 outLight        = baseColorLinear * (emissiveMask * OBJ_SPECMAP_EMISSIVE_GAIN);
        #if defined(OBJ_ENABLE_POINTLIGHT_LOOP)
    if (NumPointLights > 0)
    {
        float4 rt1         = tex2Dlod(GBuffer1Sampler, float4(uv, 0.0, 0.0));
        float4 rt2         = tex2Dlod(GBuffer2Sampler, float4(uv, 0.0, 0.0));
        float3 worldNormal = DecodeOctahedronNormal(rt2.rg * 2.0 - 1.0);
        float3 viewDir     = normalize(-i.WorldPE);
        outLight          += EvaluateDeferredPointLightsFromGBuffer(rt0, rt1, worldNormal, i.WorldPE, viewDir);
    }
        #endif
    return float4(clamp(outLight, 0.0, OBJ_PLIGHT_HDR_MAX), 1.0);
    #else
    if (NumPointLights <= 0)
    {
        return float4(0, 0, 0, 0);                           // Zero clip() so Hardware Stencil bit 2 is ALWAYS written
    }
    float3 ptLight = EvaluateDeferredPointLights(uv, i.WorldPE);
    return float4(clamp(ptLight, 0.0, OBJ_PLIGHT_HDR_MAX), 1.0);
    #endif
}
#endif

// ============================================================================
// Standard Shader Arrays & Techniques (skipped when OBJ_CUSTOM_VS is defined)
// ============================================================================

#if !defined(OBJ_CUSTOM_VS)

int VSchooserExpr()
{
    return clamp(NumJointsPerVertex, 0, OBJ_MAX_BONES);
}

#if (OBJ_MAX_BONES == 0)
VertexShader VS_GBuffer_Arr[1] = { compile vs_3_0 VS_ObjGBuffer(0) };
VertexShader VS_Fwd_Arr[1]     = { compile vs_3_0 VS_ObjForwardMinimal(0) };
    #if !defined(OBJ_NO_CAST_SHADOWS)
VertexShader VS_Shadow_Arr[1]  = { compile vs_2_0 VS_ObjShadow(0) };
    #endif
    #if defined(OBJ_HAS_LIGHTPASS)
VertexShader VS_Light_Arr[1]   = { compile vs_3_0 VS_ObjLightPass(0) };
    #endif
#else
VertexShader VS_GBuffer_Arr[2] = { compile vs_3_0 VS_ObjGBuffer(0), compile vs_3_0 VS_ObjGBuffer(1) };
VertexShader VS_Fwd_Arr[2]     = { compile vs_3_0 VS_ObjForwardMinimal(0), compile vs_3_0 VS_ObjForwardMinimal(1) };
    #if !defined(OBJ_NO_CAST_SHADOWS)
VertexShader VS_Shadow_Arr[2]  = { compile vs_2_0 VS_ObjShadow(0), compile vs_2_0 VS_ObjShadow(1) };
    #endif
    #if defined(OBJ_HAS_LIGHTPASS)
VertexShader VS_Light_Arr[2]   = { compile vs_3_0 VS_ObjLightPass(0), compile vs_3_0 VS_ObjLightPass(1) };
    #endif
#endif

technique Default
{
    pass p0
    {
        VertexShader     = VS_Fwd_Arr[ VSchooserExpr() ];
        PixelShader      = compile ps_3_0 PS_ObjDefault();
        FillMode         = SOLID;
        ZEnable          = true; ZFunc = 4; ZWriteEnable = true; CullMode = 2;
        AlphaTestEnable  = false; AlphaBlendEnable = true; SrcBlend = 5; DestBlend = 6; ColorWriteEnable = 15;
        StencilEnable    = false;
    }
}

technique GBuffer
{
    pass p0
    {
        VertexShader     = VS_GBuffer_Arr[ VSchooserExpr() ];
        PixelShader      = compile ps_3_0 PS_ObjGBuffer();
        FillMode         = SOLID;
        ZEnable          = true; ZFunc = 4; ZWriteEnable = true; CullMode = 2;
        AlphaTestEnable  = false; AlphaBlendEnable = false; ColorWriteEnable = 15; ColorWriteEnable1 = 15;
        // StencilEnable intentionally omitted: C++ renderUnits/renderStructures writes bits 0..1, 3..6, 7 and resets StencilEnable=0
    }
}

#if !defined(OBJ_HAS_LIGHTPASS)
// Empty 0-pass LightPass: skipped cleanly; receives local PointLights via TerrainPointLightMRT (Stencil bit 2 == 0)
technique LightPass
{
}
#else
technique LightPass
{
    pass p0
    {
        VertexShader     = VS_Light_Arr[ VSchooserExpr() ];
        PixelShader      = compile ps_3_0 PS_ObjLightPass();
        ZEnable          = true; ZFunc = 3; ZWriteEnable = false; CullMode = 2;
        AlphaTestEnable  = false; AlphaBlendEnable = true; SrcBlend = 2; DestBlend = 2; ColorWriteEnable = 15;
    #if defined(OBJ_ENABLE_POINTLIGHT_LOOP)
        StencilEnable    = true; StencilFunc = Always; StencilPass = Replace; StencilFail = Keep; StencilZFail = Keep;
        StencilRef       = 4; StencilMask = 4; StencilWriteMask = 4;
    #else
        StencilEnable    = false;
    #endif
    }
}
#endif

#if defined(OBJ_ENABLE_PROP_EMISSIVE) && defined(OBJ_HAS_LIGHTPASS)
technique PropEmissive
{
    pass p0
    {
        VertexShader     = VS_Light_Arr[ VSchooserExpr() ];
        PixelShader      = compile ps_3_0 PS_ObjLightPass();
        ZEnable          = true; ZFunc = 3; ZWriteEnable = false; CullMode = 2;
        AlphaTestEnable  = false; AlphaBlendEnable = true; SrcBlend = 2; DestBlend = 2; ColorWriteEnable = 15;
    #if defined(OBJ_ENABLE_POINTLIGHT_LOOP)
        StencilEnable    = true; StencilFunc = Always; StencilPass = Replace; StencilFail = Keep; StencilZFail = Keep;
        StencilRef       = 4; StencilMask = 4; StencilWriteMask = 4;
    #else
        StencilEnable    = false;
    #endif
    }
}
#else
technique PropEmissive
{
}
#endif

technique Skip
{
}

#if defined(OBJ_NO_CAST_SHADOWS)
technique _CreateShadowMap
{
}
#else
technique _CreateShadowMap
{
    pass p0
    {
        VertexShader     = VS_Shadow_Arr[ VSchooserExpr() ];
    #if defined(SUPPORT_DAMAGE_TEXTURE) || defined(SUPPORT_JAPAN_BUILDUP)
        PixelShader      = compile ps_2_0 PS_ObjShadowCutout();
    #else
        PixelShader      = compile ps_2_0 PS_ObjShadowOpaque();
    #endif
        ZEnable          = true; ZFunc = 4; ZWriteEnable = true; CullMode = 2;
        AlphaTestEnable  = false; AlphaBlendEnable = false; ColorWriteEnable = 15;
        StencilEnable    = false;
    }
}
#endif

#endif // !OBJ_CUSTOM_VS

#endif // DEFERRED_OBJECT_BUILDING_FXH
