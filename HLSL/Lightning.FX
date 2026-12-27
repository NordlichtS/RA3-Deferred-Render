/* ============================================================================
Lightning.FX — Skinned Displaced Lightning Beam Shader (SM 3.0, 0/1/2-Bone)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  Unlit 0/1/2-bone skinned displaced lightning beam supporting additive or
  multiplicative blending and optional house recolor.
- Completed:
  * Migrated to SM 3.0 (vs_3_0 / ps_3_0) using DeferredUtil.fxh + COMMON.FXH.
  * Converted Texture_0 to Gamma 2.0 (c * c) and removed distance Fog.
  * Fixed BUG-02 (AlphaTestEnable = false, FillMode = SOLID, StencilEnable = false).
  * Fixed BUG-13 (frac() UV scroll) and BUG-14 (UniqueWorldCoord world XY mapping).
  * Set ColorWriteEnable = 7 to protect FrameRenderTarget alpha channel.
- Planned:
  * None.
- Caveats:
  * Uses 0/1/2-bone VS array indexed by min(NumJointsPerVertex, 2).
  * Skip-list constants (WorldBones, RecolorColor, etc.) must not be used in
    pass states or preshaders.
============================================================================ */

#include "DeferredUtil.fxh"

// ============================================================================
// Centralized Constants
// ============================================================================

static const float LIGHTNING_DEG_TO_RAD       = 0.017453;
static const float LIGHTNING_DISPLACE_SPEED_K = 0.01;
static const float LIGHTNING_WORLD_COORD_K    = 0.01;
static const float LIGHTNING_RECOLOR_DESAT    = 0.35;

// ============================================================================
// Material Parameters & Samplers (Zero Fog, Zero Shroud)
// ============================================================================

texture Texture_0 < string UIName = "Texture_0"; >;
sampler2D Texture_0Sampler < string Texture = "Texture_0"; > = sampler_state
{
    Texture   = <Texture_0>;
    MinFilter = Linear;
    MagFilter = Linear;
    MipFilter = Linear;
    AddressU  = Wrap;
    AddressV  = Wrap;
};

float3 ColorDiffuse
<
    string UIName = "ColorDiffuse";
    string UIWidget = "Color";
> = float3(1.0, 1.0, 1.0);

bool MultiTextureEnable
<
    string UIName = "MultiTextureEnable";
> = false;

float HDRMultiplier
<
    string UIName = "HDRMultiplier";
    string UIWidget = "Slider";
> = 1.0;

float4 DiffuseCoordOffset
<
    string UIName = "DiffuseCoordOffset";
    string UIWidget = "Slider";
    float  UIMax = 1.0;
    float  UIMin = 0.0;
    float  UIStep = 0.001;
> = float4(0.0, 0.0, 1.0, 1.0);

bool MultiplyBlendEnable
<
    string UIName = "MultiplyBlendEnable";
> = false;

float EdgeFadeOut
<
    string UIName = "EdgeFadeOut";
    string UIWidget = "Slider";
> = 0.0;

texture Texture_1 < string UIName = "Texture_1(Displace)"; >;
sampler2D Texture_1Sampler < string Texture = "Texture_1"; > = sampler_state
{
    Texture   = <Texture_1>;
    MinFilter = Linear;
    MagFilter = Linear;
    MipFilter = Linear;
    AddressU  = Wrap;
    AddressV  = Wrap;
};

bool UniqueWorldCoordEnable
<
    string UIName = "UniqueWorldCoordEnable";
> = false;

float UniqueWorldCoordScalar
<
    string UIName = "UniqueWorldCoordScalar";
    string UIWidget = "Slider";
    float  UIMax = 1.0;
    float  UIMin = 0.0;
    float  UIStep = 0.001;
> = 0.01;

float DisplaceScalar
<
    string UIName = "DisplaceScalar";
    string UIWidget = "Slider";
    float  UIMax = 50.0;
    float  UIMin = 0.0;
    float  UIStep = 0.01;
