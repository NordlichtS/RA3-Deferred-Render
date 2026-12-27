/* ============================================================================
ForwardParticle.fxh — Shared SM 3.0 Particle Helpers, Samplers & Geometry Core
[ALLOW_INCLUDE: YES] (Self-includes COMMON.FXH; callers needing custom _SasGlobal
 must #define SPECIAL_SAS_HEADER before including)

- Purpose:
  Provides shared Particle SAS structs (Draw, Physics, Update), random tables,
  flipbook UV helpers, VPOS soft-particle depth fade, VS 1-tap VTF shadow
  lookup, accent-light averaging, _CreateShadowMap PS array, and opt-in
  perpendicular geometry particle core (#ifdef FORWARD_PARTICLE_GEOMETRY).
- Completed:
  * Added Deferred.IsReflectionPass & Deferred.ParticleShadowEnabled (outside
    pSkipConstants) for zero-branch Shader Array reflection simplification.
  * Replaced ProjectionI soft-particle depth reconstruction with VPOS +
    WW3D.FrameBufferSize sampling WW3D.DepthTexture (RH negative ViewZ).
  * Fixed GeometryParticle BUG-20 pivot offset via GEOMETRY_PIVOT_Z_OFFSET.
- Planned:
  * None.
- Caveats:
  * Max #include depth <= 2 (Particle.FX -> ForwardParticle.fxh -> COMMON.FXH).
  * NEVER reference pSkipConstants (NoCloudMultiplier, DirectionalLight, etc.)
    inside pass {} RenderState expressions or Shader Array index expressions.
============================================================================ */

#ifndef FORWARD_PARTICLE_FXH
#define FORWARD_PARTICLE_FXH

#ifndef FORBID_FACTION_COLOR
#define FORBID_FACTION_COLOR
#endif

#include "COMMON.FXH"

// ============================================================================
// Shared Particle Constants & State Macros
// ============================================================================

#define PARTICLE_ALPHATEST_REF 0x60

#define PARTICLE_SETUP_ALPHA_BLEND_AND_TEST \
    AlphaBlendEnable = true;                \
    AlphaFunc        = GreaterEqual;        \
    AlphaRef         = PARTICLE_ALPHATEST_REF

static const float CLIENT_FRAMES_PER_SECOND    = 30.0;
static const float PARTICLE_SHADOW_CLIP_ALPHA  = 0.1;
static const float PARTICLE_MIN_SOFT_SIZE      = 1.0 / 1024.0;

static const int ShaderType_Additive          = 1;
static const int ShaderType_AdditiveAlphaTest = 2;
static const int ShaderType_Alpha             = 3;
static const int ShaderType_AlphaTest         = 4;
static const int ShaderType_Multiply          = 5;

static const int SOFTBLEND_ADDITIVE = 0;
static const int SOFTBLEND_ALPHA    = 1;
static const int SOFTBLEND_DISABLED = 2;

static const int ROTATION_OFF           = 0;
static const int ROTATE_AROUND_VELOCITY = 1;
static const int ROTATE_IN_WORLD_SPACE  = 2;

// ============================================================================
// Transformations, Global Toggles & Particle SAS Bindings
// ============================================================================

float4x4 WorldView  : WorldView;
float4x4 Projection : Projection;
float4x3 View       : View;

float2 FrameBufferSize
<
    string UIWidget = "None";
    string SasBindAddress = "WW3D.FrameBufferSize";
> = float2(1920.0, 1080.0);

bool IsReflectionPass
<
    string UIWidget = "None";
    string SasBindAddress = "Deferred.IsReflectionPass";
> = false;

bool ParticleShadowEnabled
<
    string UIWidget = "None";
    string SasBindAddress = "Deferred.ParticleShadowEnabled";
> = false;

bool ShouldDrawParticleSoft
<
    string UIWidget = "None";
    string SasBindAddress = "Particle.Draw.ShouldDrawParticleSoft";
> = false;

