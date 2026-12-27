/* ============================================================================
GPUParticleNormalMap.FX — Normal-Mapped GPU Billboard Particle (SM 3.0)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  Renders GPU billboard particles lit by a tangent-space NormalTexture
  (Particle.Draw.DetailTexture), NoCloudMultiplier, and accent lights
  (simplified to unlit in reflection pass).
- Completed:
  * Promoted Default_M to Index 0 technique Default (vs_3_0 / ps_3_0); dropped
    all _M / _L techniques and Fog.
  * Kept world-to-tangent frame and normalize(bumpNormal); added Gamma 2.0 and
    IsReflectionPass unlit minimal path.
  * Fixed BUG-19: removed unused NextFrameColor sample and NextFrameTexCoord.
  * Set ColorWriteEnable = 7, FillMode = SOLID, StencilEnable = false.
- Planned:
  * None.
- Caveats:
  * Uses ExpressionEvaluator = "Particle" for SrcBlend / DestBlend / AlphaTestEnable.
============================================================================ */

#include "ForwardParticle.fxh"

texture NormalTexture
<
    string UIWidget = "None";
    string SasBindAddress = "Particle.Draw.DetailTexture";
>;
sampler2D NormalTextureSampler
<
    string Texture = "NormalTexture";
    string UIWidget = "None";
    string SasBindAddress = "Particle.Draw.DetailTexture";
> = sampler_state
{
    Texture   = <NormalTexture>;
    MinFilter = 2;
    MagFilter = 2;
    MipFilter = 2;
    AddressU  = 1;
    AddressV  = 1;
};

struct VSOutput
{
    float4 Position         : POSITION;
    float2 ParticleTexCoord : TEXCOORD0;
    float4 Color            : COLOR0;
    float3 LightVector0     : TEXCOORD1;
    float3 LightVector1     : TEXCOORD2;
    float3 LightVector2     : TEXCOORD3;
};

VSOutput VS_GpuParticleNormalMap(
    float4       StartPositionLifeInFrames  : POSITION,
    float4       StartVelocityCreationFrame : TEXCOORD0,
    float2       SeedAndIndex               : TEXCOORD1,
    uniform bool isReflection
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

    Out.Position = mul(mul(float4(cornerPosition, 1.0), WorldView), Projection);

    float  randomIndex     = GetRandomFloatValue(float2(0.0, 1.0), Seed, 7.0) * Draw.VideoTex_NumPerRow_LastFrame_SingleRow_isRand.y;
    randomIndex           -= frac(randomIndex);
    float  currentTexFrame = age * Draw.SpeedMultiplier + randomIndex;
    Out.ParticleTexCoord   = Particle_ComputeVideoTextureDefault(currentTexFrame, GetVertexTexCoord(vertexCorner));

    float4 particleColor = Particle_ComputeColor(relativeAge, Seed, true);
    particleColor.rgb   *= particleColor.rgb;
    Out.Color            = particleColor;

    if (!isReflection)
    {
        float3   normalCross         = cross(xVector, zVector);
        float3   worldNormal         = normalize(mul(normalCross, (float3x3)World));
        float3   worldTangent        = -zVector;
        float3   worldBinormal       = xVector;
        float3x3 zRotation3D         = float3x3(float3(zRotationMatrix[0], 0.0), float3(zRotationMatrix[1], 0.0), float3(0.0, 0.0, 1.0));
        float3x3 worldToTangentSpace = mul(transpose(float3x3(-worldBinormal, -worldTangent, worldNormal)), zRotation3D);

        Out.LightVector0 = mul(DirectionalLight[0].Direction, worldToTangentSpace);
        Out.LightVector1 = mul(DirectionalLight[1].Direction, worldToTangentSpace);
        Out.LightVector2 = mul(DirectionalLight[2].Direction, worldToTangentSpace);
    }
    else
    {
        Out.LightVector0 = float3(0.0, 0.0, 0.0);
        Out.LightVector1 = float3(0.0, 0.0, 0.0);
        Out.LightVector2 = float3(0.0, 0.0, 0.0);
    }

    return Out;
}

float4 PS_GpuParticleNormalMap(VSOutput In, uniform bool isReflection) : COLOR
{
    float4 textureColor = tex2D(ParticleTextureSampler, In.ParticleTexCoord);
    float4 color        = float4(textureColor.rgb * textureColor.rgb * In.Color.rgb, textureColor.a * In.Color.a);

    if (!isReflection)
    {
        float3 bumpNormal = normalize(tex2D(NormalTextureSampler, In.ParticleTexCoord).xyz * 2.0 - 1.0);
        float3 sunLight   = DirectionalLight[0].Color * NoCloudMultiplier * saturate(dot(bumpNormal, In.LightVector0));
        float3 accentLight = 0.5 * (
            DirectionalLight[1].Color * (dot(bumpNormal, In.LightVector1) * 0.5 + 0.5) +
            DirectionalLight[2].Color * (dot(bumpNormal, In.LightVector2) * 0.5 + 0.5)
        ) + AmbientLightColor;
        color.rgb *= (sunLight + accentLight);
    }

    return color;
}

VertexShader VS_NormalMap_Arr[2] =
{
    compile vs_3_0 VS_GpuParticleNormalMap(false),
    compile vs_3_0 VS_GpuParticleNormalMap(true)
};

PixelShader PS_NormalMap_Arr[2] =
{
    compile ps_3_0 PS_GpuParticleNormalMap(false),
    compile ps_3_0 PS_GpuParticleNormalMap(true)
};

technique Default
{
    pass P0
    <
        string ExpressionEvaluator = "Particle";
    >
    {
        VertexShader = VS_NormalMap_Arr[ (IsReflectionPass) ? (1) : (0) ];
        PixelShader  = PS_NormalMap_Arr[ (IsReflectionPass) ? (1) : (0) ];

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
