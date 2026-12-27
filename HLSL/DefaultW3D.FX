/* ============================================================================
DefaultW3D.FX — Full-Quality Forward Effect Shader (Zero G-Buffer Pollution)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  Forward-only shader for blinking indicators, propellers, rocket exhaust, glass,
  and dual-UV scrolling W3D effects. Empty 0-pass GBuffer {}; full forward Default,
  LightPass, and PropEmissive driven by official ExpressionEvaluator="DefaultW3D".
- Completed:
  * CRITICAL FIX: Moved technique Default to Index 0 (previously Skip was Index 0!).
  * Removed all normal/lighting math from VS; PS computes ddx/ddy flat facet normal,
    signed EdgeFadeOut, full lighting, TrilinearShadowPCF, and reflection-vector R.L
    parabolic specular fitted to Shininess (no half-vector seam jumps on glass edges).
  * VS samples CloudTexture and performs ShadowMap perspective divide into one float4
    (ShadowUVZ_Cloud); pre-multiplies EmissiveAmb_Alpha and DiffTint in VS.
  * Added ColorAmbient, dot(64, ColorDiffuse + ColorSpecular) < 1 pure-emissive fast path,
    and overhead (0,0,1) sun (no cloud/shadow, no split) for DefaultW3DNoFogNoCloud.FX.
  * Consolidated shader arrays: VS[3] (bones 0..2), PS[6] (NumTextures 0..2 x lit/emissive).
  * Zero PointLight loops, zero Shroud sampling, zero hardcoded RenderBin (StaticSort4 commented).
- Planned:
  * Verify blinking lights, propellers, rocket trails, and glass in-game.
- Caveats:
  * Shared source for DefaultW3DNoFogNoCloud.FX (#define DEFAULTW3D_NO_CAST_SHADOWS).
  * MUST preserve EA typos: EmissiveHDRMultipler (no 'i') and UseWorldCords (one 'o').
  * Skip-list constants (OpacityOverride etc.) must not be used in pass states/preshaders.
============================================================================ */

#define SPECIAL_SAS_HEADER
#include "COMMON.FXH"

int _SasGlobal : SasGlobal
<
    string UIWidget = "None";
    int3   SasVersion = int3(1, 0, 0);
    int    MaxLocalLights = 0;
    // string RenderBin = "StaticSort4"; // Uncomment if occlusion sorting issues arise
> = 0;

// ============================================================================
// Centralized Constants
// ============================================================================

static const float DEFAULTW3D_RECOLOR_DESAT      = 0.25;            // Exact 1/4 white blend for DefaultW3D house color
static const float DEFAULTW3D_PULSE_FREQ         = 2.0;             // HouseColorPulse sine frequency (rad/s)
static const float DEFAULTW3D_PULSE_BIAS         = 1.2;             // HouseColorPulse DC offset (>1 to prevent full blackout)
static const float DEFAULTW3D_EDGE_MIN_SHARPNESS = 1.0 / 128.0;     // Threshold below which EdgeFadeOut disables Fresnel fade
static const float DEFAULTW3D_SHADOW_DEPTH_SCALE = 255.0;           // Depth contrast matching DeferredSunAmbient PCF
static const float DEFAULTW3D_SHADOW_BIAS_OBJECT = 1.25;            // PCF start bias for non-ground objects

static const int   DEFAULTW3D_BLEND_OPAQUE       = 0;               // BlendMode: opaque
static const int   DEFAULTW3D_BLEND_ALPHA        = 1;               // BlendMode: alpha
static const int   DEFAULTW3D_BLEND_ADDITIVE     = 2;               // BlendMode: additive

static const int   SECTEX_MODULATE               = 0;               // SecondaryTextureBlendMode: color *= tex1
static const int   SECTEX_MODULATE2X             = 1;               // SecondaryTextureBlendMode: color *= tex1 * 2
static const int   SECTEX_ALPHABLEND             = 2;               // SecondaryTextureBlendMode: lerp(color, tex1, color.a)
static const int   SECTEX_SPECULARALPHA          = 3;               // SecondaryTextureBlendMode: specularColor * color.a