#define MAX_KEYFRAMES             4
#define MAX_VERTICES_PER_PARTICLE 9
#define MAX_RANDOM_VALUES         16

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
    1,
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

// ============================================================================
// Samplers (Particle Texture, Linear Depth, ShadowMap VTF)
// ============================================================================

texture ParticleTexture
<
    string UIWidget = "None";
    string SasBindAddress = "Particle.Draw.Texture";
>;
sampler2D ParticleTextureSampler
<
    string Texture = "ParticleTexture";
    string UIWidget = "None";
    string SasBindAddress = "Particle.Draw.Texture";
> = sampler_state
{
    Texture   = <ParticleTexture>;
    MinFilter = 2;
    MagFilter = 2;
    MipFilter = 2;
    AddressU  = 3;
    AddressV  = 3;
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
    MinFilter = 1;
    MagFilter = 1;
    MipFilter = 0;
    AddressU  = 3;
    AddressV  = 3;
};

texture ShadowMap
<
    string UIWidget = "None";
    string SasBindAddress = "Sas.Shadow[0].ShadowMap";
>;
sampler2D ShadowMapSampler
<
    string Texture = "ShadowMap";
    string UIWidget = "None";
    string SasBindAddress = "Sas.Shadow[0].ShadowMap";
> = sampler_state
{
    Texture   = <ShadowMap>;
    MinFilter = 1;
    MagFilter = 1;
    MipFilter = 0;
    AddressU  = 3;
    AddressV  = 3;
};

// ============================================================================
// Random Table, Billboard Corners & Particle Math Helpers
// ============================================================================

static const float4 RandomValues[MAX_RANDOM_VALUES] =
{
    float4(0.957897000503582,  0.378870525347763,  0.363571890095615,  0.328760908964182),
    float4(0.176237249178937,  0.914575110140635,  0.436093504459558,  0.347628420779846),
    float4(0.74321894178331,   0.442561117711613,  0.997454573448046,  0.362213792964882),
    float4(0.489662653412263,  0.666423292057291,  0.830569846431306,  0.974257713027646),
    float4(0.894767456143942,  0.823621517393205,  0.930970549797899,  0.0521984733736147),
    float4(0.141100733280401,  0.652700235943417,  0.00845252291957532, 0.643057387894008),
    float4(0.22979899343149,   0.897999019438672,  0.753821963794792,  0.131650373484698),
    float4(0.581538391481718,  0.283691652574809,  0.0915647105845903, 0.407480940983646),
    float4(0.270604393931209,  0.72281806272639,   0.16943672558123,   0.146905246115598),
    float4(0.599555574957733,  0.096453300376983,  0.876398320463974,  0.117222883790552),
    float4(0.510171077745377,  0.942157193101133,  0.195788791440078,  0.916756497322788),
    float4(0.0354679287382584, 0.534009408848821,  0.167321778635773,  0.557676417292525),
    float4(0.861564026888471,  0.225160105115149,  0.0823319997715926, 0.87900387469963),
    float4(0.173086589845635,  0.89351880243715,   0.0139240580314164, 0.178738120005564),
    float4(0.826938346482238,  0.771814362160947,  0.439535939575699,  0.49396301649165),
    float4(0.542361347073796,  0.721861671956157,  0.769731420798597,  0.587856677976187)
};

float GetRandomFloatValue(float2 range, float index, float seed)
{
    float fraction = frac(seed * (11.0 / MAX_RANDOM_VALUES) + index * (3.0 / MAX_RANDOM_VALUES));
    return range.x + RandomValues[fraction * MAX_RANDOM_VALUES].x * range.y;
}

float2 GetRandomFloatValues(float2 minimum, float2 range, float index, float seed)
{
    float fraction = frac(seed * (11.0 / MAX_RANDOM_VALUES) + index * (3.0 / MAX_RANDOM_VALUES));
    return minimum + RandomValues[fraction * MAX_RANDOM_VALUES].xy * range;
}

