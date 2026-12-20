/* ============================================================================
DeferredBasicW3D.fxh — Single-Texture 0/1/2-Bone BasicW3D & Infantry Family
[ALLOW_INCLUDE: YES] (Include ONLY from BasicW3D.FX / BasicW3DSupportHDR.FX / Infantry.FX)

- Purpose:
  Unified BasicW3D deferred shader (single Texture_0, no tangent frame, 0/1/2-bone
  soft skinning, ColorSpecular/Shininess in G-Buffer, BlendMode/Emissive preshader
  routing, optional faction recoloring for Infantry, and 0 PointLight loops).
- Completed:
  * Restored full BasicW3D material params, BlendMode routing, and faction-tinted
    emissive/additive LightPass for Infantry.FX.
  * Removed all ShroudTexture sampling (Shroud applies solely in DeferredSunAmbient.FX).
  * Converted style macros to static const and hoisted MapBasicW3DMaterialToGBuffer
    (specularity + linearRoughness) into VS_BasicGBuffer via TEXCOORD3.
- Planned:
  * Calibrate BASICW3D_SPEC_SCALE & roughness range against in-game PBR scenes.
- Caveats:
  * Never declare SpecMap, NormalMap, ShroudTexture, or GBuffer0..2 samplers here.
  * LightPass keeps StencilEnable = false so opaque pixels receive TerrainPointLightMRT.
  * Skip-list constants (OpacityOverride etc.) must not be used in pass states/preshaders.
============================================================================ */

#ifndef DEFERRED_BASICW3D_FXH
#define DEFERRED_BASICW3D_FXH

#include "COMMON.FXH"
#include "DeferredUtil.fxh"

// ============================================================================
// Family Feature Defaults & Centralized Constants
// ============================================================================

#ifndef BASICW3D_MAT_ID
#define BASICW3D_MAT_ID COMMON_MATID_BASIC_NEUTRAL
#endif

static const float BASICW3D_SHININESS_MAX = 64;                  // Max vanilla BasicW3D shininess
static const float BASICW3D_ROUGHNESS_MAX = 1.0;                    // Perceptual roughness at Shininess = 0
static const float BASICW3D_ROUGHNESS_MIN = 0.25;                   // Perceptual roughness at Shininess = 100
static const float BASICW3D_SPEC_SCALE    = 0.8;                    // ColorSpecular luma -> RT1.r scale

// Maps global BasicW3D ColorSpecular & Shininess to G-Buffer RT1 (specularity, linearRoughness)
float2 MapBasicW3DMaterialToGBuffer(float3 colorSpecular, float shininess)
{
    float specularity         = saturate(dot(colorSpecular, COMMON_LUMA_WEIGHT) * BASICW3D_SPEC_SCALE);
    float perceptualRoughness = lerp(BASICW3D_ROUGHNESS_MAX, BASICW3D_ROUGHNESS_MIN, saturate(shininess / BASICW3D_SHININESS_MAX));
    float linearRoughness     = perceptualRoughness * perceptualRoughness;
    return float2(specularity, linearRoughness);
}

// ============================================================================
// Material Parameters & Single Base Sampler (Zero Anisotropy, MipMapLodBias = -1.0)
// ============================================================================

float3 ColorDiffuse
<   string UIName = "ColorDiffuse";
    string UIWidget = "Color"; > = float3(1.0, 1.0, 1.0);

float3 ColorSpecular
<   string UIName = "ColorSpecular";
    string UIWidget = "Color"; > = float3(0.0, 0.0, 0.0);

float3 ColorEmissive
<   string UIName = "ColorEmissive";
    string UIWidget = "Color"; > = float3(0.0, 0.0, 0.0);

float  Shininess
<   string UIName = "Shininess (exponent)";
    string UIWidget = "Slider";
    float  UIMax = 100.0; > = 1.0;

//#if defined(BASICW3D_SUPPORT_HDR)
float  HDRMultiplier
<   string UIName = "HDR Multiplier";
    string UIWidget = "Slider";
    float  UIMax = 100.0; > = 1.0;
//#endif

bool   DepthWriteEnable < string UIName = "Depth Write Enable"; > = true;
bool   AlphaTestEnable  < string UIName = "Alpha Test Enable"; >  = false;
bool   CullingEnable    < string UIName = "Culling Enable"; >     = true;
int    BlendMode        < string UIName = "Blend mode (0: opaque, 1: alpha, 2: additive)"; int UIMin = 0; int UIMax = 2; > = 0;