static const int   UVMAP_DIRECT                  = 0;               // TexCoordMapper: direct UV pass-through
static const int   UVMAP_SCALEMOVE               = 1;               // TexCoordMapper: uv * xy + Time * zw
static const int   UVMAP_VIDEO                   = 2;               // TexCoordMapper_0: flipbook video animation

// ============================================================================
// Material Parameters & Samplers (Exact EA Spellings; Zero Anisotropy, Zero Shroud)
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

float  Shininess
<   string UIName = "Shininess";
    string UIWidget = "Slider";
    float  UIMax = 100.0; > = 1.0;

float3 ColorEmissive
<   string UIName = "ColorEmissive";
    string UIWidget = "Color"; > = float3(0.0, 0.0, 0.0);

float  EmissiveHDRMultipler
<   string UIName = "EmissiveHDRMultipler";
    string UIWidget = "Slider";
    float  UIMax = 200.0; > = 1.0;

float  Opacity
<   string UIName = "Opacity";
    string UIWidget = "Slider"; > = 1.0;

float  EdgeFadeOut
<   string UIName = "EdgeFadeOut";
    string UIWidget = "Slider"; > = 0.0;

int    NumTextures
<   string UIName = "NumTextures";
    int    UIMin = 0;
    int    UIMax = 2; > = 1;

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

texture Texture_1 < string UIName = "Texture_1(Secondary)"; >;
sampler2D Texture_1Sampler < string Texture = "Texture_1"; > = sampler_state
{
    Texture       = <Texture_1>;
    MinFilter     = 2;
    MagFilter     = 2;
    MipFilter     = 2;
    MipMapLodBias = -1.0;
    AddressU      = 1;
    AddressV      = 1;
};

#if !defined(DEFAULTW3D_NO_CAST_SHADOWS)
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

texture ShadowMap
<   string UIWidget = "None";
    string SasBindAddress = "Sas.Shadow[0].ShadowMap"; >;
sampler2D ShadowMapSampler
<   string Texture = "ShadowMap";
    string SasBindAddress = "Sas.Shadow[0].ShadowMap"; > = sampler_state
{
    Texture     = <ShadowMap>;
    MinFilter   = 1;
    MagFilter   = 1;
    MipFilter   = 0;
    AddressU    = 4;
    AddressV    = 4;
    BorderColor = 0xFFFFFFFF;
};
#endif

bool   UseRecolorColors          < string UIName = "UseRecolorColors"; >              = false;
bool   HouseColorPulse           < string UIName = "HouseColorPulse"; >       = false;
bool   UseWorldCords             < string UIName = "UseWorldCords(UV)"; >                = false;
bool   DepthWriteEnable          < string UIName = "DepthWriteEnable"; >             = true;
bool   AlphaTestEnable           < string UIName = "AlphaTestEnable"; >              = false;
bool   CullingEnable             < string UIName = "CullingEnable"; >                 = true;
int    BlendMode                 < string UIName = "BlendMode(0=opaque/1=alpha/2=add)"; int UIMin = 0; int UIMax = 2; > = 0;
int    SecondaryTextureBlendMode < string UIName = "SecondaryTextureBlendMode(0=mul/1=mul2x/2=alpha/3=specAlpha)"; int UIMin = 0; int UIMax = 3; > = 0;

int    TexCoordMapper_0          < string UIName = "TexCoordMapper_0(0=direct/1=scl/move/2=video)"; int UIMin = 0; int UIMax = 2; > = 0;
float4 TexCoordTransform_0       < string UIName = "TexCoordTransform_0(UV0Scl.xy/Move.xy)"; string UIWidget = "Spinner"; int UIMin = -1000; int UIMax = 1000; > = float4(1.0, 1.0, 0.0, 0.0);
float4 TextureAnimation_FPS_NumPerRow_LastFrame_FrameOffset_0
<   string UIName = "TextureAnimation_FPS_NumPerRow_LastFrame_FrameOffset_0(UV0VideoTex)";
    string UIWidget = "Spinner";
    float4 UIMin = float4(-100.0, 1.0, 1.0, 0.0);
    float4 UIMax = float4(100.0, 32.0, 1024.0, 1024.0); > = float4(0.0, 1.0, 1.0, 0.0);

