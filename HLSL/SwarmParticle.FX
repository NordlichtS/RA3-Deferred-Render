/* ============================================================================
SwarmParticle.FX — Velocity-Stretched Swarm Particle Shader (SM 3.0)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  Renders additive velocity-stretched swarm particles with speed-based motion
  blur opacity fade and Gamma 2.0 linearization.
- Completed:
  * Upgraded to vs_3_0 / ps_3_0 and Gamma 2.0 on DiffuseTexture.
  * Fixed BUG-02 (explicit AlphaTestEnable = false), removed dead sphere normal
    (BUG-21), dead EnvironmentTexture (BUG-19), dead lighting, Shroud, and Fog.
  * Set ColorWriteEnable = 7, FillMode = SOLID, StencilEnable = false.
- Planned:
  * None.
- Caveats:
  * Preserves linear HDR tint float4(0.45, 0.9, 5.0, 1.0) * 2.0 without squaring.
============================================================================ */

#define FORBID_FACTION_COLOR
#include "COMMON.FXH"

static const float4 SWARM_TINT_LINEAR = float4(0.45, 0.9, 5.0, 1.0) * 2.0;

float3 PhaseOffset
<
    string UIWidget = "None";
    string SasBindAddress = "Particle.Draw.PhaseOffset";
> = float3(0.0, 0.0, 0.0);

float PhaseOpacity
<
    string UIWidget = "None";
    string SasBindAddress = "Particle.Draw.PhaseOpacity";
> = 1.0;

float4x4 View        : View;
float4x3 ViewInverse : ViewInverse;

float OpaqueSpeed
<
    string UIName = "OpaqueSpeed";
    float  UIMin = 0.0;
    float  UIMax = 10000.0;
> = 0.0;

float TransparentSpeed
<
    string UIName = "TransparentSpeed";
    float  UIMin = 0.0;
    float  UIMax = 10000.0;
> = 100.0;

float SpeedStretchAmount
<
    string UIName = "SpeedStretchAmount";
    float  UIMin = 0.0;
    float  UIMax = 10000.0;
> = 1.0;

texture DiffuseTexture
<
    string UIWidget = "None";
    string SasBindAddress = "Particle.Draw.Texture";
>;
sampler2D DiffuseTextureSampler
<
    string Texture = "DiffuseTexture";
    string UIWidget = "None";
    string SasBindAddress = "Particle.Draw.Texture";
> = sampler_state
{
    Texture   = <DiffuseTexture>;
    MinFilter = 2;
    MagFilter = 2;
    MipFilter = 2;
    AddressU  = 1;
    AddressV  = 1;
};

struct VSInput
{
    float3 Position        : POSITION;
    float2 DiffuseTexCoord : TEXCOORD0;
    float3 Velocity        : TEXCOORD1;
};

struct VSOutput
{
    float4 Position        : POSITION;
    float2 DiffuseTexCoord : TEXCOORD0;
    float  Opacity         : TEXCOORD1;
};

VSOutput VS_Swarm(VSInput Input)
{
    VSOutput Output;

    float4 viewPosCenter      = mul(float4(Input.Position, 1.0), View);
    viewPosCenter.w           = 1.0;
    float4 viewVelocityOffset = mul(float4(Input.Position + Input.Velocity, 1.0), View);
    float3 viewVelocity       = viewVelocityOffset.xyz - viewPosCenter.xyz;

    float speed          = length(Input.Velocity);
    float3 velocityVecY  = normalize(viewVelocity);
    float3 velocityVecX  = normalize(cross(velocityVecY, viewPosCenter.xyz));
    float2 normOffset    = Input.DiffuseTexCoord * 2.0 - 1.0;
    float  halfSize      = 0.5;

    float4 vertexViewPos = viewPosCenter;
    vertexViewPos.xyz   += normOffset.x * halfSize * velocityVecX;
    vertexViewPos.xyz   += (halfSize + speed * SpeedStretchAmount) * (normOffset.y * velocityVecY);
    vertexViewPos.w      = 1.0;

    float fadeInterpolant = saturate((speed - OpaqueSpeed) / (TransparentSpeed - OpaqueSpeed));
    float motionBlurFade  = 1.0 - fadeInterpolant;

    float3 worldPosition   = mul(vertexViewPos, ViewInverse) + PhaseOffset;
    Output.Position        = mul(float4(worldPosition, 1.0), ViewProjection);
    Output.DiffuseTexCoord = Input.DiffuseTexCoord;
    Output.Opacity         = motionBlurFade * PhaseOpacity;
    return Output;
}

float4 PS_Swarm(VSOutput Input) : COLOR
{
    float4 diffuseTex = tex2D(DiffuseTextureSampler, Input.DiffuseTexCoord);
    diffuseTex.rgb   *= diffuseTex.rgb;
    return diffuseTex * float4(1.0, 1.0, 1.0, Input.Opacity) * SWARM_TINT_LINEAR;
}

technique Default
{
    pass pass0
    {
        VertexShader     = compile vs_3_0 VS_Swarm();
        PixelShader      = compile ps_3_0 PS_Swarm();
        FillMode         = SOLID;
        ZEnable          = true;
        ZWriteEnable     = false;
        ZFunc            = LessEqual;
        CullMode         = None;
        AlphaBlendEnable = true;
        SrcBlend         = One;
        DestBlend        = One;
        AlphaTestEnable  = false;
        ColorWriteEnable = 7;
        StencilEnable    = false;
    }
}
