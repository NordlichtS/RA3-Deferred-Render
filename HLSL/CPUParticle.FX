/* ============================================================================
CPUParticle.FX — CPU Sprite & 2D Particle Shader (SM 3.0, 14 Exact Techniques)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  Renders CPU-simulated sprite/2D/billboard particles across all 14 vanilla
  blend/depth/alpha-test technique variants with Gamma 2.0 linearization.
- Completed:
  * Preserved all 14 High techniques 1:1 and dropped all 14 _M techniques.
  * Upgraded to vs_3_0 / ps_3_0, unified Gamma 2.0 (srgb * srgb), explicit
    FillMode = SOLID, StencilEnable = false, ColorWriteEnable = 7.
- Planned:
  * None.
- Caveats:
  * Keep exact technique names and order for C++ CPU particle lookup.
============================================================================ */

#define FORBID_FACTION_COLOR
#include "COMMON.FXH"

#define CPU_PARTICLE_ALPHATEST_REF 0x60

float4x3 View : View;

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

static const float2 VertexCorners[9] =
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

struct VSInput
{
    float4 Position_Index : POSITION;
    float2 Angle_Size     : TEXCOORD0;
    float4 VertexColor    : COLOR0;
};

struct VSOutput
{
    float4 Position     : POSITION;
    float4 DiffuseColor : COLOR0;
    float2 BaseTexCoord : TEXCOORD0;
};

float2 RotateCpuCorner(float2 vertexCorner, float zRotation)
{
    float sinZ = 0.0;
    float cosZ = 0.0;
    sincos(zRotation, sinZ, cosZ);
    float2x2 zRot = { cosZ, -sinZ, sinZ, cosZ };
    return mul(vertexCorner, zRot);
}

VSOutput VS_Billboard(VSInput In)
{
    VSOutput Out;
    float2 vertexCorner      = VertexCorners[In.Position_Index.w];
    float2 relativeCornerPos = RotateCpuCorner(vertexCorner, In.Angle_Size.x);
    float  size              = In.Angle_Size.y;
    float3 xVector           = float3(View[0][0], View[1][0], View[2][0]);
    float3 zVector           = float3(View[0][1], View[1][1], View[2][1]);
    float3 cornerPosition    = In.Position_Index.xyz + size * (relativeCornerPos.x * xVector + relativeCornerPos.y * zVector);

    Out.Position     = mul(float4(cornerPosition, 1.0), ViewProjection);
    Out.DiffuseColor = In.VertexColor;
    Out.BaseTexCoord = vertexCorner * float2(1.0, -1.0) + float2(0.5, 0.5);
    return Out;
}

VSOutput VS_NoBillboard(VSInput In)
{
    VSOutput Out;
    float2 vertexCorner      = VertexCorners[In.Position_Index.w];
    float2 relativeCornerPos = RotateCpuCorner(vertexCorner, In.Angle_Size.x);
    float  size              = In.Angle_Size.y;
    float3 cornerPosition    = float3(In.Position_Index.xy + size * relativeCornerPos, In.Position_Index.z);

    Out.Position     = mul(float4(cornerPosition, 1.0), ViewProjection);
    Out.DiffuseColor = In.VertexColor;
    Out.BaseTexCoord = vertexCorner * float2(1.0, -1.0) + float2(0.5, 0.5);
    return Out;
}

float4 PS_CpuParticle(VSOutput In) : COLOR
{
    float4 baseTexture = tex2D(ParticleTextureSampler, In.BaseTexCoord);
    float3 srgb        = In.DiffuseColor.rgb * baseTexture.rgb;
    return float4(srgb * srgb, In.DiffuseColor.a * baseTexture.a);
}

// ============================================================================
// No-Billboard Techniques (1..7)
// ============================================================================

technique AdditiveSpriteShader
{
    pass P0
    {
        VertexShader     = compile vs_3_0 VS_NoBillboard();
        PixelShader      = compile ps_3_0 PS_CpuParticle();
        FillMode         = SOLID;
        ZEnable          = true;
        ZFunc            = LessEqual;
        ZWriteEnable     = false;
        CullMode         = None;
        AlphaBlendEnable = true;
        SrcBlend         = One;
        DestBlend        = One;
        AlphaTestEnable  = false;
        ColorWriteEnable = 7;
        StencilEnable    = false;
    }
}

