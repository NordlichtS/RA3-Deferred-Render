/* ============================================================================
DeferredTree.fxh — Foliage Family (Tree.FX + TreeSway.FX; Always G-Buffer, Zero PointLight Loop)
[ALLOW_INCLUDE: YES] (Include ONLY from Tree.FX or TreeSway.FX)

- Purpose:
  Unified deferred foliage header for static trees (Tree.FX: 0/1/2-bone, Texture_0)
  and wind-swaying foliage (TreeSway.FX: 0/1-bone, DiffuseTexture + VertexColor.w sway).
  Both always enter G-Buffer and skip PointLight[8] loops (empty 0-pass LightPass).
- Completed:
  * Consolidated Tree.FX & TreeSway.FX with zero ShroudTexture sampling.
  * Hoisted MapTreeBasicMaterialToGBuffer (specularity + linearRoughness) into
    VS_TreeGBuffer via TEXCOORD3 (TreeSway packs static const defaults in VS).
- Planned:
  * Differentiate vertex wind-motion models (branch vs leaf flutter) and foliage SSS MatID.
- Caveats:
  * Defines FORBID_FACTION_COLOR before COMMON.FXH; never add SpecMap/NormalMap/PointLight loops.
============================================================================ */

#ifndef DEFERRED_TREE_FXH
#define DEFERRED_TREE_FXH

#define FORBID_FACTION_COLOR
#include "COMMON.FXH"
#include "DeferredUtil.fxh"

// ============================================================================
// Family Constants & Material Parameters
// ============================================================================

static const float TREE_BASIC_SHININESS_MAX = 100.0;                // Max vanilla BasicW3D shininess
static const float TREE_BASIC_ROUGHNESS_MAX = 1.0;                  // Tree.FX perceptual roughness at Shininess = 0
static const float TREE_BASIC_ROUGHNESS_MIN = 0.25;                 // Tree.FX perceptual roughness at Shininess = 100
static const float TREE_BASIC_SPEC_SCALE    = 0.5;                  // Tree.FX ColorSpecular luma -> RT1.r scale
static const float TREE_SWAY_SPECULARITY    = 0.125;                // TreeSway foliage default RT1.r specularity
static const float TREE_SWAY_ROUGHNESS      = 0.75;                 // TreeSway foliage default RT1.b perceptual roughness

// Maps global Tree.FX ColorSpecular & Shininess to G-Buffer RT1 (specularity, linearRoughness)
float2 MapTreeBasicMaterialToGBuffer(float3 colorSpecular, float shininess)
{
    float specularity         = saturate(dot(colorSpecular, COMMON_LUMA_WEIGHT) * TREE_BASIC_SPEC_SCALE);
    float perceptualRoughness = lerp(TREE_BASIC_ROUGHNESS_MAX, TREE_BASIC_ROUGHNESS_MIN, sqrt(saturate(shininess / TREE_BASIC_SHININESS_MAX)));
    float linearRoughness     = perceptualRoughness * perceptualRoughness;
    return float2(specularity, linearRoughness);
}

#if defined(TREE_MODE_SWAY)

float4 DiffuseColor < string UIName = "Diffuse Color"; string UIWidget = "Color"; > = float4(1.0, 1.0, 1.0, 1.0);
bool   SwayEnable   < string UIName = "Enable Sway"; > = true;
float  Amp1         < string UIName = "Sway Amplitude"; > = 1.0;
float  Freq1        < string UIName = "Sway Frequency"; > = 10.0;
float  Phase1       < string UIName = "Sway Phase Speed"; > = 1.0;

texture DiffuseTexture < string UIName = "Diffuse Texture"; >;
sampler2D DiffuseTextureSampler < string Texture = "DiffuseTexture"; > = sampler_state
{
    Texture       = <DiffuseTexture>;
    MinFilter     = 2;
    MagFilter     = 2;
    MipFilter     = 2;
    MipMapLodBias = -1.0;
    AddressU      = 1;
    AddressV      = 1;
};

#else // TREE_MODE_BASIC

float3 ColorDiffuse  < string UIName = "Diffuse Material Color";  string UIWidget = "Color"; > = float3(1.0, 1.0, 1.0);
float3 ColorSpecular < string UIName = "Specular Material Color"; string UIWidget = "Color"; > = float3(0.0, 0.0, 0.0);
float  Shininess     < string UIName = "Specular Shininess"; string UIWidget = "Slider"; float UIMax = 100.0; > = 1.0;

