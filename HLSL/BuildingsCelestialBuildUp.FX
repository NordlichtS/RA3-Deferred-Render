/* ============================================================================
BuildingsCelestialBuildUp.FX — Celestial BuildUp (GBuffer + Stripe Glow LightPass)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  Deferred Celestial building construction shader driven by bone/vertex opacity
  along TEXCOORD1.y with a 0.5-width transition zone, coprime-divisor morphing
  horizontal stripe cutout, and a narrow faction-color sRGB * 8 emissive edge in
  LightPass/PropEmissive (preserving Hardware Early-Z & Stencil bit 2).
- Completed:
  * Rebuilt from DXDecompiler findings of 326shaders/BuildingsCelestialBuildUp.fxo
    plus redesigned prime-division stripe transition (dynamic stripe shadows in
    _CreateShadowMap).
  * Removed register(c3) conflict on UseBuildUpTexture and disabled auto-looping
    debug time factor.
  * Preserved legacy W3X parameter names for backwards asset compatibility.
- Planned:
  * Tune CELESTIAL_STRIPE_FREQ, CELESTIAL_STRIPE_SPEED, CELESTIAL_EDGE_WIDTH,
    and CELESTIAL_GLOW_GAIN after live in-game verification.
- Caveats:
  * Never declare ShroudTexture; never add Anisotropic samplers or _M/_L techniques.
  * LightPass/PropEmissive MUST stay zero-clip()/texkill to preserve Early-Z and
    Hardware Stencil bit 2 (0x04).
  * Never reference OpacityOverride / RecolorColor / TintColor / etc. in pass
    RenderState or shader-array selector expressions (GT-42 / pSkipConstants).
============================================================================ */

#define SPECIAL_SAS_HEADER
#include "COMMON.FXH"

#define DEFERRED_NEED_GBUFFER_READ
#include "DeferredUtil.fxh"

// ============================================================================
// Global SAS Header (No RenderBin -> Structure / Solid)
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

static const float CELESTIAL_BAND_WIDTH    = 0.5;          // Transition zone width along TEXCOORD1.y
static const float CELESTIAL_STRIPE_FREQ   = 96.0;         // Horizontal stripe spatial frequency
static const float CELESTIAL_STRIPE_SPEED  = 2.5;          // Horizontal stripe morphing speed
static const float CELESTIAL_EDGE_WIDTH    = 0.125;        // Narrow glow width at cutout boundary
static const float CELESTIAL_GLOW_GAIN     = 8.0;          // Faction sRGB * 8 direct emissive gain
static const float CELESTIAL_K_SPECULAR    = 1.0;          // SpecMap scale matching DeferredObjectBuilding.fxh
static const float CELESTIAL_MIN_ROUGHNESS = 1.0 / 16.0;   // Linear roughness floor
static const float CELESTIAL_MAX_ROUGHNESS = 1.0;          // Linear roughness ceiling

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

float EnvMult
<
    string UIName   = "EnvMult(Reflection)";
    string UIWidget = "Slider";
    float  UIMin    = 0.0;
    float  UIMax    = 1.0;
    float  UIStep   = 0.01;
> = 1.0;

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

bool DepthWriteEnable < string UIName = "DepthWriteEnable"; > = true;
bool AlphaTestEnable  < string UIName = "AlphaTestEnable"; >  = false;
bool CullingEnable    < string UIName = "CullingEnable"; >    = true;

// Legacy W3X compatibility declarations (unused in math; NO register(c3) binding)
texture CelestialBuildMaskTexture < string UIName = "CelestialBuildMaskTexture(LegacyUnused)"; >;
sampler2D CelestialBuildMaskTextureSampler < string Texture = "CelestialBuildMaskTexture"; > = sampler_state
{
    Texture   = <CelestialBuildMaskTexture>;
    MinFilter = 2;
    MagFilter = 2;
    MipFilter = 2;
    AddressU  = 1;
    AddressV  = 1;
};

