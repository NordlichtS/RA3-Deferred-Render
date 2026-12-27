/* ============================================================================
ObjectsPBR.FX — Community Standard PBR Objects (0/1/2-Bone, GBuffer + LightPass)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  Standalone deferred PBR shader for community assets using standard PBR maps:
  DiffuseTexture (BaseColor sRGB), SpecMap (R=1-perceptualRoughness, G=metalness,
  B=faction recolor mask, A=linear emissive mask), NormalMap (RG=tangent XY, A=AO reserved).
  Uses COMMON_MATID_COMMUNITY_PBR (MatID == 3) with 0/1-bone tangent frame and
  2-bone soft skinning (no tangent frame).
- Completed:
  * Reverse-derived RT1.r specPeak from parabolic lobe hemisphere integral (0.35355339 / alpha)
    without precomputed sun Fresnel, keeping rough-dielectric peak attenuation to 0 (pure Lambert).
  * 4x4 ordered Bayer dither translucency in G-Buffer pass when AlphaTestEnable is true.
  * Unified RT0/RT1.g/LightPass decoding with DeferredUtil.fxh & DeferredSunAmbient.FX.
  * Optional linear emissive in LightPass and WaterReflection Default fallback.
- Planned:
  * Tune MinRoughness and PBR_SPEC_PEAK_SRGB_SCALE after live in-game verification.
- Caveats:
  * Never declare ShroudTexture; never add Anisotropic samplers or _M/_L techniques.
  * Slot [2] (2-bone soft skinning) intentionally omits TANGENT0/BINORMAL0 references.
  * AO channel (NormalMap.a) is declared/reserved and currently ignored.
============================================================================ */

#define SPECIAL_SAS_HEADER
#include "COMMON.FXH"

#define DEFERRED_NEED_GBUFFER_READ
#include "DeferredUtil.fxh"

// ============================================================================
// Global SAS Header
// ============================================================================

int _SasGlobal : SasGlobal
<
    string UIWidget = "None";
    int3   SasVersion = int3(1, 0, 0);
    int    MaxSupportedInstancingMode = 1;
    int    MaxLocalLights = 8;
> = 0;

// ============================================================================
// Compile-Time Constants (no constant register slots consumed)
// ============================================================================

// 0.5 * sqrt(0.5): matches pow(lobe, 3) parabolic hemisphere integral (2 / r^2),
// sRGB-encoded into 2x UNORM RT1.r so decoding yields ideal linear peak.
static const float  PBR_SPEC_PEAK_SRGB_SCALE = 0.35;
static const float  PBR_DIELECTRIC_F0_SRGB   = 0.5;                    // smooth dielectric sRGB F0
static const float3 PBR_RGB_AVG_WEIGHT       = float3(5, 6, 5) / 16.0; //

// ============================================================================
// Material Globals & Samplers (Zero Anisotropy, MipMapLodBias = -1.0)
// ============================================================================

texture DiffuseTexture < string UIName = "(BASE)DiffuseTexture"; string ResourceMapType = "Normal"; string TextureColorSpace = "Linear"; >;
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

texture SpecMap < string UIName = "(SPM)SpecMap"; string ResourceMapType = "Normal"; string TextureColorSpace = "Linear"; >;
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

texture NormalMap < string UIName = "(NRM)NormalMap"; string ResourceMapType = "Normal"; >;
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

float BumpScale
<
    string UIName = "BumpScale(NRM)";
    string UIWidget = "Slider";
    float  UIMin = -8.0;
    float  UIMax = 8.0;
    float  UIStep = 0.1;
> = 1.4;

float MinRoughness
<
    string UIName = "MinRoughness";
    string UIWidget = "Slider";
    float  UIMin = 0.0;
    float  UIMax = 0.50;
    float  UIStep = 0.01;
> = 0.2;

float EmissiveMultiplier
<
    string UIName = "EmissiveMultiplier";
    string UIWidget = "Slider";
    float  UIMin = -32.0;
    float  UIMax = 32.0;
    float  UIStep = 0.1;
> = 0.0;

bool AlphaTestEnable < string UIName = "AlphaTestEnable"; > = false;

// ============================================================================
// Vertex Structures & 0/1/2-Bone Skinning (Slot [2] Has No Tangent Frame)
// ============================================================================

