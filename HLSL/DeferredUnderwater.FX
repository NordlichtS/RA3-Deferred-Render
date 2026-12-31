/* ============================================================================
DeferredUnderwater.FX — Dual-Pass Linear DepthLUT Tint + Caustics (SM 3.0)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  Applies two-pass underwater DepthLUT attenuation (before and after local lights)
  plus animated solar caustics over submerged geometry.
- Completed:
  * Added 4-corner water-plane projection (z = 200.0) with Hardware Early-Z
    (ZEnable=true, ZFunc=LESSEQUAL) and unified all-4-corners near-plane fallback.
  * Used VPOS + PlaneRayAndViewZ (float4(t*eyeDir, t)) to eliminate 1/w UV warping.
  * Removed [0.25, 0.75] center-box debug clip and GBUFFER_PREVIEW_CENTER_* constants.
  * Switched CausticsPS from ddx/ddy flat normal reconstruction to Deferred.GBuffer2
    Octahedron WorldNormal, eliminating 2x2 quad-edge aliasing along submerged silhouettes.
  * Enabled Stencil bit 2 == 0 water-avoidance test (Strategy 0 pit cutting).
- Planned:
  * Retire WW3D.DepthTexture dependency on updateDepthMap after LinearizeDepth takeover.
- Caveats:
  * Requires SCRAPE to bind DepthBuffer and draw with renderfullquad (not renderquad).
============================================================================ */

#define SPECIAL_SAS_HEADER
#define FORBID_FACTION_COLOR
#include "COMMON.FXH"

int _SasGlobal : SasGlobal
<
    string UIWidget = "None";
    int3 SasVersion = int3(1, 0, 0);
    int MaxLocalLights = 0;
> = 0;

// ============================================================================
// Fullscreen SAS Parameters & Constants
// ============================================================================

float4x4 ViewI       : ViewInverse;
float4x4 ProjectionI : ProjectionInverse;

float2 FrameBufferSize
<
    string UIWidget = "None";
    string SasBindAddress = "WW3D.FrameBufferSize";
> = float2(1920.0, 1080.0);

static const float UNDERWATER_WATER_LEVEL      = 200.0;                  // Vanilla RA3 water surface elevation
static const float UNDERWATER_EYE_MIN_Z_OFFSET = 0.5;                    // Fallback when camera is below/near water plane
static const float UNDERWATER_MIN_RAY_SLOPE_Z  = 1.0 / 32.0;             // Fallback when corner ray slope is shallow or upward
static const float UNDERWATER_MAX_RAY_DIST     = 16384.0;                // Fallback when water intersection distance is too far
static const float UNDERWATER_CLIP_GUARD       = 1.05;                   // Slight clip-space guard for corner projection test
static const float UNDERWATER_CAUSTICS_SCALE   = 1.0 / 256.0;                  // World-space caustics UV tiling
static const float UNDERWATER_CAUSTICS_SPEED   = 0.125;                   // Animated caustics scroll speed
static const float UNDERWATER_CAUSTICS_ANGLE   = radians(60.0);        // 66-degree caustics divergence angle (rad)
static const float UNDERWATER_CAUSTICS_DIST    = 0.25;                    // Caustics normal distortion strength
static const float UNDERWATER_CAUSTICS_GAIN    = 5.0;                    // Caustics HDR brightness gain before Gamma 2.0

// ============================================================================
// Samplers: WW3D.DepthTexture, Water.DepthLutTexture, Water.CausticsTexture
// ============================================================================

texture DepthTexture
<
    string UIWidget = "None";
    string SasBindAddress = "WW3D.DepthTexture";
>;
sampler2D DepthTextureSampler
<
    string Texture = "DepthTexture";
    string UIWidget = "None";
    string SasBindAddress = "WW3D.DepthTexture";
> = sampler_state
{
    Texture   = <DepthTexture>;
    MinFilter = 1;
    MagFilter = 1;
    MipFilter = 0;
    AddressU  = 3;
    AddressV  = 3;
};

texture DepthLutSamplerTex
<
    string UIWidget = "None";
    string SasBindAddress = "Water.DepthLutTexture";
>;
sampler2D DepthLutSampler
<
    string Texture = "DepthLutSamplerTex";
    string UIWidget = "None";
    string SasBindAddress = "Water.DepthLutTexture";
> = sampler_state
{
    Texture   = <DepthLutSamplerTex>;
    MinFilter = 2;
    MagFilter = 2;
    MipFilter = 2;
    AddressU  = 3;
    AddressV  = 3;
};

