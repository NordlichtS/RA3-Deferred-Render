/* ============================================================================
GPUParticleDistortion.FX — GPU Particle Screen-Space Distortion (SM 3.0)
[ALLOW_INCLUDE: NO - Self-Contained Standalone FX]

- Purpose:
  Renders GPU particle distortion billboards into A8R8G8B8
  DistortionOffsetTexture (RenderBin = "Distorter", ExpressionEvaluator =
  "Particle") with soft-particle depth fade against WW3D.DepthTexture.
- Completed:
  * Self-contained against COMMON.FXH (zero dependency on ForwardParticle.fxh).
  * Fixed BUG-22 (removed dead Out.Position WorldViewProjection multiply).
  * Preserved world/view tangent frame and explicit normalize(bumpNormal).
  * Replaced NDCPosition depth lookup with VPOS (vpos + 0.5) / FrameBufferSize
    against WW3D.DepthTexture, disabled via PS array when IsReflectionPass ||
    !ReallyRenderSoftParticles || !ShouldDrawParticleSoft.
  * Removed Shroud and _M/_L techniques; outputs RG offset, B distortion-scaled
    blur tag (DISTORT_PARTICLE_BLUR_TAG * saturate(|x| + |y|)), and A opacity
    with ColorWriteEnable = 15.
- Planned:
  * Migrate DistortionOffsetTexture and all Distorter shaders to signed SNORM.
- Caveats:
  * NEVER reference pSkipConstants in pass states or shader array expressions.
  * SrcBlend / DestBlend / AlphaTestEnable are driven by ExpressionEvaluator =
    "Particle"; only AlphaBlendEnable / AlphaFunc / AlphaRef are fixed here.
============================================================================ */

#define SPECIAL_SAS_HEADER
#define FORBID_FACTION_COLOR
#include "COMMON.FXH"

int _SasGlobal : SasGlobal
<
    string UIWidget = "None";
    int3   SasVersion = int3(1, 0, 0);
    int    MaxLocalLights = 0;
    string RenderBin = "Distorter";
> = 0;

// ============================================================================
// Centralized Constants, Samplers & Self-Contained Particle Helpers
// ============================================================================

static const float DISTORT_PARTICLE_BLUR_TAG  = 0.5;                // Blue-channel blur strength tag in [0, 1]
static const float PARTICLE_VOLUME_SCALE      = 5.0;                // Vanilla soft-particle volume divisor
static const float PARTICLE_MIN_SIZE_EPS      = 1.0 / 65536.0;      // Guard against zero particleSize reciprocal
static const float CLIENT_FRAMES_PER_SECOND   = 30.0;               // Client frame rate for age conversion

#define MAX_VERTICES_PER_PARTICLE 9
#define MAX_KEYFRAMES             4
#define MAX_RANDOM_VALUES         16

static const int ShaderType_Additive          = 1;
static const int ShaderType_AdditiveAlphaTest = 2;
static const int ShaderType_Alpha             = 3;
static const int ShaderType_AlphaTest         = 4;
static const int ShaderType_Multiply          = 5;

static const float2 VertexCorners[MAX_VERTICES_PER_PARTICLE] =
{
    float2(-0.5, -0.5),
    float2( 0.5, -0.5),
    float2( 0.5,  0.5),
    float2(-0.5,  0.5),
    float2( 0.0,  0.0),
    float2(-0.25, -0.25),
    float2( 0.25, -0.25),
    float2( 0.25,  0.25),
    float2(-0.25,  0.25)
};

