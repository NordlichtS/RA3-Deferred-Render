/* ============================================================================
EmissiveHouseColor.FX — Pure-Forward Dual-UV Faction Emissive (Transparent)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  Pure-forward unlit dual-texture scrolling faction-color emissive shell routed
  to RenderBin "Transparent" (zero G-Buffer pollution, zero shadows).
- Completed:
  * Adapted from 326shaders/EmissiveHouseColor.fx with RenderBin "Transparent",
    missing empty _CreateShadowMap, 0/1/2-bone skinning, zero Shroud, and zero
    Anisotropic sampling.
  * Added frac() wrap on Time * UV scroll to prevent long-session precision drift.
  * Dropped ExpressionEvaluator to declare explicit SrcAlpha / InvSrcAlpha states.
- Planned:
  * Verify faction emissive brightness against PostFX_Bloom in-game.
- Caveats:
  * Never declare ShroudTexture; never add Anisotropic samplers or _M/_L techniques.
  * Never reference OpacityOverride / RecolorColor / TintColor / etc. in pass
    RenderState or shader-array selector expressions (GT-42 / pSkipConstants).
============================================================================ */

#define SPECIAL_SAS_HEADER
#include "COMMON.FXH"
#include "DeferredUtil.fxh"

// ============================================================================
// Global SAS Header
// ============================================================================

int _SasGlobal : SasGlobal
<
    string UIWidget = "None";
    int3   SasVersion = int3(1, 0, 0);
    int    MaxSupportedInstancingMode = 1;
    int    MaxLocalLights = 0;
    string RenderBin = "Transparent";
> = 0;

// ============================================================================
// Material Globals & Samplers (Exact W3X Names, Zero Anisotropy)
// ============================================================================

texture MainTexture < string UIName = "MainTexture"; >;
sampler2D MainTextureSampler < string Texture = "MainTexture"; > = sampler_state
{
    Texture       = <MainTexture>;
    MinFilter     = 2;
    MagFilter     = 2;
    MipFilter     = 2;
    MipMapLodBias = -1.0;
    AddressU      = 1;
    AddressV      = 1;
};

texture SecondaryTexture < string UIName = "SecondaryTexture"; >;
sampler2D SecondaryTextureSampler < string Texture = "SecondaryTexture"; > = sampler_state
{
    Texture       = <SecondaryTexture>;
    MinFilter     = 2;
    MagFilter     = 2;
    MipFilter     = 2;
    MipMapLodBias = -1.0;
    AddressU      = 1;
    AddressV      = 1;
};

float3 EmissiveColor            < string UIName = "EmissiveColor(LegacyUnused)"; string UIWidget = "Color"; > = float3(0.0, 0.0, 0.0);
float  EmissiveStrength         < string UIName = "EmissiveStrength(LegacyUnused)"; float UIMin = 0.0; float UIMax = 10.0; float UIStep = 0.01; > = 0.0;
float  TextureColorDesaturation < string UIName = "TextureColorDesaturation"; float UIMin = 0.0; float UIMax = 1.0; float UIStep = 0.01; > = 0.0;
float  RecolorColorStrength     < string UIName = "RecolorColorStrength"; float UIMin = 0.0; float UIMax = 10.0; float UIStep = 0.01; > = 1.0;
float4 MainTexCoordTransform    < string UIName = "MainTexCoordTransform(UV0 Scl/Move)"; string UIWidget = "Spinner"; float UIMin = -10.0; float UIMax = 10.0; > = float4(1.0, 1.0, 0.0, 0.0);
float4 SecondaryTexCoordTransform < string UIName = "SecondaryTexCoordTransform(UV1 Scl/Move)"; string UIWidget = "Spinner"; float UIMin = -10.0; float UIMax = 10.0; > = float4(1.0, 1.0, 0.0, 0.0);

bool DepthWriteEnable < string UIName = "DepthWriteEnable"; > = false;
bool AlphaTestEnable  < string UIName = "AlphaTestEnable"; >  = false;
bool CullingEnable    < string UIName = "CullingEnable"; >    = true;

// ============================================================================
// Vertex Structures & 0/1/2-Bone Skinning
// ============================================================================

struct VSInputEmissiveHC
{
    float4 position0    : POSITION0;
    float4 position1    : POSITION1;
    float4 blendindices : BLENDINDICES;
    float4 blendweight  : BLENDWEIGHT;
    float4 texcoord0    : TEXCOORD0;
    float4 texcoord1    : TEXCOORD1;
    float4 color0       : COLOR0;
};

