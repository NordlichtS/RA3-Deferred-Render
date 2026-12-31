/* ============================================================================
DeferredBasicW3D.fxh — Single-Texture 0/1/2-Bone BasicW3D & Infantry Family
[ALLOW_INCLUDE: YES] (Include ONLY from BasicW3D.FX / BasicW3DSupportHDR.FX / Infantry.FX)

- Purpose:
  Unified BasicW3D deferred shader (single Texture_0, no tangent frame, 0/1/2-bone
  soft skinning, ColorSpecular-derived dielectric roughness/specularity in G-Buffer,
  8-entry DepthWrite x BlendMode routing table, VS cloud sampling with dual-float4
  forward packing for exact PS sun terminator, opt-in UseRecolorColors, constant
  faction recolor for Infantry, zero PointLight loops, zero Shroud sampling).
- Completed:
  * Added ColorAmbient and UseRecolorColors (default false; Infantry.FX stays constant recolor).
  * Restored linear material colors (only Texture_0.rgb is Gamma 2.0 squared).
  * Implemented 8-entry (DepthWriteEnable x BlendMode 0..3) table with BlendMode==3 hidden,
    Bayer Dither G-Buffer path for (DW=1, BM=1), forced ZWrite=false for Additive,
    explicit GBuffer RenderStates, official ExpressionEvaluator="BasicW3D" for Default,
    and unified LightPass + PropEmissive techniques (zero Skip overrides in ingame.scrapeo).
  * Moved AlphaTestEnable clip inside PS; VS samples CloudTextureSampler and packs
    AmbRGB_Alpha + SunRGB_Lambert (unclamped signed N.L for exact PS terminator).
- Planned:
  * Calibrate BASICW3D_SPEC_SCALE & roughness range against in-game PBR scenes.
- Caveats:
  * Never declare SpecMap, NormalMap, ShroudTexture, or GBuffer0..2 samplers here.
  * LightPass/PropEmissive keep StencilEnable = false so opaque receives TerrainPointLightMRT.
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

static const float BASICW3D_SPEC_STYLE = 1.0; // Style scale for non-metal BasicW3D RT1.r encoding

// Maps global BasicW3D ColorSpecular (100% dielectric) to G-Buffer RT1 (specularity, linearRoughness)
float2 MapBasicW3DMaterialToGBuffer(float3 colorSpecular)
{
    float specSrgb            = sqrt(saturate(dot(colorSpecular, COMMON_LUMA_WEIGHT)));
    float perceptualRoughness = BackDerivePerceptualRoughness(specSrgb);
    float linearRoughness     = perceptualRoughness * perceptualRoughness;
    float specularity         = saturate(0.375 * specSrgb * BASICW3D_SPEC_STYLE);
    return float2(specularity, linearRoughness);
}

// ============================================================================
// Material Parameters & Samplers (Zero Anisotropy, Zero Shroud)
// ============================================================================

float3 ColorAmbient
<   string UIName = "ColorAmbient";
    string UIWidget = "Color"; > = float3(1.0, 1.0, 1.0);

float3 ColorDiffuse
<   string UIName = "ColorDiffuse";
    string UIWidget = "Color"; > = float3(1.0, 1.0, 1.0);

float3 ColorSpecular
<   string UIName = "ColorSpecular";
    string UIWidget = "Color"; > = float3(0.0, 0.0, 0.0);

float3 ColorEmissive
<   string UIName = "ColorEmissive";
    string UIWidget = "Color"; > = float3(0.0, 0.0, 0.0);

/* Shininess disabled: legacy assets author inconsistent exponents; roughness is back-derived from ColorSpecular.
float  Shininess
<   string UIName = "Shininess";
    string UIWidget = "Slider";
    float  UIMax = 100.0; > = 1.0;
*/

//#if defined(BASICW3D_SUPPORT_HDR)
float  HDRMultiplier
<   string UIName = "HDRMultiplier";
    string UIWidget = "Slider";
    float  UIMax = 100.0; > = 1.0;
//#endif