struct VSInputObjPBR
{
    float4 position0    : POSITION0;
    float4 position1    : POSITION1;
    float4 normal0      : NORMAL0;
    float4 normal1      : NORMAL1;
    float4 tangent0     : TANGENT0;
    float4 binormal0    : BINORMAL0;
    int4   blendindices : BLENDINDICES;
    float4 blendweight  : BLENDWEIGHT;
    float4 texcoord0    : TEXCOORD0;
    float4 color0       : COLOR0;
};

struct VSOutputObjPBRGBuffer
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

struct VSOutputObjPBRLightPass
{
    float4 Position  : POSITION;
    float2 MainTexUV : TEXCOORD0;
    float3 WorldPE   : TEXCOORD1;
};

struct VSOutputObjPBRForward
{
    float4 Position    : POSITION;
    float2 MainTexUV   : TEXCOORD0;
    float3 WorldPE     : TEXCOORD1;
    float  VertexAlpha : COLOR0;
};

struct VSOutputObjPBRShadow
{
    float4 Position    : POSITION;
    float2 ClipZW      : TEXCOORD0;
    float2 MainTexUV   : TEXCOORD1;
    float  VertexAlpha : COLOR0;
};

// Transforms 0/1/2-bone vertex position, optional N/T/B tangent frame, and bone opacity
void TransformObjPBRVertex(
    VSInputObjPBR i,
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
        outWorldPos = mul(float4(i.position0.xyz, 1), World).xyz; // Rigid transform via fixed World c124..c126
        if (computeTangentFrame)
        {
            outWorldN = mul(i.normal0.xyz,    (float3x3)World);
            outWorldT = -mul(i.tangent0.xyz,  (float3x3)World);     // Negated tangent matching vanilla Objects.fxh TBN sign
            outWorldB = -mul(i.binormal0.xyz, (float3x3)World);     // Negated binormal matching vanilla Objects.fxh TBN sign
        }
    }
    else if (BonePerVertex == 1)
    {
        int    boneIdx  = i.blendindices.x * 2;         // Safe even index into WorldBones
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
        // 2-bone soft skinning: blend position, normal, and bone opacity without tangent frame
        int2   boneIdx = i.blendindices.xy * 2;        // Safe even bone pair indices into WorldBones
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
            outWorldT  = 0;                     // No tangent frame on 2-bone soft skinning
            outWorldB  = 0;
        }
    }
}

// G-Buffer Vertex Shader
VSOutputObjPBRGBuffer VS_ObjPBR_GBuffer(VSInputObjPBR i, uniform int BonePerVertex)
{
    VSOutputObjPBRGBuffer Out;
    float3 worldPos;
    float  vAlpha;
    TransformObjPBRVertex(i, BonePerVertex, true, worldPos, Out.WorldN, Out.WorldT, Out.WorldB, vAlpha);

    float4 clipPos  = mul(float4(worldPos, 1.0), ViewProjection);   // Bit-exact clip depth matching LightPass
    Out.Position    = clipPos;
    Out.ClipZW      = clipPos.zw;
    Out.MainTexUV   = i.texcoord0.xy;
    Out.WorldPE     = worldPos - EyePosition;
    Out.VertexAlpha = vAlpha;
    Out.TintSrgb    = sqrt(max(TintColor, 0.0)) * 0.5;              // Precompute UNORM-aligned 0.5 * sqrt(TintColor)
    return Out;
}

// LightPass Vertex Shader (position-only)
VSOutputObjPBRLightPass VS_ObjPBR_LightPass(VSInputObjPBR i, uniform int BonePerVertex)
{
    VSOutputObjPBRLightPass Out;
    float3 worldPos;
    float3 dummyN, dummyT, dummyB;
    float  vAlpha;
    TransformObjPBRVertex(i, BonePerVertex, false, worldPos, dummyN, dummyT, dummyB, vAlpha);

    Out.Position  = mul(float4(worldPos, 1.0), ViewProjection);     // Bit-exact clip depth matching GBuffer
    Out.MainTexUV = i.texcoord0.xy;
    Out.WorldPE   = worldPos - EyePosition;
    return Out;
}