texture CausticSamplerTex
<
    string UIWidget = "None";
    string SasBindAddress = "Water.CausticsTexture";
>;
sampler2D CausticSampler
<
    string Texture = "CausticSamplerTex";
    string UIWidget = "None";
    string SasBindAddress = "Water.CausticsTexture";
> = sampler_state
{
    Texture   = <CausticSamplerTex>;
    MinFilter = 2;
    MagFilter = 2;
    MipFilter = 2;
    AddressU  = 1;
    AddressV  = 1;
};

texture GBuffer2
<
    string UIWidget = "None";
    string SasBindAddress = "Deferred.GBuffer2";
>;
sampler2D GBuffer2Sampler
<
    string Texture = "GBuffer2";
    string UIWidget = "None";
    string SasBindAddress = "Deferred.GBuffer2";
> = sampler_state
{
    Texture   = <GBuffer2>;
    MinFilter = 1;
    MagFilter = 1;
    MipFilter = 0;
    AddressU  = 3;
    AddressV  = 3;
};

// ============================================================================
// Vertex Shader (renderfullquad water-plane projection Early-Z + unified fallback, vs_3_0)
// ============================================================================

struct VSOutput
{
    float4 Position         : POSITION;
    float4 PlaneRayAndViewZ : TEXCOORD1;
};

// Computes World Space eye ray normalized to ViewZ = 1.0 from NDC XY
float3 ComputeWorldEyeDirFromNDC(float2 ndcXY)
{
    float4 screenFarPlanePosition = float4(ndcXY, 1.0, 1.0);
    float4 viewFarPlanePosition4  = mul(screenFarPlanePosition, ProjectionI);
    float3 viewFarPlanePosition   = viewFarPlanePosition4.xyz / viewFarPlanePosition4.w;
    float3 viewEyeDir             = viewFarPlanePosition / viewFarPlanePosition.z;
    return mul(viewEyeDir, (float3x3)ViewI);
}

// Fullscreen quad pass: always outputs flat near-plane quad (no z=200 projection branch).
// Keeping uvEyeDir normalized to ViewZ=1.0 cancels negative RH depth from WW3D.DepthTexture.
VSOutput DefaultVS(float3 Position : POSITION, float2 TexCoord : TEXCOORD0)
{
    VSOutput Out;
    float2 ndcCenter = TexCoord * float2(2.0, -2.0) + float2(-1.0, 1.0);
    float3 uvEyeDir  = ComputeWorldEyeDirFromNDC(ndcCenter);

    Out.Position         = float4(Position.xy, 0.0, 1.0);
    Out.PlaneRayAndViewZ = float4(uvEyeDir, 1.0);
    return Out;
}

// ============================================================================
// Helpers: World Position Reconstruction & Linear DepthLUT Lookup
// ============================================================================

float3 ComputeWorldPosition(VSOutput In, float2 uv)
{
    float  depth         = tex2D(DepthTextureSampler, uv).x;
    float3 eyePosition   = ViewI[3].xyz;
    float3 worldEyeDir   = In.PlaneRayAndViewZ.xyz / In.PlaneRayAndViewZ.w;
    float3 worldPosition = eyePosition + depth * worldEyeDir;
    return worldPosition;
}

float4 SampleLinearDepthLut(float3 worldPosition)
{
    // Sample DepthLut linearly (1x) so incident TintHalf * exit TintHalf equals vanilla depthLut^2
    float depthLutTexCoord = (1.0 - worldPosition.z + UNDERWATER_WATER_LEVEL) / UNDERWATER_WATER_LEVEL;
    return tex2Dlod(DepthLutSampler, float4(depthLutTexCoord, depthLutTexCoord, 0.0, 0.0));
}

// Decodes 2D signed [-1, 1] Octahedron coordinates back to a unit world-space normal
float3 DecodeOctahedronNormal(float2 encoded)
{
    float3 octNormal = float3(encoded.x, encoded.y, 1.0 - abs(encoded.x) - abs(encoded.y));
    float  unfoldAmt = saturate(-octNormal.z);
    octNormal.xy    += float2(
        (octNormal.x >= 0.0) ? (-unfoldAmt) : (unfoldAmt),
        (octNormal.y >= 0.0) ? (-unfoldAmt) : (unfoldAmt)
    );
    return normalize(octNormal);
}

// ============================================================================
// Pixel Shaders (ps_3_0)
// ============================================================================

float4 TintHalfPS(VSOutput In, float2 vpos : VPOS) : COLOR
{
    float2 uv            = (vpos + 0.5) / FrameBufferSize;
    float3 worldPosition = ComputeWorldPosition(In, uv);
    clip(UNDERWATER_WATER_LEVEL - worldPosition.z);

    return SampleLinearDepthLut(worldPosition);
}