int    TexCoordMapper_1          < string UIName = "TexCoordMapper_1(0=direct/1=scl/move)"; int UIMin = 0; int UIMax = 1; > = 0;
float4 TexCoordTransform_1       < string UIName = "TexCoordTransform_1(UV1 Scl/Move)"; string UIWidget = "Spinner"; int UIMin = -1000; int UIMax = 1000; > = float4(1.0, 1.0, 0.0, 0.0);

// ============================================================================
// Pure Math, Skinning, Video Flipbook & PCF Helpers
// ============================================================================

// Rotates a 3D vector by unit quaternion q = (x, y, z, w)
float3 QuaternionRotateVector(float4 q, float3 vec)
{
    float4 qVec = q.wwwx * vec.xyzx + q.yzxy * vec.zxyy;            // First half of quaternion sandwich product
    qVec.w      = -qVec.w;                                          // Negate scalar part for quaternion conjugate
    qVec       -= q.zxyz * vec.yzxz;                                // Complete imaginary cross terms in q * v
    return q.www * qVec.xyz                                         // Reassemble rotated vector via (q * v) * q^-1
         - q.xyz * qVec.www
         + q.yzx * qVec.zxy
         - q.zxy * qVec.yzx;
}

// Computes UV flipbook cell offset for TexCoordMapper_0 == Video (supports +/- FPS)
float2 CalculateVideoTextureOffset(float4 fpsNumPerRowLastFrameOffset)
{
    float fps         = fpsNumPerRowLastFrameOffset.x;
    float numPerRow   = max(fpsNumPerRowLastFrameOffset.y, 1.0);
    float lastFrame   = max(fpsNumPerRowLastFrameOffset.z, 1.0);
    float frameOffset = fpsNumPerRowLastFrameOffset.w;

    float frameNumber = fmod(Time * fps + frameOffset, lastFrame);  // Wrap current animation frame in [0, lastFrame)
    if (fps < 0.0)
    {
        frameNumber = lastFrame + frameNumber;                      // Reverse playback wraps negative fmod back into range
    }
    float2 uvOffset = float2(fmod(frameNumber, numPerRow), frameNumber / numPerRow);
    uvOffset       -= frac(uvOffset);                               // Truncate to integer grid cell indices
    uvOffset       /= numPerRow;                                    // Convert cell indices to normalized UV step
    return uvOffset;
}

#if !defined(DEFAULTW3D_NO_CAST_SHADOWS)
// Evaluates 2x2 bilinear PCF shadow visibility (aligned with DeferredSunAmbient.FX)
float TrilinearShadowPCF(sampler2D shadowSampler, float3 shadowUV, float4 sm4, float shadowBias)
{
    float4 samples;
    samples.x = tex2Dlod(shadowSampler, float4(shadowUV.xy,          0.0, 0.0)).x;
    samples.y = tex2Dlod(shadowSampler, float4(shadowUV.xy + sm4.yz, 0.0, 0.0)).x;
    samples.z = tex2Dlod(shadowSampler, float4(shadowUV.xy + sm4.zx, 0.0, 0.0)).x;
    samples.w = tex2Dlod(shadowSampler, float4(shadowUV.xy + sm4.zw, 0.0, 0.0)).x;

    float2 fracUV = frac(shadowUV.xy / sm4.w);
    float4 lit    = saturate((samples - shadowUV.z) * DEFAULTW3D_SHADOW_DEPTH_SCALE + shadowBias);
    float2 bLR    = lerp(lit.xy, lit.zw, fracUV.x);
    return lerp(bLR.x, bLR.y, fracUV.y);
}
#endif

// ============================================================================
// Vertex Structures & Position-Only 0/1/2-Bone Skinning
// ============================================================================