// Minimal Forward Vertex Shader (WaterReflection fallback, position-only, zero Shroud)
VSOutputObjPBRForward VS_ObjPBR_ForwardMinimal(VSInputObjPBR i, uniform int BonePerVertex)
{
    VSOutputObjPBRForward Out;
    float3 worldPos;
    float3 dummyN, dummyT, dummyB;
    float  vAlpha;
    TransformObjPBRVertex(i, BonePerVertex, false, worldPos, dummyN, dummyT, dummyB, vAlpha);

    Out.Position    = mul(float4(worldPos, 1.0), ViewProjection);
    Out.MainTexUV   = i.texcoord0.xy;
    Out.WorldPE     = worldPos - EyePosition;
    Out.VertexAlpha = vAlpha;
    return Out;
}

// ShadowMap Vertex Shader (vs_2_0, position-only)
VSOutputObjPBRShadow VS_ObjPBR_Shadow(VSInputObjPBR i, uniform int BonePerVertex)
{
    VSOutputObjPBRShadow Out;
    float3 worldPos;
    float3 dummyN, dummyT, dummyB;
    float  vAlpha;
    TransformObjPBRVertex(i, BonePerVertex, false, worldPos, dummyN, dummyT, dummyB, vAlpha);

    Out.Position    = mul(float4(worldPos, 1.0), ViewProjection);
    Out.ClipZW      = Out.Position.zw;
    Out.MainTexUV   = i.texcoord0.xy;
    Out.VertexAlpha = vAlpha;
    return Out;
}

// ============================================================================
// Pixel Shaders (Default, GBuffer, LightPass, ShadowMap)
// ============================================================================

// Evaluates simplified forward pass for WaterReflection (no specular, no Shroud)
float4 PS_ObjPBR_Default(VSOutputObjPBRForward i, uniform bool enableAlphaTest) : COLOR
{
    float4 dif = tex2D(DiffuseTextureSampler, i.MainTexUV);
    float4 spm = tex2D(SpecMapSampler, i.MainTexUV);
    if (enableAlphaTest)
    {
        clip(dif.a * OpacityOverride * i.VertexAlpha - COMMON_ALPHA_CUTOUT_REF);
    }

    float3 baseSrgb = dif.rgb * lerp(1, GetFactionColorSafe() * OBJ_FACTION_COLOR_BOOST, spm.b);
    float3 emissiveLinear = float3(0, 0, 0);
    if (EmissiveMultiplier != 0.0)
    {
        float emissiveMask = (EmissiveMultiplier < 0.0) ? (1.0 - spm.a) : (spm.a);
        emissiveLinear     = (baseSrgb * baseSrgb) * (emissiveMask * abs(EmissiveMultiplier));
    }

    return EvaluateDeferredForwardMinimalPS(baseSrgb, i.WorldPE, OpacityOverride, emissiveLinear);
}

// Evaluates 4-MRT G-Buffer output with reverse-derived specPeak and community PBR MatID == 3
GBufferMRTOut PS_ObjPBR_GBuffer(VSOutputObjPBRGBuffer i, float2 vpos : VPOS, uniform bool enableAlphaTest)
{
    float  ndcDepth = i.ClipZW.x / i.ClipZW.y;
    float4 dif      = tex2D(DiffuseTextureSampler, i.MainTexUV);
    float4 spm      = tex2D(SpecMapSampler, i.MainTexUV);
    float4 nrm      = tex2D(NormalMapSampler, i.MainTexUV);

    if (enableAlphaTest)
    {
        float alpha = dif.a * OpacityOverride * i.VertexAlpha;
        clip(alpha - ComputeBayer4x4(vpos));                         // 4x4 ordered Bayer dither for G-Buffer translucency
    }

    // Standard linear faction tint lerp (no smooth-mask denoising threshold)
    float3 baseSrgb = dif.rgb * lerp(1, GetFactionColorSafe() * OBJ_FACTION_COLOR_BOOST, spm.b);

    // AO channel declared/reserved for future use, currently ignored
    float aoChannel = nrm.a;

    // Unnormalized World Space normal (EncodeOctahedronNormal performs L1 projection downstream)
    float2 nxy         = DecodeNormalMapXY(nrm.xy);
    float3 worldNormal = i.WorldN + (nxy.x * i.WorldB + nxy.y * i.WorldT) * BumpScale;

    // Perceptual roughness -> linear roughness (no extra zero clamp; decode guarantees >= 1/256)
    float perceptualRoughness = lerp(1.0, MinRoughness, spm.r);
    float linearRoughness     = perceptualRoughness * perceptualRoughness;
    float metalness           = spm.g;

    // Reverse-derived ideal sRGB specular peak (no precomputed sun Fresnel; rough dielectric fades to pure Lambert)
    float baseSpecSrgb   = PBR_SPEC_PEAK_SRGB_SCALE / linearRoughness;
    float smoothness     = 1.0 - perceptualRoughness;                      // 0 at max roughness -> pure Lambert for rough dielectric
    float dielectricF0   = PBR_DIELECTRIC_F0_SRGB * smoothness;            // Dielectric sRGB F0 attenuated to 0 at max roughness
    float metalLumaSrgb  = saturate(dot(baseSrgb, PBR_RGB_AVG_WEIGHT));    // Equal-weight sRGB luma F0 in [0, 1]
    float specFactor     = lerp(dielectricF0, metalLumaSrgb, metalness);
    float specularity    = baseSpecSrgb * specFactor;

    return EncodeGBufferStandard(
        baseSrgb, i.TintSrgb, worldNormal, specularity, metalness, linearRoughness, EncodeGBufferMatID(COMMON_MATID_COMMUNITY_PBR), ndcDepth
    );
}