static const float4 RandomValues[MAX_RANDOM_VALUES] =
{
    float4(0.957897000503582, 0.378870525347763, 0.363571890095615, 0.328760908964182),
    float4(0.176237249178937, 0.914575110140635, 0.436093504459558, 0.347628420779846),
    float4(0.743218941783310, 0.442561117711613, 0.997454573448046, 0.362213792964882),
    float4(0.489662653412263, 0.666423292057291, 0.830569846431306, 0.974257713027646),
    float4(0.894767456143942, 0.823621517393205, 0.930970549797899, 0.0521984733736147),
    float4(0.141100733280401, 0.652700235943417, 0.00845252291957532, 0.643057387894008),
    float4(0.229798993431490, 0.897999019438672, 0.753821963794792, 0.131650373484698),
    float4(0.581538391481718, 0.283691652574809, 0.0915647105845903, 0.407480940983646),
    float4(0.270604393931209, 0.722818062726390, 0.169436725581230, 0.146905246115598),
    float4(0.599555574957733, 0.096453300376983, 0.876398320463974, 0.117222883790552),
    float4(0.510171077745377, 0.942157193101133, 0.195788791440078, 0.916756497322788),
    float4(0.0354679287382584, 0.534009408848821, 0.167321778635773, 0.557676417292525),
    float4(0.861564026888471, 0.225160105115149, 0.0823319997715926, 0.879003874699630),
    float4(0.173086589845635, 0.893518802437150, 0.0139240580314164, 0.178738120005564),
    float4(0.826938346482238, 0.771814362160947, 0.439535939575699, 0.493963016491650),
    float4(0.542361347073796, 0.721861671956157, 0.769731420798597, 0.587856677976187)
};

// ============================================================================
// SAS Particle Structures, Render Flags & Samplers
// ============================================================================

struct ParticleDraw
{
    float4 VideoTex_NumPerRow_LastFrame_SingleRow_isRand;
    float4 ColorAnimationFunctions[(MAX_KEYFRAMES - 1) * 2];
    float4 TimeKeys;
    int    ShaderType;
    float  SpeedMultiplier;
    float2 ColorScaleRange;
};

ParticleDraw Draw
<
    string UIWidget = "None";
    string SasBindAddress = "Particle.Draw";
> =
{
    float4(4.0, 15.0, -1.0, 0.0),
    float4(0.0, 0.0, 0.0, 1.0),
    float4(0.0, 0.0, 0.0, 1.0),
    float4(0.0, 0.0, 0.0, 1.0),
    float4(0.0, 0.0, 0.0, 1.0),
    float4(0.0, 0.0, 0.0, 1.0),
    float4(0.0, 0.0, 0.0, 1.0),
    float4(0.0, 0.0, 0.0, 0.0),
    ShaderType_Additive,
    1.0,
    float2(-0.1, 0.2)
};

struct ParticlePhysics
{
    float3 Gravity;
    float3 DriftVelocity;
    float2 VelocityDampingRange;
};

ParticlePhysics Physics
<
    string UIWidget = "None";
    string SasBindAddress = "Particle.Physics";
> =
{
    float3(0.0, 0.0, 0.0),
    float3(0.0, 0.0, 0.0),
    float2(1.0, 0.0)
};

struct ParticleUpdate
{
    float3 Size_Rate_Damping__Min;
    float3 Size_Rate_Damping__Spread;
    float3 XYRotation_Rate_Damping__Min;
    float3 XYRotation_Rate_Damping__Spread;
    float3 ZRotation_Rate_Damping__Min;
    float3 ZRotation_Rate_Damping__Spread;
};

ParticleUpdate Update
<
    string UIWidget = "None";
    string SasBindAddress = "Particle.Update";
> =
{
    float3(0.0, 0.0, 1.0),
    float3(10.0, 0.0, 0.0),
    float3(0.0, 0.0, 1.0),
    float3(0.0, 0.0, 0.0),
    float3(0.0, 0.0, 1.0),
    float3(0.0, 0.0, 0.0)
};

texture NormalTexture
<
    string UIWidget = "None";
    string SasBindAddress = "Particle.Draw.Texture";
>;
sampler2D NormalTextureSampler
<
    string Texture = "NormalTexture";
    string UIWidget = "None";
    string SasBindAddress = "Particle.Draw.Texture";