float3 GetRandomFloatValues(float3 minimum, float3 range, float index, float seed)
{
    float fraction = frac(seed * (11.0 / MAX_RANDOM_VALUES) + index * (3.0 / MAX_RANDOM_VALUES));
    return minimum + RandomValues[fraction * MAX_RANDOM_VALUES].xyz * range;
}

float4 GetRandomFloatValues(float4 minimum, float4 range, float index, float seed)
{
    float fraction = frac(seed * (11.0 / MAX_RANDOM_VALUES) + index * (3.0 / MAX_RANDOM_VALUES));
    return minimum + RandomValues[fraction * MAX_RANDOM_VALUES] * range;
}

#ifndef FORWARD_PARTICLE_GEOMETRY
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

float2 GetVertexTexCoord(float2 vertexCorner)
{
    return vertexCorner * float2(1.0, -1.0) + float2(0.5, 0.5);
}
#endif

float CalculateDampingIntegral(float damping, float age)
{
    if (damping == 1.0)
    {
        damping = 1.0001;
    }
    float safeDamping = max(damping, 1.0 / 65536.0);
    return (pow(safeDamping, age) - 1.0) / log(safeDamping);
}

float3 CalculateDampingIntegral(float3 damping, float age)
{
    if (damping.x == 1.0)
    {
        damping.x = 1.0001;
    }
    if (damping.y == 1.0)
    {
        damping.y = 1.0001;
    }
    if (damping.z == 1.0)
    {
        damping.z = 1.0001;
    }
    float3 safeDamping = max(damping, 1.0 / 65536.0);
    return (pow(safeDamping, age) - 1.0) / log(safeDamping);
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

    frameNumber     = fmod(frameNumber, lastFrame);
    float2 uvOffset = float2(fmod(frameNumber, numPerRow), frameNumber / numPerRow);
    uvOffset       -= frac(uvOffset);
    return (uvOffset + cornerTexCoord) / numPerRow;
}

float2 Particle_ComputeVideoTextureSingleRow(float colNum, float2 cornerTexCoord, int rowNum)
{
    float  numPerRow = Draw.VideoTex_NumPerRow_LastFrame_SingleRow_isRand.x;
    float2 uvOffset  = float2(colNum, rowNum);
    uvOffset        -= frac(uvOffset);
    return (uvOffset + cornerTexCoord) / numPerRow;
}