// Evaluates hardware-stencil LightPass (linear emissive from RT0 + PointLight[8], zero clip())
float4 PS_ObjPBR_LightPass(VSOutputObjPBRLightPass i, float2 vpos : VPOS) : COLOR
{
    bool hasEmissive = (EmissiveMultiplier != 0.0);
    if ((NumPointLights <= 0) && (!hasEmissive))
    {
        return float4(0, 0, 0, 0);                          // Zero clip() so Hardware Stencil bit 2 is ALWAYS written
    }

    float2 uv              = (vpos + 0.5) / FrameBufferSize;
    float4 rt0             = tex2Dlod(GBuffer0Sampler, float4(uv, 0.0, 0.0));
    float3 baseColorLinear = DecodeGBufferAlbedoLinear(rt0);
    float3 outLight        = float3(0, 0, 0);

    if (hasEmissive)
    {
        float spmA         = tex2D(SpecMapSampler, i.MainTexUV).a;
        float emissiveMask = (EmissiveMultiplier < 0.0) ? (1.0 - spmA) : (spmA);
        outLight          += baseColorLinear * (emissiveMask * abs(EmissiveMultiplier));
    }

    if (NumPointLights > 0)
    {
        float4 rt1         = tex2Dlod(GBuffer1Sampler, float4(uv, 0.0, 0.0));
        float4 rt2         = tex2Dlod(GBuffer2Sampler, float4(uv, 0.0, 0.0));
        float3 worldNormal = DecodeOctahedronNormal(rt2.rg * 2.0 - 1.0);
        float3 viewDir     = normalize(-i.WorldPE);
        outLight          += EvaluateDeferredPointLightsFromGBuffer(rt0, rt1, worldNormal, i.WorldPE, viewDir);
    }

    return float4(clamp(outLight, 0.0, OBJ_PLIGHT_HDR_MAX), 1.0);
}

float4 PS_ObjPBR_ShadowOpaque(VSOutputObjPBRShadow i) : COLOR
{
    return (i.ClipZW.x / i.ClipZW.y);
}

float4 PS_ObjPBR_ShadowCutout(VSOutputObjPBRShadow i) : COLOR
{
    float alpha = tex2D(DiffuseTextureSampler, i.MainTexUV).a * OpacityOverride * i.VertexAlpha;
    clip(alpha - COMMON_ALPHA_CUTOUT_REF);
    return (i.ClipZW.x / i.ClipZW.y);
}

// ============================================================================
// Shader Arrays & Techniques
// ============================================================================

int VSchooserExpr()
{
    return clamp(NumJointsPerVertex, 0, 2);
}

int AlphaTestChooserExpr()
{
    return (AlphaTestEnable) ? (1) : (0);
}