> = sampler_state
{
    Texture   = <NormalTexture>;
    MinFilter = 2; // D3DTEXF_LINEAR
    MagFilter = 2; // D3DTEXF_LINEAR
    MipFilter = 2; // D3DTEXF_LINEAR
    AddressU  = 1; // D3DTADDRESS_WRAP
    AddressV  = 1; // D3DTADDRESS_WRAP
};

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
    MinFilter = 1; // D3DTEXF_POINT
    MagFilter = 1; // D3DTEXF_POINT
    MipFilter = 0; // D3DTEXF_NONE
    AddressU  = 3; // D3DTADDRESS_CLAMP
    AddressV  = 3; // D3DTADDRESS_CLAMP
};

bool ShouldDrawParticleSoft
<
    string UIWidget = "None";
    string SasBindAddress = "Particle.Draw.ShouldDrawParticleSoft";
> = false;

bool ReallyRenderSoftParticles
<
    string UIWidget = "None";
    string SasBindAddress = "Particle.ReallyRenderSoftParticles";
> = true;

bool IsReflectionPass
<
    string UIWidget = "None";
    string SasBindAddress = "Deferred.IsReflectionPass";
> = false;

float2 FrameBufferSize
<
    string UIWidget = "None";
    string SasBindAddress = "WW3D.FrameBufferSize";
> = float2(1920.0, 1080.0);

float4x4 WorldView  : WorldView;
float4x4 Projection : Projection;
float4x3 View       : View;

// ============================================================================
// Self-Contained Particle Simulation & Random Helpers
// ============================================================================

float2 GetVertexTexCoord(float2 vertexCorner)
{
    return vertexCorner * float2(1.0, -1.0) + float2(0.5, 0.5);
}

float GetRandomFloatValue(float2 range, float index, float seed)
{
    float fraction = frac(seed * (11.0 / MAX_RANDOM_VALUES) + index * (3.0 / MAX_RANDOM_VALUES));
    return (range.x + RandomValues[fraction * MAX_RANDOM_VALUES].x * range.y);
}

float3 GetRandomFloatValues(float3 minimum, float3 range, float index, float seed)
{
    float fraction = frac(seed * (11.0 / MAX_RANDOM_VALUES) + index * (3.0 / MAX_RANDOM_VALUES));
    return minimum + RandomValues[fraction * MAX_RANDOM_VALUES].xyz * range;
}

float4 Particle_ComputeColor(float relativeAge, float particleSeed, bool allowRandomize)
{
    float4 color;
    if (relativeAge < Draw.TimeKeys.y)
    {
        color = Draw.ColorAnimationFunctions[0] * relativeAge + Draw.ColorAnimationFunctions[1];
    }
    else if (relativeAge < Draw.TimeKeys.z)
    {
        color = Draw.ColorAnimationFunctions[2] * relativeAge + Draw.ColorAnimationFunctions[3];
    }
    else
    {
        color = Draw.ColorAnimationFunctions[4] * relativeAge + Draw.ColorAnimationFunctions[5];
    }

    if (allowRandomize)
    {
        color *= GetRandomFloatValue(Draw.ColorScaleRange, particleSeed, 4.0);
    }
    return color;
}

float2 Particle_ComputeVideoTextureDefault(float frameNumber, float2 cornerTexCoord)
{
    float numPerRow = Draw.VideoTex_NumPerRow_LastFrame_SingleRow_isRand.x;
    float lastFrame = Draw.VideoTex_NumPerRow_LastFrame_SingleRow_isRand.y;

    frameNumber    = fmod(frameNumber, lastFrame);
    float2 uvOffset = float2(fmod(frameNumber, numPerRow), frameNumber / numPerRow);
    uvOffset       -= frac(uvOffset);
    return (uvOffset + cornerTexCoord) / numPerRow;
}

float CalculateDampingIntegral(float damping, float age)
{
    if (damping == 1.0)
    {
        damping = 1.0001;
    }
    return (pow(abs(damping), age) - 1.0) / log(abs(damping));
}

