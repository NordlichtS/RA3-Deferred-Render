/* ============================================================================
MuzzleFlash.FX — Skinned Rotating Muzzle Flash Shader (SM 3.0, 0/1/2-Bone)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  Unlit 0/1/2-bone skinned muzzle flash using vertex alpha (0/1/2 percent) to
  select per-submesh UV rotation pivots, supporting Additive and Multiply modes.
- Completed:
  * Migrated to SM 3.0 (vs_3_0 / ps_3_0) using DeferredUtil.fxh + COMMON.FXH.
  * Converted Texture_0 samples to Gamma 2.0 (c * c).
  * Dropped dead VS Fog and ShroudTexture sampling.
  * Set ColorWriteEnable = 7, FillMode = SOLID, AlphaTestEnable = false, StencilEnable = false.
  * Dropped Additive_M and Multiply_M medium-LOD techniques.
- Planned:
  * None.
- Caveats:
  * Preserves exact technique names (Additive, Multiply) and 0/1/2-bone VS array.
  * Skip-list constants (WorldBones, etc.) must not be used in pass states/preshaders.
============================================================================ */

#include "DeferredUtil.fxh"

// ============================================================================
// Material Parameters & Samplers (Zero Fog, Zero Shroud)
// ============================================================================

float3 ColorEmissive
<
    string UIName = "ColorEmissive";
    string UIWidget = "Color";
> = float3(1.0, 1.0, 1.0);

texture Texture_0 < string UIName = "Texture_0"; >;
sampler2D Texture_0Sampler < string Texture = "Texture_0"; > = sampler_state
{
    Texture   = <Texture_0>;
    MinFilter = Linear;
    MagFilter = Linear;
    MipFilter = Linear;
};

bool MultiTextureEnable
<
    string UIName = "MultiTextureEnable";
> = false;

float TexCoordTransformAngle_0
<
    string UIName = "TexCoordTransformAngle_0(Radian/Frame)";
    string UIWidget = "Slider";
    float  UIMin = -100.0;
    float  UIMax = 100.0;
> = 1.0;

float TexCoordTransformU_0
<
    string UIName = "TexCoordTransformU_0(Vtx0 Center U)";
    string UIWidget = "Slider";
    float  UIMin = 0.0;
    float  UIMax = 1.0;
> = 0.5;

float TexCoordTransformV_0
<
    string UIName = "TexCoordTransformV_0(Vtx0 Center V)";
    string UIWidget = "Slider";
    float  UIMin = 0.0;
    float  UIMax = 1.0;
> = 0.5;

float TexCoordTransformU_1
<
    string UIName = "TexCoordTransformU_1(Vtx1 Center U)";
    string UIWidget = "Slider";
    float  UIMin = 0.0;
    float  UIMax = 1.0;
> = 0.5;

float TexCoordTransformV_1
<
    string UIName = "TexCoordTransformV_1(Vtx1 Center V)";
    string UIWidget = "Slider";
    float  UIMin = 0.0;
    float  UIMax = 1.0;
> = 0.5;

float TexCoordTransformU_2
<
    string UIName = "TexCoordTransformU_2(Vtx2 Center U)";
    string UIWidget = "Slider";
    float  UIMin = 0.0;
    float  UIMax = 1.0;
> = 0.5;

float TexCoordTransformV_2
<
    string UIName = "TexCoordTransformV_2(Vtx2 Center V)";
    string UIWidget = "Slider";
    float  UIMin = 0.0;
    float  UIMax = 1.0;
> = 0.5;

// ============================================================================
// Vertex Structures, 0/1/2-Bone Skinning & Shaders (SM 3.0)
// ============================================================================

struct VSInput
{
    float4 position0    : POSITION0;
    float4 position1    : POSITION1;
    int4   blendindices : BLENDINDICES;
    float4 blendweight  : BLENDWEIGHT;
    float4 color0       : COLOR0;
    float2 texcoord0    : TEXCOORD0;
};

struct VSOutput
{
    float4 Position     : POSITION;
    float3 DiffuseColor : COLOR0;
    float2 TexCoord0    : TEXCOORD0;
    float2 TexCoord1    : TEXCOORD1;
};