void Particle_ComputeVideoTexture(
    float      age,
    float      seed,
    float2     vertexCorner,
    float2     texCoord,
    out float2 particleTexCoord,
    out float3 nextFrameTexCoord
)
{
    float currentTexFrame = age * Draw.SpeedMultiplier;
    float numFramesPerRow = Draw.VideoTex_NumPerRow_LastFrame_SingleRow_isRand.x;
    float singleRow       = Draw.VideoTex_NumPerRow_LastFrame_SingleRow_isRand.z;
    float isRand          = Draw.VideoTex_NumPerRow_LastFrame_SingleRow_isRand.a;

    int randNumRow = GetRandomFloatValue(float2(0.0, numFramesPerRow), seed, 2.0);
    int randNumCol = GetRandomFloatValue(float2(0.0, numFramesPerRow), seed, 7.0);

    numFramesPerRow -= 1.0;
    float frameToPlay     = min(currentTexFrame, numFramesPerRow);
    float nextFrameToPlay = min(currentTexFrame + 1.0, numFramesPerRow);

    if ((singleRow > 0.0) && (isRand == 0.0))
    {
        particleTexCoord     = Particle_ComputeVideoTextureSingleRow(frameToPlay, texCoord, singleRow - 1.0);
        nextFrameTexCoord.xy = Particle_ComputeVideoTextureSingleRow(nextFrameToPlay, texCoord, singleRow - 1.0);
        nextFrameTexCoord.z  = frac(frameToPlay);
    }
    else if (isRand != 0.0)
    {
        particleTexCoord     = Particle_ComputeVideoTextureSingleRow(randNumCol, texCoord, randNumRow);
        nextFrameTexCoord.xy = particleTexCoord.xy;
        nextFrameTexCoord.z  = 0.0;
    }
    else if (singleRow == -1.0)
    {
        particleTexCoord     = Particle_ComputeVideoTextureSingleRow(frameToPlay, texCoord, randNumRow);
        nextFrameTexCoord.xy = Particle_ComputeVideoTextureSingleRow(nextFrameToPlay, texCoord, randNumRow);
        nextFrameTexCoord.z  = frac(frameToPlay);
    }
    else
    {
        particleTexCoord     = Particle_ComputeVideoTextureDefault(currentTexFrame, texCoord);
        nextFrameTexCoord.xy = Particle_ComputeVideoTextureDefault(currentTexFrame + 1.0, texCoord);
        nextFrameTexCoord.z  = frac(currentTexFrame);
    }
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
    float3 sizeRandoms = GetRandomFloatValues(
        Update.Size_Rate_Damping__Min,
        Update.Size_Rate_Damping__Spread,
        particleSeed,
        3.0
    );

    size = sizeRandoms.x + sizeRandoms.y * CalculateDampingIntegral(sizeRandoms.z, age);

    float velocityDamping          = GetRandomFloatValue(Physics.VelocityDampingRange, particleSeed, 13.0);
    float integratedDampedVelocity = CalculateDampingIntegral(velocityDamping, age);

    particlePosition = startPosition
                     + startVelocity * integratedDampedVelocity
                     + (Physics.DriftVelocity + 0.5 * age * Physics.Gravity) * age;

    float2 xyVec = particlePosition.xy - startPosition.xy;
    float3 xyRotRandoms = GetRandomFloatValues(
        Update.XYRotation_Rate_Damping__Min,
        Update.XYRotation_Rate_Damping__Spread,
        particleSeed,
        9.0
    );
    float xyRotation = xyRotRandoms.x + xyRotRandoms.y * CalculateDampingIntegral(xyRotRandoms.z, age);

    float sinXY = 0.0;
    float cosXY = 0.0;
    sincos(xyRotation, sinXY, cosXY);
    float2x2 xyRotationMatrix = { cosXY, -sinXY, sinXY, cosXY };
    particlePosition.xy = startPosition.xy + mul(xyVec, xyRotationMatrix);

    float3 zRotRandoms = GetRandomFloatValues(
        Update.ZRotation_Rate_Damping__Min,
        Update.ZRotation_Rate_Damping__Spread,
        particleSeed,
        2.0
    );
    float zRotation = zRotRandoms.x + zRotRandoms.y * CalculateDampingIntegral(zRotRandoms.z, age);

    float sinZ = 0.0;
    float cosZ = 0.0;
    sincos(zRotation, sinZ, cosZ);
    zRotationMatrix = float2x2(cosZ, -sinZ, sinZ, cosZ);
}

// ============================================================================
// Deferred Pipeline Particle Helpers (Shadow VTF, VPOS Soft Fade, Accent Light)
// ============================================================================

// 1-tap VTF shadow lookup in VS against ShadowMapWorldToShadow (returns 1.0 if out of bounds)
float SampleParticleShadowVS(float3 worldPos)
{
    float4 shadowClip = mul(float4(worldPos, 1.0), ShadowMapWorldToShadow);
    float3 shadowUV   = shadowClip.xyz / shadowClip.w;
    if (any(shadowUV.xy < 0.0) || any(shadowUV.xy > 1.0) || (shadowUV.z <= 0.0) || (shadowUV.z >= 1.0))
    {
        return 1.0;
    }

    float shadowSample = tex2Dlod(ShadowMapSampler, float4(shadowUV.xy, 0.0, 0.0)).x;
    return saturate((shadowSample - shadowUV.z) * 128 ); // softer than object 256
}

// VPOS-aligned soft particle depth fade against WW3D.DepthTexture (RH negative ViewZ)
float EvaluateParticleSoftFade(float2 vpos, float particleViewZ, float particleSize)
{
    float2 uv      = (vpos + 0.5) / FrameBufferSize;
    float  bgDepth = tex2D(DepthTextureSampler, uv).x;
    return saturate(particleViewZ / particleSize - bgDepth / particleSize);
}

