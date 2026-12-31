/* ============================================================================
basicw3dSWAP.FX — Pure-Forward Dual-UV/Color Morph Effect (StaticSort1)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  Pure-forward unlit dual-UV and dual-color interpolation VFX shader routed to
  RenderBin "StaticSort1". Supports 0/1/2-bone skinning (position only),
  Time-driven 0-bone cycling or bone/OpacityOverride-driven morphing, optional
  faction tinting, and default depth-test-off overlay behavior.
- Completed:
  * Adapted from 326shaders/basicw3dSWAP.fx with missing empty _CreateShadowMap.
  * Removed deprecated dead parameter SWAP_invert.
  * Dropped ExpressionEvaluator to preserve exact BlendMode==2 (SrcAlpha / One).
- Planned:
  * Verify blend modes and depth-test-off overlays in-game.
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
    string RenderBin = "StaticSort1";
> = 0;

// ============================================================================
// Compile-Time Constants
// ============================================================================

static const float SWAP_ALPHATEST_REF = 1.0 / 255.0; // Matches original AlphaRef = 1

// ============================================================================
// Material Globals & Samplers (Exact W3X Names, Zero Anisotropy)
// ============================================================================

int    BlendMode          < string UIName = "BlendMode(012:opaque/alpha/add)"; int UIMin = 0; int UIMax = 2; > = 1;
bool   UseRecolorColors   < string UIName = "UseRecolorColors"; > = false;
float4 ColorMult_0        < string UIName = "ColorMult_0"; string UIWidget = "Color"; > = float4(1.0, 1.0, 1.0, 1.0);
float4 ColorMult_1        < string UIName = "ColorMult_1"; string UIWidget = "Color"; > = float4(1.0, 1.0, 1.0, 1.0);
bool   SWAP_progress      < string UIName = "SWAP_progress(0:mesh/1:bone)"; > = true;
float  SWAP_autoFrequency < string UIName = "SWAP_autoFrequency(HZ)"; float UIMin = -16.0; float UIMax = 16.0; > = 1.0;
bool   AlphaTestEnable    < string UIName = "AlphaTestEnable"; >  = false;
bool   CullingEnable      < string UIName = "CullingEnable"; >    = true;
bool   DepthWriteEnable   < string UIName = "DepthWriteEnable"; > = false;
bool   DepthTestEnable    < string UIName = "DepthTestEnable"; >  = false;

texture Texture_0 < string UIName = "Texture_0"; >;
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

// ============================================================================
// Vertex Structures & 0/1/2-Bone Skinning (Position Only)
// ============================================================================

struct VSInputSwap
{
    float4 position0    : POSITION0;
    float4 position1    : POSITION1;
    float4 texcoord0    : TEXCOORD0;
    float4 texcoord1    : TEXCOORD1;
    float4 blendindices : BLENDINDICES;
    float4 blendweight  : BLENDWEIGHT;
};

struct VSOutputSwap
{
    float4 Position  : POSITION;
    float2 MainTexUV : TEXCOORD0;
    float4 ColorMult : TEXCOORD1;
};

VSOutputSwap VS_Swap(VSInputSwap i, uniform int BonePerVertex)
{
    VSOutputSwap Out;

    float3 worldP    = i.position0.xyz;
    float  boneAlpha = 1.0;

    if (BonePerVertex == 0)
    {
        worldP    = mul(float4(i.position0.xyz, 1), World).xyz;
        boneAlpha = frac(Time * SWAP_autoFrequency);
    }
    else if (BonePerVertex == 1)
    {
        int    boneIdx = (int)floor(i.blendindices.x) * 2;
        float4 q0      = WorldBones[boneIdx];
        float4 off0    = WorldBones[boneIdx + 1];
        worldP         = QuaternionRotateVector(q0, i.position0.xyz) + off0.xyz;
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
        worldP         = lerp(wp1, wp0, i.blendweight.x);
        boneAlpha      = lerp(off1.w, off0.w, i.blendweight.x);
    }

    float realProgress = ((SWAP_progress) ? (boneAlpha) : (OpacityOverride));
    Out.Position       = mul(float4(worldP, 1), ViewProjection);
    Out.MainTexUV      = lerp(i.texcoord0.xy, i.texcoord1.xy, realProgress);
    Out.ColorMult      = lerp(ColorMult_0, ColorMult_1, realProgress);
    return Out;
}

// ============================================================================
// Pixel Shader (Unlit Gamma 2.0 Linearized Output)
// ============================================================================

float4 PS_Swap(VSOutputSwap i) : COLOR
{
    float4 pix = tex2D(Texture_0Sampler, i.MainTexUV) * i.ColorMult;
    if (HasRecolorColors && UseRecolorColors)
    {
        pix.rgb = dot(pix.rgb, 0.5) * RecolorColor;
    }
    if (AlphaTestEnable)
    {
        clip(pix.a - SWAP_ALPHATEST_REF);
    }
    pix.rgb *= pix.rgb;                                              // Gamma 2.0 -> linear
    return float4(clamp(pix.rgb, 0.0, OBJ_PLIGHT_HDR_MAX), saturate(pix.a));
}

// ============================================================================
// Shader Array & Techniques
// ============================================================================

int Swap_VSchooserExpr()
{
    return clamp(NumJointsPerVertex, 0, 2);
}

VertexShader VS_Swap_Arr[3] = {
    compile vs_3_0 VS_Swap(0),
    compile vs_3_0 VS_Swap(1),
    compile vs_3_0 VS_Swap(2)
};

technique Default
{
    pass P0
    {
        VertexShader     = VS_Swap_Arr[ Swap_VSchooserExpr() ];
        PixelShader      = compile ps_3_0 PS_Swap();
        FillMode         = SOLID;
        ZEnable          = (DepthTestEnable);
        ZFunc            = 4;
        ZWriteEnable     = (DepthWriteEnable);
        CullMode         = (CullingEnable ? 2 : 1);
        AlphaTestEnable  = false;
        AlphaBlendEnable = (BlendMode != 0);
        SrcBlend         = 5;
        DestBlend        = ((BlendMode == 2) ? 2 : 6);
        ColorWriteEnable = 15;
        StencilEnable    = false;
    }
}

technique _CreateShadowMap
{
}