texture Texture_0 < string UIName = "Base Texture"; >;
sampler2D Texture_0Sampler < string Texture = "Texture_0"; > = sampler_state
{
    Texture       = <Texture_0>;
    MinFilter     = 2;
    MagFilter     = 2;
    MipFilter     = 2;
    MipMapLodBias = -1.0;
    AddressU      = 1;
    AddressV      = 1;
};

// ============================================================================
// Vertex Structures & 0/1/2-Bone Soft Skinning (No Tangent Frame)
// ============================================================================

struct VSInputBasic
{
    float4 position0    : POSITION0;
    float4 position1    : POSITION1;
    float4 normal0      : NORMAL0;
    float4 normal1      : NORMAL1;
    int4   blendindices : BLENDINDICES;
    float4 blendweight  : BLENDWEIGHT;
    float4 texcoord0    : TEXCOORD0;
    float4 color0       : COLOR0;
};

struct VSOutputBasicForward
{
    float4 Position    : POSITION;
    float2 TexCoord0   : TEXCOORD0;
    float3 WorldN      : TEXCOORD1;
    float4 VertexColor : TEXCOORD2;
};

struct VSOutputBasicGBuffer
{
    float4 Position  : POSITION;
    float2 TexCoord0 : TEXCOORD0;
    float3 WorldN    : TEXCOORD1;
    float2 ClipZW    : TEXCOORD2;
    float3 OpacitySpecR : TEXCOORD3; // x: opacity, y: specularity, z: linearRoughness
    float3 TintSrgb  : COLOR0;
};

struct VSOutputBasicLightPass
{
    float4 Position    : POSITION;
    float2 TexCoord0   : TEXCOORD0;
    float4 VertexColor : TEXCOORD1;
    float  Opacity     : TEXCOORD2;
};

struct VSOutputBasicShadow
{
    float4 Position  : POSITION;
    float2 TexCoord0 : TEXCOORD0;
    float2 ClipZW    : TEXCOORD1;
    float  Opacity   : TEXCOORD2;
};

// Transforms 0/1/2-bone BasicW3D vertex position, optional normal, and bone opacity
void TransformBasicVertex(
    VSInputBasic i,
    uniform int  BonePerVertex,
    uniform bool computeNormal,
    out float3   outWorldPos,
    out float3   outWorldN,
    out float    outBoneAlpha
)
{
    outWorldN    = float3(0.0, 0.0, 1.0);
    outBoneAlpha = 1.0;

    if (BonePerVertex == 0)
    {
        outWorldPos = mul(float4(i.position0.xyz, 1.0), World).xyz;
        if (computeNormal)
        {
            outWorldN = mul(i.normal0.xyz, (float3x3)World);
        }
    }
    else if (BonePerVertex == 1)
    {
        int    boneIdx  = i.blendindices.x * 2;          // Safe even index into WorldBones
        float4 boneQuat = WorldBones[boneIdx];
        float4 boneOff  = WorldBones[boneIdx + 1];
        outWorldPos     = QuaternionRotateVector(boneQuat, i.position0.xyz) + boneOff.xyz;
        outBoneAlpha    = boneOff.w;
        if (computeNormal)
        {
            outWorldN = QuaternionRotateVector(boneQuat, i.normal0.xyz);
        }
    }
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
        outBoneAlpha   = off0.w * i.blendweight.x + off1.w * i.blendweight.y;
        if (computeNormal)
        {
            float3 wn0 = QuaternionRotateVector(q0, i.normal0.xyz);
            float3 wn1 = QuaternionRotateVector(q1, i.normal1.xyz);
            outWorldN  = wn0 * i.blendweight.x + wn1 * i.blendweight.y;
        }
    }
}

// ============================================================================
// Vertex Shaders (Default, GBuffer, LightPass, Shadow/Depth + Skip Variants)
// ============================================================================