// Half-Lambert average of DirectionalLight[1..2] + AmbientLightColor
float3 EvaluateParticleAccentLight(float3 dir)
{
    return 0.5 * (
        DirectionalLight[1].Color * (dot(dir, DirectionalLight[1].Direction) * 0.5 + 0.5) +
        DirectionalLight[2].Color * (dot(dir, DirectionalLight[2].Direction) * 0.5 + 0.5)
    ) + AmbientLightColor;
}

// Preshader-safe soft blend selector (disables soft fade in WaterReflection pass)
int GetSoftBlendModeExpr()
{
    return (IsReflectionPass || !ShouldDrawParticleSoft)
        ? (SOFTBLEND_DISABLED)
        : ((Draw.ShaderType == ShaderType_Alpha) ? (SOFTBLEND_ALPHA) : (SOFTBLEND_ADDITIVE));
}

// ============================================================================
// Shared _CreateShadowMap PS & Array (Used by All 9 GPU Particle Shaders)
// ============================================================================

struct ParticleShadowVSOutput
{
    float4 Position         : POSITION;
    float2 ParticleTexCoord : TEXCOORD0;
    float4 Color            : COLOR0;
    float  Depth            : TEXCOORD1;
};

#ifndef FORWARD_PARTICLE_GEOMETRY
ParticleShadowVSOutput VS_ParticleShadow(
    float4 StartPositionLifeInFrames  : POSITION,
    float4 StartVelocityCreationFrame : TEXCOORD0,
    float2 SeedAndIndex               : TEXCOORD1
)
{
    ParticleShadowVSOutput Out;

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

    float4 clipPos = mul(mul(float4(cornerPosition, 1.0), WorldView), Projection);
    Out.Position   = clipPos;
    Out.Depth      = clipPos.z / clipPos.w;

    float3 dummyNext;
    Particle_ComputeVideoTexture(age, Seed, vertexCorner, GetVertexTexCoord(vertexCorner), Out.ParticleTexCoord, dummyNext);
    Out.Color = Particle_ComputeColor(relativeAge, Seed, true);
    return Out;
}
#endif

float4 PS_ParticleCreateShadowMap(ParticleShadowVSOutput In, uniform int shaderType) : COLOR
{
    float4 textureColor = tex2D(ParticleTextureSampler, In.ParticleTexCoord);
    float4 color        = textureColor * In.Color;

    if (shaderType == ShaderType_Additive)
    {
        clip(dot(color.rgb, float3(1, 1, 1)) - 3.0 * PARTICLE_SHADOW_CLIP_ALPHA);
    }
    else if (shaderType == ShaderType_Multiply)
    {
        clip(3.0 * PARTICLE_SHADOW_CLIP_ALPHA - dot(color.rgb, float3(1, 1, 1)));
    }
    else if ((shaderType == ShaderType_AdditiveAlphaTest) || (shaderType == ShaderType_Alpha) || (shaderType == ShaderType_AlphaTest))
    {
        clip(color.a - PARTICLE_SHADOW_CLIP_ALPHA);
    }

    return In.Depth;
}

PixelShader PSCreateShadowMap_Array[6] =
{
    compile ps_2_0 PS_ParticleCreateShadowMap(0),
    compile ps_2_0 PS_ParticleCreateShadowMap(ShaderType_Additive),
    compile ps_2_0 PS_ParticleCreateShadowMap(ShaderType_AdditiveAlphaTest),
    compile ps_2_0 PS_ParticleCreateShadowMap(ShaderType_Alpha),
    compile ps_2_0 PS_ParticleCreateShadowMap(ShaderType_AlphaTest),
    compile ps_2_0 PS_ParticleCreateShadowMap(ShaderType_Multiply)
};

// ============================================================================
// Opt-In Perpendicular Geometry Particle Core (#ifdef FORWARD_PARTICLE_GEOMETRY)
// ============================================================================