struct VSOutputEmissiveHC
{
    float4 Position  : POSITION;
    float4 TexCoords : TEXCOORD0; // xy: UV0 scrolled, zw: UV1 scrolled
    float  Alpha     : COLOR0;
};

VSOutputEmissiveHC VS_EmissiveHC(VSInputEmissiveHC i, uniform int BonePerVertex)
{
    VSOutputEmissiveHC Out;

    float3 worldPos  = i.position0.xyz;
    float  boneAlpha = 1.0;

    if (BonePerVertex == 0)
    {
        worldPos = mul(float4(i.position0.xyz, 1), World).xyz;
    }
    else if (BonePerVertex == 1)
    {
        int    boneIdx = (int)floor(i.blendindices.x) * 2;
        float4 q0      = WorldBones[boneIdx];
        float4 off0    = WorldBones[boneIdx + 1];
        worldPos       = QuaternionRotateVector(q0, i.position0.xyz) + off0.xyz;
        boneAlpha      = off0.w;
    }
    else
    {
        int2   boneIdx = (int2)floor(i.blendindices.xy) * 2;
        float4 q0      = WorldBones[boneIdx.x];
        float4 q1      = WorldBones[boneIdx.y];
        float4 off0    = WorldBones[boneIdx.x + 1];
        float4 off1    = WorldBones[boneIdx.y + 1];
        float3 wp0     = QuaternionRotateVector(q0, i.position0.xyz) + off0.xyz;
        float3 wp1     = QuaternionRotateVector(q1, i.position1.xyz) + off1.xyz;
        worldPos       = lerp(wp1, wp0, i.blendweight.x);
        boneAlpha      = lerp(off1.w, off0.w, i.blendweight.x);
    }

    Out.Position     = mul(float4(worldPos, 1), ViewProjection);
    Out.TexCoords.xy = i.texcoord0.xy * MainTexCoordTransform.xy + frac(MainTexCoordTransform.zw * Time);
    Out.TexCoords.zw = i.texcoord1.xy * SecondaryTexCoordTransform.xy + frac(SecondaryTexCoordTransform.zw * Time);
    Out.Alpha        = i.color0.a * boneAlpha * OpacityOverride;
    return Out;
}

// ============================================================================
// Pixel Shader (Unlit Dual-UV Faction Emissive)
// ============================================================================

float4 PS_EmissiveHC(VSOutputEmissiveHC i) : COLOR
{
    float4 tex0  = tex2D(MainTextureSampler, i.TexCoords.xy);
    float4 tex1  = tex2D(SecondaryTextureSampler, i.TexCoords.zw);
    float3 color = tex0.rgb + tex1.rgb;
    color       *= color;                                            // Gamma 2.0 -> linear

    color = lerp(color, dot(color, COMMON_LUMA_WEIGHT), TextureColorDesaturation);
    if (HasRecolorColors)
    {
        color *= (RecolorColor * RecolorColor) * RecolorColorStrength;
    }
    color *= TintColor;

    float alpha = tex0.a * i.Alpha;
    if (AlphaTestEnable)
    {
        clip(alpha - COMMON_ALPHA_CUTOUT_REF);
    }
    return float4(clamp(color, 0.0, OBJ_PLIGHT_HDR_MAX), saturate(alpha));
}

// ============================================================================
// Shader Array & Techniques
// ============================================================================

int EmissiveHC_VSchooserExpr()
{
    return clamp(NumJointsPerVertex, 0, 2);
}

VertexShader VS_EmissiveHC_Arr[3] = {
    compile vs_3_0 VS_EmissiveHC(0),
    compile vs_3_0 VS_EmissiveHC(1),
    compile vs_3_0 VS_EmissiveHC(2)
};

technique Default
{
    pass P0
    {
        VertexShader     = VS_EmissiveHC_Arr[ EmissiveHC_VSchooserExpr() ];
        PixelShader      = compile ps_3_0 PS_EmissiveHC();
        FillMode         = SOLID;
        ZEnable          = true;
        ZFunc            = 4;
        ZWriteEnable     = (DepthWriteEnable);
        CullMode         = (CullingEnable ? 2 : 1);
        AlphaTestEnable  = false;
        AlphaBlendEnable = true;
        SrcBlend         = 5;
        DestBlend        = 6;
        ColorWriteEnable = 15;
        StencilEnable    = false;
    }
}

technique _CreateShadowMap
{
}