void Particle_ComputePhysics(
    out float3   particlePosition,
    out float    size,
    out float2x2 zRotationMatrix,
    float        age,
    float3       startPosition,
    float3       startVelocity,
    float        particleSeed
)
{
    float3 sizeRandoms    = GetRandomFloatValues(Update.Size_Rate_Damping__Min, Update.Size_Rate_Damping__Spread, particleSeed, 3.0);
    size                  = sizeRandoms.x + sizeRandoms.y * CalculateDampingIntegral(sizeRandoms.z, age);

    float velocityDamping           = GetRandomFloatValue(Physics.VelocityDampingRange, particleSeed, 13.0);
    float integratedDampedVelocity  = CalculateDampingIntegral(velocityDamping, age);

    particlePosition = startPosition
                     + startVelocity * integratedDampedVelocity
                     + (Physics.DriftVelocity + 0.5 * age * Physics.Gravity) * age;

    float2   xyVec        = particlePosition.xy - startPosition.xy;
    float3   xyRotRandoms = GetRandomFloatValues(Update.XYRotation_Rate_Damping__Min, Update.XYRotation_Rate_Damping__Spread, particleSeed, 9.0);
    float    xyRotation   = xyRotRandoms.x + xyRotRandoms.y * CalculateDampingIntegral(xyRotRandoms.z, age);
    float2x2 xyRotMat     = { 1.0, 0.0, 1.0, 0.0 };
    xyRotMat[0][0]        = cos(xyRotation);
    xyRotMat[0][1]        = -sin(xyRotation);
    xyRotMat[1][1]        = xyRotMat[0][0];
    xyRotMat[1][0]        = -xyRotMat[0][1];
    particlePosition.xy   = startPosition.xy + mul(xyVec, xyRotMat);

    float3 zRotRandoms    = GetRandomFloatValues(Update.ZRotation_Rate_Damping__Min, Update.ZRotation_Rate_Damping__Spread, particleSeed, 2.0);
    float  zRotation      = zRotRandoms.x + zRotRandoms.y * CalculateDampingIntegral(zRotRandoms.z, age);
    zRotationMatrix[0][0] = cos(zRotation);
    zRotationMatrix[0][1] = -sin(zRotation);
    zRotationMatrix[1][1] = zRotationMatrix[0][0];
    zRotationMatrix[1][0] = -zRotationMatrix[0][1];
}

// ============================================================================
// Vertex & Pixel Shaders (SM 3.0)
// ============================================================================

struct ParticleVSOutput
{
    float4   Position           : POSITION;
    float2   ParticleTexCoord   : TEXCOORD0;
    float4   Color              : TEXCOORD1;
    float3x3 TangentToViewSpace : TEXCOORD2;
    float2   SoftDepthParams    : TEXCOORD5; // x: particleViewZ / particleSize, y: 1.0 / particleSize
};