#ifdef FORWARD_PARTICLE_GEOMETRY

#ifndef GEOMETRY_PIVOT_Z_OFFSET
#define GEOMETRY_PIVOT_Z_OFFSET 0.0
#endif

static const float PARTICLE_VOLUME_SCALE = 1.5;

static const float3 GEOMETRY_VERTEX_CORNERS[MAX_VERTICES_PER_PARTICLE] =
{
    float3( 0.5,  0.5, GEOMETRY_PIVOT_Z_OFFSET),
    float3( 0.5, -0.5, GEOMETRY_PIVOT_Z_OFFSET),
    float3(-0.5, -0.5, GEOMETRY_PIVOT_Z_OFFSET),
    float3(-0.5,  0.5, GEOMETRY_PIVOT_Z_OFFSET),
    float3( 0.5,  0.0,  0.5 + GEOMETRY_PIVOT_Z_OFFSET),
    float3( 0.5,  0.0, -0.5 + GEOMETRY_PIVOT_Z_OFFSET),
    float3(-0.5,  0.0, -0.5 + GEOMETRY_PIVOT_Z_OFFSET),
    float3(-0.5,  0.0,  0.5 + GEOMETRY_PIVOT_Z_OFFSET),
    float3( 0.0,  0.0,  0.0)
};

static const float2 GEOMETRY_VERTEX_TEXCOORDS[MAX_VERTICES_PER_PARTICLE] =
{
    float2(0.0, 0.0),
    float2(0.0, 1.0),
    float2(1.0, 1.0),
    float2(1.0, 0.0),
    float2(0.0, 0.0),
    float2(0.0, 1.0),
    float2(1.0, 1.0),
    float2(1.0, 0.0),
    float2(0.0, 0.0)
};

struct ParticleGeometryUpdate
{
    float3 StartSizeMinimums;
    float3 StartSizeSpreads;
    float3 SizeRateMinimums;
    float3 SizeRateSpreads;
    float3 SizeDampingMinimums;
    float3 SizeDampingSpreads;
    float3 AngleMinimums;
    float3 AngleSpreads;
    float3 AngularRateMinimums;
    float3 AngularRateSpreads;
    float2 AngleDampingMin_AngleDampingSpread;
    int    RotationType;
};

ParticleGeometryUpdate GeometryUpdate
<
    string UIWidget = "None";
    string SasBindAddress = "Particle.GeometryUpdate";
> =
{
    float3(0.0, 0.0, 0.0),
    float3(0.0, 0.0, 0.0),
    float3(0.0, 0.0, 0.0),
    float3(0.0, 0.0, 0.0),
    float3(0.0, 0.0, 0.0),
    float3(0.0, 0.0, 0.0),
    float3(0.0, 0.0, 0.0),
    float3(0.0, 0.0, 0.0),
    float3(0.0, 0.0, 0.0),
    float3(0.0, 0.0, 0.0),
    float2(0.0, 0.0),
    0
};

float3 GeometryParticle_ComputeSize(float age, float particleSeed)
{
    float3 sizeStart   = GetRandomFloatValues(GeometryUpdate.StartSizeMinimums, GeometryUpdate.StartSizeSpreads, particleSeed, 3.0);
    float3 sizeRate    = GetRandomFloatValues(GeometryUpdate.SizeRateMinimums, GeometryUpdate.SizeRateSpreads, particleSeed, 3.0);
    float3 sizeDamping = GetRandomFloatValues(GeometryUpdate.SizeDampingMinimums, GeometryUpdate.SizeDampingSpreads, particleSeed, 3.0);
    return sizeStart + sizeRate * CalculateDampingIntegral(sizeDamping, age);
}

float3 GeometryParticle_ComputeAngles(float age, float particleSeed)
{
    float3 angleStart   = GetRandomFloatValues(GeometryUpdate.AngleMinimums, GeometryUpdate.AngleSpreads, particleSeed, 3.0);
    float3 angleRate    = GetRandomFloatValues(GeometryUpdate.AngularRateMinimums, GeometryUpdate.AngularRateSpreads, particleSeed, 3.0);
    float  angleDamping = GetRandomFloatValue(GeometryUpdate.AngleDampingMin_AngleDampingSpread, particleSeed, 3.0);
    return angleStart + angleRate * CalculateDampingIntegral(angleDamping, age);
}