// Pure Forward Default Vertex Shader (no Shroud, no VS point-light loops)
VSOutputBasicForward VS_BasicDefault(VSInputBasic i, uniform int BonePerVertex)
{
    VSOutputBasicForward Out;
    float3 worldPos;
    float3 worldN;
    float  boneAlpha;
    TransformBasicVertex(i, BonePerVertex, true, worldPos, worldN, boneAlpha);

    Out.Position    = mul(float4(worldPos, 1.0), ViewProjection);
    Out.TexCoord0   = i.texcoord0.xy;
    Out.WorldN      = worldN;
    Out.VertexColor = float4(i.color0.rgb, i.color0.a * boneAlpha * OpacityOverride);
    return Out;
}

// G-Buffer Skip Vertex Shader (clips non-depth-writing or additive draws with zero bone work)
VSOutputBasicGBuffer VS_BasicSkipGBuffer()
{
    VSOutputBasicGBuffer Out;
    Out.Position  = float4(0.0, 0.0, -2.0, 1.0);                     // Behind near plane -> zero rasterization
    Out.TexCoord0 = float2(0.0, 0.0);
    Out.WorldN    = float3(0.0, 0.0, 1.0);
    Out.ClipZW    = float2(0.0, 1.0);
    Out.OpacitySpecR = float3(0.0, 0.0, 1.0);
    Out.TintSrgb  = float3(0.0, 0.0, 0.0);
    return Out;
}

// G-Buffer Vertex Shader (precomputes roughness & 0.5x sRGB TintSrgb for zero PS sqrt)
VSOutputBasicGBuffer VS_BasicGBuffer(VSInputBasic i, uniform int BonePerVertex)
{
    VSOutputBasicGBuffer Out;
    float3 worldPos;
    float3 worldN;
    float  boneAlpha;
    TransformBasicVertex(i, BonePerVertex, true, worldPos, worldN, boneAlpha);

    float4 clipPos   = mul(float4(worldPos, 1.0), ViewProjection);   // Bit-exact depth matching LightPass
    float2 specRough = MapBasicW3DMaterialToGBuffer(ColorSpecular, Shininess);
    Out.Position     = clipPos;
    Out.TexCoord0    = i.texcoord0.xy;
    Out.WorldN       = worldN;
    Out.ClipZW       = clipPos.zw;
    Out.OpacitySpecR = float3(i.color0.a * boneAlpha * OpacityOverride, specRough.x, specRough.y);
    Out.TintSrgb     = sqrt(max(ColorDiffuse.rgb * i.color0.rgb * TintColor, 0.0)) * 0.5;
    return Out;
}

// LightPass Skip Vertex Shader (zero-cost skip for unlit opaque meshes)
VSOutputBasicLightPass VS_BasicSkipLightPass()
{
    VSOutputBasicLightPass Out;
    Out.Position    = float4(0.0, 0.0, -2.0, 1.0);
    Out.TexCoord0   = float2(0.0, 0.0);
    Out.VertexColor = float4(0.0, 0.0, 0.0, 0.0);
    Out.Opacity     = 0.0;
    return Out;
}

// LightPass Vertex Shader (handles emissive opaque & non-deferred transparent/additive shells)
VSOutputBasicLightPass VS_BasicLightPass(VSInputBasic i, uniform int BonePerVertex)
{
    VSOutputBasicLightPass Out;
    float3 worldPos;
    float3 dummyN;
    float  boneAlpha;
    TransformBasicVertex(i, BonePerVertex, false, worldPos, dummyN, boneAlpha);

    Out.Position    = mul(float4(worldPos, 1.0), ViewProjection);    // Bit-exact depth matching GBuffer
    Out.TexCoord0   = i.texcoord0.xy;
    Out.VertexColor = i.color0;
    Out.Opacity     = i.color0.a * boneAlpha * OpacityOverride;
    return Out;
}

// ShadowMap / DepthMap Skip Vertex Shader (vs_2_0, skips additive meshes)
VSOutputBasicShadow VS_BasicSkipShadow()
{
    VSOutputBasicShadow Out;
    Out.Position  = float4(0.0, 0.0, -2.0, 1.0);
    Out.TexCoord0 = float2(0.0, 0.0);
    Out.ClipZW    = float2(0.0, 1.0);
    Out.Opacity   = 0.0;
    return Out;
}