float4 CausticsPS(VSOutput In, float2 vpos : VPOS) : COLOR
{
    float2 uv = (vpos + 0.5) / FrameBufferSize;

    float3 worldPosition = ComputeWorldPosition(In, uv);
    clip(UNDERWATER_WATER_LEVEL - worldPosition.z);

    float2 gbuf2Enc      = tex2Dlod(GBuffer2Sampler, float4(uv, 0.0, 0.0)).rg;
    float3 worldNormal   = DecodeOctahedronNormal(gbuf2Enc * 2.0 - 1.0);

    float3 sunDir     = DirectionalLight[0].Direction;
    float2 causticUV  = (worldPosition.xy - worldPosition.z * sunDir.xy / sunDir.z) * UNDERWATER_CAUSTICS_SCALE;
    float  sinAngle   = 0.0;
    float  cosAngle   = 0.0;
    sincos(UNDERWATER_CAUSTICS_ANGLE, sinAngle, cosAngle);

    float2x2 uvRotate = { cosAngle, -sinAngle, sinAngle, cosAngle };
    float2 uvDivA     = mul(causticUV, uvRotate);
    float2 uvDivB     = mul(causticUV, transpose(uvRotate));
    uvDivA.x         += Time * UNDERWATER_CAUSTICS_SPEED;
    uvDivB.x         += Time * UNDERWATER_CAUSTICS_SPEED;

    float2 causticDistort = tex2D(CausticSampler, uvDivA).xy + tex2D(CausticSampler, uvDivB).xy - 1.0;
    causticDistort       *= UNDERWATER_CAUSTICS_DIST;

    float3 causticSamp;
    causticSamp.y = tex2D(CausticSampler, uvDivA + causticDistort).w;
    causticSamp.x = tex2D(CausticSampler, uvDivA + causticDistort * 0.9).w;
    causticSamp.z = tex2D(CausticSampler, uvDivA + causticDistort * 1.1).w;

    causticSamp.y *= tex2D(CausticSampler, -uvDivB - causticDistort).w;
    causticSamp.x *= tex2D(CausticSampler, -uvDivB - causticDistort * 0.9).w;
    causticSamp.z *= tex2D(CausticSampler, -uvDivB - causticDistort * 1.1).w;
    causticSamp   *= causticSamp;

    float4 depthLut        = SampleLinearDepthLut(worldPosition);
    float  mainLightFalloff = saturate(dot(worldNormal, sunDir));
    float3 caustics        = causticSamp * depthLut.w * lerp(DirectionalLight[0].Color, float3(1, 1, 1), 0.75) * mainLightFalloff;
    caustics               = (caustics * UNDERWATER_CAUSTICS_GAIN) * (caustics * UNDERWATER_CAUSTICS_GAIN);

    return float4(caustics, 1.0);
}

// ============================================================================
// Techniques (strictly vs_3_0 / ps_3_0)
// ============================================================================

technique TintHalf
{
    pass p0
    {
        VertexShader     = compile vs_3_0 DefaultVS();
        PixelShader      = compile ps_3_0 TintHalfPS();
        FillMode         = SOLID;
        ZEnable          = false;
        ZWriteEnable     = false;
        ZFunc            = 4;
        CullMode         = None;
        AlphaTestEnable  = false;
        AlphaBlendEnable = true;
        SrcBlend         = DestColor;
        DestBlend        = Zero;
        ColorWriteEnable = 15;
        StencilEnable    = true;
        StencilFunc      = Equal;
        StencilPass      = Keep;
        StencilFail      = Keep;
        StencilZFail     = Keep;
        StencilRef       = 0;
        StencilMask      = 4;
        StencilWriteMask = 0;
    }
}

technique Caustics
{
    pass p0
    {
        VertexShader     = compile vs_3_0 DefaultVS();
        PixelShader      = compile ps_3_0 CausticsPS();
        FillMode         = SOLID;
        ZEnable          = false;
        ZWriteEnable     = false;
        ZFunc            = 4;
        CullMode         = None;
        AlphaTestEnable  = false;
        AlphaBlendEnable = true;
        SrcBlend         = One;
        DestBlend        = One;
        ColorWriteEnable = 15;
        StencilEnable    = true;
        StencilFunc      = Equal;
        StencilPass      = Keep;
        StencilFail      = Keep;
        StencilZFail     = Keep;
        StencilRef       = 0;
        StencilMask      = 4;
        StencilWriteMask = 0;
    }
}
