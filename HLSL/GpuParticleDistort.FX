/* ============================================================================
GpuParticleDistort.FX — GPU Particle with Dual-Scrolling Detail UV Distortion (SM 3.0)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  Renders GPU billboard particles with diverging dual-UV detail distortion
  (Particle.Draw.DetailTexture & MiscValues), VPOS soft fade, and Gamma 2.0.
- Completed:
  * Upgraded to vs_3_0 / ps_3_0 (vs_2_0 / ps_2_0 for _CreateShadowMap); dropped
    all _M / _L techniques and Fog.
  * Replaced ProjectionI depth reconstruction with VPOS + EvaluateParticleSoftFade;
    disabled soft fade when IsReflectionPass is true.
  * Fixed implicit float4->float2 truncation on DetailColor UV offset.
  * Set ColorWriteEnable = 7, FillMode = SOLID, StencilEnable = false.
- Planned:
  * None.
- Caveats:
  * Uses ExpressionEvaluator = "Particle" for SrcBlend / DestBlend / AlphaTestEnable.
============================================================================ */

#include "ForwardParticle.fxh"

static const float PARTICLE_VOLUME_SCALE = 5.0;

texture DetailTexture
<
    string UIWidget = "None";
    string SasBindAddress = "Particle.Draw.DetailTexture";
>;
sampler2D DetailTextureSampler
<
    string Texture = "DetailTexture";
    string UIWidget = "None";
    string SasBindAddress = "Particle.Draw.DetailTexture";
> = sampler_state
{
    Texture   = <DetailTexture>;
    MinFilter = 2;
    MagFilter = 2;
    MipFilter = 2;
    AddressU  = 1;
    AddressV  = 1;
};

float4 ParticleMiscValues
<
    string UIWidget = "None";
    string SasBindAddress = "Particle.Draw.MiscValues";
> = float4(1.0, 1.0, 1.0, 1.0);

struct VSOutput
{
    float4 Position          : POSITION;
    float2 ParticleTexCoord  : TEXCOORD0;
    float4 Color             : COLOR0;
    float3 NextFrameTexCoord : TEXCOORD1;
    float2 SoftParams        : TEXCOORD2; // x: ViewZ, y: particleSize
    float4 DisplaceTexCoord  : TEXCOORD3;
};

VSOutput VS_GpuParticleDistort(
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

    float4 particlePosView = mul(float4(cornerPosition, 1.0), WorldView);
    Out.Position           = mul(particlePosView, Projection);
    Out.SoftParams         = float2(particlePosView.z, max(size / PARTICLE_VOLUME_SCALE, PARTICLE_MIN_SOFT_SIZE));

    float2 texCoord = GetVertexTexCoord(vertexCorner);
    Particle_ComputeVideoTexture(age, Seed, vertexCorner, texCoord, Out.ParticleTexCoord, Out.NextFrameTexCoord);
    Out.Color = Particle_ComputeColor(relativeAge, Seed, true);

    float displaceScalar          = ParticleMiscValues.x;
    float displaceSpeed           = ParticleMiscValues.y * Time;
    float displaceDivergenceAngle = ParticleMiscValues.z;

    float sinAngle = 0.0;
    float cosAngle = 0.0;
    sincos(displaceDivergenceAngle * 0.017453, sinAngle, cosAngle);
    float2x2 uvCoordRotate = { cosAngle, -sinAngle, sinAngle, cosAngle };

    float2 displaceTexCoords           = texCoord * displaceScalar + Seed;
    float2 displaceTexCoordsDiverge    = mul(displaceTexCoords, uvCoordRotate);
    float2 displaceTexCoordsDivergeInv = mul(displaceTexCoords, transpose(uvCoordRotate));
    displaceTexCoordsDiverge.x        += displaceSpeed;
    displaceTexCoordsDivergeInv.x     += displaceSpeed;

    Out.DisplaceTexCoord = float4(displaceTexCoordsDiverge, displaceTexCoordsDivergeInv);
    return Out;
}

float4 PS_GpuParticleDistort(VSOutput In, float2 vpos : VPOS, uniform int blendMode) : COLOR
{
    float2 detailOffset = (tex2D(DetailTextureSampler, In.DisplaceTexCoord.xy).xy * 2.0 - 1.0)
                        + (tex2D(DetailTextureSampler, In.DisplaceTexCoord.zw).xy * 2.0 - 1.0);
    detailOffset       *= ParticleMiscValues.w;

    float4 textureColor   = tex2D(ParticleTextureSampler, In.ParticleTexCoord + detailOffset);
    float4 nextFrameColor = tex2D(ParticleTextureSampler, In.NextFrameTexCoord.xy + detailOffset);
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

    return color;
}

PixelShader PS_GpuParticleDistort_Arr[3] =
{
    compile ps_3_0 PS_GpuParticleDistort(SOFTBLEND_ADDITIVE),
    compile ps_3_0 PS_GpuParticleDistort(SOFTBLEND_ALPHA),
    compile ps_3_0 PS_GpuParticleDistort(SOFTBLEND_DISABLED)
};

technique Default
{
    pass P0
    <
        string ExpressionEvaluator = "Particle";
    >
    {
        VertexShader = compile vs_3_0 VS_GpuParticleDistort();
        PixelShader  = PS_GpuParticleDistort_Arr[ GetSoftBlendModeExpr() ];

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