bool   UseRecolorColors < string UIName = "UseRecolorColors(House Color)"; > = false;
bool   DepthWriteEnable < string UIName = "DepthWriteEnable"; > = true;
bool   AlphaTestEnable  < string UIName = "AlphaTestEnable"; >  = false;
bool   CullingEnable    < string UIName = "CullingEnable"; >     = true;
int    BlendMode        < string UIName = "BlendMode(0=opaque/1=alpha/2=add)"; int UIMin = 0; int UIMax = 3; > = 0;

texture Texture_0 < string UIName = "Texture_0"; >;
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

texture CloudTexture
<   string UIWidget = "None";
    string SasBindAddress = "Terrain.Cloud.Texture"; >;
sampler2D CloudTextureSampler
<   string Texture = "CloudTexture";
    string SasBindAddress = "Terrain.Cloud.Texture"; > = sampler_state
{
    Texture   = <CloudTexture>;
    MinFilter = 2;
    MagFilter = 2;
    MipFilter = 2;
    AddressU  = 1;
    AddressV  = 1;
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
    float4 Position       : POSITION;
    float2 TexCoord0      : TEXCOORD0;
    float4 AmbRGB_Alpha   : TEXCOORD1; // rgb: (Emissive + Ambient*ColorAmbient + AccentAvg*ColorDiffuse)*vtx*Tint*HDR, a: vtxA*boneA*OpacityOverride
    float4 SunRGB_Lambert : TEXCOORD2; // rgb: SunColor*cloudLin*ColorDiffuse*vtx*Tint*HDR, w: signed dot(unitN, L0)
};