// ShadowMap / DepthMap Vertex Shader (vs_2_0)
VSOutputBasicShadow VS_BasicShadow(VSInputBasic i, uniform int BonePerVertex)
{
    VSOutputBasicShadow Out;
    float3 worldPos;
    float3 dummyN;
    float  boneAlpha;
    TransformBasicVertex(i, BonePerVertex, false, worldPos, dummyN, boneAlpha);

    float4 clipPos = mul(float4(worldPos, 1.0), ViewProjection);
    Out.Position  = clipPos;
    Out.TexCoord0 = i.texcoord0.xy;
    Out.ClipZW    = clipPos.zw;
    Out.Opacity   = i.color0.a * boneAlpha * OpacityOverride;
    return Out;
}

// ============================================================================
// Pixel Shaders (Default, GBuffer, LightPass, Shadow/Depth)
// ============================================================================

// Pure Forward Pixel Shader (no Shroud, PS clip for FP16 AlphaTest)
float4 PS_BasicDefault(VSOutputBasicForward i, uniform bool enableAlphaTest, uniform bool recolorEnable) : COLOR
{
    float4 tex      = tex2D(Texture_0Sampler, i.TexCoord0);
    float  texAlpha = tex.a;
    float3 baseSrgb = tex.rgb;

    if (recolorEnable)
    {
        baseSrgb *= lerp(float3(1.0, 1.0, 1.0), GetFactionColorSafe() * OBJ_FACTION_COLOR_BOOST, tex.a);
        texAlpha  = 1.0;                                             // Texture_0.a is recolor mask, not opacity
    }

    float alpha = texAlpha * i.VertexColor.a;
    if (enableAlphaTest)
    {
        clip(alpha - COMMON_ALPHA_CUTOUT_REF);
    }

    float3 texLinear      = baseSrgb * baseSrgb;                     // Gamma 2.0 linearization (pure diffuse)
    float3 vtxLinear      = i.VertexColor.rgb * i.VertexColor.rgb;
    float3 tintLinear     = TintColor * TintColor;
    float3 surfaceLinear  = texLinear * vtxLinear * tintLinear;
    float3 diffuseLinear  = (ColorDiffuse * ColorDiffuse) * surfaceLinear;
    float3 emissiveLinear = (ColorEmissive * ColorEmissive) * surfaceLinear;

    float3 worldN         = normalize(i.WorldN);
    float3 lit            = emissiveLinear + diffuseLinear * EvaluateSimpleForwardDiffuseLight(worldN);
#if defined(BASICW3D_SUPPORT_HDR)
    lit *= HDRMultiplier;
#endif
    return float4(max(lit, 0.0), saturate(alpha));
}

// G-Buffer 4-MRT Pixel Shader (zero PS sqrt; compile-time specialized for recolor, alpha-test & Bayer dither)
GBufferMRTOut PS_BasicGBuffer(
    VSOutputBasicGBuffer i,
    float2               vpos : VPOS,
    uniform bool         enableDither,
    uniform bool         enableAlphaTest,
    uniform bool         recolorEnable
)
{
    float4 tex      = tex2D(Texture_0Sampler, i.TexCoord0);
    float  texAlpha = tex.a;
    float3 baseSrgb = tex.rgb;

    if (recolorEnable)
    {
        // Texture_0.a is faction recolor mask only; preserve bone/vertex cutout
        baseSrgb *= lerp(float3(1.0, 1.0, 1.0), GetFactionColorSafe() * OBJ_FACTION_COLOR_BOOST, tex.a);
        texAlpha  = 1.0;
        clip(i.OpacitySpecR.x - COMMON_ALPHA_CUTOUT_REF);            // Hide zero-alpha skinned sub-meshes
    }
    else
    {
        if (enableAlphaTest)
        {
            clip(texAlpha * i.OpacitySpecR.x - COMMON_ALPHA_CUTOUT_REF);
        }
    }

    if (enableDither)
    {
        clip(texAlpha * i.OpacitySpecR.x - ComputeBayer4x4(vpos));   // Ordered 4x4 Bayer dither for BlendMode == 1
    }

    float ndcDepth = i.ClipZW.x / i.ClipZW.y;
    return EncodeGBufferStandard(
        baseSrgb, i.TintSrgb, i.WorldN, i.OpacitySpecR.y, 0.0, i.OpacitySpecR.z, EncodeGBufferMatID(BASICW3D_MAT_ID), ndcDepth
    );
}