float3 TransformMuzzleFlashPosition(VSInput i, uniform int numJointsPerVertex)
{
    if (numJointsPerVertex == 0)
    {
        return mul(float4(i.position0.xyz, 1.0), World).xyz;
    }
    else if (numJointsPerVertex == 1)
    {
        int    boneIdx  = i.blendindices.x * 2;
        float4 boneQuat = WorldBones[boneIdx];
        float4 boneOff  = WorldBones[boneIdx + 1];
        return QuaternionRotateVector(boneQuat, i.position0.xyz) + boneOff.xyz;
    }
    else
    {
        int2   boneIdx = i.blendindices.xy * 2;
        float4 q0      = WorldBones[boneIdx.x];
        float4 off0    = WorldBones[boneIdx.x + 1];
        float4 q1      = WorldBones[boneIdx.y];
        float4 off1    = WorldBones[boneIdx.y + 1];
        float3 wp0     = QuaternionRotateVector(q0, i.position0.xyz) + off0.xyz;
        float3 wp1     = QuaternionRotateVector(q1, i.position1.xyz) + off1.xyz;
        return wp0 * i.blendweight.x + wp1 * i.blendweight.y;
    }
}

void RotateMuzzleUV(
    float2   baseUV,
    float2   pivot,
    float2x2 rotMat,
    out float2 outUV0,
    out float2 outUV1
)
{
    float2 centered = baseUV - pivot;
    outUV0          = mul(centered, rotMat) + pivot;
    outUV1          = (MultiTextureEnable) ? (mul(centered, transpose(rotMat)) + pivot) : (outUV0);
}

VSOutput VS_MuzzleFlash(VSInput Input, uniform int numJointsPerVertex)
{
    VSOutput Out;

    float3 worldPosition = TransformMuzzleFlashPosition(Input, numJointsPerVertex);
    Out.Position         = mul(float4(worldPosition, 1.0), ViewProjection);

    float cosAngle = 0.0;
    float sinAngle = 0.0;
    sincos(TexCoordTransformAngle_0 * Time, sinAngle, cosAngle);
    float2x2 uvCoordRotate = { cosAngle, -sinAngle, sinAngle, cosAngle };

    float2 texCoord0 = Input.texcoord0;
    float2 texCoord1 = Input.texcoord0;

    // Vertex alpha encodes submesh ID 0, 1, or 2 in percent
    float submeshId = Input.color0.w * 100.0;
    if (submeshId < 0.5)
    {
        RotateMuzzleUV(Input.texcoord0, float2(TexCoordTransformU_0, TexCoordTransformV_0), uvCoordRotate, texCoord0, texCoord1);
    }
    else if (submeshId < 1.5)
    {
        RotateMuzzleUV(Input.texcoord0, float2(TexCoordTransformU_1, TexCoordTransformV_1), uvCoordRotate, texCoord0, texCoord1);
    }
    else if (submeshId < 2.5)
    {
        RotateMuzzleUV(Input.texcoord0, float2(TexCoordTransformU_2, TexCoordTransformV_2), uvCoordRotate, texCoord0, texCoord1);
    }

    Out.TexCoord0    = texCoord0;
    Out.TexCoord1    = texCoord1;
    Out.DiffuseColor = Input.color0.rgb * ColorEmissive;

    return Out;
}

float4 PS_MuzzleFlash(VSOutput In) : COLOR0
{
    float4 texture0 = tex2D(Texture_0Sampler, In.TexCoord0);
    float4 texture1 = tex2D(Texture_0Sampler, In.TexCoord1);

    texture0.rgb *= texture0.rgb;                                   // Gamma 2.0 sRGB -> Linear
    texture1.rgb *= texture1.rgb;                                   // Gamma 2.0 sRGB -> Linear

    return float4(In.DiffuseColor, 1.0) * texture0 * texture1;
}

// ============================================================================
// Techniques & Shader Arrays
// ============================================================================

VertexShader VS_Array[3] =
{
    compile vs_3_0 VS_MuzzleFlash(0),
    compile vs_3_0 VS_MuzzleFlash(1),
    compile vs_3_0 VS_MuzzleFlash(2)
};

technique Additive
{
    pass P0
    {
        VertexShader = (VS_Array[min(NumJointsPerVertex, 2)]);
        PixelShader  = compile ps_3_0 PS_MuzzleFlash();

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

technique Multiply
{
    pass P0
    {
        VertexShader = (VS_Array[min(NumJointsPerVertex, 2)]);
        PixelShader  = compile ps_3_0 PS_MuzzleFlash();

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
