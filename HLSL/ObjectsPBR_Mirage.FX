/* ============================================================================
ObjectsPBR_Mirage.FX — Community PBR Mirage Stealth (Zero Dither, VS Cull + Glow)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  Deferred PBR shader for Mirage stealth units matching ObjectsPBR.FX (MatID == 3)
  when fully opaque (OpacityOverride >= 0.985). Below 0.985, GBuffer and ShadowMap
  VS frustum-cull the entire draw (zero dither) and emit a simplified pure-emissive
  stealth glow in LightPass/PropEmissive (ZFunc = LESSEQUAL, no Stencil bit 2 write)
  and in forward Default (Transparent / WaterReflection).
- Completed:
  * Adapted from 326shaders/ObjectsPBR_Mirage.fx with zero IrradianceTexture/Shroud,
    added missing _CreateShadowMap, and simplified mirage edge glow using
    GetFacetFresnelCheap() + trig-free triangle breathing + scrolling StealthMaskTexture.
  * MaxLocalLights = 0 and StencilEnable = false (Mirage does not capture point
    lights itself; opaque state receives TerrainPointLightOverlay without blocking
    ground lights behind stealthed draws).
- Planned:
  * Tune glow intensity/opacity curves against PostFX_Bloom in-game.
- Caveats:
  * Never declare ShroudTexture; never add Anisotropic samplers or _M/_L techniques.
  * Never reference OpacityOverride / RecolorColor / TintColor / etc. in pass
    RenderState or shader-array selector expressions (GT-42 / pSkipConstants).
  * Slot [2] (2-bone soft skinning) intentionally omits TANGENT0/BINORMAL0 references.
============================================================================ */

#define SPECIAL_SAS_HEADER
#include "COMMON.FXH"

#define DEFERRED_NEED_GBUFFER_READ
#include "DeferredUtil.fxh"

// ============================================================================
// Global SAS Header (No RenderBin; Mirage does not capture PointLight[8])
// ============================================================================

int _SasGlobal : SasGlobal
<
    string UIWidget = "None";
    int3   SasVersion = int3(1, 0, 0);
    int    MaxSupportedInstancingMode = 1;
    int    MaxLocalLights = 0;
> = 0;

// ============================================================================
// Compile-Time Constants (no constant register slots consumed)
// ============================================================================

static const float  MIRAGE_OPAQUE_THRESHOLD  = 0.985;                  // Below this, VS excludes draw from GBuffer & ShadowMap
static const float  PBR_SPEC_PEAK_SRGB_SCALE = 0.35;                   // Matches ObjectsPBR.FX parabolic lobe scale
static const float  PBR_DIELECTRIC_F0_SRGB   = 0.5;                    // Smooth dielectric sRGB F0
static const float3 PBR_RGB_AVG_WEIGHT       = float3(5, 6, 5) / 16.0; // Equal-weight sRGB luma F0

// ============================================================================
// Material Globals & Samplers (Zero Anisotropy, MipMapLodBias = -1.0)
// ============================================================================

texture DiffuseTexture < string UIName = "DiffuseTexture"; string ResourceMapType = "Normal"; string TextureColorSpace = "Linear"; >;
sampler2D DiffuseTextureSampler < string Texture = "DiffuseTexture"; > = sampler_state
{
    Texture       = <DiffuseTexture>;
    MinFilter     = 2;
    MagFilter     = 2;
    MipFilter     = 2;
    MipMapLodBias = -1.0;
    AddressU      = 1;
    AddressV      = 1;
};

texture NormalMap < string UIName = "NormalMap"; string ResourceMapType = "Normal"; >;
sampler2D NormalMapSampler < string Texture = "NormalMap"; > = sampler_state
{
    Texture       = <NormalMap>;
    MinFilter     = 2;
    MagFilter     = 2;
    MipFilter     = 2;
    MipMapLodBias = -1.0;
    AddressU      = 1;
    AddressV      = 1;
};