bool   UseBuildUpTexture               < string UIName = "UseBuildUpTexture(LegacyUnused)"; > = false;
float  BuildUpTextureWidthModifier     < string UIName = "BuildUpTextureWidthModifier(LegacyUnused)"; string UIWidget = "Spinner"; > = 4.0;
float  BuildUpColorIntensityMultiplier < string UIName = "BuildUpColorIntensityMultiplier(LegacyUnused)"; > = 1.5;
float3 BuildUpColorModifier            < string UIName = "BuildUpColorModifier(LegacyUnused)"; string UIWidget = "Color"; > = float3(1.0, 1.0, 1.0);
float  RecolorColorFactor              < string UIName = "RecolorColorFactor(LegacyUnused)"; float UIMin = 0.0; float UIMax = 1.0; > = 0.0;
float  DebugOpacityOverride            < string UIName = "DebugOpacityOverride(LegacyUnused)"; string UIWidget = "Spinner"; float UIMin = 0.0; float UIMax = 1.0; > = 1.0;
bool   UseTimeToDebugBuildFactor       < string UIName = "UseTimeToDebugBuildFactor(LegacyUnused)"; > = false;
float  DebugTimeSpan                   < string UIName = "DebugTimeSpan(LegacyUnused)"; > = 5.0;

// ============================================================================
// Shared BuildUp Stripe Transition Helper (GBuffer, LightPass, Default, Shadow)
// ============================================================================

// Evaluates 0.5-width ramp along TEXCOORD1.y vs coprime-divisor morphing stripe wave
void EvaluateCelestialBuildUp(
    float     uv1Y,
    float     buildAlpha,
    float     timeSec,
    out float outBandRamp,
    out float outMargin
)
{
    // bandRamp: 0 at unbuilt edge -> 1 at solid edge (closed at buildAlpha = 0 and 1)
    outBandRamp  = saturate((uv1Y - 1.0) * (1.0 / CELESTIAL_BAND_WIDTH) + buildAlpha * (1.0 + 1.0 / CELESTIAL_BAND_WIDTH));
    // Coprime divisors for space (2,3,5,7) and opposite-signed time (3,-5,7,-2) -> morphing stripes
    float4 phase = frac(
        (uv1Y * CELESTIAL_STRIPE_FREQ) / float4(2.0, 3.0, 5.0, 7.0) +
        (timeSec * CELESTIAL_STRIPE_SPEED) / float4(3.0, -5.0, 7.0, -2.0)
    );
    float4 tri    = abs(phase * 2.0 - 1.0);
    float  wave   = saturate(dot(tri, 0.25) * 1.5 - 0.25);           // Stretch 4-wave average to [0, 1]
    float  thresh = lerp(1.0 / 256.0, 255.0 / 256.0, wave);          // Keep endpoints strictly closed
    outMargin     = outBandRamp - thresh;                            // >= 0 visible, < 0 clipped
}

// ============================================================================
// Vertex Structures & 0/1-Bone Tangent-Frame Skinning
// ============================================================================

struct VSInputCelestial
{
    float4 position0    : POSITION0;
    float4 normal0      : NORMAL0;
    float4 tangent0     : TANGENT0;
    float4 binormal0    : BINORMAL0;
    float4 blendindices : BLENDINDICES;
    float4 texcoord0    : TEXCOORD0;
    float4 texcoord1    : TEXCOORD1;
    float4 color0       : COLOR0;
};

struct VSOutputCelestialGBuffer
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

struct VSOutputCelestialLight
{
    float4 Position    : POSITION;
    float4 MainTexUV   : TEXCOORD0;
    float3 WorldPE     : TEXCOORD1;
    float  VertexAlpha : COLOR0;
};

struct VSOutputCelestialShadow
{
    float4 Position    : POSITION;
    float2 ClipZW      : TEXCOORD0;
    float4 MainTexUV   : TEXCOORD1;
    float  VertexAlpha : COLOR0;
};

