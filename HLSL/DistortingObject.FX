/* ============================================================================
DistortingObject.FX — Screen-Space Refraction & Blur Distorter (SM 3.0)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  Renders distorting meshes into A8R8G8B8 DistortionOffsetTexture (RenderBin =
  "Distorter") using a View-Ray Orthonormal Basis to eliminate edge perspective
  skew and guarantee exact 0 distortion when surface normal faces the camera.
- Completed:
  * Replaced View-Space XY normal projection with View-Ray Orthonormal Basis
    (V_v, R_v, U_v) and double-sided normal flip when !CullingEnable.
  * Used DecodeNormalMapXY (5-bit DXT deadzone) + BumpScale + normalize,
    removed MaxAnisotropy = 8, and removed ExpressionEvaluator("DistortingObject").
  * Fixed EdgeFadeOut zero-range NaN/divide-by-zero (abs < 1/256 skip),
    restored 1-bone skinning opacity (boneOff.w) & VertexColor.w preservation,
    moved AlphaTestEnable clip into 4-entry PS array, and removed ShroudTexture.
  * Encoded UNORM RG offset (offset * 0.5 + 0.5), B L1-scaled blur tag
    (DISTORT_OBJECT_BLUR_TAG * saturate(|x| + |y|)), and A opacity.
- Planned:
  * Migrate DistortionOffsetTexture and all Distorter shaders to signed SNORM.
- Caveats:
  * NEVER reference pSkipConstants (OpacityOverride, etc.) in pass states or
    shader array expressions.
  * Includes empty 0-pass _CreateShadowMap technique.
============================================================================ */

#define SPECIAL_SAS_HEADER
#define FORBID_FACTION_COLOR
#include "COMMON.FXH"
#include "DeferredUtil.fxh"

int _SasGlobal : SasGlobal
<
    string UIWidget = "None";
    int3   SasVersion = int3(1, 0, 0);
    int    MaxSupportedInstancingMode = 1;
    int    MaxLocalLights = 0;
    string RenderBin = "Distorter";
> = 0;

// ============================================================================
// Centralized Constants, Material Parameters & Samplers (Zero Anisotropy/Shroud)
// ============================================================================

static const float DISTORT_OBJECT_BLUR_TAG      = 0.25;         // Blue-channel blur strength tag in [0, 1]
static const float DISTORT_OBJECT_EDGE_FADE_EPS = 1.0 / 256.0;  // Zero-range guard for EdgeFadeOut smoothstep

float4 TexCoordTransform_0
<
    string UIName = "TexCoordTransform_0(UV0 Scl/Move)";
    string UIWidget = "Spinner";
    int    UIMin = -1000;
    int    UIMax = 1000;
> = float4(1.0, 1.0, 0.0, 0.0);

float BumpScale
<
    string UIName = "BumpScale(NRM)";
    string UIWidget = "Slider";
    float  UIMin = 0.0;
    float  UIMax = 10.0;
    float  UIStep = 0.1;
> = 1.0;

float DistortionStrength
<
    string UIName = "DistortionStrength";
    string UIWidget = "Slider";
    float  UIMin = 0.0;
    float  UIMax = 1.0;
    float  UIStep = 0.01;
> = 1.0;

float EdgeFadeOut
<
    string UIName = "EdgeFadeOut";
    string UIWidget = "Slider";
    float  UIMin = -1.0;
    float  UIMax = 1.0;
    float  UIStep = 0.01;
> = 0.0;

bool AlphaTestEnable
<
    string UIName = "AlphaTestEnable";
> = false;

bool CullingEnable
<
    string UIName = "CullingEnable";
> = true;

bool ZWriteEnable
<
    string UIName = "ZWriteEnable";
> = false;

texture NormalMap
<
    string UIName = "NormalMap";
>;
sampler2D NormalMapSampler
<
    string Texture = "NormalMap";
> = sampler_state
{
    Texture   = <NormalMap>;
    MinFilter = 2; // D3DTEXF_LINEAR
    MagFilter = 2; // D3DTEXF_LINEAR
    MipFilter = 2; // D3DTEXF_LINEAR
    AddressU  = 1; // D3DTADDRESS_WRAP
    AddressV  = 1; // D3DTADDRESS_WRAP
};

float4x4 View : View;

// ============================================================================
// Vertex Structures & 0/1-Bone Tangent-Frame Skinning
// ============================================================================

struct VSInputDistortObj
{
    float4 position0    : POSITION0;
    float4 normal0      : NORMAL0;
    float4 tangent0     : TANGENT0;
    float4 binormal0    : BINORMAL0;
    int4   blendindices : BLENDINDICES;
    float4 texcoord0    : TEXCOORD0;
    float4 color0       : COLOR0;
};

struct VSOutputDistortObj
{
    float4   Position           : POSITION;
    float    Alpha              : COLOR0;
    float2   TexCoord0          : TEXCOORD0;
    float3   ViewPos            : TEXCOORD1;
    float3x3 TangentToViewSpace : TEXCOORD2;
};