struct VSInputDefault
{
    float4 position0    : POSITION0;
    float4 position1    : POSITION1;
    int4   blendindices : BLENDINDICES;
    float4 blendweight  : BLENDWEIGHT;
    float4 texcoord0    : TEXCOORD0;
    float4 texcoord1    : TEXCOORD1;
    float4 color0       : COLOR0;
};

struct VSOutputDefault
{
    float4 Position          : POSITION;
    float4 BaseAndSecUV      : TEXCOORD0; // xy: UV0, zw: UV1
    float4 EmissiveAmb_Alpha : TEXCOORD1; // rgb: (Emissive*HDR + Ambient*ColorAmbient)*vtxRgb, a: opacity
    float3 WorldPE           : TEXCOORD2; // worldPos - EyePosition (for PS ddx/ddy flatN & viewDir)
    float3 DiffTint          : TEXCOORD3; // ColorDiffuse * vtxRgb
#if !defined(DEFAULTW3D_NO_CAST_SHADOWS)
    float4 ShadowUVZ_Cloud   : TEXCOORD4; // xyz: shadowClip.xyz/w, w: linear cloud luma
#endif
};

struct VSOutputDefaultShadow
{
    float4 Position  : POSITION;
    float2 BaseUV    : TEXCOORD0;
    float2 ClipZW    : TEXCOORD1;
    float  Opacity   : TEXCOORD2;
};

// Transforms DefaultW3D position & bone opacity across 0/1/2 bones (no normal math in VS)
void TransformDefaultPosition(
    VSInputDefault i,
    uniform int    BonePerVertex,
    out float3     outWorldPos,
    out float      outBoneAlpha
)
{
    outBoneAlpha = 1.0;

    if (BonePerVertex == 0)
    {
        outWorldPos = mul(float4(i.position0.xyz, 1.0), World).xyz; // Rigid transform via c124..c126
    }
    else if (BonePerVertex == 1)
    {
        int    boneIdx  = i.blendindices.x * 2;                     // Safe even bone index
        float4 boneQuat = WorldBones[boneIdx];
        float4 boneOff  = WorldBones[boneIdx + 1];
        outWorldPos     = QuaternionRotateVector(boneQuat, i.position0.xyz) + boneOff.xyz;
        outBoneAlpha    = boneOff.w;
    }
    else
    {
        int2   boneIdx = i.blendindices.xy * 2;                     // Safe even bone pair
        float4 q0      = WorldBones[boneIdx.x];
        float4 off0    = WorldBones[boneIdx.x + 1];
        float4 q1      = WorldBones[boneIdx.y];
        float4 off1    = WorldBones[boneIdx.y + 1];
        float3 wp0     = QuaternionRotateVector(q0, i.position0.xyz) + off0.xyz;
        float3 wp1     = QuaternionRotateVector(q1, i.position1.xyz) + off1.xyz;
        outWorldPos    = wp0 * i.blendweight.x + wp1 * i.blendweight.y;
        outBoneAlpha   = off0.w * i.blendweight.x + off1.w * i.blendweight.y;
    }
}

// ============================================================================
// Vertex Shaders (Zero Normal/Lighting Math; Pre-Multiplied Colors)
// ============================================================================

