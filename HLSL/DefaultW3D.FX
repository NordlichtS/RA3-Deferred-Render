/* ============================================================================
DefaultW3D.FX — Unlit Emissive/Multi-Texture Forward Shader + GBuffer Skip
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  Zero-GBuffer-pollution unlit forward shader for blinking indicators and self-lit
  W3D effects (0-pass Skip {} in GBuffer; unlit Default in LightPass/Transparent/StaticSort).
- Completed:
  * Restored TexCoordMapper_0 (Direct/ScaleMove/Video), UseWorldCords, TexCoordMapper_1,
    NumTextures (0..2), SecondaryTextureBlendMode (0..3), HouseColorPulse, and signed EdgeFadeOut.
  * Removed sunlight/shadows/clouds/fog; folded ColorDiffuse into unlit emissive; passed
    Color_Opacity via TEXCOORD (avoiding COLOR0 [0,1] clamping); outputs linear HDR.
- Planned:
  * Verify in-game blinking lights, video-frame UV animation, and SecondaryTextureBlendMode.
- Caveats:
  * Shared source for DefaultW3DNoFogNoCloud.FX (#define DEFAULTW3D_NO_CAST_SHADOWS).
  * MUST preserve EA typos: EmissiveHDRMultipler (no 'i') and UseWorldCords (one 'o').
  * Skip-list constants (OpacityOverride etc.) must not be used in pass states/preshaders.
============================================================================ */

#include "COMMON.FXH"

// ============================================================================
// Centralized Magic Constants (dyadic / UNORM-aligned)
// ============================================================================

static const float DEFAULTW3D_RECOLOR_DESAT      = 0.25;            // Exact 1/4 white blend for DefaultW3D house color
static const float DEFAULTW3D_PULSE_FREQ         = 2.0;             // HouseColorPulse sine frequency (rad/s)
static const float DEFAULTW3D_PULSE_BIAS         = 1.2;             // HouseColorPulse DC offset (>1 to prevent full blackout)
static const float DEFAULTW3D_EDGE_MIN_SHARPNESS = 1.0 / 128.0;     // Threshold below which EdgeFadeOut disables Fresnel fade

static const int   DEFAULTW3D_BLEND_OPAQUE       = 0;               // BlendMode: opaque
static const int   DEFAULTW3D_BLEND_ALPHA        = 1;               // BlendMode: alpha
static const int   DEFAULTW3D_BLEND_ADDITIVE     = 2;               // BlendMode: additive

static const int   SECTEX_MODULATE               = 0;               // SecondaryTextureBlendMode: color *= tex1
static const int   SECTEX_MODULATE2X             = 1;               // SecondaryTextureBlendMode: color *= tex1 * 2
static const int   SECTEX_ALPHABLEND             = 2;               // SecondaryTextureBlendMode: lerp(color, tex1, color.a)
static const int   SECTEX_SPECULARALPHA          = 3;               // SecondaryTextureBlendMode: specular alpha (no-op unlit)

static const int   UVMAP_DIRECT                  = 0;               // TexCoordMapper: direct UV pass-through
static const int   UVMAP_SCALEMOVE               = 1;               // TexCoordMapper: uv * xy + Time * zw
static const int   UVMAP_VIDEO                   = 2;               // TexCoordMapper_0: flipbook video animation

// ============================================================================
// Material Parameters & Samplers (Exact EA Spellings Preserved; Zero Anisotropy)
// ============================================================================

float3 ColorDiffuse
<   string UIName = "Diffuse Material Color";
    string UIWidget = "Color"; > = float3(1.0, 1.0, 1.0);

float3 ColorSpecular
<   string UIName = "Specular Material Color";
    string UIWidget = "Color"; > = float3(0.0, 0.0, 0.0);

float  Shininess
<   string UIName = "Specular Shininess";
    string UIWidget = "Slider";
    float  UIMax = 100.0; > = 1.0;

float3 ColorEmissive
<   string UIName = "Emissive Material Color";
    string UIWidget = "Color"; > = float3(0.0, 0.0, 0.0);

float  EmissiveHDRMultipler
<   string UIName = "Emissive HDR Multiplier";
    string UIWidget = "Slider";
    float  UIMax = 200.0; > = 1.0;

float  Opacity
<   string UIName = "Opacity";
    string UIWidget = "Slider"; > = 1.0;

float  EdgeFadeOut
<   string UIName = "Edge fade out";
    string UIWidget = "Slider"; > = 0.0;