technique AdditiveAlphaTestSpriteShader
{
    pass P0
    {
        VertexShader     = compile vs_3_0 VS_NoBillboard();
        PixelShader      = compile ps_3_0 PS_CpuParticle();
        FillMode         = SOLID;
        ZEnable          = true;
        ZFunc            = LessEqual;
        ZWriteEnable     = false;
        CullMode         = None;
        AlphaBlendEnable = true;
        SrcBlend         = One;
        DestBlend        = One;
        AlphaTestEnable  = true;
        AlphaFunc        = GreaterEqual;
        AlphaRef         = CPU_PARTICLE_ALPHATEST_REF;
        ColorWriteEnable = 7;
        StencilEnable    = false;
    }
}

technique AlphaSpriteShader
{
    pass P0
    {
        VertexShader     = compile vs_3_0 VS_NoBillboard();
        PixelShader      = compile ps_3_0 PS_CpuParticle();
        FillMode         = SOLID;
        ZEnable          = true;
        ZFunc            = LessEqual;
        ZWriteEnable     = false;
        CullMode         = None;
        AlphaBlendEnable = true;
        SrcBlend         = SrcAlpha;
        DestBlend        = InvSrcAlpha;
        AlphaTestEnable  = false;
        ColorWriteEnable = 7;
        StencilEnable    = false;
    }
}

technique ATestSpriteShader
{
    pass P0
    {
        VertexShader     = compile vs_3_0 VS_NoBillboard();
        PixelShader      = compile ps_3_0 PS_CpuParticle();
        FillMode         = SOLID;
        ZEnable          = true;
        ZFunc            = LessEqual;
        ZWriteEnable     = false;
        CullMode         = None;
        AlphaBlendEnable = false;
        AlphaTestEnable  = true;
        AlphaFunc        = GreaterEqual;
        AlphaRef         = CPU_PARTICLE_ALPHATEST_REF;
        ColorWriteEnable = 7;
        StencilEnable    = false;
    }
}

technique MultiplicativeSpriteShader
{
    pass P0
    {
        VertexShader     = compile vs_3_0 VS_NoBillboard();
        PixelShader      = compile ps_3_0 PS_CpuParticle();
        FillMode         = SOLID;
        ZEnable          = true;
        ZFunc            = LessEqual;
        ZWriteEnable     = false;
        CullMode         = None;
        AlphaBlendEnable = true;
        SrcBlend         = DestColor;
        DestBlend        = Zero;
        AlphaTestEnable  = false;
        ColorWriteEnable = 7;
        StencilEnable    = false;
    }
}

technique Additive2DShader
{
    pass P0
    {
        VertexShader     = compile vs_3_0 VS_NoBillboard();
        PixelShader      = compile ps_3_0 PS_CpuParticle();
        FillMode         = SOLID;
        ZEnable          = false;
        ZWriteEnable     = false;
        CullMode         = None;
        AlphaBlendEnable = true;
        SrcBlend         = One;
        DestBlend        = One;
        AlphaTestEnable  = false;
        ColorWriteEnable = 7;
        StencilEnable    = false;
    }
}

technique Alpha2DShader
{
    pass P0
    {
        VertexShader     = compile vs_3_0 VS_NoBillboard();
        PixelShader      = compile ps_3_0 PS_CpuParticle();
        FillMode         = SOLID;
        ZEnable          = false;
        ZWriteEnable     = false;
        CullMode         = None;
        AlphaBlendEnable = true;
        SrcBlend         = SrcAlpha;
        DestBlend        = InvSrcAlpha;
        AlphaTestEnable  = false;
        ColorWriteEnable = 7;
        StencilEnable    = false;
    }
}

// ============================================================================
// Billboard Techniques (8..14)
// ============================================================================