// Emissive & Transparent/Additive LightPass Pixel Shader (zero PointLight, zero Stencil write)
float4 PS_BasicLightPass(
    VSOutputBasicLightPass i,
    uniform bool           isOpaqueInGBuffer,
    uniform bool           enableAlphaTest,
    uniform bool           recolorEnable
) : COLOR
{
    float4 tex      = tex2D(Texture_0Sampler, i.TexCoord0);
    float  texAlpha = tex.a;
    float3 baseSrgb = tex.rgb;

    if (recolorEnable)
    {
        baseSrgb *= lerp(float3(1.0, 1.0, 1.0), GetFactionColorSafe() * OBJ_FACTION_COLOR_BOOST, tex.a);
        texAlpha  = 1.0;
    }

    float alpha = texAlpha * i.Opacity;
    if (enableAlphaTest)
    {
        clip(alpha - COMMON_ALPHA_CUTOUT_REF);
    }

    float3 texLinear      = baseSrgb * baseSrgb;
    float3 vertexLinear   = i.VertexColor.rgb * i.VertexColor.rgb;
    float3 emissiveLinear = ColorEmissive * ColorEmissive;
    float3 diffuseLinear  = ColorDiffuse * ColorDiffuse;
#if defined(BASICW3D_SUPPORT_HDR)
    float  hdrMult        = HDRMultiplier;
#else
    float  hdrMult        = 1.0;
#endif

    float3 outColor = (isOpaqueInGBuffer)
        ? (emissiveLinear * texLinear * vertexLinear * hdrMult)
        : ((emissiveLinear + diffuseLinear) * texLinear * vertexLinear * alpha * hdrMult);

    return float4(max(outColor, 0.0), 1.0);
}

// ShadowMap / DepthMap Pixel Shader (vs_2_0 / ps_2_0)
float4 PS_BasicShadow(VSOutputBasicShadow i, uniform bool enableAlphaTest, uniform bool recolorEnable) : COLOR
{
    float opacity = i.Opacity;
    if (!recolorEnable)
    {
        opacity *= tex2D(Texture_0Sampler, i.TexCoord0).a;           // Recolor masks use Texture_0.a for faction color
    }
    if (enableAlphaTest)
    {
        clip(opacity - COMMON_ALPHA_CUTOUT_REF);
    }
    return (i.ClipZW.x / i.ClipZW.y);
}

// ============================================================================
// Shared BlendMode / Emissive Preshader Expressions & Shader Arrays
// ============================================================================

int BasicW3D_DefaultVSExpr()
{
    return clamp(NumJointsPerVertex, 0, 2);
}

int BasicW3D_GBufferVSExpr()
{
    return (DepthWriteEnable && (BlendMode != 2)) ? (1 + clamp(NumJointsPerVertex, 0, 2)) : (0);
}

int BasicW3D_LightPassVSExpr()
{
    return (DepthWriteEnable && (BlendMode != 2) && (dot(ColorEmissive, ColorEmissive) <= 0.0))
        ? (0)
        : (1 + clamp(NumJointsPerVertex, 0, 2));
}

int BasicW3D_ShadowVSExpr()
{
    return (BlendMode == 2) ? (0) : (1 + clamp(NumJointsPerVertex, 0, 2));
}

int BasicW3D_DefaultPSExpr()
{
#if defined(BASICW3D_SUPPORT_RECOLOR)
    return ((AlphaTestEnable) ? (1) : (0)) + ((HasRecolorColors) ? (2) : (0));
#else
    return (AlphaTestEnable) ? (1) : (0);
#endif
}

int BasicW3D_GBufferPSExpr()
{
    int idx = ((BlendMode == 1) ? (1) : (0)) + ((AlphaTestEnable) ? (2) : (0));
#if defined(BASICW3D_SUPPORT_RECOLOR)
    idx += (HasRecolorColors) ? (4) : (0);
#endif
    return idx;
}

int BasicW3D_LightPassPSExpr()
{
    int idx = ((DepthWriteEnable && (BlendMode != 2)) ? (1) : (0)) + ((AlphaTestEnable) ? (2) : (0));
#if defined(BASICW3D_SUPPORT_RECOLOR)
    idx += (HasRecolorColors) ? (4) : (0);
#endif
    return idx;
}