int    NumTextures
<   string UIName = "Number of textures to use";
    int    UIMin = 0;
    int    UIMax = 2; > = 1;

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

texture Texture_1 < string UIName = "Secondary Texture"; >;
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

bool   UseRecolorColors          < string UIName = "Allow House Color"; >              = false;
bool   HouseColorPulse           < string UIName = "House Color Pulse Enable"; >       = false;
bool   UseWorldCords             < string UIName = "World UV Enable"; >                = false;
bool   DepthWriteEnable          < string UIName = "Depth Write Enable"; >             = true;
bool   AlphaTestEnable           < string UIName = "Alpha Test Enable"; >              = false;
bool   CullingEnable             < string UIName = "Culling Enable"; >                 = true;
int    BlendMode                 < string UIName = "Blend mode (0: opaque, 1: alpha, 2: additive)"; int UIMin = 0; int UIMax = 2; > = 0;
int    SecondaryTextureBlendMode < string UIName = "Sec tex func (0: mul, 1: mul2x, 2: alph, 3: specularAlph)"; int UIMin = 0; int UIMax = 3; > = 0;

int    TexCoordMapper_0          < string UIName = "TexMapper0 (0: direct, 1: scl/move, 2: video)"; int UIMin = 0; int UIMax = 2; > = 0;
float4 TexCoordTransform_0       < string UIName = "UV0 Scl/Move"; string UIWidget = "Spinner"; int UIMin = -1000; int UIMax = 1000; > = float4(1.0, 1.0, 0.0, 0.0);
float4 TextureAnimation_FPS_NumPerRow_LastFrame_FrameOffset_0
<   string UIName = "UV0 Video Tex";
    string UIWidget = "Spinner";
    float4 UIMin = float4(-100.0, 1.0, 1.0, 0.0);
    float4 UIMax = float4(100.0, 32.0, 1024.0, 1024.0); > = float4(0.0, 1.0, 1.0, 0.0);

int    TexCoordMapper_1          < string UIName = "TexMapper1 (0: direct, 1: scl/move)"; int UIMin = 0; int UIMax = 1; > = 0;
float4 TexCoordTransform_1       < string UIName = "UV1 Scl/Move"; string UIWidget = "Spinner"; int UIMin = -1000; int UIMax = 1000; > = float4(1.0, 1.0, 0.0, 0.0);

// ============================================================================
// Pure Math, Skinning & Video Flipbook Helpers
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

// ============================================================================
// Vertex Structures & 0/1/2-Bone Skinning
// ============================================================================

struct VSInputDefault
{
    float4 position0    : POSITION0;
    float4 position1    : POSITION1;
    float4 normal0      : NORMAL0;
    float4 normal1      : NORMAL1;
    int4   blendindices : BLENDINDICES;
    float4 blendweight  : BLENDWEIGHT;
    float4 texcoord0    : TEXCOORD0;
    float4 texcoord1    : TEXCOORD1;
    float4 color0       : COLOR0;
};

struct VSOutputDefault
{
    float4 Position          : POSITION;
    float4 Color_Opacity     : TEXCOORD0;
    float4 BaseAndSecUV      : TEXCOORD1;
    float  SignedFresnel     : TEXCOORD2;
};

struct VSOutputDefaultShadow
{
    float4 Position  : POSITION;
    float2 BaseUV    : TEXCOORD0;
    float2 ClipZW    : TEXCOORD1;
    float  Opacity   : TEXCOORD2;
};