VSOutputDefault VS_DefaultW3D(VSInputDefault i, uniform int BonePerVertex)
{
    VSOutputDefault Out;
    float3 worldPos;
    float  boneAlpha;
    TransformDefaultPosition(i, BonePerVertex, worldPos, boneAlpha);

    float4 worldPos4 = float4(worldPos, 1.0);
    Out.Position     = mul(worldPos4, ViewProjection);
    Out.WorldPE      = worldPos - EyePosition;

    // House color tint & pulse modulation
    float3 vtxRgb = i.color0.rgb;
    if (HasRecolorColors && UseRecolorColors)
    {
        vtxRgb = dot(vtxRgb, COMMON_LUMA_WEIGHT) * lerp(RecolorColor, float3(1.0, 1.0, 1.0), DEFAULTW3D_RECOLOR_DESAT);
        if (HouseColorPulse)
        {
            vtxRgb *= (sin(Time * DEFAULTW3D_PULSE_FREQ) + DEFAULTW3D_PULSE_BIAS);
        }
    }

    // Route boneAlpha to RGB in Additive mode (matching official DefaultW3D.fxh), else to Alpha
    float outAlpha = Opacity * OpacityOverride * i.color0.a;
    if (BlendMode == DEFAULTW3D_BLEND_ADDITIVE)
    {
        vtxRgb *= boneAlpha;
    }
    else
    {
        outAlpha *= boneAlpha;
    }

    // Pre-multiply colors in VS so PS only adds lighting directly
    float3 emissiveAmb    = (ColorEmissive * EmissiveHDRMultipler + AmbientLightColor * ColorAmbient) * vtxRgb;
    Out.EmissiveAmb_Alpha = float4(emissiveAmb, outAlpha);
    Out.DiffTint          = ColorDiffuse * vtxRgb;

    // Primary UV0 mapping (Direct / ScaleMove / Video)
    float2 uv0 = i.texcoord0.xy;
    if (TexCoordMapper_0 == UVMAP_SCALEMOVE)
    {
        uv0 = uv0 * TexCoordTransform_0.xy + Time * TexCoordTransform_0.zw;
    }
    else if (TexCoordMapper_0 == UVMAP_VIDEO)
    {
        uv0 += CalculateVideoTextureOffset(TextureAnimation_FPS_NumPerRow_LastFrame_FrameOffset_0);
    }

    // Secondary UV1 mapping (optional UseWorldCords + Direct / ScaleMove)
    float2 uv1 = (UseWorldCords) ? (worldPos.xy) : (i.texcoord1.xy);
    if (TexCoordMapper_1 == UVMAP_SCALEMOVE)
    {
        uv1 = uv1 * TexCoordTransform_1.xy + Time * TexCoordTransform_1.zw;
    }
    Out.BaseAndSecUV = float4(uv0, uv1);

#if !defined(DEFAULTW3D_NO_CAST_SHADOWS)
    float3 cloudSrgb    = tex2Dlod(CloudTextureSampler, float4(GetCloudUV(worldPos4), 0.0, 0.0)).rgb;
    float  cloudLuma    = dot(cloudSrgb * cloudSrgb, COMMON_LUMA_WEIGHT);
    float4 shadowClip   = mul(worldPos4, ShadowMapWorldToShadow);
    Out.ShadowUVZ_Cloud = float4(shadowClip.xyz / shadowClip.w, cloudLuma);
#endif
    return Out;
}

#if !defined(DEFAULTW3D_NO_CAST_SHADOWS)
// ShadowMap / DepthMap Vertex Shader (vs_2_0)
VSOutputDefaultShadow VS_DefaultShadow(VSInputDefault i, uniform int BonePerVertex)
{
    VSOutputDefaultShadow Out;
    if (!DepthWriteEnable || (BlendMode == DEFAULTW3D_BLEND_ADDITIVE))
    {
        Out.Position = float4(0.0, 0.0, -2.0, 1.0);                 // Skip additive or non-depth-writing meshes
        Out.BaseUV   = float2(0.0, 0.0);
        Out.ClipZW   = float2(0.0, 1.0);
        Out.Opacity  = 0.0;
        return Out;
    }

    float3 worldPos;
    float  boneAlpha;
    TransformDefaultPosition(i, BonePerVertex, worldPos, boneAlpha);

    float4 clipPos = mul(float4(worldPos, 1.0), ViewProjection);
    float2 uv0     = i.texcoord0.xy * TexCoordTransform_0.xy + Time * TexCoordTransform_0.zw;
    uv0           += CalculateVideoTextureOffset(TextureAnimation_FPS_NumPerRow_LastFrame_FrameOffset_0);

    Out.Position = clipPos;
    Out.BaseUV   = uv0;
    Out.ClipZW   = clipPos.zw;
    Out.Opacity  = Opacity * OpacityOverride * i.color0.a * boneAlpha;
    return Out;
}
#endif