int BasicW3D_ShadowPSExpr()
{
    int idx = (AlphaTestEnable || (BlendMode == 1)) ? (1) : (0);
#if defined(BASICW3D_SUPPORT_RECOLOR)
    idx += (HasRecolorColors) ? (2) : (0);
#endif
    return idx;
}

VertexShader VS_BasicDefault_Arr[3] = {
    compile vs_3_0 VS_BasicDefault(0),
    compile vs_3_0 VS_BasicDefault(1),
    compile vs_3_0 VS_BasicDefault(2)
};

VertexShader VS_BasicGBuffer_Arr[4] = {
    compile vs_3_0 VS_BasicSkipGBuffer(),
    compile vs_3_0 VS_BasicGBuffer(0),
    compile vs_3_0 VS_BasicGBuffer(1),
    compile vs_3_0 VS_BasicGBuffer(2)
};

VertexShader VS_BasicLightPass_Arr[4] = {
    compile vs_3_0 VS_BasicSkipLightPass(),
    compile vs_3_0 VS_BasicLightPass(0),
    compile vs_3_0 VS_BasicLightPass(1),
    compile vs_3_0 VS_BasicLightPass(2)
};

VertexShader VS_BasicShadow_Arr[4] = {
    compile vs_2_0 VS_BasicSkipShadow(),
    compile vs_2_0 VS_BasicShadow(0),
    compile vs_2_0 VS_BasicShadow(1),
    compile vs_2_0 VS_BasicShadow(2)
};

#if defined(BASICW3D_SUPPORT_RECOLOR)
PixelShader PS_BasicDefault_Arr[4] = {
    compile ps_3_0 PS_BasicDefault(false, false),
    compile ps_3_0 PS_BasicDefault(true,  false),
    compile ps_3_0 PS_BasicDefault(false, true),
    compile ps_3_0 PS_BasicDefault(true,  true)
};
PixelShader PS_BasicGBuffer_Arr[8] = {
    compile ps_3_0 PS_BasicGBuffer(false, false, false),
    compile ps_3_0 PS_BasicGBuffer(true,  false, false),
    compile ps_3_0 PS_BasicGBuffer(false, true,  false),
    compile ps_3_0 PS_BasicGBuffer(true,  true,  false),
    compile ps_3_0 PS_BasicGBuffer(false, false, true),
    compile ps_3_0 PS_BasicGBuffer(true,  false, true),
    compile ps_3_0 PS_BasicGBuffer(false, true,  true),
    compile ps_3_0 PS_BasicGBuffer(true,  true,  true)
};
PixelShader PS_BasicLightPass_Arr[8] = {
    compile ps_3_0 PS_BasicLightPass(false, false, false),
    compile ps_3_0 PS_BasicLightPass(true,  false, false),
    compile ps_3_0 PS_BasicLightPass(false, true,  false),
    compile ps_3_0 PS_BasicLightPass(true,  true,  false),
    compile ps_3_0 PS_BasicLightPass(false, false, true),
    compile ps_3_0 PS_BasicLightPass(true,  false, true),
    compile ps_3_0 PS_BasicLightPass(false, true,  true),
    compile ps_3_0 PS_BasicLightPass(true,  true,  true)
};
PixelShader PS_BasicShadow_Arr[4] = {
    compile ps_2_0 PS_BasicShadow(false, false),
    compile ps_2_0 PS_BasicShadow(true,  false),
    compile ps_2_0 PS_BasicShadow(false, true),
    compile ps_2_0 PS_BasicShadow(true,  true)
};
#else
PixelShader PS_BasicDefault_Arr[2] = {
    compile ps_3_0 PS_BasicDefault(false, false),
    compile ps_3_0 PS_BasicDefault(true,  false)
};
PixelShader PS_BasicGBuffer_Arr[4] = {
    compile ps_3_0 PS_BasicGBuffer(false, false, false),
    compile ps_3_0 PS_BasicGBuffer(true,  false, false),
    compile ps_3_0 PS_BasicGBuffer(false, true,  false),
    compile ps_3_0 PS_BasicGBuffer(true,  true,  false)
};
PixelShader PS_BasicLightPass_Arr[4] = {
    compile ps_3_0 PS_BasicLightPass(false, false, false),
    compile ps_3_0 PS_BasicLightPass(true,  false, false),
    compile ps_3_0 PS_BasicLightPass(false, true,  false),
    compile ps_3_0 PS_BasicLightPass(true,  true,  false)
};
PixelShader PS_BasicShadow_Arr[2] = {
    compile ps_2_0 PS_BasicShadow(false, false),
    compile ps_2_0 PS_BasicShadow(true,  false)
};
#endif