// Transforms DefaultW3D vertex across 0/1/2 bones using even-indexed WorldBones
void TransformDefaultVertex(
    VSInputDefault i,
    uniform int    BonePerVertex,
    uniform bool   needNormal,
    out float3     outWorldPos,
    out float3     outWorldN,
    out float      outBoneAlpha
)
{
    outWorldN    = float3(0.0, 0.0, 1.0);
    outBoneAlpha = 1.0;

    if (BonePerVertex == 0)
    {
        outWorldPos = mul(float4(i.position0.xyz, 1.0), World).xyz; // Rigid transform via c124..c126
        if (needNormal)
        {
            outWorldN = mul(i.normal0.xyz, (float3x3)World);
        }
    }
    else if (BonePerVertex == 1)
    {
        int    boneIdx  = i.blendindices.x * 2; // Safe even bone index
        float4 boneQuat = WorldBones[boneIdx];
        float4 boneOff  = WorldBones[boneIdx + 1];
        outWorldPos     = QuaternionRotateVector(boneQuat, i.position0.xyz) + boneOff.xyz;
        outBoneAlpha    = boneOff.w;
        if (needNormal)
        {
            outWorldN = QuaternionRotateVector(boneQuat, i.normal0.xyz);
        }
    }
    else
    {
        int2   boneIdx = i.blendindices.xy * 2; // Safe even bone pair
        float4 q0      = WorldBones[boneIdx.x];
        float4 off0    = WorldBones[boneIdx.x + 1];
        float4 q1      = WorldBones[boneIdx.y];
        float4 off1    = WorldBones[boneIdx.y + 1];
        float3 wp0     = QuaternionRotateVector(q0, i.position0.xyz) + off0.xyz;
        float3 wp1     = QuaternionRotateVector(q1, i.position1.xyz) + off1.xyz;
        outWorldPos    = wp0 * i.blendweight.x + wp1 * i.blendweight.y;
        outBoneAlpha   = off0.w * i.blendweight.x + off1.w * i.blendweight.y;
        if (needNormal)
        {
            float3 wn0 = QuaternionRotateVector(q0, i.normal0.xyz);
            float3 wn1 = QuaternionRotateVector(q1, i.normal1.xyz);
            outWorldN  = wn0 * i.blendweight.x + wn1 * i.blendweight.y;
        }
    }

    if (needNormal)
    {
        outWorldN = normalize(outWorldN);
    }
}

// ============================================================================
// Vertex Shaders (Unlit Forward Default, Shadow/Depth)
// ============================================================================

// Unlit Forward Default Vertex Shader (zero DirectionalLight/Cloud/Fog/PointLight; passes HDR Color_Opacity via TEXCOORD0)
VSOutputDefault VS_DefaultW3D(
    VSInputDefault i,
    uniform int    BonePerVertex,
    uniform int    texCoordMapper0,
    uniform int    texCoordMapper1,
    uniform bool   applyHouseColor
)
{
    VSOutputDefault Out;
    float3 worldPos;
    float3 worldN;
    float  boneAlpha;
    TransformDefaultVertex(i, BonePerVertex, true, worldPos, worldN, boneAlpha);

    float4 clipPos = mul(float4(worldPos, 1.0), ViewProjection);
    Out.Position = clipPos;

    // House color tint & pulse modulation
    float3 vtxRgb = i.color0.rgb;
    if (applyHouseColor)
    {
        vtxRgb *= lerp(RecolorColor, float3(1.0, 1.0, 1.0), DEFAULTW3D_RECOLOR_DESAT);
        if (HouseColorPulse)
        {
            vtxRgb *= (sin(Time * DEFAULTW3D_PULSE_FREQ) + DEFAULTW3D_PULSE_BIAS);
        }
    }

    // Merge ColorEmissive * EmissiveHDRMultipler + ColorDiffuse (drops ColorSpecular & AmbientLightColor * ColorAmbient)
    float3 unlitColor = (ColorEmissive * EmissiveHDRMultipler + ColorDiffuse) * vtxRgb;
    float  baseAlpha  = OpacityOverride * i.color0.a * boneAlpha;
    Out.Color_Opacity = float4(unlitColor, baseAlpha);              // Passed via TEXCOORD0 so HDR values > 1.0 are NOT clamped

    // Signed Fresnel factor for basicw3dMASK-style EdgeFadeOut (smooth zero-crossing across low-poly silhouettes)
    float3 worldEyeDir  = normalize(EyePosition - worldPos);
    float  edgeSharp    = abs(EdgeFadeOut);
    Out.SignedFresnel   = (edgeSharp > DEFAULTW3D_EDGE_MIN_SHARPNESS) ? (dot(worldEyeDir, worldN) / edgeSharp) : (1.0);

    // Primary UV0 mapping (Direct / ScaleMove / Video)
    float2 uv0 = i.texcoord0.xy;
    if (texCoordMapper0 == UVMAP_SCALEMOVE)
    {
        uv0 = uv0 * TexCoordTransform_0.xy + Time * TexCoordTransform_0.zw;
    }
    else if (texCoordMapper0 == UVMAP_VIDEO)
    {
        uv0 += CalculateVideoTextureOffset(TextureAnimation_FPS_NumPerRow_LastFrame_FrameOffset_0);
    }

    // Secondary UV1 mapping (optional UseWorldCords + Direct / ScaleMove)
    float2 uv1 = (UseWorldCords) ? (worldPos.xy) : (i.texcoord1.xy);
    if (texCoordMapper1 == UVMAP_SCALEMOVE)
    {
        uv1 = uv1 * TexCoordTransform_1.xy + Time * TexCoordTransform_1.zw;
    }

    Out.BaseAndSecUV = float4(uv0, uv1);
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
    float3 dummyN;
    float  boneAlpha;
    TransformDefaultVertex(i, BonePerVertex, false, worldPos, dummyN, boneAlpha);

    float4 clipPos = mul(float4(worldPos, 1.0), ViewProjection);
    float2 uv0             = i.texcoord0.xy * TexCoordTransform_0.xy + Time * TexCoordTransform_0.zw;
    uv0                   += CalculateVideoTextureOffset(TextureAnimation_FPS_NumPerRow_LastFrame_FrameOffset_0);

    Out.Position = clipPos;
    Out.BaseUV   = uv0;
    Out.ClipZW   = clipPos.zw;
    Out.Opacity  = Opacity * OpacityOverride * i.color0.a * boneAlpha;
    return Out;
}
#endif