// ============================================================================
// Pixel Shaders (PS Flat Facet Normal, R.L Specular, Cloud+PCF, Emissive Fast Path)
// ============================================================================

// Evaluates signed EdgeFadeOut from camera-facing flat normal and viewDir
float EvaluateDefaultEdgeFade(float3 flatN, float3 viewDir)
{
    float edgeAlpha = (EdgeFadeOut < 0.0) ? (1.0) : (0.0);
    float edgeSharp = abs(EdgeFadeOut);
    float fresnel   = smoothstep(0.0, 1.0, abs(dot(viewDir, flatN)) / edgeSharp);
    return lerp(edgeAlpha, 1.0, fresnel);
}

// Applies official DefaultW3D specular/texture mixing order and PS AlphaTest clip
void ApplyDefaultW3DTexturesAndClip(inout float4 color, float3 specColor, float4 baseAndSecUV, uniform int numTextures)
{
    if ((numTextures < 2) || (SecondaryTextureBlendMode != SECTEX_SPECULARALPHA))
    {
        color.rgb += specColor;
    }

    if (numTextures >= 1)
    {
        float4 tex0 = tex2D(Texture_0Sampler, baseAndSecUV.xy);
        tex0.rgb   *= tex0.rgb;                                     // Gamma 2.0 linearization
        color      *= tex0;
    }

    if (numTextures >= 2)
    {
        float4 tex1 = tex2D(Texture_1Sampler, baseAndSecUV.zw);
        tex1.rgb   *= tex1.rgb;                                     // Gamma 2.0 linearization

        if (SecondaryTextureBlendMode == SECTEX_MODULATE)
        {
            color.rgb *= tex1.rgb;
        }
        else if (SecondaryTextureBlendMode == SECTEX_MODULATE2X)
        {
            color.rgb *= (tex1.rgb * 2.0);
        }
        else if (SecondaryTextureBlendMode == SECTEX_ALPHABLEND)
        {
            color.rgb = lerp(color.rgb, tex1.rgb, color.a);
        }
        else if (SecondaryTextureBlendMode == SECTEX_SPECULARALPHA)
        {
            color.rgb += specColor * color.a;
        }
    }

    if (AlphaTestEnable)
    {
        clip(color.a - COMMON_ALPHA_CUTOUT_REF);                    // PS cutout for FP16 FrameRenderTarget
    }
}

#if !defined(DEFAULTW3D_NO_CAST_SHADOWS)
// Pure Emissive + Ambient fast PS (selected when dot(64, ColorDiffuse + ColorSpecular) < 1)
float4 PS_DefaultW3D_Emissive(VSOutputDefault i, uniform int numTextures) : COLOR
{
    float4 color = i.EmissiveAmb_Alpha;

    if (abs(EdgeFadeOut) > DEFAULTW3D_EDGE_MIN_SHARPNESS)
    {
        float3 viewDir = normalize(-i.WorldPE);
        float3 flatN   = normalize(cross(ddy(i.WorldPE), ddx(i.WorldPE)));
        if (dot(flatN, viewDir) < 0.0)
        {
            flatN = -flatN;
        }
        float edgeFade = EvaluateDefaultEdgeFade(flatN, viewDir);
        if (BlendMode == DEFAULTW3D_BLEND_ADDITIVE)
        {
            color.rgb *= edgeFade;
        }
        else
        {
            color.a *= edgeFade;
        }
    }

    ApplyDefaultW3DTexturesAndClip(color, float3(0.0, 0.0, 0.0), i.BaseAndSecUV, numTextures);
    return float4(max(color.rgb, 0.0), saturate(color.a));
}
#endif