texture Texture_0 < string UIName = "Base Texture"; >;
sampler2D Texture_0Sampler < string Texture = "Texture_0"; > = sampler_state
{
    Texture       = <Texture_0>;
    MinFilter     = 2;
    MagFilter     = 2;
    MipFilter     = 2;
    MipMapLodBias = -1.0;
    AddressU      = 1;
    AddressV      = 1;
};

#endif

// ============================================================================
// Vertex Structures, Skinning & Optional Wind Sway
// ============================================================================

struct VSInputTree
{
    float4 position0    : POSITION0;
#if !defined(TREE_MODE_SWAY)
    float4 position1    : POSITION1;
#endif
    float4 normal0      : NORMAL0;
#if !defined(TREE_MODE_SWAY)
    float4 normal1      : NORMAL1;
#endif
    int4   blendindices : BLENDINDICES;
#if !defined(TREE_MODE_SWAY)
    float4 blendweight  : BLENDWEIGHT;
#endif
    float4 texcoord0    : TEXCOORD0;
    float4 color0       : COLOR0;
};

struct VSOutputTreeGBuffer
{
    float4 Position    : POSITION;
    float2 TexCoord0   : TEXCOORD0;
    float3 WorldN      : TEXCOORD1;
    float2 ClipZW      : TEXCOORD2;
    float3 OpacitySpecR : TEXCOORD3; // x: opacity, y: specularity, z: linearRoughness
    float3 TintSrgb    : COLOR0;
};

struct VSOutputTreeForward
{
    float4 Position  : POSITION;
    float2 TexCoord0 : TEXCOORD0;
    float3 WorldPE   : TEXCOORD1;
    float  BoneAlpha : TEXCOORD2;
};

struct VSOutputTreeShadow
{
    float4 Position  : POSITION;
    float2 TexCoord0 : TEXCOORD0;
    float2 ClipZW    : TEXCOORD1;
    float  Opacity   : TEXCOORD2;
};

// Transforms tree vertex across 0/1/(2) bones and applies optional vanilla wind sway
void TransformTreeVertex(
    VSInputTree  i,
    uniform int  BonePerVertex,
    uniform bool computeNormal,
    out float3   outWorldPos,
    out float3   outWorldN,
    out float    outBoneAlpha
)
{
    outWorldN    = float3(0.0, 0.0, 1.0);
    outBoneAlpha = 1.0;

    if (BonePerVertex == 0)
    {
        outWorldPos = mul(float4(i.position0.xyz, 1.0), World).xyz;
        if (computeNormal)
        {
            outWorldN = mul(i.normal0.xyz, (float3x3)World);
        }
    }
    else if (BonePerVertex == 1)
    {
        int    boneIdx  = i.blendindices.x * 2;          // Safe even index into WorldBones
        float4 boneQuat = WorldBones[boneIdx];
        float4 boneOff  = WorldBones[boneIdx + 1];
        outWorldPos     = QuaternionRotateVector(boneQuat, i.position0.xyz) + boneOff.xyz;
        outBoneAlpha    = boneOff.w;
        if (computeNormal)
        {
            outWorldN = QuaternionRotateVector(boneQuat, i.normal0.xyz);
        }
    }
#if !defined(TREE_MODE_SWAY)
    else
    {
        int2   boneIdx = i.blendindices.xy * 2;         // Safe even bone pair indices
        float4 q0      = WorldBones[boneIdx.x];
        float4 off0    = WorldBones[boneIdx.x + 1];
        float4 q1      = WorldBones[boneIdx.y];
        float4 off1    = WorldBones[boneIdx.y + 1];
        float3 wp0     = QuaternionRotateVector(q0, i.position0.xyz) + off0.xyz;
        float3 wp1     = QuaternionRotateVector(q1, i.position1.xyz) + off1.xyz;
        outWorldPos    = wp0 * i.blendweight.x + wp1 * i.blendweight.y;
        outBoneAlpha   = off0.w * i.blendweight.x + off1.w * i.blendweight.y;
        if (computeNormal)
        {
            float3 wn0 = QuaternionRotateVector(q0, i.normal0.xyz);
            float3 wn1 = QuaternionRotateVector(q1, i.normal1.xyz);
            outWorldN  = wn0 * i.blendweight.x + wn1 * i.blendweight.y;
        }
    }
#endif

#if defined(TREE_MODE_SWAY)
    // Apply vanilla world-XY sinusoidal wind displacement weighted by VertexColor.w
    if (SwayEnable)
    {
        float2 posFrac  = frac(outWorldPos.xy);
        float2 disp     = sin(posFrac * Freq1 + Phase1 * Time) * Amp1;
        outWorldPos.xy += disp * i.color0.w;
    }
#endif
}