// ============================================================================
// Pixel Shaders (Unlit Multi-Texture Forward, Shadow/Depth)
// ============================================================================

// Unlit Forward Pixel Shader (NumTextures 0/1/2, SecondaryTextureBlendMode 0..3, signed EdgeFadeOut, PS clip)
float4 PS_DefaultW3D(
    VSOutputDefault i,
    uniform int     numTextures,
    uniform int     secondaryBlendMode,
    uniform bool    enableAlphaTest
) : COLOR
{
    float4 color = i.Color_Opacity;

    // Signed EdgeFadeOut modulation (matches basicw3dMASK.fx: EdgeFadeOut < 0 keeps edge opaque; >= 0 fades edge out)
    float edgeAlpha = (EdgeFadeOut < 0.0) ? (1.0) : (0.0);
    float fresnel   = smoothstep(0.0, 1.0, abs(i.SignedFresnel));
    float edgeFade  = (abs(EdgeFadeOut) > DEFAULTW3D_EDGE_MIN_SHARPNESS) ? (lerp(edgeAlpha, Opacity, fresnel)) : (Opacity);
    if (BlendMode == DEFAULTW3D_BLEND_ADDITIVE)
    {
        color.rgb *= edgeFade;                                      // Additive mode modulates RGB emission by EdgeFadeOut/Opacity
    }
    else
    {
        color.a *= edgeFade;                                        // Opaque/Alpha modes modulate output alpha
    }

    // Primary texture (Gamma 2.0 linearization)
    if (numTextures >= 1)
    {
        float4 tex0 = tex2D(Texture_0Sampler, i.BaseAndSecUV.xy);
        tex0.rgb   *= tex0.rgb;                                     // Convert Texture_0 sRGB to linear space
        color      *= tex0;
    }

    // Secondary texture blend modes (matching RA3U_Shaders/DefaultW3D.fxh:704-720)
    if (numTextures >= 2)
    {
        float4 tex1 = tex2D(Texture_1Sampler, i.BaseAndSecUV.zw);
        tex1.rgb   *= tex1.rgb;                                     // Convert Texture_1 sRGB to linear space

        if (secondaryBlendMode == SECTEX_MODULATE)
        {
            color.rgb *= tex1.rgb;
        }
        else if (secondaryBlendMode == SECTEX_MODULATE2X)
        {
            color.rgb *= (tex1.rgb * 2.0);
        }
        else if (secondaryBlendMode == SECTEX_ALPHABLEND)
        {
            color.rgb = lerp(color.rgb, tex1.rgb, color.a);
        }
        else if (secondaryBlendMode == SECTEX_SPECULARALPHA)
        {
            color.rgb = color.rgb;                                  // Unlit mode omits directional specular; keep color.rgb
        }
    }

    if (enableAlphaTest)
    {
        clip(color.a - COMMON_ALPHA_CUTOUT_REF);                // PS cutout for FP16 FrameRenderTarget compatibility
    }

    return float4(max(color.rgb, 0.0), saturate(color.a));
}