technique AdditiveSpriteShaderBillboard
{
    pass P0
    {
        VertexShader     = compile vs_3_0 VS_Billboard();
        PixelShader      = compile ps_3_0 PS_CpuParticle();
        FillMode         = SOLID;
        ZEnable          = true;
        ZFunc            = LessEqual;
        ZWriteEnable     = false;
        CullMode         = None;
        AlphaBlendEnable = true;
        SrcBlend         = One;
        DestBlend        = One;
        AlphaTestEnable  = false;
        ColorWriteEnable = 7;
        StencilEnable    = false;
    }
}

technique AdditiveAlphaTestSpriteShaderBillboard
{
    pass P0
    {
        VertexShader     = compile vs_3_0 VS_Billboard();
        PixelShader      = compile ps_3_0 PS_CpuParticle();
        FillMode         = SOLID;
        ZEnable          = true;
        ZFunc            = LessEqual;
        ZWriteEnable     = false;
        CullMode         = None;
        AlphaBlendEnable = true;
        SrcBlend         = One;
        DestBlend        = One;
        AlphaTestEnable  = true;
        AlphaFunc        = GreaterEqual;
        AlphaRef         = CPU_PARTICLE_ALPHATEST_REF;
        ColorWriteEnable = 7;
        StencilEnable    = false;
    }
}

technique AlphaSpriteShaderBillboard
{
    pass P0
    {
        VertexShader     = compile vs_3_0 VS_Billboard();
        PixelShader      = compile ps_3_0 PS_CpuParticle();
        FillMode         = SOLID;
        ZEnable          = true;
        ZFunc            = LessEqual;
        ZWriteEnable     = false;
        CullMode         = None;
        AlphaBlendEnable = true;
        SrcBlend         = SrcAlpha;
        DestBlend        = InvSrcAlpha;
        AlphaTestEnable  = false;
        ColorWriteEnable = 7;
        StencilEnable    = false;
    }
}

technique ATestSpriteShaderBillboard
{
    pass P0
    {
        VertexShader     = compile vs_3_0 VS_Billboard();
        PixelShader      = compile ps_3_0 PS_CpuParticle();
        FillMode         = SOLID;
        ZEnable          = true;
        ZFunc            = LessEqual;
        ZWriteEnable     = false;
        CullMode         = None;
        AlphaBlendEnable = false;
        AlphaTestEnable  = true;
        AlphaFunc        = GreaterEqual;
        AlphaRef         = CPU_PARTICLE_ALPHATEST_REF;
        ColorWriteEnable = 7;
        StencilEnable    = false;
    }
}

technique MultiplicativeSpriteShaderBillboard
{
    pass P0
    {
        VertexShader     = compile vs_3_0 VS_Billboard();
        PixelShader      = compile ps_3_0 PS_CpuParticle();
        FillMode         = SOLID;
        ZEnable          = true;
        ZFunc            = LessEqual;
        ZWriteEnable     = false;
        CullMode         = None;
        AlphaBlendEnable = true;
        SrcBlend         = DestColor;
        DestBlend        = Zero;
        AlphaTestEnable  = false;
        ColorWriteEnable = 7;
        StencilEnable    = false;
    }
}

technique Additive2DShaderBillboard
{
    pass P0
    {
        VertexShader     = compile vs_3_0 VS_Billboard();
        PixelShader      = compile ps_3_0 PS_CpuParticle();
        FillMode         = SOLID;
        ZEnable          = false;
        ZWriteEnable     = false;
        CullMode         = None;
        AlphaBlendEnable = true;
        SrcBlend         = One;
        DestBlend        = One;
        AlphaTestEnable  = false;
        ColorWriteEnable = 7;
        StencilEnable    = false;
    }
}

technique Alpha2DShaderBillboard
{
    pass P0
    {
        VertexShader     = compile vs_3_0 VS_Billboard();
        PixelShader      = compile ps_3_0 PS_CpuParticle();
        FillMode         = SOLID;
        ZEnable          = false;
        ZWriteEnable     = false;
        CullMode         = None;
        AlphaBlendEnable = true;
        SrcBlend         = SrcAlpha;
        DestBlend        = InvSrcAlpha;
        AlphaTestEnable  = false;
        ColorWriteEnable = 7;
        StencilEnable    = false;
    }
}
