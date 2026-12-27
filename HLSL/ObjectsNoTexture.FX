/* ============================================================================
ObjectsNoTexture.FX — Textureless Community PBR Objects (0/1/2-Bone)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  Simplified standalone deferred PBR shader modeled after ObjectsPBR.FX with
  no DiffuseTexture / SpecMap / NormalMap. Surface color, emissive, roughness,
  metalness, and specular peak multiplier are driven by global material inputs.
  Always outputs COMMON_MATID_COMMUNITY_PBR (MatID == 3) and supports 0/1/2-bone
  skinning (including 2-bone soft skinning).
- Completed:
  * Pure roughness-derived specPeak (0.35 / linearRoughness * SpecularMult) with
    no dielectric F0 lerp and no rough-dielectric attenuation.
  * FresnelMult retained as tunable UI parameter (unused in math for now).
  * ColorEmissive passed directly without Gamma linearization.
  * UseRecolorColors desaturates both colors via COMMON_LUMA_WEIGHT and multiplies
    by bare GetFactionColorSafe() (zero OBJ_FACTION_COLOR_BOOST).
  * FacetNormal (ddx/ddy flat normal) vs smooth vertex normal; geometric facing
    flip when !CullingEnable && !FacetNormal.
  * DeferredLightPass == false selects VS_ObjNoTex_SkipLightPass (zero rasterization).
  * AlphaTestEnable outputs bone/vertex alpha * OpacityOverride directly to RT0.a
    with zero Bayer dither; RenderState controls hard cutout in GBuffer/Default.
  * ExpressionEvaluator = "Objects" attached to Default pass p0 only.
  * DepthWriteEnable registered with UIWidget = "None", default true.
- Planned:
  * Wire FresnelMult into precomputed direct-sun Fresnel F0 once finalized.
- Caveats:
  * Never declare ShroudTexture; never add _M/_L techniques.
  * RecolorColor / OpacityOverride / TintColor are read only in VS/PS bodies
    (never in pass states or chooser expressions, honoring RA3 pSkipConstants).
  * _CreateShadowMap keeps PS clip() because R32F shadow maps lack alpha channels.
  * DeferredLightPass == false skips LightPass rasterization (Stencil bit 2 stays 0).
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

// Matches ObjectsPBR.FX parabolic lobe hemisphere integral (0.5 * sqrt(0.5) rounded)
static const float PBR_SPEC_PEAK_SRGB_SCALE = 0.35;
static const float PBR_MIN_LINEAR_ROUGHNESS = 1.0 / 256.0; // Matches RT1.b decode floor, avoids 0 * INF NaN

// ============================================================================
// Material Globals & Switches (Zero Textures)
// ============================================================================

float3 ColorDiffuse
<
    string UIName = "ColorDiffuse";
    string UIWidget = "Color";
> = float3(1.0, 1.0, 1.0);

float3 ColorEmissive
<
    string UIName = "ColorEmissive";
    string UIWidget = "Color";
> = float3(0.0, 0.0, 0.0);

float MinRoughness
<
    string UIName = "MinRoughness";
    string UIWidget = "Slider";
    float  UIMin = 0.0;
    float  UIMax = 1.0;
    float  UIStep = 0.01;
> = 0.2;

float Metalness
<
    string UIName = "Metalness";
    string UIWidget = "Slider";
    float  UIMin = 0.0;
    float  UIMax = 1.0;
    float  UIStep = 0.01;
> = 0.0;

// Reserved tunable parameter: intentionally NOT used in shader math yet
float FresnelMult
<
    string UIName = "FresnelMult";
    string UIWidget = "Slider";
    float  UIMin = 0.0;
    float  UIMax = 1.0;
    float  UIStep = 0.01;
> = 1.0;

float SpecularMult
<
    string UIName = "SpecularMult";
    string UIWidget = "Slider";
    float  UIMin = 0.0;
    float  UIMax = 4.0;
    float  UIStep = 0.05;
> = 1.0;

bool FacetNormal       < string UIName = "FacetNormal"; >       = false;
bool DeferredLightPass < string UIName = "DeferredLightPass"; > = true;
bool UseRecolorColors  < string UIName = "UseRecolorColors"; >  = false;
bool AlphaTestEnable   < string UIName = "AlphaTestEnable"; >   = false;
bool CullingEnable     < string UIName = "CullingEnable"; >     = true;
bool DepthWriteEnable  < string UIWidget = "None"; >            = true; // Registered only, no UI

// ============================================================================
// Shared Color Helper (No OBJ_FACTION_COLOR_BOOST, No Emissive Linearization)
// ============================================================================

// Returns effective diffuse (sRGB) and emissive (raw, unlinearized) colors
void GetEffectiveColors(out float3 outDiffuseSrgb, out float3 outEmissive)
{
    outDiffuseSrgb = ColorDiffuse;
    outEmissive    = ColorEmissive;
    if (UseRecolorColors && HasRecolorColors)
    {
        float3 factionColor = GetFactionColorSafe();
        outDiffuseSrgb      = dot(ColorDiffuse,  COMMON_LUMA_WEIGHT) * factionColor;
        outEmissive         = dot(ColorEmissive, COMMON_LUMA_WEIGHT) * factionColor;
    }
}

// ============================================================================
// Vertex Structures & 0/1/2-Bone Skinning (No Tangent Frame, No UVs)
// ============================================================================

struct VSInputObjNoTex
{
    float4 position0    : POSITION0;
    float4 position1    : POSITION1;
    float4 normal0      : NORMAL0;
    float4 normal1      : NORMAL1;
    int4   blendindices : BLENDINDICES;
    float4 blendweight  : BLENDWEIGHT;
    float4 color0       : COLOR0;
};

struct VSOutputObjNoTexGBuffer
{
    float4 Position    : POSITION;
    float3 WorldPE     : TEXCOORD0;
    float3 WorldN      : TEXCOORD1;
    float2 ClipZW      : TEXCOORD2;
    float  VertexAlpha : COLOR0;
    float3 TintSrgb    : COLOR1;
};

struct VSOutputObjNoTexLightPass
{
    float4 Position : POSITION;
    float3 WorldPE  : TEXCOORD0;
};

struct VSOutputObjNoTexForward
{
    float4 Position    : POSITION;
    float3 WorldPE     : TEXCOORD0;
    float  VertexAlpha : COLOR0;
};

struct VSOutputObjNoTexShadow
{
    float4 Position    : POSITION;
    float2 ClipZW      : TEXCOORD0;
    float  VertexAlpha : COLOR0;
};

// Transforms 0/1/2-bone vertex position, optional smooth normal, and bone opacity
void TransformObjNoTexVertex(
    VSInputObjNoTex i,
    uniform int     BonePerVertex,
    uniform bool    computeNormal,
    out float3      outWorldPos,
    out float3      outWorldN,
    out float       outAlpha
)
{
    outWorldN = float3(0, 0, 1);
    outAlpha  = i.color0.w;

    if (BonePerVertex == 0)
    {
        outWorldPos = mul(float4(i.position0.xyz, 1), World).xyz; // Rigid transform via fixed World c124..c126
        if (computeNormal)
        {
            outWorldN = mul(i.normal0.xyz, (float3x3)World);
        }
    }
    else if (BonePerVertex == 1)
    {
        int    boneIdx  = i.blendindices.x * 2;                   // Safe even index into WorldBones
        float4 boneQuat = WorldBones[boneIdx];
        float4 boneOff  = WorldBones[boneIdx + 1];
        outWorldPos     = QuaternionRotateVector(boneQuat, i.position0.xyz) + boneOff.xyz;
        outAlpha       *= boneOff.w;
        if (computeNormal)
        {
            outWorldN = QuaternionRotateVector(boneQuat, i.normal0.xyz);
        }
    }
    else
    {
        // 2-bone soft skinning: blend position, smooth normal, and bone opacity
        int2   boneIdx = i.blendindices.xy * 2;                   // Safe even bone pair indices into WorldBones
        float4 q0      = WorldBones[boneIdx.x];
        float4 off0    = WorldBones[boneIdx.x + 1];
        float4 q1      = WorldBones[boneIdx.y];
        float4 off1    = WorldBones[boneIdx.y + 1];
        float3 wp0     = QuaternionRotateVector(q0, i.position0.xyz) + off0.xyz;
        float3 wp1     = QuaternionRotateVector(q1, i.position1.xyz) + off1.xyz;
        outWorldPos    = wp0 * i.blendweight.x + wp1 * i.blendweight.y;
        outAlpha      *= off0.w * i.blendweight.x + off1.w * i.blendweight.y;
        if (computeNormal)
        {
            float3 wn0 = QuaternionRotateVector(q0, i.normal0.xyz);
            float3 wn1 = QuaternionRotateVector(q1, i.normal1.xyz);
            outWorldN  = wn0 * i.blendweight.x + wn1 * i.blendweight.y;
        }
    }
}

// G-Buffer Vertex Shader
VSOutputObjNoTexGBuffer VS_ObjNoTex_GBuffer(VSInputObjNoTex i, uniform int BonePerVertex)
{
    VSOutputObjNoTexGBuffer Out;
    float3 worldPos;
    float  vAlpha;
    TransformObjNoTexVertex(i, BonePerVertex, true, worldPos, Out.WorldN, vAlpha);

    float4 clipPos  = mul(float4(worldPos, 1.0), ViewProjection); // Bit-exact clip depth matching LightPass
    Out.Position    = clipPos;
    Out.ClipZW      = clipPos.zw;
    Out.WorldPE     = worldPos - EyePosition;
    Out.VertexAlpha = vAlpha;
    Out.TintSrgb    = sqrt(max(TintColor, 0.0)) * 0.5;            // Precompute UNORM-aligned 0.5 * sqrt(TintColor)
    return Out;
}

// LightPass Skip Vertex Shader (clips whole draw behind near plane -> zero rasterization)
VSOutputObjNoTexLightPass VS_ObjNoTex_SkipLightPass()
{
    VSOutputObjNoTexLightPass Out;
    Out.Position = float4(0.0, 0.0, -2.0, 1.0);
    Out.WorldPE  = float3(0.0, 0.0, 0.0);
    return Out;
}

// LightPass Vertex Shader (position-only)
VSOutputObjNoTexLightPass VS_ObjNoTex_LightPass(VSInputObjNoTex i, uniform int BonePerVertex)
{
    VSOutputObjNoTexLightPass Out;
    float3 worldPos;
    float3 dummyN;
    float  vAlpha;
    TransformObjNoTexVertex(i, BonePerVertex, false, worldPos, dummyN, vAlpha);

    Out.Position = mul(float4(worldPos, 1.0), ViewProjection);    // Bit-exact clip depth matching GBuffer
    Out.WorldPE  = worldPos - EyePosition;
    return Out;
}

// Minimal Forward Vertex Shader (WaterReflection fallback, position-only, zero Shroud)
VSOutputObjNoTexForward VS_ObjNoTex_ForwardMinimal(VSInputObjNoTex i, uniform int BonePerVertex)
{
    VSOutputObjNoTexForward Out;
    float3 worldPos;
    float3 dummyN;
    float  vAlpha;
    TransformObjNoTexVertex(i, BonePerVertex, false, worldPos, dummyN, vAlpha);

    Out.Position    = mul(float4(worldPos, 1.0), ViewProjection);
    Out.WorldPE     = worldPos - EyePosition;
    Out.VertexAlpha = vAlpha;
    return Out;
}

// ShadowMap Vertex Shader (vs_2_0, position-only)
VSOutputObjNoTexShadow VS_ObjNoTex_Shadow(VSInputObjNoTex i, uniform int BonePerVertex)
{
    VSOutputObjNoTexShadow Out;
    float3 worldPos;
    float3 dummyN;
    float  vAlpha;
    TransformObjNoTexVertex(i, BonePerVertex, false, worldPos, dummyN, vAlpha);

    Out.Position    = mul(float4(worldPos, 1.0), ViewProjection);
    Out.ClipZW      = Out.Position.zw;
    Out.VertexAlpha = vAlpha;
    return Out;
}

// ============================================================================
// Pixel Shaders (Default, GBuffer, LightPass, ShadowMap)
// ============================================================================

// Evaluates simplified forward pass for WaterReflection (no specular, no Shroud, RenderState alpha test)
float4 PS_ObjNoTex_Default(VSOutputObjNoTexForward i) : COLOR
{
    float3 baseSrgb;
    float3 emissive;
    GetEffectiveColors(baseSrgb, emissive);

    float alpha = i.VertexAlpha * OpacityOverride;
    return EvaluateDeferredForwardMinimalPS(baseSrgb, i.WorldPE, alpha, emissive);
}

// Evaluates 4-MRT G-Buffer output with pure roughness-derived specPeak and community PBR MatID == 3
GBufferMRTOut PS_ObjNoTex_GBuffer(
    VSOutputObjNoTexGBuffer i,
    uniform bool            facetNormal,
    uniform bool            cullingEnable
)
{
    float ndcDepth = i.ClipZW.x / i.ClipZW.y;
    float3 baseSrgb;
    float3 emissive;
    GetEffectiveColors(baseSrgb, emissive);

    // Unnormalized World Space normal (EncodeOctahedronNormal performs L1 projection downstream)
    float3 worldNormal = i.WorldN;
    if (facetNormal)
    {
        worldNormal = cross(ddy(i.WorldPE), ddx(i.WorldPE));      // Right-handed outward flat facet normal
        if (dot(worldNormal, -i.WorldPE) < 0.0)
        {
            worldNormal = -worldNormal;
        }
    }
    else if (!cullingEnable)
    {
        if (dot(worldNormal, -i.WorldPE) < 0.0)
        {
            worldNormal = -worldNormal;                           // Geometric facing flip for double-sided smooth normals
        }
    }

    // Pure roughness-derived sRGB specular peak * SpecularMult (no dielectric lerp, no rough attenuation)
    float linearRoughness = max(MinRoughness * MinRoughness, PBR_MIN_LINEAR_ROUGHNESS);
    float specularity     = (PBR_SPEC_PEAK_SRGB_SCALE / linearRoughness) * SpecularMult;

    GBufferMRTOut mrt = EncodeGBufferStandard(
        baseSrgb,
        i.TintSrgb,
        worldNormal,
        specularity,
        Metalness,
        linearRoughness,
        EncodeGBufferMatID(COMMON_MATID_COMMUNITY_PBR),
        ndcDepth
    );
    mrt.RT0.a = i.VertexAlpha * OpacityOverride;                  // Direct alpha output for RenderState AlphaTestEnable
    return mrt;
}

// Evaluates hardware-stencil LightPass (raw ColorEmissive + PointLight[8], zero clip())
float4 PS_ObjNoTex_LightPass(VSOutputObjNoTexLightPass i, float2 vpos : VPOS) : COLOR
{
    float3 baseSrgb;
    float3 emissive;
    GetEffectiveColors(baseSrgb, emissive);

    bool hasEmissive = (dot(emissive, emissive) > 0.0);
    if ((NumPointLights <= 0) && (!hasEmissive))
    {
        return float4(0, 0, 0, 0);                                // Zero clip() so Hardware Stencil bit 2 is ALWAYS written
    }

    float3 outLight = emissive;
    if (NumPointLights > 0)
    {
        float2 uv          = (vpos + 0.5) / FrameBufferSize;
        float4 rt0         = tex2Dlod(GBuffer0Sampler, float4(uv, 0.0, 0.0));
        float4 rt1         = tex2Dlod(GBuffer1Sampler, float4(uv, 0.0, 0.0));
        float4 rt2         = tex2Dlod(GBuffer2Sampler, float4(uv, 0.0, 0.0));
        float3 worldNormal = DecodeOctahedronNormal(rt2.rg * 2.0 - 1.0);
        float3 viewDir     = normalize(-i.WorldPE);
        outLight          += EvaluateDeferredPointLightsFromGBuffer(rt0, rt1, worldNormal, i.WorldPE, viewDir);
    }

    return float4(clamp(outLight, 0.0, OBJ_PLIGHT_HDR_MAX), 1.0);
}

float4 PS_ObjNoTex_ShadowOpaque(VSOutputObjNoTexShadow i) : COLOR
{
    return (i.ClipZW.x / i.ClipZW.y);
}

float4 PS_ObjNoTex_ShadowCutout(VSOutputObjNoTexShadow i) : COLOR
{
    clip(i.VertexAlpha * OpacityOverride - COMMON_ALPHA_CUTOUT_REF);
    return (i.ClipZW.x / i.ClipZW.y);
}

// ============================================================================
// Shader Arrays & Techniques (Default MUST be Index 0)
// ============================================================================

int VSchooserExpr()
{
    return clamp(NumJointsPerVertex, 0, 2);
}

int LightPassVSChooserExpr()
{
    return (DeferredLightPass) ? (1 + clamp(NumJointsPerVertex, 0, 2)) : (0);
}

int GBufferPSChooserExpr()
{
    return ((FacetNormal) ? (2) : (0)) + ((CullingEnable) ? (0) : (1));
}

int AlphaTestChooserExpr()
{
    return (AlphaTestEnable) ? (1) : (0);
}

VertexShader VS_GBuffer_Arr[3] = {
    compile vs_3_0 VS_ObjNoTex_GBuffer(0),
    compile vs_3_0 VS_ObjNoTex_GBuffer(1),
    compile vs_3_0 VS_ObjNoTex_GBuffer(2),
};

VertexShader VS_Fwd_Arr[3] = {
    compile vs_3_0 VS_ObjNoTex_ForwardMinimal(0),
    compile vs_3_0 VS_ObjNoTex_ForwardMinimal(1),
    compile vs_3_0 VS_ObjNoTex_ForwardMinimal(2),
};

VertexShader VS_Light_Arr[4] = {
    compile vs_3_0 VS_ObjNoTex_SkipLightPass(),
    compile vs_3_0 VS_ObjNoTex_LightPass(0),
    compile vs_3_0 VS_ObjNoTex_LightPass(1),
    compile vs_3_0 VS_ObjNoTex_LightPass(2),
};

VertexShader VS_Shadow_Arr[3] = {
    compile vs_2_0 VS_ObjNoTex_Shadow(0),
    compile vs_2_0 VS_ObjNoTex_Shadow(1),
    compile vs_2_0 VS_ObjNoTex_Shadow(2),
};

PixelShader PS_GBuffer_Arr[4] = {
    compile ps_3_0 PS_ObjNoTex_GBuffer(false, true),
    compile ps_3_0 PS_ObjNoTex_GBuffer(false, false),
    compile ps_3_0 PS_ObjNoTex_GBuffer(true,  true),
    compile ps_3_0 PS_ObjNoTex_GBuffer(true,  false),
};

PixelShader PS_Shadow_Arr[2] = {
    compile ps_2_0 PS_ObjNoTex_ShadowOpaque(),
    compile ps_2_0 PS_ObjNoTex_ShadowCutout(),
};

technique Default
{
    pass p0
    <
        string ExpressionEvaluator = "Objects";
    >
    {
        VertexShader     = VS_Fwd_Arr[ VSchooserExpr() ];
        PixelShader      = compile ps_3_0 PS_ObjNoTex_Default();
        FillMode         = SOLID;
        ZEnable          = true; ZFunc = 4; ZWriteEnable = (DepthWriteEnable); CullMode = (CullingEnable ? 2 : 1);
        AlphaTestEnable  = false; AlphaFunc = GreaterEqual; AlphaRef = 0x60;
        AlphaBlendEnable = true; SrcBlend = 5; DestBlend = 6; ColorWriteEnable = 15;
        StencilEnable    = false;
    }
}

technique GBuffer
{
    pass p0
    {
        VertexShader     = VS_GBuffer_Arr[ VSchooserExpr() ];
        PixelShader      = PS_GBuffer_Arr[ GBufferPSChooserExpr() ];
        FillMode         = SOLID;
        ZEnable          = true; ZFunc = 4; ZWriteEnable = (DepthWriteEnable); CullMode = (CullingEnable ? 2 : 1);
        AlphaTestEnable  = (AlphaTestEnable); AlphaFunc = GreaterEqual; AlphaRef = 0x60;
        AlphaBlendEnable = false; ColorWriteEnable = 15; ColorWriteEnable1 = 15;
        // StencilEnable intentionally omitted: C++ renderUnits/renderStructures writes bits 0..1, 3..6, 7 and resets StencilEnable=0
    }
}

technique LightPass
{
    pass p0
    {
        VertexShader     = VS_Light_Arr[ LightPassVSChooserExpr() ];
        PixelShader      = compile ps_3_0 PS_ObjNoTex_LightPass();
        ZEnable          = true; ZFunc = 3; ZWriteEnable = false; CullMode = (CullingEnable ? 2 : 1);
        AlphaTestEnable  = false; AlphaBlendEnable = true; SrcBlend = 2; DestBlend = 2; ColorWriteEnable = 15;
        StencilEnable    = true; StencilFunc = Always; StencilPass = Replace; StencilFail = Keep; StencilZFail = Keep;
        StencilRef       = 4; StencilMask = 4; StencilWriteMask = 4;
    }
}

technique PropEmissive
{
    pass p0
    {
        VertexShader     = VS_Light_Arr[ LightPassVSChooserExpr() ];
        PixelShader      = compile ps_3_0 PS_ObjNoTex_LightPass();
        ZEnable          = true; ZFunc = 3; ZWriteEnable = false; CullMode = (CullingEnable ? 2 : 1);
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
        ZEnable          = true; ZFunc = 4; ZWriteEnable = (DepthWriteEnable); CullMode = (CullingEnable ? 2 : 1);
        AlphaTestEnable  = false; AlphaBlendEnable = false; ColorWriteEnable = 15;
        StencilEnable    = false;
    }
}