// ============================================================================
// Vertex & Pixel Shaders (Default, GBuffer, Shadow)
// ============================================================================

VSOutputTreeGBuffer VS_TreeGBuffer(VSInputTree i, uniform int BonePerVertex)
{
    VSOutputTreeGBuffer Out;
    float3 worldPos;
    float3 worldN;
    float  boneAlpha;
    TransformTreeVertex(i, BonePerVertex, true, worldPos, worldN, boneAlpha);

    float4 clipPos = mul(float4(worldPos, 1.0), ViewProjection);
    Out.Position   = clipPos;
    Out.TexCoord0  = i.texcoord0.xy;
    Out.WorldN     = worldN;
    Out.ClipZW     = clipPos.zw;
#if defined(TREE_MODE_SWAY)
    Out.OpacitySpecR = float3(OpacityOverride, TREE_SWAY_SPECULARITY, TREE_SWAY_ROUGHNESS * TREE_SWAY_ROUGHNESS);
    Out.TintSrgb     = sqrt(max(TintColor, 0.0)) * 0.5;              // VertexColor.w is sway weight; TintSrgb stays clean
#else
    float2 specRough = MapTreeBasicMaterialToGBuffer(ColorSpecular, Shininess);
    Out.OpacitySpecR = float3(i.color0.a * boneAlpha * OpacityOverride, specRough.x, specRough.y);
    Out.TintSrgb     = sqrt(max(ColorDiffuse * i.color0.rgb * TintColor, 0.0)) * 0.5;
#endif
    return Out;
}

VSOutputTreeForward VS_TreeForward(VSInputTree i, uniform int BonePerVertex)
{
    VSOutputTreeForward Out;
    float3 worldPos;
    float3 dummyN;
    float  boneAlpha;
    TransformTreeVertex(i, BonePerVertex, false, worldPos, dummyN, boneAlpha);

    Out.Position  = mul(float4(worldPos, 1.0), ViewProjection);
    Out.TexCoord0 = i.texcoord0.xy;
    Out.WorldPE   = worldPos - EyePosition;
    Out.BoneAlpha = boneAlpha;
    return Out;
}

VSOutputTreeShadow VS_TreeShadow(VSInputTree i, uniform int BonePerVertex)
{
    VSOutputTreeShadow Out;
    float3 worldPos;
    float3 dummyN;
    float  boneAlpha;
    TransformTreeVertex(i, BonePerVertex, false, worldPos, dummyN, boneAlpha);

    float4 clipPos = mul(float4(worldPos, 1.0), ViewProjection);
    Out.Position   = clipPos;
    Out.TexCoord0  = i.texcoord0.xy;
    Out.ClipZW     = clipPos.zw;
#if defined(TREE_MODE_SWAY)
    Out.Opacity    = DiffuseColor.a * OpacityOverride;
#else
    Out.Opacity    = i.color0.a * boneAlpha * OpacityOverride;
#endif
    return Out;
}

float4 PS_TreeDefault(VSOutputTreeForward i) : COLOR
{
#if defined(TREE_MODE_SWAY)
    float3 baseSrgb = tex2D(DiffuseTextureSampler, i.TexCoord0).rgb * DiffuseColor.rgb;
#else
    float3 baseSrgb = tex2D(Texture_0Sampler, i.TexCoord0).rgb * ColorDiffuse;
#endif
    return EvaluateDeferredForwardMinimalPS(baseSrgb, i.WorldPE, OpacityOverride);
}

GBufferMRTOut PS_TreeGBuffer(VSOutputTreeGBuffer i)
{
    float ndcDepth = i.ClipZW.x / i.ClipZW.y;
#if defined(TREE_MODE_SWAY)
    float4 dif   = tex2D(DiffuseTextureSampler, i.TexCoord0);
    float  alpha = dif.a * DiffuseColor.a * i.OpacitySpecR.x;
    clip(alpha - COMMON_ALPHA_CUTOUT_REF);
    return EncodeGBufferStandard(
        dif.rgb * DiffuseColor.rgb, i.TintSrgb, i.WorldN,
        i.OpacitySpecR.y, 0.0, i.OpacitySpecR.z, EncodeGBufferMatID(COMMON_MATID_TREE), ndcDepth
    );
#else
    float4 tex   = tex2D(Texture_0Sampler, i.TexCoord0);
    float  alpha = tex.a * i.OpacitySpecR.x;
    clip(alpha - COMMON_ALPHA_CUTOUT_REF);
    return EncodeGBufferStandard(
        tex.rgb, i.TintSrgb, i.WorldN,
        i.OpacitySpecR.y, 0.0, i.OpacitySpecR.z, EncodeGBufferMatID(COMMON_MATID_TREE), ndcDepth
    );
#endif
}