// Full PS-Lit Forward Pixel Shader (ddx/ddy flat normal, R.L parabolic specular, zero PointLights, zero Shroud)
float4 PS_DefaultW3D_Lit(VSOutputDefault i, uniform int numTextures) : COLOR
{
    float3 viewDir = normalize(-i.WorldPE);
    float3 flatN   = normalize(cross(ddy(i.WorldPE), ddx(i.WorldPE)));
    if (dot(flatN, viewDir) < 0.0)
    {
        flatN = -flatN;
    }

#if defined(DEFAULTW3D_NO_CAST_SHADOWS)
    float3 sunDir   = float3(0.0, 0.0, 1.0);                        // Overhead sun, zero cloud/shadow
    float3 sunColor = DirectionalLight[0].Color;
#else
    float3 sunDir    = DirectionalLight[0].Direction;
    float  shadowVis = (HasShadow)
                     ? TrilinearShadowPCF(
                           ShadowMapSampler,
                           i.ShadowUVZ_Cloud.xyz,
                           Shadowmap_Zero_Zero_OneOverMapSize_OneOverMapSize,
                           DEFAULTW3D_SHADOW_BIAS_OBJECT
                       )
                     : (1.0);
    float3 sunColor  = DirectionalLight[0].Color * (i.ShadowUVZ_Cloud.w * shadowVis);
#endif

    float  sunNdotL   = dot(flatN, sunDir);
    float3 accentFill = 0.5 * (
        DirectionalLight[1].Color * (dot(flatN, DirectionalLight[1].Direction) * 0.5 + 0.5) +
        DirectionalLight[2].Color * (dot(flatN, DirectionalLight[2].Direction) * 0.5 + 0.5)
    );
    float3 diffLight = sunColor * saturate(sunNdotL) + accentFill;

    // Reflection-vector parabolic specular fitted to Shininess (smooth across glass edges)
    float3 reflectDir = reflect(-viewDir, flatN);
    float  specOOA    = max(1.0, Shininess * 0.25);
    float  specLobe   = saturate(dot(reflectDir, sunDir) * specOOA + 1.0 - specOOA);
    float3 specColor  = (sunNdotL > 0.0)
                      ? (sunColor * (specLobe * specLobe) * ColorSpecular)
                      : float3(0.0, 0.0, 0.0);

    float4 color = float4(i.EmissiveAmb_Alpha.rgb + diffLight * i.DiffTint, i.EmissiveAmb_Alpha.a);

    if (abs(EdgeFadeOut) > DEFAULTW3D_EDGE_MIN_SHARPNESS)
    {
        float edgeFade = EvaluateDefaultEdgeFade(flatN, viewDir);
        if (BlendMode == DEFAULTW3D_BLEND_ADDITIVE)
        {
            color.rgb *= edgeFade;
        }
        else
        {
            color.a *= edgeFade;
        }
    }

    ApplyDefaultW3DTexturesAndClip(color, specColor, i.BaseAndSecUV, numTextures);
    return float4(max(color.rgb, 0.0), saturate(color.a));
}

#if !defined(DEFAULTW3D_NO_CAST_SHADOWS)
// ShadowMap / DepthMap Pixel Shader (vs_2_0 / ps_2_0)
float4 PS_DefaultShadow(VSOutputDefaultShadow i, uniform int numTextures) : COLOR
{
    if (AlphaTestEnable || (BlendMode == DEFAULTW3D_BLEND_ALPHA))
    {
        float opacity = i.Opacity;
        if (numTextures >= 1)
        {
            opacity *= tex2D(Texture_0Sampler, i.BaseUV).a;
        }
        clip(opacity - COMMON_ALPHA_CUTOUT_REF);
    }
    return (i.ClipZW.x / i.ClipZW.y);
}
#endif

// ============================================================================
// Consolidated Shader Arrays & Expressions
// ============================================================================

VertexShader VS_DefaultW3D_Arr[3] = {
    compile vs_3_0 VS_DefaultW3D(0),
    compile vs_3_0 VS_DefaultW3D(1),
    compile vs_3_0 VS_DefaultW3D(2)
};