struct VSOutputBasicGBuffer
{
    float4 Position     : POSITION;
    float2 TexCoord0    : TEXCOORD0;
    float3 WorldN       : TEXCOORD1;
    float2 ClipZW       : TEXCOORD2;
    float3 OpacitySpecR : TEXCOORD3; // x: opacity, y: specularity, z: linearRoughness
    float3 TintSrgb     : COLOR0;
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
// Vertex Shaders (Default/Forward, GBuffer, Emissive LightPass, Shadow/Depth + Skip)
// ============================================================================

// Forward Skip Vertex Shader (hides reserved BlendMode == 3 or skipped LightPass draws)
VSOutputBasicForward VS_BasicSkipForward()
{
    VSOutputBasicForward Out;
    Out.Position       = float4(0.0, 0.0, -2.0, 1.0);                // Behind near plane -> zero rasterization
    Out.TexCoord0      = float2(0.0, 0.0);
    Out.AmbRGB_Alpha   = float4(0.0, 0.0, 0.0, 0.0);
    Out.SunRGB_Lambert = float4(0.0, 0.0, 0.0, 0.0);
    return Out;
}

// Forward Default / Non-GBuffer LightPass VS (samples CloudTexture in VS, packs two float4s for exact PS terminator)
VSOutputBasicForward VS_BasicDefault(VSInputBasic i, uniform int BonePerVertex)
{
    VSOutputBasicForward Out;
    float3 worldPos;
    float3 worldN;
    float  boneAlpha;
    TransformBasicVertex(i, BonePerVertex, true, worldPos, worldN, boneAlpha);

    float4 worldPos4 = float4(worldPos, 1.0);
    float3 unitN     = normalize(worldN);

    float3 cloudSrgb = tex2Dlod(CloudTextureSampler, float4(GetCloudUV(worldPos4), 0.0, 0.0)).rgb;
    float3 cloudLin  = cloudSrgb * cloudSrgb;

    float  sunNdotL  = dot(unitN, DirectionalLight[0].Direction);    // Signed Lambert for exact PS terminator
    float3 accentAvg = 0.5 * (
        DirectionalLight[1].Color * (dot(unitN, DirectionalLight[1].Direction) * 0.5 + 0.5) +
        DirectionalLight[2].Color * (dot(unitN, DirectionalLight[2].Direction) * 0.5 + 0.5)
    );

#if defined(BASICW3D_SUPPORT_HDR)
    float  hdrMult = HDRMultiplier;
#else
    float  hdrMult = 1.0;
#endif
    float3 vtxTint = i.color0.rgb * TintColor * hdrMult;
    float3 ambRgb  = (ColorEmissive + AmbientLightColor * ColorAmbient + accentAvg * ColorDiffuse) * vtxTint;
    float3 sunRgb  = (DirectionalLight[0].Color * cloudLin) * ColorDiffuse * vtxTint;

    Out.Position       = mul(worldPos4, ViewProjection);
    Out.TexCoord0      = i.texcoord0.xy;
    Out.AmbRGB_Alpha   = float4(ambRgb, i.color0.a * boneAlpha * OpacityOverride);
    Out.SunRGB_Lambert = float4(sunRgb, sunNdotL);
    return Out;
}

// Emissive-Only LightPass VS for objects already in G-Buffer (no cloud fetch, ZFunc=EQUAL)
VSOutputBasicForward VS_BasicLightPassEmissive(VSInputBasic i, uniform int BonePerVertex)
{
    VSOutputBasicForward Out;
    float3 worldPos;
    float3 dummyN;
    float  boneAlpha;
    TransformBasicVertex(i, BonePerVertex, false, worldPos, dummyN, boneAlpha);

#if defined(BASICW3D_SUPPORT_HDR)
    float  hdrMult = HDRMultiplier;
#else
    float  hdrMult = 1.0;
#endif
    float3 emissiveRgb = ColorEmissive * i.color0.rgb * TintColor * hdrMult;

    Out.Position       = mul(float4(worldPos, 1.0), ViewProjection); // Bit-exact depth matching GBuffer
    Out.TexCoord0      = i.texcoord0.xy;
    Out.AmbRGB_Alpha   = float4(emissiveRgb, i.color0.a * boneAlpha * OpacityOverride);
    Out.SunRGB_Lambert = float4(0.0, 0.0, 0.0, 0.0);
    return Out;
}

// G-Buffer Skip Vertex Shader (clips non-GBuffer or reserved BlendMode == 3 draws with zero bone work)
VSOutputBasicGBuffer VS_BasicSkipGBuffer()
{
    VSOutputBasicGBuffer Out;
    Out.Position     = float4(0.0, 0.0, -2.0, 1.0);                  // Behind near plane -> zero rasterization
    Out.TexCoord0    = float2(0.0, 0.0);
    Out.WorldN       = float3(0.0, 0.0, 1.0);
    Out.ClipZW       = float2(0.0, 1.0);
    Out.OpacitySpecR = float3(0.0, 0.0, 1.0);
    Out.TintSrgb     = float3(0.0, 0.0, 0.0);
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
    float2 specRough = MapBasicW3DMaterialToGBuffer(ColorSpecular);
    Out.Position     = clipPos;
    Out.TexCoord0    = i.texcoord0.xy;
    Out.WorldN       = worldN;
    Out.ClipZW       = clipPos.zw;
    Out.OpacitySpecR = float3(i.color0.a * boneAlpha * OpacityOverride, specRough.x, specRough.y);
    Out.TintSrgb     = sqrt(max(ColorDiffuse.rgb * i.color0.rgb * TintColor, 0.0)) * 0.5;
    return Out;
}

// ShadowMap / DepthMap Skip Vertex Shader (vs_2_0, skips additive & BlendMode == 3 meshes)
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
// Pixel Shaders (Default/Forward, GBuffer, Emissive LightPass, Shadow/Depth)
// ============================================================================

// Applies faction recolor mask (Texture_0.a); opt-in UseRecolorColors desaturates masked pixels before tinting
float3 ApplyBasicRecolor(float3 baseSrgb, float maskAlpha)
{
    float3 factionTint = GetFactionColorSafe() * OBJ_FACTION_COLOR_BOOST;
#if defined(BASICW3D_SUPPORT_RECOLOR)
    return baseSrgb * lerp(float3(1.0, 1.0, 1.0), factionTint, maskAlpha);
#else
    return lerp(baseSrgb, dot(baseSrgb, COMMON_LUMA_WEIGHT) * factionTint, maskAlpha);
#endif
}

// Shared Forward Pixel Shader (zero Shroud, zero PointLight loop, exact PS sun terminator, PS AlphaTest clip)
float4 PS_BasicDefault(VSOutputBasicForward i, uniform bool recolorEnable) : COLOR
{
    float4 tex      = tex2D(Texture_0Sampler, i.TexCoord0);
    float  texAlpha = tex.a;
    float3 baseSrgb = tex.rgb;

    if (recolorEnable)
    {
        baseSrgb = ApplyBasicRecolor(baseSrgb, tex.a);
        texAlpha  = 1.0;                                             // Texture_0.a is recolor mask, not opacity
    }

    float alpha = texAlpha * i.AmbRGB_Alpha.a;
    if (AlphaTestEnable)
    {
        clip(alpha - COMMON_ALPHA_CUTOUT_REF);
    }

    float3 texLinear = baseSrgb * baseSrgb;                          // Gamma 2.0 linearization (texture only)
    float3 lit       = (i.AmbRGB_Alpha.rgb + i.SunRGB_Lambert.rgb * saturate(i.SunRGB_Lambert.w)) * texLinear;
    return float4(max(lit, 0.0), saturate(alpha));
}

// G-Buffer 4-MRT Pixel Shader (zero PS sqrt; RT0.a always 1.0; Dither ignores AlphaTestEnable)
GBufferMRTOut PS_BasicGBuffer(
    VSOutputBasicGBuffer i,
    float2               vpos : VPOS,
    uniform bool         enableDither,
    uniform bool         recolorEnable
)
{
    float4 tex      = tex2D(Texture_0Sampler, i.TexCoord0);
    float  texAlpha = tex.a;
    float3 baseSrgb = tex.rgb;

    if (recolorEnable)
    {
        // Texture_0.a is faction recolor mask only; preserve bone/vertex cutout
        baseSrgb = ApplyBasicRecolor(baseSrgb, tex.a);
        texAlpha  = 1.0;
        if (!enableDither)
        {
            clip(i.OpacitySpecR.x - COMMON_ALPHA_CUTOUT_REF);        // Hide zero-alpha skinned sub-meshes
        }
    }
    else if (!enableDither)
    {
        if (AlphaTestEnable)
        {
            clip(texAlpha * i.OpacitySpecR.x - COMMON_ALPHA_CUTOUT_REF);
        }
    }

    if (enableDither)
    {
        clip(texAlpha * i.OpacitySpecR.x - ComputeBayer4x4(vpos));   // Ordered 4x4 Bayer dither for (DW=1, BM=1)
    }

    float ndcDepth = i.ClipZW.x / i.ClipZW.y;
    return EncodeGBufferStandard(
        baseSrgb, i.TintSrgb, i.WorldN, i.OpacitySpecR.y, 0.0, i.OpacitySpecR.z, EncodeGBufferMatID(BASICW3D_MAT_ID), ndcDepth
    );
}

// Emissive-Only LightPass Pixel Shader for objects already in G-Buffer (ZFunc=EQUAL, zero Stencil write)
float4 PS_BasicLightPassEmissive(VSOutputBasicForward i, uniform bool recolorEnable) : COLOR
{
    float4 tex      = tex2D(Texture_0Sampler, i.TexCoord0);
    float3 baseSrgb = tex.rgb;

    if (recolorEnable)
    {
        baseSrgb = ApplyBasicRecolor(baseSrgb, tex.a);
    }

    float3 texLinear = baseSrgb * baseSrgb;
    return float4(max(i.AmbRGB_Alpha.rgb * texLinear, 0.0), 1.0);
}

// ShadowMap / DepthMap Pixel Shader (vs_2_0 / ps_2_0)
float4 PS_BasicShadow(VSOutputBasicShadow i, uniform bool recolorEnable) : COLOR
{
    float opacity = i.Opacity;
    if (!recolorEnable)
    {
        opacity *= tex2D(Texture_0Sampler, i.TexCoord0).a;           // Recolor masks use Texture_0.a for faction color
    }
    if (AlphaTestEnable || (BlendMode == 1))
    {
        clip(opacity - COMMON_ALPHA_CUTOUT_REF);
    }
    return (i.ClipZW.x / i.ClipZW.y);
}

// ============================================================================
// 8-Entry (DepthWriteEnable x BlendMode 0..3) Preshader Tables & Expressions
//   idx = (DepthWriteEnable ? 4 : 0) + clamp(BlendMode, 0, 3)
//   0: DW=0, BM=0 (GBuffer + Emissive EQ)  | 4: DW=1, BM=0 (GBuffer + Emissive EQ)
//   1: DW=0, BM=1 (Forward Alpha LE)       | 5: DW=1, BM=1 (GBuffer Dither + Emissive EQ)
//   2: DW=0, BM=2 (Forward Additive LE)    | 6: DW=1, BM=2 (Forward Additive LE, ZWrite=0)
//   3: DW=0, BM=3 (Reserved -> Hidden)     | 7: DW=1, BM=3 (Reserved -> Hidden)
// ============================================================================

int BasicW3D_StateIndex()
{
    return (DepthWriteEnable ? 4 : 0) + clamp(BlendMode, 0, 3);
}

bool BasicW3D_IsInGBuffer()
{
    return (BlendMode == 0) || ((BlendMode == 1) && DepthWriteEnable);
}

bool BasicW3D_IsRecolorEnabled()
{
#if defined(BASICW3D_SUPPORT_RECOLOR)
    return HasRecolorColors;                                         // Infantry.FX: always faction-colored when active
#else
    return (HasRecolorColors && UseRecolorColors);                   // BasicW3D*: opt-in via UseRecolorColors (default false)
#endif
}

int BasicW3D_DefaultVSExpr()
{
    return (BlendMode == 3) ? (0) : (1 + clamp(NumJointsPerVertex, 0, 2));
}

int BasicW3D_GBufferVSExpr()
{
    return BasicW3D_IsInGBuffer() ? (1 + clamp(NumJointsPerVertex, 0, 2)) : (0);
}

int BasicW3D_LightPassVSExpr()
{
    return (BlendMode == 3)
        ? (0)
        : (BasicW3D_IsInGBuffer()
            ? ((dot(ColorEmissive, ColorEmissive) <= 0.0) ? (0) : (1 + clamp(NumJointsPerVertex, 0, 2)))
            : (4 + clamp(NumJointsPerVertex, 0, 2)));
}

int BasicW3D_ShadowVSExpr()
{
    return ((BlendMode == 2) || (BlendMode == 3)) ? (0) : (1 + clamp(NumJointsPerVertex, 0, 2));
}

int BasicW3D_DefaultPSExpr()
{
    return BasicW3D_IsRecolorEnabled() ? (1) : (0);
}

int BasicW3D_GBufferPSExpr()
{
    return (((BlendMode == 1) && DepthWriteEnable) ? (1) : (0))
         + (BasicW3D_IsRecolorEnabled() ? (2) : (0));
}

int BasicW3D_LightPassPSExpr()
{
    return (BasicW3D_IsInGBuffer() ? (1) : (0))
         + (BasicW3D_IsRecolorEnabled() ? (2) : (0));
}

int BasicW3D_ShadowPSExpr()
{
    return BasicW3D_IsRecolorEnabled() ? (1) : (0);
}

int BasicW3D_LP_ZFuncExpr()
{
    static const int LP_ZFUNC[8] = { 3, 4, 4, 4,  3, 3, 4, 4 };     // 3=EQUAL, 4=LESSEQUAL
    return LP_ZFUNC[BasicW3D_StateIndex()];
}

int BasicW3D_LP_SrcBlendExpr()
{
    static const int LP_SRCBLEND[8] = { 2, 5, 2, 2,  2, 2, 2, 2 };  // 2=ONE, 5=SRCALPHA
    return LP_SRCBLEND[BasicW3D_StateIndex()];
}

int BasicW3D_LP_DestBlendExpr()
{
    static const int LP_DESTBLEND[8] = { 2, 6, 2, 2,  2, 2, 2, 2 }; // 2=ONE, 6=INVSRCALPHA
    return LP_DESTBLEND[BasicW3D_StateIndex()];
}

// ============================================================================
// Shader Arrays
// ============================================================================

VertexShader VS_BasicDefault_Arr[4] = {
    compile vs_3_0 VS_BasicSkipForward(),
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

VertexShader VS_BasicLightPass_Arr[7] = {
    compile vs_3_0 VS_BasicSkipForward(),
    compile vs_3_0 VS_BasicLightPassEmissive(0),
    compile vs_3_0 VS_BasicLightPassEmissive(1),
    compile vs_3_0 VS_BasicLightPassEmissive(2),
    compile vs_3_0 VS_BasicDefault(0),
    compile vs_3_0 VS_BasicDefault(1),
    compile vs_3_0 VS_BasicDefault(2)
};

VertexShader VS_BasicShadow_Arr[4] = {
    compile vs_2_0 VS_BasicSkipShadow(),
    compile vs_2_0 VS_BasicShadow(0),
    compile vs_2_0 VS_BasicShadow(1),
    compile vs_2_0 VS_BasicShadow(2)
};

PixelShader PS_BasicDefault_Arr[2] = {
    compile ps_3_0 PS_BasicDefault(false),
    compile ps_3_0 PS_BasicDefault(true)
};

PixelShader PS_BasicGBuffer_Arr[4] = {
    compile ps_3_0 PS_BasicGBuffer(false, false),
    compile ps_3_0 PS_BasicGBuffer(true,  false),
    compile ps_3_0 PS_BasicGBuffer(false, true),
    compile ps_3_0 PS_BasicGBuffer(true,  true)
};

PixelShader PS_BasicLightPass_Arr[4] = {
    compile ps_3_0 PS_BasicDefault(false),
    compile ps_3_0 PS_BasicLightPassEmissive(false),
    compile ps_3_0 PS_BasicDefault(true),
    compile ps_3_0 PS_BasicLightPassEmissive(true)
};

PixelShader PS_BasicShadow_Arr[2] = {
    compile ps_2_0 PS_BasicShadow(false),
    compile ps_2_0 PS_BasicShadow(true)
};

// ============================================================================
// Techniques (Default MUST be Index 0; strict semantic names for SCRAPE)
// ============================================================================

technique Default
{
    pass P0
    <
        string ExpressionEvaluator = "BasicW3D";
    >
    {
        VertexShader     = VS_BasicDefault_Arr[ BasicW3D_DefaultVSExpr() ];
        PixelShader      = PS_BasicDefault_Arr[ BasicW3D_DefaultPSExpr() ];
        ZEnable          = true;
        ZFunc            = 4;
        AlphaTestEnable  = false;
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
        ColorWriteEnable1 = 15;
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
        ZFunc            = (BasicW3D_LP_ZFuncExpr());
        CullMode         = (CullingEnable ? 2 : 1);
        AlphaTestEnable  = false;
        AlphaBlendEnable = true;
        SrcBlend         = (BasicW3D_LP_SrcBlendExpr());
        DestBlend        = (BasicW3D_LP_DestBlendExpr());
        ColorWriteEnable = 15;
        StencilEnable    = false;                                    // Never write Stencil bit 2; opaque receives TerrainPointLightMRT
    }
}

technique PropEmissive
{
    pass P0
    {
        VertexShader     = VS_BasicLightPass_Arr[ BasicW3D_LightPassVSExpr() ];
        PixelShader      = PS_BasicLightPass_Arr[ BasicW3D_LightPassPSExpr() ];
        ZEnable          = true;
        ZWriteEnable     = false;
        ZFunc            = (BasicW3D_LP_ZFuncExpr());
        CullMode         = (CullingEnable ? 2 : 1);
        AlphaTestEnable  = false;
        AlphaBlendEnable = true;
        SrcBlend         = (BasicW3D_LP_SrcBlendExpr());
        DestBlend        = (BasicW3D_LP_DestBlendExpr());
        ColorWriteEnable = 15;
        StencilEnable    = false;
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
