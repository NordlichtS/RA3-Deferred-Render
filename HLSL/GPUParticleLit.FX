/* ============================================================================
GPUParticleLit.FX — Lit GPU Billboard Particle with Sphere Normal & VTF Shadow
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  Renders lit GPU billboard particles using a per-corner sphere normal,
  sun Half-Lambert translucency, accent-light averaging, NoCloudMultiplier,
  and VS 1-tap VTF shadow lookup (simplified to unlit in reflection pass).
- Completed:
  * Promoted Default_M to Index 0 technique Default (vs_3_0 / ps_3_0); dropped
    all _M / _L techniques and Fog.
  * Added VS 1-tap tex2Dlod VTF shadow on ShadowMapSampler when
    ParticleShadowEnabled && !IsReflectionPass, plus NoCloudMultiplier (c3).
  * Added Gamma 2.0, transparency-modulated Half-Lambert lerp(1, hl*hl, tex.a),
    EvaluateParticleAccentLight, and IsReflectionPass unlit minimal path.
  * Set ColorWriteEnable = 7, FillMode = SOLID, StencilEnable = false.
- Planned:
  * None.
- Caveats:
  * Uses ExpressionEvaluator = "Particle" for SrcBlend / DestBlend / AlphaTestEnable.
============================================================================ */

#include "ForwardParticle.fxh"

struct VSOutput
{
    float4 Position         : POSITION;
    float2 ParticleTexCoord : TEXCOORD0;
    float4 Color            : COLOR0;
    float4 SunLight_HL      : TEXCOORD1; // rgb: DirectionalLight[0] * NoCloud * shadow, a: Half-Lambert
    float3 AccentLight      : TEXCOORD2; // Average Half-Lambert of DirectionalLight[1..2] + Ambient
};

VSOutput VS_GpuParticleLit(
    float4       StartPositionLifeInFrames  : POSITION,
    float4       StartVelocityCreationFrame : TEXCOORD0,
    float2       SeedAndIndex               : TEXCOORD1,
    uniform bool isReflection,
    uniform bool enableShadow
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
        float3   normalCross          = cross(xVector, zVector);
        float3   worldNormal          = normalize(mul(normalCross, (float3x3)World));
        float3   worldTangent         = -zVector;
        float3   worldBinormal        = xVector;
        float3x3 zRotation3D          = float3x3(float3(zRotationMatrix[0], 0.0), float3(zRotationMatrix[1], 0.0), float3(0.0, 0.0, 1.0));
        float3x3 particleToWorldSpace = mul(transpose(zRotation3D), float3x3(-worldBinormal, -worldTangent, worldNormal));

        static const float flattenNormal = 1.0;
        float3 sphereN = float3(vertexCorner * float2(-1.4142, 1.4142) * flattenNormal, 0.0);
        sphereN.z      = sqrt(saturate(1.0 - sphereN.x * sphereN.x - sphereN.y * sphereN.y));
        float3 vertexWorldNormal = normalize(mul(sphereN, particleToWorldSpace));

        float hl     = dot(vertexWorldNormal, DirectionalLight[0].Direction) * 0.5 + 0.5;
        float shadow = (enableShadow) ? (SampleParticleShadowVS(cornerPosition)) : (1.0);

        Out.SunLight_HL = float4(DirectionalLight[0].Color * NoCloudMultiplier * shadow, hl);
        Out.AccentLight = EvaluateParticleAccentLight(vertexWorldNormal);
    }
    else
    {
        Out.SunLight_HL = float4(0.0, 0.0, 0.0, 1.0);
        Out.AccentLight = float3(0.0, 0.0, 0.0);
    }

    return Out;
}

float4 PS_GpuParticleLit(VSOutput In, uniform bool isReflection) : COLOR
{
    float4 textureColor = tex2D(ParticleTextureSampler, In.ParticleTexCoord);
    float4 color        = float4(textureColor.rgb * textureColor.rgb * In.Color.rgb, textureColor.a * In.Color.a);

    if (!isReflection)
    {
        float  hl       = In.SunLight_HL.w;
        float3 sunLight = In.SunLight_HL.rgb * lerp(1.0, hl * hl, textureColor.a);
        color.rgb      *= (sunLight + In.AccentLight);
    }

    return color;
}

VertexShader VS_Lit_Arr[3] =
{
    compile vs_3_0 VS_GpuParticleLit(false, false),
    compile vs_3_0 VS_GpuParticleLit(false, true),
    compile vs_3_0 VS_GpuParticleLit(true,  false)
};

PixelShader PS_Lit_Arr[2] =
{
    compile ps_3_0 PS_GpuParticleLit(false),
    compile ps_3_0 PS_GpuParticleLit(true)
};

technique Default
{
    pass P0
    <
        string ExpressionEvaluator = "Particle";
    >
    {
        VertexShader = VS_Lit_Arr[ (IsReflectionPass) ? (2) : ((ParticleShadowEnabled) ? (1) : (0)) ];
        PixelShader  = PS_Lit_Arr[ (IsReflectionPass) ? (1) : (0) ];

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