// Transforms 0/1-bone vertex position, N/T/B tangent frame, and bone opacity
void TransformDistortObjVertex(
    VSInputDistortObj i,
    uniform int       BonePerVertex,
    out float3        outWorldPos,
    out float3        outWorldN,
    out float3        outWorldT,
    out float3        outWorldB,
    out float         outBoneAlpha
)
{
    if (BonePerVertex == 0)
    {
        outWorldPos  = mul(float4(i.position0.xyz, 1.0), World).xyz;
        outWorldN    = mul(i.normal0.xyz,   (float3x3)World);
        outWorldT    = mul(i.tangent0.xyz,  (float3x3)World);
        outWorldB    = mul(i.binormal0.xyz, (float3x3)World);
        outBoneAlpha = 1.0;
    }
    else
    {
        int    boneIdx  = i.blendindices.x * 2;
        float4 boneQuat = WorldBones[boneIdx];
        float4 boneOff  = WorldBones[boneIdx + 1];
        outWorldPos     = QuaternionRotateVector(boneQuat, i.position0.xyz) + boneOff.xyz;
        outWorldN       = QuaternionRotateVector(boneQuat, i.normal0.xyz);
        outWorldT       = QuaternionRotateVector(boneQuat, i.tangent0.xyz);
        outWorldB       = QuaternionRotateVector(boneQuat, i.binormal0.xyz);
        outBoneAlpha    = boneOff.w;
    }
}

// ============================================================================
// Vertex & Pixel Shaders (SM 3.0)
// ============================================================================

VSOutputDistortObj VS_DistortingObject(VSInputDistortObj InSkin, uniform int numJointsPerVertex)
{
    VSOutputDistortObj Out;

    float3 worldPos;
    float3 worldN;
    float3 worldT;
    float3 worldB;
    float  boneAlpha;
    TransformDistortObjVertex(InSkin, numJointsPerVertex, worldPos, worldN, worldT, worldB, boneAlpha);

    Out.Position = mul(float4(worldPos, 1.0), ViewProjection);
    Out.ViewPos  = mul(float4(worldPos, 1.0), View).xyz;

    // Evaluate optional viewing-angle edge fade while skipping EdgeFadeOut near zero
    float fadeOut = 1.0;
    if (abs(EdgeFadeOut) >= DISTORT_OBJECT_EDGE_FADE_EPS)
    {
        float3 worldEyeDir  = normalize(EyePosition - worldPos);
        float  viewingAngle = abs(dot(worldEyeDir, normalize(worldN)));
        if (EdgeFadeOut >= 0.0)
        {
            fadeOut = smoothstep(0.0, EdgeFadeOut, viewingAngle);
        }
        else
        {
            fadeOut = smoothstep(abs(EdgeFadeOut), 0.0, viewingAngle);
        }
    }

    float3x3 tangentToWorldSpace = float3x3(-worldB, -worldT, worldN);
    Out.TangentToViewSpace       = mul(tangentToWorldSpace, (float3x3)View);

    Out.Alpha     = InSkin.color0.w * boneAlpha * fadeOut * OpacityOverride * DistortionStrength;
    Out.TexCoord0 = InSkin.texcoord0.xy * TexCoordTransform_0.xy + frac(Time * TexCoordTransform_0.zw);
    return Out;
}

float4 PS_DistortingObject(
    VSOutputDistortObj In,
    uniform bool       enableAlphaTest,
    uniform bool       doubleSided
) : COLOR
{
    float4 normalMapSample = tex2D(NormalMapSampler, In.TexCoord0);
    float  alpha           = In.Alpha * normalMapSample.w;
    if (enableAlphaTest)
    {
        clip(alpha - COMMON_ALPHA_CUTOUT_REF);
    }

    float2 nxy        = DecodeNormalMapXY(normalMapSample.xy) * BumpScale;
    float3 bumpNormal = normalize(float3(nxy, 1.0));
    float3 N_v        = normalize(mul(bumpNormal, In.TangentToViewSpace));

    // Construct View-Ray Orthonormal Basis so normal == V_v yields zero distortion
    float3 V_v = normalize(-In.ViewPos);
    if (doubleSided)
    {
        float3 geomN_v = In.TangentToViewSpace[2];
        if (dot(geomN_v, V_v) < 0.0)
        {
            N_v = -N_v;
        }
    }

    float3 R_v     = normalize(float3(V_v.z, 0.0, -V_v.x));
    float3 U_v     = cross(V_v, R_v);
    float2 offset  = float2(dot(N_v, R_v), dot(N_v, U_v));
    float  blurTag = DISTORT_OBJECT_BLUR_TAG * saturate(abs(offset.x) + abs(offset.y));

    return float4(offset * 0.5 + 0.5, blurTag, alpha);
}

// ============================================================================
// Shader Arrays & Techniques (Default + Empty _CreateShadowMap)
// ============================================================================

int VSchooserExpr()
{
    return clamp(NumJointsPerVertex, 0, 1);
}

int PSchooserExpr()
{
    return ((AlphaTestEnable) ? (2) : (0)) + ((CullingEnable) ? (0) : (1));
}

VertexShader VS_DistortObj_Arr[2] =
{
    compile vs_3_0 VS_DistortingObject(0),
    compile vs_3_0 VS_DistortingObject(1)
};

PixelShader PS_DistortObj_Arr[4] =
{
    compile ps_3_0 PS_DistortingObject(false, false),
    compile ps_3_0 PS_DistortingObject(false, true),
    compile ps_3_0 PS_DistortingObject(true,  false),
    compile ps_3_0 PS_DistortingObject(true,  true)
};

technique Default
{
    pass P0
    {
        VertexShader     = VS_DistortObj_Arr[ VSchooserExpr() ];
        PixelShader      = PS_DistortObj_Arr[ PSchooserExpr() ];
        FillMode         = SOLID;
        ZEnable          = true;
        ZFunc            = 4; // D3DCMP_LESSEQUAL
        ZWriteEnable     = ( ZWriteEnable );
        CullMode         = ( (CullingEnable) ? (2) : (1) );
        AlphaTestEnable  = false;
        AlphaBlendEnable = true;
        SrcBlend         = 5; // D3DBLEND_SRCALPHA
        DestBlend        = 6; // D3DBLEND_INVSRCALPHA
        ColorWriteEnable = 15;
        StencilEnable    = false;
    }
}

technique _CreateShadowMap
{
}