#if !defined(DEFAULTW3D_NO_CAST_SHADOWS)
// ShadowMap / DepthMap Pixel Shader (vs_2_0 / ps_2_0)
float4 PS_DefaultShadow(VSOutputDefaultShadow i, uniform int numTextures, uniform bool enableAlphaTest) : COLOR
{
    if (enableAlphaTest)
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
// Shader Arrays & Techniques
// ============================================================================

#define VS_DW3D_BONES(m0, m1, hc) \
    compile vs_3_0 VS_DefaultW3D(0, m0, m1, hc), \
    compile vs_3_0 VS_DefaultW3D(1, m0, m1, hc), \
    compile vs_3_0 VS_DefaultW3D(2, m0, m1, hc)

#define VS_DW3D_MAP0(m1, hc) \
    VS_DW3D_BONES(UVMAP_DIRECT,    m1, hc), \
    VS_DW3D_BONES(UVMAP_SCALEMOVE, m1, hc), \
    VS_DW3D_BONES(UVMAP_VIDEO,     m1, hc)

#define VS_DW3D_MAP1(hc) \
    VS_DW3D_MAP0(UVMAP_DIRECT,    hc), \
    VS_DW3D_MAP0(UVMAP_SCALEMOVE, hc)

VertexShader VS_DefaultW3D_Arr[36] = {
    VS_DW3D_MAP1(false),
    VS_DW3D_MAP1(true)
};

#define PS_DW3D_NUMTEX(secBlend, alphaTest) \
    compile ps_3_0 PS_DefaultW3D(0, secBlend, alphaTest), \
    compile ps_3_0 PS_DefaultW3D(1, secBlend, alphaTest), \
    compile ps_3_0 PS_DefaultW3D(2, secBlend, alphaTest)

#define PS_DW3D_SECBLEND(alphaTest) \
    PS_DW3D_NUMTEX(SECTEX_MODULATE,      alphaTest), \
    PS_DW3D_NUMTEX(SECTEX_MODULATE2X,    alphaTest), \
    PS_DW3D_NUMTEX(SECTEX_ALPHABLEND,    alphaTest), \
    PS_DW3D_NUMTEX(SECTEX_SPECULARALPHA, alphaTest)

PixelShader PS_DefaultW3D_Arr[24] = {
    PS_DW3D_SECBLEND(false),
    PS_DW3D_SECBLEND(true)
};

int DefaultVSExpr()
{
    return clamp(NumJointsPerVertex, 0, 2)
         + clamp(TexCoordMapper_0, 0, 2) * 3
         + clamp(TexCoordMapper_1, 0, 1) * 9
         + ((HasRecolorColors && UseRecolorColors) ? (18) : (0));
}

int DefaultPSExpr()
{
    return clamp(NumTextures, 0, 2)
         + clamp(SecondaryTextureBlendMode, 0, 3) * 3
         + ((AlphaTestEnable) ? (12) : (0));
}

#if !defined(DEFAULTW3D_NO_CAST_SHADOWS)
VertexShader VS_DefaultShadow_Arr[3] = {
    compile vs_2_0 VS_DefaultShadow(0),
    compile vs_2_0 VS_DefaultShadow(1),
    compile vs_2_0 VS_DefaultShadow(2)
};

PixelShader PS_DefaultShadow_Arr[4] = {
    compile ps_2_0 PS_DefaultShadow(0, false),
    compile ps_2_0 PS_DefaultShadow(1, false),
    compile ps_2_0 PS_DefaultShadow(0, true),
    compile ps_2_0 PS_DefaultShadow(1, true)
};

int ShadowVSExpr()
{
    return clamp(NumJointsPerVertex, 0, 2);
}

int ShadowPSExpr()
{
    return clamp(NumTextures, 0, 1)
         + ((AlphaTestEnable || (BlendMode == DEFAULTW3D_BLEND_ALPHA)) ? (2) : (0));
}
#endif

// 0-Pass Skip technique for G-Buffer override (zero G-Buffer MRT pollution)
technique Skip
{
}

technique Default
{
    pass P0
    {
        VertexShader     = VS_DefaultW3D_Arr[ DefaultVSExpr() ];
        PixelShader      = PS_DefaultW3D_Arr[ DefaultPSExpr() ];
        ZEnable          = true;
        ZFunc            = 4;
        ZWriteEnable     = (DepthWriteEnable);
        CullMode         = (CullingEnable ? 2 : 1);
        AlphaTestEnable  = false;
        // OpacityOverride is in the engine's D3DXCreateEffectEx skip list: it must never appear in pass state expressions or preshaders (fails to load with D3DERR_INVALIDCALL).
        AlphaBlendEnable = (BlendMode != 0);
        SrcBlend         = (BlendMode == 2 ? 2 : 5); // 2=ONE, 5=SRCALPHA
        DestBlend        = (BlendMode == 2 ? 2 : 6);                             // 2=ONE, 6=INVSRCALPHA
        ColorWriteEnable = 15;
        StencilEnable    = false;
    }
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