VertexShader VS_GBuffer_Arr[3] = {
    compile vs_3_0 VS_ObjPBR_GBuffer(0),
    compile vs_3_0 VS_ObjPBR_GBuffer(1),
    compile vs_3_0 VS_ObjPBR_GBuffer(2),
};

VertexShader VS_Fwd_Arr[3] = {
    compile vs_3_0 VS_ObjPBR_ForwardMinimal(0),
    compile vs_3_0 VS_ObjPBR_ForwardMinimal(1),
    compile vs_3_0 VS_ObjPBR_ForwardMinimal(2),
};

VertexShader VS_Light_Arr[3] = {
    compile vs_3_0 VS_ObjPBR_LightPass(0),
    compile vs_3_0 VS_ObjPBR_LightPass(1),
    compile vs_3_0 VS_ObjPBR_LightPass(2),
};

VertexShader VS_Shadow_Arr[3] = {
    compile vs_2_0 VS_ObjPBR_Shadow(0),
    compile vs_2_0 VS_ObjPBR_Shadow(1),
    compile vs_2_0 VS_ObjPBR_Shadow(2),
};

PixelShader PS_GBuffer_Arr[2] = {
    compile ps_3_0 PS_ObjPBR_GBuffer(false),
    compile ps_3_0 PS_ObjPBR_GBuffer(true),
};

PixelShader PS_Fwd_Arr[2] = {
    compile ps_3_0 PS_ObjPBR_Default(false),
    compile ps_3_0 PS_ObjPBR_Default(true),
};

PixelShader PS_Shadow_Arr[2] = {
    compile ps_2_0 PS_ObjPBR_ShadowOpaque(),
    compile ps_2_0 PS_ObjPBR_ShadowCutout(),
};

technique Default
{
    pass p0
    {
        VertexShader     = VS_Fwd_Arr[ VSchooserExpr() ];
        PixelShader      = PS_Fwd_Arr[ AlphaTestChooserExpr() ];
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
        PixelShader      = PS_GBuffer_Arr[ AlphaTestChooserExpr() ];
        FillMode         = SOLID;
        ZEnable          = true; ZFunc = 4; ZWriteEnable = true; CullMode = 2;
        AlphaTestEnable  = false; AlphaBlendEnable = false; ColorWriteEnable = 15; ColorWriteEnable1 = 15;
        // StencilEnable intentionally omitted: C++ renderUnits/renderStructures writes bits 0..1, 3..6, 7 and resets StencilEnable=0
    }
}

technique LightPass
{
    pass p0
    {
        VertexShader     = VS_Light_Arr[ VSchooserExpr() ];
        PixelShader      = compile ps_3_0 PS_ObjPBR_LightPass();
        ZEnable          = true; ZFunc = 3; ZWriteEnable = false; CullMode = 2;
        AlphaTestEnable  = false; AlphaBlendEnable = true; SrcBlend = 2; DestBlend = 2; ColorWriteEnable = 15;
        StencilEnable    = true; StencilFunc = Always; StencilPass = Replace; StencilFail = Keep; StencilZFail = Keep;
        StencilRef       = 4; StencilMask = 4; StencilWriteMask = 4;
    }
}

technique PropEmissive
{
    pass p0
    {
        VertexShader     = VS_Light_Arr[ VSchooserExpr() ];
        PixelShader      = compile ps_3_0 PS_ObjPBR_LightPass();
        ZEnable          = true; ZFunc = 3; ZWriteEnable = false; CullMode = 2;
        AlphaTestEnable  = false; AlphaBlendEnable = true; SrcBlend = 2; DestBlend = 2; ColorWriteEnable = 15;
        StencilEnable    = true; StencilFunc = Always; StencilPass = Replace; StencilFail = Keep; StencilZFail = Keep;
        StencilRef       = 4; StencilMask = 4; StencilWriteMask = 4;
    }
}

technique Skip
{
}

technique _CreateShadowMap
{
    pass p0
    {
        VertexShader     = VS_Shadow_Arr[ VSchooserExpr() ];
        PixelShader      = PS_Shadow_Arr[ AlphaTestChooserExpr() ];
        ZEnable          = true; ZFunc = 4; ZWriteEnable = true; CullMode = 2;
        AlphaTestEnable  = false; AlphaBlendEnable = false; ColorWriteEnable = 15;
        StencilEnable    = false;
    }
}