// ============================================================================
// Techniques (strictly vs_3_0 / ps_3_0; Shadow/Depth vs_2_0 / ps_2_0)
// ============================================================================

technique Default
{
    pass P0
    {
        VertexShader     = VS_BasicDefault_Arr[ BasicW3D_DefaultVSExpr() ];
        PixelShader      = PS_BasicDefault_Arr[ BasicW3D_DefaultPSExpr() ];
        ZEnable          = true;
        ZFunc            = 4;
        ZWriteEnable     = (DepthWriteEnable);
        CullMode         = (CullingEnable ? 2 : 1);
        AlphaTestEnable  = false;
        // OpacityOverride is in the engine's D3DXCreateEffectEx skip list: it must never appear in pass state expressions or preshaders (fails to load with D3DERR_INVALIDCALL).
        AlphaBlendEnable = (BlendMode != 0);
        SrcBlend         = (BlendMode == 2 ? 2 : 5);
        DestBlend        = (BlendMode == 2 ? 2 : 6);
        ColorWriteEnable = 15;
        StencilEnable    = false;
    }
}

technique GBuffer
{
    pass P0
    {
        VertexShader     = VS_BasicGBuffer_Arr[ BasicW3D_GBufferVSExpr() ];
        PixelShader      = PS_BasicGBuffer_Arr[ BasicW3D_GBufferPSExpr() ];
        FillMode         = SOLID;
        ZEnable          = true;
        ZFunc            = 4;
        ZWriteEnable     = true;
        CullMode         = (CullingEnable ? 2 : 1);
        AlphaTestEnable  = false;
        AlphaBlendEnable = false;
        ColorWriteEnable = 15;
        // StencilEnable intentionally omitted: C++ renderUnits/renderStructures writes bits 0..1, 3..6, 7 and resets StencilEnable=0
    }
}

technique LightPass
{
    pass P0
    {
        VertexShader     = VS_BasicLightPass_Arr[ BasicW3D_LightPassVSExpr() ];
        PixelShader      = PS_BasicLightPass_Arr[ BasicW3D_LightPassPSExpr() ];
        ZEnable          = true;
        ZWriteEnable     = false;
        ZFunc            = 4;
        CullMode         = (CullingEnable ? 2 : 1);
        AlphaTestEnable  = false;
        AlphaBlendEnable = true;
        SrcBlend         = 2;                                        // D3DBLEND_ONE
        DestBlend        = 2;                                        // D3DBLEND_ONE
        ColorWriteEnable = 15;
        StencilEnable    = false;                                    // Never write Stencil bit 2; opaque receives TerrainPointLightMRT
    }
}

technique Skip
{
}

technique _CreateShadowMap
{
    pass P0
    {
        VertexShader     = VS_BasicShadow_Arr[ BasicW3D_ShadowVSExpr() ];
        PixelShader      = PS_BasicShadow_Arr[ BasicW3D_ShadowPSExpr() ];
        ZEnable          = true;
        ZFunc            = 4;
        ZWriteEnable     = (DepthWriteEnable);
        CullMode         = (CullingEnable ? 2 : 1);
        AlphaTestEnable  = false;
        AlphaBlendEnable = false;
        ColorWriteEnable = 15;
        StencilEnable    = false;
    }
}

technique _CreateDepthMap
{
    pass P0
    {
        VertexShader     = VS_BasicShadow_Arr[ BasicW3D_ShadowVSExpr() ];
        PixelShader      = PS_BasicShadow_Arr[ BasicW3D_ShadowPSExpr() ];
        ZEnable          = true;
        ZFunc            = 4;
        ZWriteEnable     = (DepthWriteEnable);
        CullMode         = (CullingEnable ? 2 : 1);
        AlphaTestEnable  = false;
        AlphaBlendEnable = false;
        ColorWriteEnable = 15;
        StencilEnable    = false;
    }
}

#endif // DEFERRED_BASICW3D_FXH