texture SpecMap < string UIName = "SpecMap"; string ResourceMapType = "Normal"; string TextureColorSpace = "Linear"; >;
sampler2D SpecMapSampler < string Texture = "SpecMap"; > = sampler_state
{
    Texture       = <SpecMap>;
    MinFilter     = 2;
    MagFilter     = 2;
    MipFilter     = 2;
    MipMapLodBias = -1.0;
    AddressU      = 1;
    AddressV      = 1;
};

texture StealthMaskTexture < string UIName = "StealthMaskTexture"; string ResourceMapType = "Normal"; string TextureColorSpace = "Linear"; >;
sampler2D StealthMaskTextureSampler < string Texture = "StealthMaskTexture"; > = sampler_state
{
    Texture       = <StealthMaskTexture>;
    MinFilter     = 2;
    MagFilter     = 2;
    MipFilter     = 2;
    MipMapLodBias = -1.0;
    AddressU      = 1;
    AddressV      = 1;
};

float NormalStrength
<
    string UIName   = "NormalStrength";
    string UIWidget = "Slider";
    float  UIMin    = -8.0;
    float  UIMax    = 8.0;
    float  UIStep   = 0.1;
> = 1.4;

float MinRoughness
<
    string UIName   = "MinRoughness";
    string UIWidget = "Slider";
    float  UIMin    = 0.0;
    float  UIMax    = 0.50;
    float  UIStep   = 0.01;
> = 0.2;

float EmissiveMultiplier
<
    string UIName   = "EmissiveMultiplier";
    string UIWidget = "Slider";
    float  UIMin    = -32.0;
    float  UIMax    = 32.0;
    float  UIStep   = 0.1;
> = 20.0;

float4 EdgeColor1
<
    string UIName   = "EdgeColor1";
    string UIWidget = "Color";
> = float4(0.1, 0.6, 1.0, 0.6);

float4 EdgeColor2
<
    string UIName   = "EdgeColor2";
    string UIWidget = "Color";
> = float4(0.1, 0.4, 1.0, 0.4);

float EdgeColorTransitionInterval
<
    string UIName = "EdgeColorTransitionInterval";
    float  UIMin  = 0.05;
    float  UIMax  = 16.0;
> = 1.5;

float4 MaskTexCoordTransform
<
    string UIName   = "MaskTexCoordTransform(SclXY/MoveZW)";
    string UIWidget = "Spinner";
    float  UIMin    = -10.0;
    float  UIMax    = 10.0;
> = float4(1.0, 1.0, 0.0, 0.0);

bool DepthWriteEnable < string UIName = "DepthWriteEnable"; > = true;
bool AlphaTestEnable  < string UIName = "AlphaTestEnable"; >  = false;
bool CullingEnable    < string UIName = "CullingEnable"; >    = true;

// Legacy W3X compatibility declarations (unused)
float ReflectionGamma   < string UIName = "ReflectionGamma(LegacyUnused)"; > = 1.3;
bool  UseSmoothSkinning < string UIName = "UseSmoothSkinning(LegacyUnused)"; > = false;
int   MipLevels         < string UIName = "MipLevels(LegacyUnused)"; int UIMin = 1; > = 8;

// ============================================================================
// Vertex Structures & 0/1/2-Bone Skinning (Slot [2] Has No Tangent Frame)
// ============================================================================

struct VSInputMirage
{
    float4 position0    : POSITION0;
    float4 position1    : POSITION1;
    float4 normal0      : NORMAL0;
    float4 normal1      : NORMAL1;
    float4 tangent0     : TANGENT0;
    float4 binormal0    : BINORMAL0;
    float4 blendindices : BLENDINDICES;
    float4 blendweight  : BLENDWEIGHT;
    float4 texcoord0    : TEXCOORD0;
    float4 color0       : COLOR0;
};

struct VSOutputMirageGBuffer
{
    float4 Position    : POSITION;
    float2 MainTexUV   : TEXCOORD0;
    float3 WorldPE     : TEXCOORD1;
    float3 WorldN      : TEXCOORD2;
    float3 WorldT      : TEXCOORD3;
    float3 WorldB      : TEXCOORD4;
    float2 ClipZW      : TEXCOORD5;
    float  VertexAlpha : COLOR0;
    float3 TintSrgb    : COLOR1;
};