float3 GeometryParticle_UpdatePosition(
    float3     startPosition,
    float3     startVelocity,
    float      age,
    float      particleSeed,
    out float3 finalVelocity
)
{
    float velocityDamping          = GetRandomFloatValue(Physics.VelocityDampingRange, particleSeed, 13.0);
    float integratedDampedVelocity = CalculateDampingIntegral(velocityDamping, age);
    finalVelocity = startVelocity * integratedDampedVelocity + (Physics.DriftVelocity + 0.5 * age * Physics.Gravity) * age;
    return startPosition + finalVelocity;
}

float3x3 Matrix33FromEulerSinCosXYZ(float3 eulerSin, float3 eulerCos)
{
    float cc = eulerCos.x * eulerCos.z;
    float cs = eulerCos.x * eulerSin.z;
    float sc = eulerSin.x * eulerCos.z;
    float ss = eulerSin.x * eulerSin.z;

    return float3x3(
        eulerCos.y * eulerCos.z,                 eulerCos.y * eulerSin.z,                 -eulerSin.y,
        eulerSin.y * sc - cs,                    eulerSin.y * ss + cc,                     eulerCos.y * eulerSin.x,
        eulerSin.y * cc + ss,                    eulerSin.y * cs - sc,                     eulerCos.y * eulerCos.x
    );
}

float3x3 Matrix33FromEulerXYZ(float3 euler)
{
    float3 eulerSin = 0.0;
    float3 eulerCos = 0.0;
    sincos(euler, eulerSin, eulerCos);
    return Matrix33FromEulerSinCosXYZ(eulerSin, eulerCos);
}

float3x3 ObjectLookAt(float3 lookAtDirection)
{
    float len1 = length(lookAtDirection);
    float len2 = length(lookAtDirection.xy);

    float sinp = (len1 != 0.0) ? (lookAtDirection.z / len1) : (0.0);
    float cosp = (len1 != 0.0) ? (len2 / len1) : (1.0);
    float siny = (len2 != 0.0) ? (lookAtDirection.y / len2) : (0.0);
    float cosy = (len2 != 0.0) ? (lookAtDirection.x / len2) : (1.0);

    return Matrix33FromEulerSinCosXYZ(float3(0.0, -sinp, siny), float3(1.0, cosp, cosy));
}

struct GeometryParticleVSOutput
{
    float4 Position          : POSITION;
    float2 ParticleTexCoord  : TEXCOORD0;
    float4 Color             : COLOR0;
    float3 NextFrameTexCoord : TEXCOORD1;
    float2 SoftParams        : TEXCOORD2; // x: ViewZ, y: particleSize
};

float3 ComputeGeometryParticleWorldCorner(
    float3      StartPosition,
    float3      StartVelocity,
    float       age,
    float       Seed,
    float       Index,
    uniform int rotationType,
    out float   outParticleSize
)
{
    float3 finalVelocity;
    float3 particlePosition = GeometryParticle_UpdatePosition(StartPosition, StartVelocity, age, Seed, finalVelocity);
    float3 size             = GeometryParticle_ComputeSize(age, Seed);
    float3 cornerPosition   = GEOMETRY_VERTEX_CORNERS[Index] * size;

    if (rotationType != ROTATION_OFF)
    {
        float3   eulerAngles  = GeometryParticle_ComputeAngles(age, Seed);
        float3x3 rotateMatrix = Matrix33FromEulerXYZ(eulerAngles);

        if (rotationType == ROTATE_AROUND_VELOCITY)
        {
            if (dot(finalVelocity, finalVelocity) < (1024 * 1024))
            {
                finalVelocity = StartVelocity;
            }
            rotateMatrix = mul(rotateMatrix, ObjectLookAt(finalVelocity));
        }

        cornerPosition = mul(cornerPosition, rotateMatrix);
    }

    outParticleSize = max(size.x / PARTICLE_VOLUME_SCALE, PARTICLE_MIN_SOFT_SIZE);
    return cornerPosition + particlePosition;
}