ParticleVSOutput VS_GPUParticleDistortion(
    float4 StartPositionLifeInFrames  : POSITION,
    float4 StartVelocityCreationFrame : TEXCOORD0,
    float2 SeedAndIndex               : TEXCOORD1
)
{
    ParticleVSOutput Out;

    float3 startPosition = StartPositionLifeInFrames.xyz;
    float  lifeInFrames  = StartPositionLifeInFrames.w;
    float3 startVelocity = StartVelocityCreationFrame.xyz;
    float  creationFrame = StartVelocityCreationFrame.w;
    float  seed          = SeedAndIndex.x;
    float  index         = SeedAndIndex.y;

    float age = Time * CLIENT_FRAMES_PER_SECOND - creationFrame;
    if (age > lifeInFrames)
    {
        index = 0.0;
    }

    float    relativeAge = age / lifeInFrames;
    float3   particlePosition;
    float    size;
    float2x2 zRotationMatrix;
    Particle_ComputePhysics(particlePosition, size, zRotationMatrix, age, startPosition, startVelocity, seed);

    // Billboard vertex corner in view-aligned basis
    float2 vertexCorner      = VertexCorners[index];
    float2 relativeCornerPos = mul(vertexCorner, zRotationMatrix);
    float3 xVector           = float3(View[0][0], View[1][0], View[2][0]);
    float3 zVector           = float3(View[0][1], View[1][1], View[2][1]);
    float3 cornerPosition    = particlePosition + size * (relativeCornerPos.x * xVector + relativeCornerPos.y * zVector);

    // Build tangent-to-view matrix matching vanilla screen-space distortion axes
    float3   normalDir           = cross(xVector, zVector);
    float3   worldNormal         = normalize(mul(normalDir, (float3x3)World));
    float3   worldTangent        = -zVector;
    float3   worldBinormal       = -xVector;
    float3x3 zRotation3D         = float3x3(float3(zRotationMatrix[0], 0.0), float3(zRotationMatrix[1], 0.0), float3(0.0, 0.0, 1.0));
    float3x3 tangentToWorldSpace = mul(transpose(zRotation3D), float3x3(-worldBinormal, -worldTangent, worldNormal));
    Out.TangentToViewSpace       = mul(tangentToWorldSpace, (float3x3)View);

    // Video texture frame coordinate
    float randomIndex     = GetRandomFloatValue(float2(0.0, 1.0), seed, 7.0) * Draw.VideoTex_NumPerRow_LastFrame_SingleRow_isRand.y;
    randomIndex          -= frac(randomIndex);
    float currentTexFrame = age * Draw.SpeedMultiplier + randomIndex;
    Out.ParticleTexCoord  = Particle_ComputeVideoTextureDefault(currentTexFrame, GetVertexTexCoord(vertexCorner));

    // Single projection (fixes BUG-22 dead WorldViewProjection) + soft depth scale
    float4 particlePosView = mul(float4(cornerPosition, 1.0), WorldView);
    Out.Position           = mul(particlePosView, Projection);

    float invParticleSize  = 1.0 / max(size / PARTICLE_VOLUME_SCALE, PARTICLE_MIN_SIZE_EPS);
    Out.SoftDepthParams    = float2(particlePosView.z * invParticleSize, invParticleSize);

    float4 color = Particle_ComputeColor(relativeAge, seed, true);
    color.xyz    = color.xyz * 2.0 - 1.0;
    Out.Color    = color;
    return Out;
}

float4 PS_GPUParticleDistortion(
    ParticleVSOutput In,
    float2           vpos : VPOS,
    uniform bool     shouldDrawParticleSoft
) : COLOR
{
    float4 normalMapSample = tex2D(NormalTextureSampler, In.ParticleTexCoord);
    float3 bumpNormal      = normalize(normalMapSample.xyz * 2.0 - 1.0);
    float3 normal          = mul(bumpNormal, In.TangentToViewSpace);
    float  alpha           = In.Color.w * normalMapSample.w;

    if (shouldDrawParticleSoft)
    {
        float2 uv          = (vpos + 0.5) / FrameBufferSize;
        float  bgDepth     = tex2D(DepthTextureSampler, uv).x;
        float  linearBlend = saturate(In.SoftDepthParams.x - bgDepth * In.SoftDepthParams.y);
        alpha             *= linearBlend;
    }

    float2 offset  = In.Color.xy * normal.xy;
    float  blurTag = DISTORT_PARTICLE_BLUR_TAG * saturate(abs(offset.x) + abs(offset.y));

    return float4(offset * 0.5 + 0.5, blurTag, alpha);
}

// ============================================================================
// Shader Array & Technique (Default Only)
// ============================================================================

int PSchooserExpr()
{
    return (ShouldDrawParticleSoft && ReallyRenderSoftParticles && !IsReflectionPass) ? (1) : (0);
}

PixelShader PS_GPUParticleDistortion_Arr[2] =
{
    compile ps_3_0 PS_GPUParticleDistortion(false),
    compile ps_3_0 PS_GPUParticleDistortion(true)
};

technique Default
{
    pass P0
    <
        string ExpressionEvaluator = "Particle";
    >
    {
        VertexShader     = compile vs_3_0 VS_GPUParticleDistortion();
        PixelShader      = PS_GPUParticleDistortion_Arr[ PSchooserExpr() ];
        FillMode         = SOLID;
        ZEnable          = true;
        ZFunc            = 4; // D3DCMP_LESSEQUAL
        ZWriteEnable     = false;
        CullMode         = None;
        AlphaBlendEnable = true;
        AlphaFunc        = GreaterEqual;
        AlphaRef         = 0x60;
        ColorWriteEnable = 15;
        StencilEnable    = false;
    }
}
