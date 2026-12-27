/* ============================================================================
GpuParticleUnderwater.FX — Underwater GPU Particle with Linear DepthLUT (SM 3.0)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  Renders underwater GPU billboard particles in RenderBin = "Underwater" with
  full linear DepthLutTexture attenuation (depthLut * depthLut, z = 200.0),
  VPOS soft-particle depth fade, and Gamma 2.0.
- Completed:
  * Upgraded to vs_3_0 / ps_3_0 (vs_2_0 / ps_2_0 for _CreateShadowMap); dropped
    all _M / _L techniques and Fog.
  * Applied full depthLut * depthLut tinting at water level 200.0 (no shadow).
  * Disabled soft fade when IsReflectionPass is true; set ColorWriteEnable = 7,
    FillMode = SOLID, StencilEnable = false.
- Planned:
  * None.
- Caveats:
  * Uses ExpressionEvaluator = "Particle" for SrcBlend / DestBlend / AlphaTestEnable.
============================================================================ */

#define SPECIAL_SAS_HEADER
#define FORBID_FACTION_COLOR
#include "COMMON.FXH"

int _SasGlobal : SasGlobal
<
    string UIWidget = "None";
    int3 SasVersion = int3(1, 0, 0);
    int MaxSupportedInstancingMode = 1;
    int MaxLocalLights = 0;
    string RenderBin = "Underwater";
> = 0;

#include "ForwardParticle.fxh"

static const float PARTICLE_VOLUME_SCALE     = 5.0;
static const float PARTICLE_UNDERWATER_LEVEL = 200.0;

texture DepthLutTexture
<
    string UIWidget = "None";
    string SasBindAddress = "Water.DepthLutTexture";
>;
sampler2D DepthLutSampler
<
    string Texture = "DepthLutTexture";
    string UIWidget = "None";
    string SasBindAddress = "Water.DepthLutTexture";
> = sampler_state
{
    Texture   = <DepthLutTexture>;
    MinFilter = 2;
    MagFilter = 2;
    MipFilter = 2;
    AddressU  = 3;
    AddressV  = 3;
};

struct VSOutput
{
    float4 Position          : POSITION;
    float2 ParticleTexCoord  : TEXCOORD0;
    float4 Color             : COLOR0;
    float3 NextFrameTexCoord : TEXCOORD1;
    float2 SoftParams        : TEXCOORD2; // x: ViewZ, y: particleSize
    float3 WorldPosition     : TEXCOORD3;
};

VSOutput VS_GpuParticleUnderwater(
    float4 StartPositionLifeInFrames  : POSITION,
    float4 StartVelocityCreationFrame : TEXCOORD0,
    float2 SeedAndIndex               : TEXCOORD1
)
{
    VSOutput Out;

    float3 StartPosition = StartPositionLifeInFrames.xyz;
    float  LifeInFrames  = StartPositionLifeInFrames.w;
    float3 StartVelocity = StartVelocityCreationFrame.xyz;
    float  CreationFrame = StartVelocityCreationFrame.w;
    float  Seed          = SeedAndIndex.x;
    float  Index         = SeedAndIndex.y;

    float age = Time * CLIENT_FRAMES_PER_SECOND - CreationFrame;
    if (age > LifeInFrames)
    {
        Index = 0.0;
    }
    float relativeAge = age / LifeInFrames;

    float3   particlePosition;
    float    size;
    float2x2 zRotationMatrix;
    Particle_ComputePhysics(particlePosition, size, zRotationMatrix, age, StartPosition, StartVelocity, Seed);

    float2 vertexCorner      = VertexCorners[Index];
    float2 relativeCornerPos = mul(vertexCorner, zRotationMatrix);
    float3 xVector           = float3(View[0][0], View[1][0], View[2][0]);
    float3 zVector           = float3(View[0][1], View[1][1], View[2][1]);
    float3 cornerPosition    = particlePosition + size * (relativeCornerPos.x * xVector + relativeCornerPos.y * zVector);
    Out.WorldPosition        = cornerPosition;

    float4 particlePosView = mul(float4(cornerPosition, 1.0), WorldView);
    Out.Position           = mul(particlePosView, Projection);
    Out.SoftParams         = float2(particlePosView.z, max(size / PARTICLE_VOLUME_SCALE, PARTICLE_MIN_SOFT_SIZE));

    Particle_ComputeVideoTexture(
        age, Seed, vertexCorner, GetVertexTexCoord(vertexCorner),
        Out.ParticleTexCoord, Out.NextFrameTexCoord
    );
    Out.Color = Particle_ComputeColor(relativeAge, Seed, true);
    return Out;
}

float4 PS_GpuParticleUnderwater(VSOutput In, float2 vpos : VPOS, uniform int blendMode) : COLOR
{
    float4 textureColor   = tex2D(ParticleTextureSampler, In.ParticleTexCoord);
    float4 nextFrameColor = tex2D(ParticleTextureSampler, In.NextFrameTexCoord.xy);
    float4 color          = lerp(textureColor, nextFrameColor, In.NextFrameTexCoord.z) * In.Color;
    color.rgb             = color.rgb * color.rgb;

    if (blendMode == SOFTBLEND_ALPHA)
    {
        color.a *= EvaluateParticleSoftFade(vpos, In.SoftParams.x, In.SoftParams.y);
    }
    else if (blendMode == SOFTBLEND_ADDITIVE)
    {
        color.rgb *= EvaluateParticleSoftFade(vpos, In.SoftParams.x, In.SoftParams.y);
    }

    float  depthLutCoord = (1.0 - In.WorldPosition.z + PARTICLE_UNDERWATER_LEVEL) / PARTICLE_UNDERWATER_LEVEL;
    float3 depthLut      = tex2D(DepthLutSampler, float2(depthLutCoord, depthLutCoord)).rgb;
    color.rgb           *= depthLut * depthLut;

    return color;
}

PixelShader PS_GpuParticleUnderwater_Arr[3] =
{
    compile ps_3_0 PS_GpuParticleUnderwater(SOFTBLEND_ADDITIVE),
    compile ps_3_0 PS_GpuParticleUnderwater(SOFTBLEND_ALPHA),
    compile ps_3_0 PS_GpuParticleUnderwater(SOFTBLEND_DISABLED)
};

technique Default
{
    pass P0
    <
        string ExpressionEvaluator = "Particle";
    >
    {
        VertexShader = compile vs_3_0 VS_GpuParticleUnderwater();
        PixelShader  = PS_GpuParticleUnderwater_Arr[ GetSoftBlendModeExpr() ];

        FillMode         = SOLID;
        ZEnable          = true;
        ZFunc            = LessEqual;
        ZWriteEnable     = false;
        CullMode         = None;
        ColorWriteEnable = 7;
        StencilEnable    = false;
        PARTICLE_SETUP_ALPHA_BLEND_AND_TEST;
    }
}

technique _CreateShadowMap
{
    pass P0
    <
        string ExpressionEvaluator = "GPUParticle_CreateShadowMap";
    >
    {
        VertexShader = compile vs_2_0 VS_ParticleShadow();
        PixelShader  = PSCreateShadowMap_Array[ min(Draw.ShaderType, ShaderType_Multiply) ];

        FillMode         = SOLID;
        ZEnable          = true;
        ZFunc            = LessEqual;
        ZWriteEnable     = true;
        CullMode         = None;
        AlphaBlendEnable = false;
        AlphaTestEnable  = false;
        ColorWriteEnable = 15;
        StencilEnable    = false;
    }
}