// Transforms 0/1-bone vertex position, optional N/T/B tangent frame, and bone opacity
void TransformCelestialVertex(
    VSInputCelestial i,
    uniform int      BonePerVertex,
    uniform bool     computeTangentFrame,
    out float3       outWorldPos,
    out float3       outWorldN,
    out float3       outWorldT,
    out float3       outWorldB,
    out float        outAlpha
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
            outWorldT = -mul(i.tangent0.xyz,  (float3x3)World);      // Match DeferredObjectBuilding.fxh TBN sign
            outWorldB = -mul(i.binormal0.xyz, (float3x3)World);
        }
    }
    else
    {
        int    boneIdx  = (int)floor(i.blendindices.x) * 2;          // Safe even WorldBones index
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

VSOutputCelestialGBuffer VS_CelestialBuildUp_GBuffer(VSInputCelestial i, uniform int BonePerVertex)
{
    VSOutputCelestialGBuffer Out;
    float3 worldPos;
    float  vAlpha;
    TransformCelestialVertex(i, BonePerVertex, true, worldPos, Out.WorldN, Out.WorldT, Out.WorldB, vAlpha);

    float4 clipPos  = mul(float4(worldPos, 1), ViewProjection);      // Bit-exact depth matching LightPass
    Out.Position    = clipPos;
    Out.ClipZW      = clipPos.zw;
    Out.MainTexUV   = float4(i.texcoord0.xy, i.texcoord1.xy);
    Out.WorldPE     = worldPos - EyePosition;
    Out.VertexAlpha = vAlpha;
    Out.TintSrgb    = sqrt(max(TintColor, 0.0)) * 0.5;
    return Out;
}

VSOutputCelestialLight VS_CelestialBuildUp_Light(VSInputCelestial i, uniform int BonePerVertex)
{
    VSOutputCelestialLight Out;
    float3 worldPos;
    float3 dummyN, dummyT, dummyB;
    float  vAlpha;
    TransformCelestialVertex(i, BonePerVertex, false, worldPos, dummyN, dummyT, dummyB, vAlpha);

    Out.Position    = mul(float4(worldPos, 1), ViewProjection);      // Bit-exact depth matching GBuffer
    Out.MainTexUV   = float4(i.texcoord0.xy, i.texcoord1.xy);
    Out.WorldPE     = worldPos - EyePosition;
    Out.VertexAlpha = vAlpha;
    return Out;
}

VSOutputCelestialShadow VS_CelestialBuildUp_Shadow(VSInputCelestial i, uniform int BonePerVertex)
{
    VSOutputCelestialShadow Out;
    float3 worldPos;
    float3 dummyN, dummyT, dummyB;
    float  vAlpha;
    TransformCelestialVertex(i, BonePerVertex, false, worldPos, dummyN, dummyT, dummyB, vAlpha);

    float4 clipPos  = mul(float4(worldPos, 1), ViewProjection);
    Out.Position    = clipPos;
    Out.ClipZW      = clipPos.zw;
    Out.MainTexUV   = float4(i.texcoord0.xy, i.texcoord1.xy);
    Out.VertexAlpha = vAlpha;
    return Out;
}

// ============================================================================
// Pixel Shaders (Default, GBuffer, LightPass, ShadowMap)
// ============================================================================

// Evaluates simplified forward pass for WaterReflection with stripe cutout & edge glow
float4 PS_CelestialBuildUp_Default(VSOutputCelestialLight i) : COLOR
{
    float bandRamp = 0.0;
    float margin   = 0.0;
    EvaluateCelestialBuildUp(i.MainTexUV.w, i.VertexAlpha * OpacityOverride, Time, bandRamp, margin);
    clip(margin);

    float4 dif = tex2D(DiffuseTextureSampler, i.MainTexUV.xy);
    float4 spm = tex2D(SpecMapSampler, i.MainTexUV.xy);
    if (AlphaTestEnable)
    {
        clip(dif.a - COMMON_ALPHA_CUTOUT_REF);
    }

    float3 factionCol = GetFactionColorSafe();
    float3 baseSrgb   = ComputeBaseColorSrgbSmoothMask(dif.rgb, factionCol * OBJ_FACTION_COLOR_BOOST, spm.b, OBJ_FACTION_MASK_THRESHOLD);
    float  inBand     = saturate((1.0 - bandRamp) * 16.0);
    float  edgeMask   = saturate(1.0 - margin / CELESTIAL_EDGE_WIDTH) * inBand;
    float3 emissive   = factionCol * (CELESTIAL_GLOW_GAIN * edgeMask); // Faction sRGB * 8 directly
    return EvaluateDeferredForwardMinimalPS(baseSrgb, i.WorldPE, 1.0, emissive);
}

// Evaluates 4-MRT G-Buffer output with dynamic stripe cutout along TEXCOORD1.y
GBufferMRTOut PS_CelestialBuildUp_GBuffer(VSOutputCelestialGBuffer i)
{
    float bandRamp = 0.0;
    float margin   = 0.0;
    EvaluateCelestialBuildUp(i.MainTexUV.w, i.VertexAlpha * OpacityOverride, Time, bandRamp, margin);
    clip(margin);

    float4 dif = tex2D(DiffuseTextureSampler, i.MainTexUV.xy);
    if (AlphaTestEnable)
    {
        clip(dif.a - COMMON_ALPHA_CUTOUT_REF);
    }

    float4 spm         = tex2D(SpecMapSampler, i.MainTexUV.xy);
    float4 nrm         = tex2D(NormalMapSampler, i.MainTexUV.xy);
    float3 baseSrgb    = ComputeBaseColorSrgbSmoothMask(dif.rgb, GetFactionColorSafe() * OBJ_FACTION_COLOR_BOOST, spm.b, OBJ_FACTION_MASK_THRESHOLD);
    float  specSrgb    = saturate(max(spm.r * EnvMult, spm.g) * CELESTIAL_K_SPECULAR);
    float  specularity = specSrgb * 0.5;
    float  metalness   = spm.g;
    float  roughness   = min(CELESTIAL_MIN_ROUGHNESS / max(specSrgb, CELESTIAL_MIN_ROUGHNESS), CELESTIAL_MAX_ROUGHNESS);
    float3 worldNormal = ComputeObjWorldNormal(nrm, i.WorldN, i.WorldT, i.WorldB);
    float  ndcDepth    = i.ClipZW.x / i.ClipZW.y;

    return EncodeGBufferStandard(
        baseSrgb, i.TintSrgb, worldNormal, specularity, metalness, roughness, EncodeGBufferMatID(COMMON_MATID_OBJECT_FACTION), ndcDepth
    );
}

// Evaluates zero-clip LightPass: narrow faction sRGB * 8 edge glow + PointLight[8] (preserves Early-Z & Stencil bit 2)
float4 PS_CelestialBuildUp_LightPass(VSOutputCelestialLight i, float2 vpos : VPOS) : COLOR
{
    float bandRamp = 0.0;
    float margin   = 0.0;
    EvaluateCelestialBuildUp(i.MainTexUV.w, i.VertexAlpha * OpacityOverride, Time, bandRamp, margin);

    float  inBand   = saturate((1.0 - bandRamp) * 16.0);             // Strictly 0 once fully solid
    float  edgeMask = saturate(1.0 - margin / CELESTIAL_EDGE_WIDTH) * inBand; // Narrow rim along margin == 0+
    float3 emissive = GetFactionColorSafe() * (CELESTIAL_GLOW_GAIN * edgeMask); // Direct faction sRGB * 8
    float3 ptLight  = float3(0, 0, 0);

    if (NumPointLights > 0)
    {
        float2 uv          = (vpos + 0.5) / FrameBufferSize;
        float4 rt0         = tex2Dlod(GBuffer0Sampler, float4(uv, 0.0, 0.0));
        float4 rt1         = tex2Dlod(GBuffer1Sampler, float4(uv, 0.0, 0.0));
        float4 rt2         = tex2Dlod(GBuffer2Sampler, float4(uv, 0.0, 0.0));
        float3 worldNormal = DecodeOctahedronNormal(rt2.rg * 2.0 - 1.0);
        float3 viewDir     = normalize(-i.WorldPE);
        ptLight            = EvaluateDeferredPointLightsFromGBuffer(rt0, rt1, worldNormal, i.WorldPE, viewDir);
    }

    return float4(clamp(emissive + ptLight, 0.0, OBJ_PLIGHT_HDR_MAX), 1.0);
}

// Evaluates dynamic stripe ShadowMap depth (ps_2_0)
float4 PS_CelestialBuildUp_Shadow(VSOutputCelestialShadow i) : COLOR
{
    float bandRamp = 0.0;
    float margin   = 0.0;
    EvaluateCelestialBuildUp(i.MainTexUV.w, i.VertexAlpha * OpacityOverride, Time, bandRamp, margin);
    clip(margin);

    if (AlphaTestEnable)
    {
        clip(tex2D(DiffuseTextureSampler, i.MainTexUV.xy).a - COMMON_ALPHA_CUTOUT_REF);
    }

    return (i.ClipZW.x / i.ClipZW.y);
}

// ============================================================================
// Shader Arrays & Techniques (Default MUST be Index 0)
// ============================================================================

int Celestial_VSchooserExpr()
{
    return clamp(NumJointsPerVertex, 0, 1);
}

VertexShader VS_CelestialGBuffer_Arr[2] = {
    compile vs_3_0 VS_CelestialBuildUp_GBuffer(0),
    compile vs_3_0 VS_CelestialBuildUp_GBuffer(1)
};

VertexShader VS_CelestialLight_Arr[2] = {
    compile vs_3_0 VS_CelestialBuildUp_Light(0),
    compile vs_3_0 VS_CelestialBuildUp_Light(1)
};

VertexShader VS_CelestialShadow_Arr[2] = {
    compile vs_2_0 VS_CelestialBuildUp_Shadow(0),
    compile vs_2_0 VS_CelestialBuildUp_Shadow(1)
};

technique Default
{
    pass p0
    {
        VertexShader     = VS_CelestialLight_Arr[ Celestial_VSchooserExpr() ];
        PixelShader      = compile ps_3_0 PS_CelestialBuildUp_Default();
        FillMode         = SOLID;
        ZEnable          = true;
        ZFunc            = 4;
        ZWriteEnable     = true;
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
        VertexShader      = VS_CelestialGBuffer_Arr[ Celestial_VSchooserExpr() ];
        PixelShader       = compile ps_3_0 PS_CelestialBuildUp_GBuffer();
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
        VertexShader     = VS_CelestialLight_Arr[ Celestial_VSchooserExpr() ];
        PixelShader      = compile ps_3_0 PS_CelestialBuildUp_LightPass();
        ZEnable          = true;
        ZFunc            = 3;
        ZWriteEnable     = false;
        CullMode         = (CullingEnable ? 2 : 1);
        AlphaTestEnable  = false;
        AlphaBlendEnable = true;
        SrcBlend         = 2;
        DestBlend        = 2;
        ColorWriteEnable = 15;
        StencilEnable    = true;
        StencilFunc      = Always;
        StencilPass      = Replace;
        StencilFail      = Keep;
        StencilZFail     = Keep;
        StencilRef       = 4;
        StencilMask      = 4;
        StencilWriteMask = 4;
    }
}

technique PropEmissive
{
    pass p0
    {
        VertexShader     = VS_CelestialLight_Arr[ Celestial_VSchooserExpr() ];
        PixelShader      = compile ps_3_0 PS_CelestialBuildUp_LightPass();
        ZEnable          = true;
        ZFunc            = 3;
        ZWriteEnable     = false;
        CullMode         = (CullingEnable ? 2 : 1);
        AlphaTestEnable  = false;
        AlphaBlendEnable = true;
        SrcBlend         = 2;
        DestBlend        = 2;
        ColorWriteEnable = 15;
        StencilEnable    = true;
        StencilFunc      = Always;
        StencilPass      = Replace;
        StencilFail      = Keep;
        StencilZFail     = Keep;
        StencilRef       = 4;
        StencilMask      = 4;
        StencilWriteMask = 4;
    }
}

technique Skip
{
}

technique _CreateShadowMap
{
    pass p0
    {
        VertexShader     = VS_CelestialShadow_Arr[ Celestial_VSchooserExpr() ];
        PixelShader      = compile ps_2_0 PS_CelestialBuildUp_Shadow();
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