struct VSOutputMirageGlow
{
    float4 Position    : POSITION;
    float4 MainTexUV   : TEXCOORD0; // xy: uv0, zw: scrolled StealthMaskTexture UV
    float3 WorldPE     : TEXCOORD1;
    float  VertexAlpha : COLOR0;
};

struct VSOutputMirageShadow
{
    float4 Position    : POSITION;
    float2 ClipZW      : TEXCOORD0;
    float2 MainTexUV   : TEXCOORD1;
    float  VertexAlpha : COLOR0;
};

// Transforms 0/1/2-bone vertex position, optional N/T/B tangent frame, and bone opacity
void TransformMirageVertex(
    VSInputMirage i,
    uniform int   BonePerVertex,
    uniform bool  computeTangentFrame,
    out float3    outWorldPos,
    out float3    outWorldN,
    out float3    outWorldT,
    out float3    outWorldB,
    out float     outAlpha
)
{
    outWorldN = float3(0, 0, 1);
    outWorldT = float3(0, 0, 0);
    outWorldB = float3(0, 0, 0);
    outAlpha  = i.color0.w;

    if (BonePerVertex == 0)
    {
        outWorldPos = mul(float4(i.position0.xyz, 1), World).xyz;
        if (computeTangentFrame)
        {
            outWorldN = mul(i.normal0.xyz,    (float3x3)World);
            outWorldT = -mul(i.tangent0.xyz,  (float3x3)World);
            outWorldB = -mul(i.binormal0.xyz, (float3x3)World);
        }
    }
    else if (BonePerVertex == 1)
    {
        int    boneIdx  = (int)floor(i.blendindices.x) * 2;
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
    else
    {
        int2   boneIdx = (int2)floor(i.blendindices.xy) * 2;
        float4 q0      = WorldBones[boneIdx.x];
        float4 off0    = WorldBones[boneIdx.x + 1];
        float4 q1      = WorldBones[boneIdx.y];
        float4 off1    = WorldBones[boneIdx.y + 1];
        float3 wp0     = QuaternionRotateVector(q0, i.position0.xyz) + off0.xyz;
        float3 wp1     = QuaternionRotateVector(q1, i.position1.xyz) + off1.xyz;
        outWorldPos    = wp0 * i.blendweight.x + wp1 * i.blendweight.y;
        outAlpha      *= off0.w * i.blendweight.x + off1.w * i.blendweight.y;
        if (computeTangentFrame)
        {
            float3 wn0 = QuaternionRotateVector(q0, i.normal0.xyz);
            float3 wn1 = QuaternionRotateVector(q1, i.normal1.xyz);
            outWorldN  = wn0 * i.blendweight.x + wn1 * i.blendweight.y;
            outWorldT  = 0;
            outWorldB  = 0;
        }
    }
}

// G-Buffer VS: immediately frustum-culls entire draw when OpacityOverride < 0.985 (zero dither)
VSOutputMirageGBuffer VS_Mirage_GBuffer(VSInputMirage i, uniform int BonePerVertex)
{
    VSOutputMirageGBuffer Out;
    if (OpacityOverride < MIRAGE_OPAQUE_THRESHOLD)
    {
        Out.Position    = float4(0, 0, -2, 1);
        Out.MainTexUV   = 0;
        Out.WorldPE     = 0;
        Out.WorldN      = float3(0, 0, 1);
        Out.WorldT      = 0;
        Out.WorldB      = 0;
        Out.ClipZW      = float2(0, 1);
        Out.VertexAlpha = 0;
        Out.TintSrgb    = 0;
        return Out;
    }

    float3 worldPos;
    float  vAlpha;
    TransformMirageVertex(i, BonePerVertex, true, worldPos, Out.WorldN, Out.WorldT, Out.WorldB, vAlpha);

    float4 clipPos  = mul(float4(worldPos, 1), ViewProjection);      // Bit-exact depth matching LightPass
    Out.Position    = clipPos;
    Out.ClipZW      = clipPos.zw;
    Out.MainTexUV   = i.texcoord0.xy;
    Out.WorldPE     = worldPos - EyePosition;
    Out.VertexAlpha = vAlpha;
    Out.TintSrgb    = sqrt(max(TintColor, 0.0)) * 0.5;
    return Out;
}

// Shared VS for LightPass, PropEmissive, and forward Default
VSOutputMirageGlow VS_Mirage_Glow(VSInputMirage i, uniform int BonePerVertex)
{
    VSOutputMirageGlow Out;
    float3 worldPos;
    float3 dummyN, dummyT, dummyB;
    float  vAlpha;
    TransformMirageVertex(i, BonePerVertex, false, worldPos, dummyN, dummyT, dummyB, vAlpha);

    Out.Position    = mul(float4(worldPos, 1), ViewProjection);      // Bit-exact depth matching GBuffer
    Out.MainTexUV   = float4(
        i.texcoord0.xy,
        i.texcoord0.xy * MaskTexCoordTransform.xy + frac(MaskTexCoordTransform.zw * Time)
    );
    Out.WorldPE     = worldPos - EyePosition;
    Out.VertexAlpha = vAlpha;
    return Out;
}

// ShadowMap VS: frustum-culls entire draw when stealthed (OpacityOverride < 0.985)
VSOutputMirageShadow VS_Mirage_Shadow(VSInputMirage i, uniform int BonePerVertex)
{
    VSOutputMirageShadow Out;
    if (OpacityOverride < MIRAGE_OPAQUE_THRESHOLD)
    {
        Out.Position    = float4(0, 0, -2, 1);
        Out.ClipZW      = float2(0, 1);
        Out.MainTexUV   = 0;
        Out.VertexAlpha = 0;
        return Out;
    }

    float3 worldPos;
    float3 dummyN, dummyT, dummyB;
    float  vAlpha;
    TransformMirageVertex(i, BonePerVertex, false, worldPos, dummyN, dummyT, dummyB, vAlpha);

    Out.Position    = mul(float4(worldPos, 1), ViewProjection);
    Out.ClipZW      = Out.Position.zw;
    Out.MainTexUV   = i.texcoord0.xy;
    Out.VertexAlpha = vAlpha;
    return Out;
}

// ============================================================================
// Simplified Mirage Glow Helper & Pixel Shaders
// ============================================================================

// Computes simplified pure-emissive Mirage stealth glow (must run outside divergent branches)
float4 EvaluateMirageGlow(float2 maskUV, float3 worldPE, float vAlpha)
{
    float  pulseT  = abs(frac(Time / max(EdgeColorTransitionInterval, 1.0 / 64.0)) * 2.0 - 1.0);
    float4 edgeCol = lerp(
        float4(EdgeColor1.rgb * EdgeColor1.rgb, EdgeColor1.a),
        float4(EdgeColor2.rgb * EdgeColor2.rgb, EdgeColor2.a),
        pulseT
    );
    float  fresnel = GetFacetFresnelCheap(worldPE);
    float  maskLin = tex2D(StealthMaskTextureSampler, maskUV).r;
    maskLin       *= maskLin;                                        // Gamma 2.0 linear
    float3 glowRgb = (edgeCol.rgb * (1.0 + fresnel * 3.0) + maskLin) * TintColor;
    float  glowA   = saturate((edgeCol.a * (1.0 + fresnel * 2.0) + maskLin) * max(0.2, vAlpha) * saturate(OpacityOverride * 8.0 - 0.5));
    return float4(clamp(glowRgb, 0.0, OBJ_PLIGHT_HDR_MAX), glowA);
}

// Pure-emissive translucent Default PS (Transparent queue & WaterReflection; zero sunlight)
float4 PS_Mirage_Default(VSOutputMirageGlow i) : COLOR
{
    return EvaluateMirageGlow(i.MainTexUV.zw, i.WorldPE, i.VertexAlpha);
}

// Standard ObjectsPBR G-Buffer PS (MatID == 3, zero dither, cutout only when AlphaTestEnable)
GBufferMRTOut PS_Mirage_GBuffer(VSOutputMirageGBuffer i)
{
    float  ndcDepth = i.ClipZW.x / i.ClipZW.y;
    float4 dif      = tex2D(DiffuseTextureSampler, i.MainTexUV);
    if (AlphaTestEnable)
    {
        clip(dif.a * i.VertexAlpha - COMMON_ALPHA_CUTOUT_REF);
    }

    float4 spm      = tex2D(SpecMapSampler, i.MainTexUV);
    float4 nrm      = tex2D(NormalMapSampler, i.MainTexUV);
    float3 baseSrgb = dif.rgb * lerp(1, GetFactionColorSafe() * OBJ_FACTION_COLOR_BOOST, spm.b);

    float2 nxy         = DecodeNormalMapXY(nrm.xy);
    float3 worldNormal = i.WorldN + (nxy.x * i.WorldB + nxy.y * i.WorldT) * NormalStrength;

    float perceptualRoughness = lerp(1.0, MinRoughness, spm.r);
    float linearRoughness     = perceptualRoughness * perceptualRoughness;
    float metalness           = spm.g;

    float baseSpecSrgb  = PBR_SPEC_PEAK_SRGB_SCALE / linearRoughness;
    float smoothness    = 1.0 - perceptualRoughness;
    float dielectricF0  = PBR_DIELECTRIC_F0_SRGB * smoothness;
    float metalLumaSrgb = saturate(dot(baseSrgb, PBR_RGB_AVG_WEIGHT));
    float specularity   = baseSpecSrgb * lerp(dielectricF0, metalLumaSrgb, metalness);

    return EncodeGBufferStandard(
        baseSrgb, i.TintSrgb, worldNormal, specularity, metalness, linearRoughness, EncodeGBufferMatID(COMMON_MATID_COMMUNITY_PBR), ndcDepth
    );
}

// Deferred LightPass/PropEmissive PS: stealth glow (< 0.985) or opaque PBR emissive (>= 0.985), zero PointLights
float4 PS_Mirage_LightPass(VSOutputMirageGlow i, float2 vpos : VPOS) : COLOR
{
    // Unconditional gradient/sample calls outside divergent branch
    float4 mirage = EvaluateMirageGlow(i.MainTexUV.zw, i.WorldPE, i.VertexAlpha);
    float  spmA   = tex2D(SpecMapSampler, i.MainTexUV.xy).a;

    if (OpacityOverride < MIRAGE_OPAQUE_THRESHOLD)
    {
        return float4(mirage.rgb * mirage.a, 1.0);
    }

    if (EmissiveMultiplier != 0.0)
    {
        float2 uv              = (vpos + 0.5) / FrameBufferSize;
        float4 rt0             = tex2Dlod(GBuffer0Sampler, float4(uv, 0.0, 0.0));
        float3 baseColorLinear = DecodeGBufferAlbedoLinear(rt0);
        float  emissiveMask    = ((EmissiveMultiplier < 0.0) ? (1.0 - spmA) : (spmA));
        return float4(clamp(baseColorLinear * (emissiveMask * abs(EmissiveMultiplier)), 0.0, OBJ_PLIGHT_HDR_MAX), 1.0);
    }

    return float4(0, 0, 0, 0);
}

float4 PS_Mirage_ShadowOpaque(VSOutputMirageShadow i) : COLOR
{
    return (i.ClipZW.x / i.ClipZW.y);
}

float4 PS_Mirage_ShadowCutout(VSOutputMirageShadow i) : COLOR
{
    clip(tex2D(DiffuseTextureSampler, i.MainTexUV).a * i.VertexAlpha - COMMON_ALPHA_CUTOUT_REF);
    return (i.ClipZW.x / i.ClipZW.y);
}

// ============================================================================
// Shader Arrays & Techniques (Default MUST be Index 0)
// ============================================================================

int Mirage_VSchooserExpr()
{
    return clamp(NumJointsPerVertex, 0, 2);
}

int Mirage_AlphaTestExpr()
{
    return ((AlphaTestEnable) ? (1) : (0));
}

VertexShader VS_MirageGBuffer_Arr[3] = {
    compile vs_3_0 VS_Mirage_GBuffer(0),
    compile vs_3_0 VS_Mirage_GBuffer(1),
    compile vs_3_0 VS_Mirage_GBuffer(2)
};

VertexShader VS_MirageGlow_Arr[3] = {
    compile vs_3_0 VS_Mirage_Glow(0),
    compile vs_3_0 VS_Mirage_Glow(1),
    compile vs_3_0 VS_Mirage_Glow(2)
};

VertexShader VS_MirageShadow_Arr[3] = {
    compile vs_2_0 VS_Mirage_Shadow(0),
    compile vs_2_0 VS_Mirage_Shadow(1),
    compile vs_2_0 VS_Mirage_Shadow(2)
};

PixelShader PS_MirageShadow_Arr[2] = {
    compile ps_2_0 PS_Mirage_ShadowOpaque(),
    compile ps_2_0 PS_Mirage_ShadowCutout()
};

technique Default
{
    pass p0
    {
        VertexShader     = VS_MirageGlow_Arr[ Mirage_VSchooserExpr() ];
        PixelShader      = compile ps_3_0 PS_Mirage_Default();
        FillMode         = SOLID;
        ZEnable          = true;
        ZFunc            = 4;
        ZWriteEnable     = false;
        CullMode         = (CullingEnable ? 2 : 1);
        AlphaTestEnable  = false;
        AlphaBlendEnable = true;
        SrcBlend         = 5;
        DestBlend        = 6;
        ColorWriteEnable = 15;
        StencilEnable    = false;
    }
}

technique GBuffer
{
    pass p0
    {
        VertexShader      = VS_MirageGBuffer_Arr[ Mirage_VSchooserExpr() ];
        PixelShader       = compile ps_3_0 PS_Mirage_GBuffer();
        FillMode          = SOLID;
        ZEnable           = true;
        ZFunc             = 4;
        ZWriteEnable      = true;
        CullMode          = (CullingEnable ? 2 : 1);
        AlphaTestEnable   = false;
        AlphaBlendEnable  = false;
        ColorWriteEnable  = 15;
        ColorWriteEnable1 = 15;
        // StencilEnable intentionally omitted: C++ renderUnits/renderStructures writes bits 0..1, 3..6, 7 and resets StencilEnable=0
    }
}

technique LightPass
{
    pass p0
    {
        VertexShader     = VS_MirageGlow_Arr[ Mirage_VSchooserExpr() ];
        PixelShader      = compile ps_3_0 PS_Mirage_LightPass();
        ZEnable          = true;
        ZFunc            = 4; // LESSEQUAL so stealthed draws culled from GBuffer render behind foreground cover
        ZWriteEnable     = false;
        CullMode         = (CullingEnable ? 2 : 1);
        AlphaTestEnable  = false;
        AlphaBlendEnable = true;
        SrcBlend         = 2;
        DestBlend        = 2;
        ColorWriteEnable = 15;
        StencilEnable    = false; // Never write Stencil bit 2; Mirage does not capture PointLights
    }
}

technique PropEmissive
{
    pass p0
    {
        VertexShader     = VS_MirageGlow_Arr[ Mirage_VSchooserExpr() ];
        PixelShader      = compile ps_3_0 PS_Mirage_LightPass();
        ZEnable          = true;
        ZFunc            = 4;
        ZWriteEnable     = false;
        CullMode         = (CullingEnable ? 2 : 1);
        AlphaTestEnable  = false;
        AlphaBlendEnable = true;
        SrcBlend         = 2;
        DestBlend        = 2;
        ColorWriteEnable = 15;
        StencilEnable    = false;
    }
}

technique Skip
{
}

technique _CreateShadowMap
{
    pass p0
    {
        VertexShader     = VS_MirageShadow_Arr[ Mirage_VSchooserExpr() ];
        PixelShader      = PS_MirageShadow_Arr[ Mirage_AlphaTestExpr() ];
        ZEnable          = true;
        ZFunc            = 4;
        ZWriteEnable     = true;
        CullMode         = (CullingEnable ? 2 : 1);
        AlphaTestEnable  = false;
        AlphaBlendEnable = false;
        ColorWriteEnable = 15;
        StencilEnable    = false;
    }
}