> = 1.0;

float DisplaceAmp
<
    string UIName = "DisplaceAmp";
    string UIWidget = "Slider";
    float  UIMax = 50.0;
    float  UIMin = 0.0;
    float  UIStep = 0.01;
> = 1.0;

float DisplaceDivergenceAngle
<
    string UIName = "DisplaceDivergenceAngle";
    string UIWidget = "Slider";
    float  UIMax = 180.0;
    float  UIMin = 0.0;
    float  UIStep = 0.5;
> = 0.0;

float DisplaceSpeed
<
    string UIName = "DisplaceSpeed";
    string UIWidget = "Slider";
    float  UIMax = 50.0;
    float  UIMin = 0.0;
    float  UIStep = 0.01;
> = 1.0;

bool UseRecolorColors
<
    string UIName = "UseRecolorColors(House Color)";
> = false;

bool CullingEnable
<
    string UIName = "CullingEnable";
> = true;

// ============================================================================
// Vertex Structures, 0/1/2-Bone Skinning & Shaders (SM 3.0)
// ============================================================================

struct VSInput
{
    float4 position0    : POSITION0;
    float4 position1    : POSITION1;
    float4 normal0      : NORMAL0;
    float4 normal1      : NORMAL1;
    int4   blendindices : BLENDINDICES;
    float4 blendweight  : BLENDWEIGHT;
    float2 texcoord0    : TEXCOORD0;
    float4 color0       : COLOR0;
};

struct VSOutput
{
    float4 Position         : POSITION;
    float4 DiffuseColor     : COLOR0;
    float4 DiffuseTexCoord  : TEXCOORD0;
    float4 DisplaceTexCoord : TEXCOORD1;
};

void TransformLightningVertex(
    VSInput     i,
    uniform int numJointsPerVertex,
    out float3  outWorldPos,
    out float3  outWorldNormal
)
{
    if (numJointsPerVertex == 0)
    {
        outWorldPos    = mul(float4(i.position0.xyz, 1.0), World).xyz;
        outWorldNormal = mul(i.normal0.xyz, (float3x3)World);
    }
    else if (numJointsPerVertex == 1)
    {
        int    boneIdx  = i.blendindices.x * 2;
        float4 boneQuat = WorldBones[boneIdx];
        float4 boneOff  = WorldBones[boneIdx + 1];
        outWorldPos     = QuaternionRotateVector(boneQuat, i.position0.xyz) + boneOff.xyz;
        outWorldNormal  = QuaternionRotateVector(boneQuat, i.normal0.xyz);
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
        float3 wn0     = QuaternionRotateVector(q0, i.normal0.xyz);
        float3 wn1     = QuaternionRotateVector(q1, i.normal1.xyz);
        outWorldPos    = wp0 * i.blendweight.x + wp1 * i.blendweight.y;
        outWorldNormal = wn0 * i.blendweight.x + wn1 * i.blendweight.y;
    }
}

