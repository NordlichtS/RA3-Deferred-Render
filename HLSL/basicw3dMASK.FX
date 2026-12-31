/* ============================================================================
basicw3dMASK.FX — Pure-Forward Mask Scan/Pulse Effect (StaticSort2)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  Pure-forward unlit masked/pulsing VFX shader routed to RenderBin "StaticSort2".
  Supports 0/1/2-bone skinning, 5 UV modes (UV0/UV1/worldXY/clipXY/screen VPOS),
  RGBA / inverted mask channel cutout driven by bone or OpacityOverride scan,
  Time-based HouseColorPulse ripples, rim highlight, and EdgeFadeOut Fresnel.
- Completed:
  * Adapted from 326shaders/basicw3dMASK.fx with missing empty _CreateShadowMap.
  * Fixed 1/256 integer-division truncation -> 1.0 / 256.0.
  * Fixed duplicate vertexAlpha multiply bug (single multiply only).
  * Replaced return 0 with clip(scanVal - maskVal) so hidden pixels do not write
    stale depth when DepthWriteEnable = true.
  * Dropped ExpressionEvaluator to preserve exact BlendMode==2 (SrcAlpha / One).
- Planned:
  * Verify blend modes and mask scan behavior in-game.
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
    string RenderBin = "StaticSort2";
> = 0;

// ============================================================================
// Compile-Time Constants
// ============================================================================

static const float MASK_SCAN_MARGIN   = 1.0 / 256.0; // Closed endpoint margin for scanline cutout
static const float MASK_ALPHATEST_REF = 1.0 / 255.0; // Matches original AlphaRef = 1
static const float MASK_RIM_SHARPNESS = 64.0;        // Scanline bright rim falloff

// ============================================================================
// Material Globals & Samplers (Exact W3X Names, Zero Anisotropy)
// ============================================================================

int    BlendMode        < string UIName = "BlendMode(012:opaque/alpha/add)"; int UIMin = 0; int UIMax = 2; > = 1;
int    BaseUV           < string UIName = "BaseUV(<0:screen,0123:uv0/uv1/world/clip)"; int UIMin = -512; int UIMax = 3; > = 0;
int    MaskUV           < string UIName = "MaskUV(<0:screen,0123:same)"; int UIMin = -512; int UIMax = 3; > = 0;
int    MaskChannel      < string UIName = "MaskChannel(1234RGBA,-1234invert)"; int UIMin = -4; int UIMax = 4; > = 0;
bool   UseRecolorColors < string UIName = "UseRecolorColors"; > = false;
bool   HouseColorPulse  < string UIName = "HouseColorPulse"; >  = true;
float3 ColorEmissive    < string UIName = "ColorEmissive"; string UIWidget = "Color"; > = float3(1.0, 1.0, 1.0);
float  Opacity          < string UIName = "Opacity(Center)"; string UIWidget = "Slider"; float UIMin = 0.0; float UIMax = 1.0; > = 0.25;
float  EdgeFadeOut      < string UIName = "EdgeFadeOut"; string UIWidget = "Spinner"; float UIMin = -1.0; float UIMax = 1.0; > = -0.5;
bool   AlphaTestEnable  < string UIName = "AlphaTestEnable"; >  = false;
bool   CullingEnable    < string UIName = "CullingEnable"; >    = true;
bool   DepthWriteEnable < string UIName = "DepthWriteEnable"; > = true;
bool   DepthTestEnable  < string UIName = "DepthTestEnable"; >  = true;

texture Texture_0 < string UIName = "Texture_0(base)"; >;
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

texture Texture_1 < string UIName = "Texture_1(mask)"; >;
sampler2D Texture_1Sampler < string Texture = "Texture_1"; > = sampler_state
{
    Texture   = <Texture_1>;
    MinFilter = 2;
    MagFilter = 2;
    MipFilter = 0;
    AddressU  = 1;
    AddressV  = 1;
};

// ============================================================================
// Vertex Structures & 0/1/2-Bone Skinning
// ============================================================================

struct VSInputMask
{
    float4 position0    : POSITION0;
    float4 position1    : POSITION1;
    float4 normal0      : NORMAL0;
    float4 normal1      : NORMAL1;
    float4 texcoord0    : TEXCOORD0;
    float4 texcoord1    : TEXCOORD1;
    float4 color0       : COLOR0;
    float4 blendindices : BLENDINDICES;
    float4 blendweight  : BLENDWEIGHT;
};

struct VSOutputMask
{
    float4 Position       : POSITION;
    float4 MainTexUV      : TEXCOORD0; // xy: base UV, zw: mask UV
    float4 Fresnel_VA_BA  : TEXCOORD1; // x: signed N.V / sharpness, y: vertexAlpha, z: scanValue
};

VSOutputMask VS_Mask(VSInputMask i, uniform int BonePerVertex)
{
    VSOutputMask Out;

    float3 worldP      = i.position0.xyz;
    float3 worldN      = i.normal0.xyz;
    float  boneAlpha   = 1.0;
    float  vertexAlpha = i.color0.a;

    if (BonePerVertex == 0)
    {
        worldP    = mul(float4(i.position0.xyz, 1), World).xyz;
        worldN    = mul(i.normal0.xyz, (float3x3)World);
        boneAlpha = OpacityOverride;
    }
    else if (BonePerVertex == 1)
    {
        int    boneIdx = (int)floor(i.blendindices.x) * 2;
        float4 q0      = WorldBones[boneIdx];
        float4 off0    = WorldBones[boneIdx + 1];
        worldP         = QuaternionRotateVector(q0, i.position0.xyz) + off0.xyz;
        worldN         = QuaternionRotateVector(q0, i.normal0.xyz);
        boneAlpha      = off0.w;
        vertexAlpha   *= OpacityOverride;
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
        float3 wn0     = QuaternionRotateVector(q0, i.normal0.xyz);
        float3 wn1     = QuaternionRotateVector(q1, i.normal1.xyz);
        worldP         = lerp(wp1, wp0, i.blendweight.x);
        worldN         = lerp(wn1, wn0, i.blendweight.x);
        boneAlpha      = lerp(off1.w, off0.w, i.blendweight.x);
        vertexAlpha   *= OpacityOverride;
    }

    float4 clipPos   = mul(float4(worldP, 1), ViewProjection);
    float3 unitN     = normalize(worldN);
    float3 viewVec   = normalize(EyePosition - worldP);
    float  sharpness = abs(EdgeFadeOut);
    float  fresnel   = ((sharpness > 0.01) ? (dot(viewVec, unitN) / sharpness) : (1.0));

    float2 uvTypes[4];
    uvTypes[0] = i.texcoord0.xy;
    uvTypes[1] = i.texcoord1.xy;
    uvTypes[2] = worldP.xy * (1.0 / 32.0);
    uvTypes[3] = (clipPos.xy / clipPos.w) * 0.5 + 0.5;
    float2 baseUv = uvTypes[ clamp(BaseUV, 0, 3) ];
    float2 maskUv = uvTypes[ clamp(MaskUV, 0, 3) ];

    Out.Position      = clipPos;
    Out.MainTexUV     = float4(baseUv, maskUv);
    Out.Fresnel_VA_BA = float4(fresnel, vertexAlpha, lerp(-MASK_SCAN_MARGIN, 1.0 + MASK_SCAN_MARGIN, boneAlpha), 0.0);
    return Out;
}

// ============================================================================
// Pixel Shader (Unlit Mask Cutout, HouseColorPulse, Rim Glow)
// ============================================================================

float4 PS_Mask(VSOutputMask i, float2 vpos : VPOS) : COLOR
{
    float4 ssTexUV = (vpos.xyxy + 0.5) / float4(BaseUV, BaseUV, MaskUV, MaskUV);
    float2 baseUv  = ((BaseUV <= -1) ? (ssTexUV.xy) : (i.MainTexUV.xy));
    float2 maskUv  = ((MaskUV <= -1) ? (ssTexUV.zw) : (i.MainTexUV.zw));

    float scanVal = i.Fresnel_VA_BA.z;
    float maskVal = -1.0;                                            // Default: always visible
    if (MaskChannel != 0)
    {
        float4 maskTex = tex2D(Texture_1Sampler, maskUv);
        maskVal        = maskTex[ clamp(abs(MaskChannel) - 1, 0, 3) ];
        maskVal        = ((MaskChannel < 0) ? (1.0 - maskVal) : (maskVal));
    }

    // Use clip() instead of return 0 so hidden pixels do not write depth when DepthWriteEnable = true
    clip(scanVal - maskVal);

    float4 baseTex   = tex2D(Texture_0Sampler, baseUv);
    float3 tintNoHC  = baseTex.rgb * ColorEmissive;
    float  luma      = dot(tintNoHC, 0.5);
    float3 realHC    = GetFactionColorSafe();
    float3 tintIfHC  = luma * realHC;
    float  densityHC = ((UseRecolorColors) ? (1.0) : (0.0));
    if (HouseColorPulse)
    {
        densityHC = abs(densityHC - frac(maskVal - Time));
    }
    float3 colorLinear = lerp(tintNoHC, tintIfHC, densityHC);

    // Fixed single vertexAlpha multiply (original duplicated lines 279 & 283)
    float alphaOut = 1.0;
    if (BlendMode == 1)
    {
        alphaOut *= baseTex.a;
    }
    float edgeAlpha = ((EdgeFadeOut < 0.0) ? (1.0) : (0.0));
    float fresnel   = smoothstep(0.0, 1.0, abs(i.Fresnel_VA_BA.x));
    alphaOut       *= lerp(edgeAlpha, Opacity, fresnel) * i.Fresnel_VA_BA.y;

    if (AlphaTestEnable)
    {
        clip(alphaOut - MASK_ALPHATEST_REF);
    }

    float rim = saturate(1.0 - (scanVal - maskVal) * MASK_RIM_SHARPNESS);
    colorLinear = colorLinear * colorLinear + realHC * rim;          // Gamma 2.0 -> linear + scanline rim
    return float4(clamp(colorLinear, 0.0, OBJ_PLIGHT_HDR_MAX), saturate(alphaOut));
}

// ============================================================================
// Shader Array & Techniques
// ============================================================================

int Mask_VSchooserExpr()
{
    return clamp(NumJointsPerVertex, 0, 2);
}

VertexShader VS_Mask_Arr[3] = {
    compile vs_3_0 VS_Mask(0),
    compile vs_3_0 VS_Mask(1),
    compile vs_3_0 VS_Mask(2)
};

technique Default
{
    pass P0
    {
        VertexShader     = VS_Mask_Arr[ Mask_VSchooserExpr() ];
        PixelShader      = compile ps_3_0 PS_Mask();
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