float4 PS_TreeShadow(VSOutputTreeShadow i) : COLOR
{
#if defined(TREE_MODE_SWAY)
    float alpha = tex2D(DiffuseTextureSampler, i.TexCoord0).a * i.Opacity;
#else
    float alpha = tex2D(Texture_0Sampler, i.TexCoord0).a * i.Opacity;
#endif
    clip(alpha - COMMON_ALPHA_CUTOUT_REF);
    return (i.ClipZW.x / i.ClipZW.y);
}

// ============================================================================
// Shader Arrays & Techniques (Always G-Buffer; Empty 0-Pass LightPass)
// ============================================================================

int Tree_VSchooserExpr()
{
#if defined(TREE_MODE_SWAY)
    return clamp(NumJointsPerVertex, 0, 1);
#else
    return clamp(NumJointsPerVertex, 0, 2);
#endif
}

#if defined(TREE_MODE_SWAY)
VertexShader VS_TreeGBuffer_Arr[2] = { compile vs_3_0 VS_TreeGBuffer(0), compile vs_3_0 VS_TreeGBuffer(1) };
VertexShader VS_TreeFwd_Arr[2]     = { compile vs_3_0 VS_TreeForward(0), compile vs_3_0 VS_TreeForward(1) };
VertexShader VS_TreeShadow_Arr[2]  = { compile vs_2_0 VS_TreeShadow(0),  compile vs_2_0 VS_TreeShadow(1) };
#else
VertexShader VS_TreeGBuffer_Arr[3] = { compile vs_3_0 VS_TreeGBuffer(0), compile vs_3_0 VS_TreeGBuffer(1), compile vs_3_0 VS_TreeGBuffer(2) };
VertexShader VS_TreeFwd_Arr[3]     = { compile vs_3_0 VS_TreeForward(0), compile vs_3_0 VS_TreeForward(1), compile vs_3_0 VS_TreeForward(2) };
VertexShader VS_TreeShadow_Arr[3]  = { compile vs_2_0 VS_TreeShadow(0),  compile vs_2_0 VS_TreeShadow(1),  compile vs_2_0 VS_TreeShadow(2) };
#endif

technique Default
{
    pass P0
    {
        VertexShader     = VS_TreeFwd_Arr[ Tree_VSchooserExpr() ];
        PixelShader      = compile ps_3_0 PS_TreeDefault();
        ZEnable          = true;
        ZFunc            = 4;
        ZWriteEnable     = true;
#if defined(TREE_MODE_SWAY)
        CullMode         = 1;                                        // Double-sided foliage
#else
        CullMode         = 2;
#endif
        AlphaTestEnable  = false;
        AlphaBlendEnable = true;
        SrcBlend         = 5;
        DestBlend        = 6;
        ColorWriteEnable = 15;
        StencilEnable    = false;
    }
}

technique GBuffer
{
    pass P0
    {
        VertexShader     = VS_TreeGBuffer_Arr[ Tree_VSchooserExpr() ];
        PixelShader      = compile ps_3_0 PS_TreeGBuffer();
        FillMode         = SOLID;
        ZEnable          = true;
        ZFunc            = 4;
        ZWriteEnable     = true;
#if defined(TREE_MODE_SWAY)
        CullMode         = 1;                                        // Double-sided foliage
#else
        CullMode         = 2;
#endif
        AlphaTestEnable  = false;
        AlphaBlendEnable = false;
        ColorWriteEnable = 15;
        // StencilEnable intentionally omitted: C++ renderUnits/renderProps resets StencilEnable=0
    }
}

// Empty 0-pass LightPass: foliage receives local PointLights via TerrainPointLightMRT (Stencil bit 2 == 0)
technique LightPass
{
}

technique Skip
{
}

technique _CreateShadowMap
{
    pass P0
    {
        VertexShader     = VS_TreeShadow_Arr[ Tree_VSchooserExpr() ];
        PixelShader      = compile ps_2_0 PS_TreeShadow();
        ZEnable          = true;
        ZFunc            = 4;
        ZWriteEnable     = true;
#if defined(TREE_MODE_SWAY)
        CullMode         = 1;                                        // Double-sided foliage
#else
        CullMode         = 2;
#endif
        AlphaTestEnable  = false;
        AlphaBlendEnable = false;
        ColorWriteEnable = 15;
        StencilEnable    = false;
    }
}

#endif // DEFERRED_TREE_FXH