GeometryParticleVSOutput VS_GeometryParticle(
    float4      StartPositionLifeInFrames  : POSITION,
    float4      StartVelocityCreationFrame : TEXCOORD0,
    float2      SeedAndIndex               : TEXCOORD1,
    uniform int rotationType
)
{
    GeometryParticleVSOutput Out;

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

    float  particleSize   = PARTICLE_MIN_SOFT_SIZE;
    float3 cornerPosition = ComputeGeometryParticleWorldCorner(
        StartPosition, StartVelocity, age, Seed, Index, rotationType, particleSize
    );

    float4 particlePosView = mul(float4(cornerPosition, 1.0), WorldView);
    Out.Position           = mul(particlePosView, Projection);
    Out.SoftParams         = float2(particlePosView.z, particleSize);

    Particle_ComputeVideoTexture(
        age, Seed, GEOMETRY_VERTEX_CORNERS[Index].xy, GEOMETRY_VERTEX_TEXCOORDS[Index],
        Out.ParticleTexCoord, Out.NextFrameTexCoord
    );

    float relativeAge = age / LifeInFrames;
    Out.Color         = Particle_ComputeColor(relativeAge, Seed, true);
    return Out;
}

float4 PS_GeometryParticle(GeometryParticleVSOutput In, float2 vpos : VPOS, uniform int blendMode) : COLOR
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

    return color;
}

ParticleShadowVSOutput VS_GeometryShadow(
    float4      StartPositionLifeInFrames  : POSITION,
    float4      StartVelocityCreationFrame : TEXCOORD0,
    float2      SeedAndIndex               : TEXCOORD1,
    uniform int rotationType
)
{
    ParticleShadowVSOutput Out;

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

    float  unusedSize     = 0.0;
    float3 cornerPosition = ComputeGeometryParticleWorldCorner(
        StartPosition, StartVelocity, age, Seed, Index, rotationType, unusedSize
    );

    float4 clipPos = mul(mul(float4(cornerPosition, 1.0), WorldView), Projection);
    Out.Position   = clipPos;
    Out.Depth      = clipPos.z / clipPos.w;

    float3 dummyNext;
    Particle_ComputeVideoTexture(
        age, Seed, GEOMETRY_VERTEX_CORNERS[Index].xy, GEOMETRY_VERTEX_TEXCOORDS[Index],
        Out.ParticleTexCoord, dummyNext
    );

    float relativeAge = age / LifeInFrames;
    Out.Color         = Particle_ComputeColor(relativeAge, Seed, true);
    return Out;
}

VertexShader VS_Geometry_Arr[3] =
{
    compile vs_3_0 VS_GeometryParticle(ROTATION_OFF),
    compile vs_3_0 VS_GeometryParticle(ROTATE_AROUND_VELOCITY),
    compile vs_3_0 VS_GeometryParticle(ROTATE_IN_WORLD_SPACE)
};

PixelShader PS_Geometry_Arr[3] =
{
    compile ps_3_0 PS_GeometryParticle(SOFTBLEND_ADDITIVE),
    compile ps_3_0 PS_GeometryParticle(SOFTBLEND_ALPHA),
    compile ps_3_0 PS_GeometryParticle(SOFTBLEND_DISABLED)
};

VertexShader VS_GeometryShadow_Arr[3] =
{
    compile vs_2_0 VS_GeometryShadow(ROTATION_OFF),
    compile vs_2_0 VS_GeometryShadow(ROTATE_AROUND_VELOCITY),
    compile vs_2_0 VS_GeometryShadow(ROTATE_IN_WORLD_SPACE)
};

#endif // FORWARD_PARTICLE_GEOMETRY

#endif // FORWARD_PARTICLE_FXH
