/* ============================================================================
GpuParticle.FX — GPU Billboard & XY-Plane Soft Particle Shader (SM 3.0)
[ALLOW_INCLUDE: YES - Included by GpuParticleXY.FX with FORCE_PARTICLES_INTO_XY_PLANE]

- Purpose:
  Renders GPU-simulated billboard (or XY-ground-aligned) particles with VPOS
  soft-particle depth fading, Gamma 2.0 linearization, and shadow map casting.
- Completed:
  * Upgraded to vs_3_0 / ps_3_0 (vs_2_0 / ps_2_0 for _CreateShadowMap); dropped
    all _M / _L techniques and Fog.
  * Replaced ProjectionI soft-particle depth reconstruction with VPOS +
    EvaluateParticleSoftFade; disabled soft fade when IsReflectionPass is true.
  * Set ColorWriteEnable = 7, FillMode = SOLID, StencilEnable = false.
- Planned:
  * None.
- Caveats:
  * Uses ExpressionEvaluator = "Particle" for SrcBlend / DestBlend / AlphaTestEnable.
============================================================================ */

#include "ForwardParticle.fxh"

static const float PARTICLE_VOLUME_SCALE = 5.0;

struct VSOutput
{
    float4 Position          : POSITION;
    float2 ParticleTexCoord  : TEXCOORD0;
    float4 Color             : COLOR0;
    float3 NextFrameTexCoord : TEXCOORD1;
    float2 SoftParams        : TEXCOORD2; // x: ViewZ, y: particleSize
};

VSOutput VS_GpuParticle(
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
#if defined(FORCE_PARTICLES_INTO_XY_PLANE)
    float3 cornerOffset      = float3(relativeCornerPos, 0.0);
#else
    float3x2 viewToWorld     = (float3x2)View;
    float3 cornerOffset      = mul(viewToWorld, relativeCornerPos);
#endif
    float3 cornerPosition    = particlePosition + size * cornerOffset;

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

float4 PS_GpuParticle(VSOutput In, float2 vpos : VPOS, uniform int blendMode) : COLOR
{
    float4 textureColor   = tex2D(ParticleTextureSampler, In.ParticleTexCoord);
    float4 nextFrameColor = tex2D(ParticleTextureSampler, In.NextFrameTexCoord.xy);
    float4 color          = lerp(textureColor, nextFrameColor, In.NextFrameTexCoord.z) * In.Color;
    color.rgb             = color.rgb * color.rgb;

#if !defined(FORCE_PARTICLES_INTO_XY_PLANE)
    if (blendMode == SOFTBLEND_ALPHA)
    {
        color.a *= EvaluateParticleSoftFade(vpos, In.SoftParams.x, In.SoftParams.y);
    }
    else if (blendMode == SOFTBLEND_ADDITIVE)
    {
        color.rgb *= EvaluateParticleSoftFade(vpos, In.SoftParams.x, In.SoftParams.y);
    }
#endif

    return color;
}

#if !defined(FORCE_PARTICLES_INTO_XY_PLANE)
PixelShader PS_GpuParticle_Arr[3] =
{
    compile ps_3_0 PS_GpuParticle(SOFTBLEND_ADDITIVE),
    compile ps_3_0 PS_GpuParticle(SOFTBLEND_ALPHA),
    compile ps_3_0 PS_GpuParticle(SOFTBLEND_DISABLED)
};
#endif

technique Default
{
    pass P0
    <
        string ExpressionEvaluator = "Particle";
    >
    {
        VertexShader = compile vs_3_0 VS_GpuParticle();
#if defined(FORCE_PARTICLES_INTO_XY_PLANE)
        PixelShader  = compile ps_3_0 PS_GpuParticle(SOFTBLEND_DISABLED);
#else
        PixelShader  = PS_GpuParticle_Arr[ GetSoftBlendModeExpr() ];
#endif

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