#if defined(DEFAULTW3D_NO_CAST_SHADOWS)
PixelShader PS_DefaultW3D_Arr[3] = {
    compile ps_3_0 PS_DefaultW3D_Lit(0),
    compile ps_3_0 PS_DefaultW3D_Lit(1),
    compile ps_3_0 PS_DefaultW3D_Lit(2)
};
#else
PixelShader PS_DefaultW3D_Arr[6] = {
    compile ps_3_0 PS_DefaultW3D_Lit(0),
    compile ps_3_0 PS_DefaultW3D_Lit(1),
    compile ps_3_0 PS_DefaultW3D_Lit(2),
    compile ps_3_0 PS_DefaultW3D_Emissive(0),
    compile ps_3_0 PS_DefaultW3D_Emissive(1),
    compile ps_3_0 PS_DefaultW3D_Emissive(2)
};
#endif

int DefaultVSExpr()
{
    return clamp(NumJointsPerVertex, 0, 2);
}

int DefaultPSExpr()
{
#if defined(DEFAULTW3D_NO_CAST_SHADOWS)
    return clamp(NumTextures, 0, 2);
#else
    return clamp(NumTextures, 0, 2)
         + ((dot(float3(64.0, 64.0, 64.0), ColorDiffuse + ColorSpecular) < 1.0) ? (3) : (0));
#endif
}

#if !defined(DEFAULTW3D_NO_CAST_SHADOWS)
VertexShader VS_DefaultShadow_Arr[3] = {
    compile vs_2_0 VS_DefaultShadow(0),
    compile vs_2_0 VS_DefaultShadow(1),
    compile vs_2_0 VS_DefaultShadow(2)
};

PixelShader PS_DefaultShadow_Arr[2] = {
    compile ps_2_0 PS_DefaultShadow(0),
    compile ps_2_0 PS_DefaultShadow(1)
};

int ShadowVSExpr()
{
    return clamp(NumJointsPerVertex, 0, 2);
}

int ShadowPSExpr()
{
    return clamp(NumTextures, 0, 1);
}
#endif

// ============================================================================
// Techniques (Default MUST be Index 0; Empty 0-pass GBuffer prevents pollution)
// ============================================================================

technique Default
{
    pass P0
    <
        string ExpressionEvaluator = "DefaultW3D";
    >
    {
        VertexShader     = VS_DefaultW3D_Arr[ DefaultVSExpr() ];
        PixelShader      = PS_DefaultW3D_Arr[ DefaultPSExpr() ];
        ZEnable          = true;
        ZFunc            = 4;
        AlphaTestEnable  = false;
        ColorWriteEnable = 15;
        StencilEnable    = false;
    }
}

// Empty 0-pass GBuffer: DefaultW3D never writes to G-Buffer MRTs
technique GBuffer
{
}

technique LightPass
{
    pass P0
    <
        string ExpressionEvaluator = "DefaultW3D";
    >
    {
        VertexShader     = VS_DefaultW3D_Arr[ DefaultVSExpr() ];
        PixelShader      = PS_DefaultW3D_Arr[ DefaultPSExpr() ];
        ZEnable          = true;
        ZFunc            = 4;
        AlphaTestEnable  = false;
        ColorWriteEnable = 15;
        StencilEnable    = false;
    }
}

technique PropEmissive
{
    pass P0
    <
        string ExpressionEvaluator = "DefaultW3D";
    >
    {
        VertexShader     = VS_DefaultW3D_Arr[ DefaultVSExpr() ];
        PixelShader      = PS_DefaultW3D_Arr[ DefaultPSExpr() ];
        ZEnable          = true;
        ZFunc            = 4;
        AlphaTestEnable  = false;
        ColorWriteEnable = 15;
        StencilEnable    = false;
    }
}

technique Skip
{
}

#if !defined(DEFAULTW3D_NO_CAST_SHADOWS)
technique _CreateShadowMap
{
    pass P0
    {
        VertexShader     = VS_DefaultShadow_Arr[ ShadowVSExpr() ];
        PixelShader      = PS_DefaultShadow_Arr[ ShadowPSExpr() ];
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
        VertexShader     = VS_DefaultShadow_Arr[ ShadowVSExpr() ];
        PixelShader      = PS_DefaultShadow_Arr[ ShadowPSExpr() ];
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
#endif