VSOutput VS_Lightning(VSInput Input, uniform int numJointsPerVertex)
{
    VSOutput Out;

    float3 worldPosition;
    float3 worldNormal;
    TransformLightningVertex(Input, numJointsPerVertex, worldPosition, worldNormal);

    // Animate displacement texture coordinates with frac() wrap
    float  displaceOffset    = frac(DisplaceSpeed * Time * LIGHTNING_DISPLACE_SPEED_K);
    float2 displaceTexCoords = Input.texcoord0 * DisplaceScalar;
    if (UniqueWorldCoordEnable)
    {
        displaceTexCoords = worldPosition.xy * UniqueWorldCoordScalar * LIGHTNING_WORLD_COORD_K;
    }

    // Build 2D divergence rotation matrix
    float cosAngle = 0.0;
    float sinAngle = 0.0;
    sincos(DisplaceDivergenceAngle * LIGHTNING_DEG_TO_RAD, sinAngle, cosAngle);
    float2x2 uvCoordRotate = { cosAngle, -sinAngle, sinAngle, cosAngle };

    float2 displaceDiverge    = mul(displaceTexCoords, uvCoordRotate);
    displaceDiverge.x        += displaceOffset;
    float2 displaceDivergeInv = mul(displaceTexCoords, transpose(uvCoordRotate));
    displaceDivergeInv.x     += displaceOffset;

    float3 worldEyeDir  = normalize(EyePosition - worldPosition);
    float  viewingAngle = abs(dot(worldEyeDir, worldNormal));
    float  fadeOut      = (EdgeFadeOut > 0.0) ? (smoothstep(0.0, EdgeFadeOut, viewingAngle)) : (1.0);

    float4 vertexColor = Input.color0;
    vertexColor.w     *= fadeOut;

    Out.Position     = mul(float4(worldPosition, 1.0), ViewProjection);
    Out.DiffuseColor = vertexColor;
    if (MultiplyBlendEnable)
    {
        Out.DiffuseColor = vertexColor * float4(1.0 - ColorDiffuse, 1.0);
    }

    // BUG-13 fix: bound UV scroll offset with frac()
    float2 uvOffset     = frac(DiffuseCoordOffset.xy * Time);
    Out.DiffuseTexCoord = Input.texcoord0.xyxy + uvOffset.xyxy;
    if (MultiTextureEnable)
    {
        Out.DiffuseTexCoord.zw = Input.texcoord0 * DiffuseCoordOffset.zw - uvOffset;
    }
    Out.DisplaceTexCoord = float4(displaceDiverge, displaceDivergeInv);

    return Out;
}

float4 PS_Lightning(VSOutput In) : COLOR
{
    float4 color = In.DiffuseColor * HDRMultiplier;
    color *= In.DiffuseColor.w;

    float3 textureDisplace  = tex2D(Texture_1Sampler, In.DisplaceTexCoord.xy).rgb;
    textureDisplace        += tex2D(Texture_1Sampler, In.DisplaceTexCoord.zw).rgb;
    textureDisplace        -= 1.0;

    float4 displacedUV = In.DiffuseTexCoord + textureDisplace.xyxy * DisplaceAmp;

    float4 textures = tex2D(Texture_0Sampler, displacedUV.xy);
    if (MultiTextureEnable)
    {
        textures *= tex2D(Texture_0Sampler, displacedUV.zw);
    }

    textures.rgb = textures.rgb * textures.rgb;                     // Gamma 2.0 sRGB -> Linear
    color       *= textures;

    if (MultiplyBlendEnable)
    {
        color = 0.5 - color;
    }

    if (UseRecolorColors && HasRecolorColors)
    {
        color.rgb = dot(color.rgb, COMMON_LUMA_WEIGHT) * lerp(RecolorColor, 1, LIGHTNING_RECOLOR_DESAT);
    }

    color.rgb += color.rgb;

    return color;
}

// ============================================================================
// Techniques & Shader Arrays
// ============================================================================

VertexShader VS_Array[3] =
{
    compile vs_3_0 VS_Lightning(0),
    compile vs_3_0 VS_Lightning(1),
    compile vs_3_0 VS_Lightning(2)
};

technique Default
{
    pass P0
    {
        VertexShader = (VS_Array[min(NumJointsPerVertex, 2)]);
        PixelShader  = compile ps_3_0 PS_Lightning();

        FillMode         = SOLID;
        ZEnable          = true;
        ZFunc            = LessEqual;
        ZWriteEnable     = false;
        AlphaTestEnable  = false;
        AlphaBlendEnable = true;
        CullMode         = (CullingEnable ? 2 : 1);                 // 2=CW, 1=NONE
        SrcBlend         = (MultiplyBlendEnable ? 9 : 2);           // 9=DESTCOLOR, 2=ONE
        DestBlend        = (MultiplyBlendEnable ? 1 : 2);           // 1=ZERO, 2=ONE
        ColorWriteEnable = 7;
        StencilEnable    = false;
    }
}
