/* ============================================================================
ForwardSpecialShell.fxh — Pure Forward Translucent Special Shell Family
[ALLOW_INCLUDE: YES] (Include ONLY from *FormationPreview.FX, *ChronoRift.FX, BasicW3DHolographic.FX)

- Purpose:
  Unified pure-forward translucent shell shaders excluded from G-Buffer:
  1) SHELL_MODE_FORMATION_PREVIEW (StaticSort1, 0 textures, 0 vertex normals, WIREFRAME + SOLID + _CreateDepthMap)
  2) SHELL_MODE_CHRONO_RIFT       (StaticSort2, 0 textures, 0 vertex normals, POINT + SOLID + _CreateDepthMap)
  3) SHELL_MODE_HOLOGRAPHIC       (StaticSort3, Texture_0 + WorldN SignedFresnel, WIREFRAME + SOLID)
- Completed:
  * Consolidated all 5 forward special shell .FX files and removed ShroudTexture sampling.
- Planned:
  * Calibrate linear HDR brightness against PostFX_Bloom in-game.
- Caveats:
  * Always reset FillMode = SOLID on P1 after P0 WIREFRAME/POINT to prevent D3D9 state leak.
  * Skip-list constants (OpacityOverride etc.) must not be used in pass states/preshaders.
============================================================================ */

#ifndef FORWARD_SPECIAL_SHELL_FXH
#define FORWARD_SPECIAL_SHELL_FXH

#define SPECIAL_SAS_HEADER
#include "COMMON.FXH"
#include "DeferredUtil.fxh"

#ifndef SHELL_MAX_BONES
#define SHELL_MAX_BONES 2
#endif

#if defined(SHELL_MODE_FORMATION_PREVIEW)
    #define SHELL_RENDER_BIN "StaticSort1"
#elif defined(SHELL_MODE_CHRONO_RIFT)
    #define SHELL_RENDER_BIN "StaticSort2"
#else
    #define SHELL_RENDER_BIN "StaticSort3"
#endif

int _SasGlobal : SasGlobal
<
    string UIWidget = "None";
    int3   SasVersion = int3(1, 0, 0);
    int    MaxSupportedInstancingMode = 1;
    int    MaxLocalLights = 0;
    string RenderBin = SHELL_RENDER_BIN;
> = 0;

// ============================================================================
// Mode-Specific Constants, Parameters & Samplers (Zero Shroud)
// ============================================================================

#if defined(SHELL_MODE_FORMATION_PREVIEW)

static const float3 FPREV_WIRE_COLOR        = float3(0.05, 1.0, 0.25);
static const float3 FPREV_SHELL_COLOR       = float3(0.05, 0.85, 0.20);
static const float  FPREV_SHELL_CORE_ALPHA  = 0.125;
static const float  FPREV_SHELL_RIM_ALPHA   = 0.5;

float EdgeFadeOut      < string UIName = "Edge Fade Out";   string UIWidget = "Spinner"; float UIMin = -1.0; float UIMax = 1.0; > = -0.5;
float Opacity          < string UIName = "Opacity";         string UIWidget = "Slider";  float UIMin =  0.0; float UIMax = 1.0; > =  1.0;
bool  DepthWriteEnable < string UIName = "Depth Write Enable"; > = false;
bool  CullingEnable    < string UIName = "Culling Enable"; >     = true;
int   BlendMode        < string UIName = "Blend mode (0: opaque, 1: alpha, 2: additive)"; int UIMin = 0; int UIMax = 2; > = 1;

#elif defined(SHELL_MODE_CHRONO_RIFT)

static const float  CHRONO_POINT_SIZE        = 3.0;
static const float  CHRONO_SPARK_SPEED       = 1.25;
static const float  CHRONO_SPARK_CELL_SIZE   = 8.0;
static const float  CHRONO_SPARK_GAIN        = 1.875;
static const float3 CHRONO_NEUTRAL_COLOR     = float3(0.625, 0.875, 1.0);
static const float3 CHRONO_SHELL_TINT_WEIGHT = float3(0.5, 0.75, 1.0);
static const float  CHRONO_FACET_BASE        = 0.375;
static const float  CHRONO_FACET_RIM_GAIN    = 1.375;

#else // SHELL_MODE_HOLOGRAPHIC

static const float  HOLO_EDGE_MIN_SHARPNESS  = 1.0 / 128.0;
static const float  HOLO_GRID_FREQ           = 0.25;
static const float  HOLO_GRID_WIDTH          = 0.0625;
static const float  HOLO_BASE_FILL           = 0.125;
static const float  HOLO_RIM_BOOST           = 1.5;
static const float  HOLO_GRID_BOOST          = 1.25;
static const float  HOLO_CENTER_OPACITY      = 0.375;

float3 ColorDiffuse     < string UIName = "Diffuse Material Color";  string UIWidget = "Color"; > = float3(1.0, 1.0, 1.0);
float3 ColorSpecular    < string UIName = "Specular Material Color"; string UIWidget = "Color"; > = float3(0.0, 0.0, 0.0);
float  Shininess        < string UIName = "Specular Shininess";      string UIWidget = "Slider"; float UIMax = 100.0; > = 1.0;
float3 ColorEmissive    < string UIName = "Emissive Material Color"; string UIWidget = "Color"; > = float3(0.0, 0.0, 0.0);
float  EdgeFadeOut      < string UIName = "Edge Fade Out";           string UIWidget = "Spinner"; float UIMin = -1.0; float UIMax = 1.0; > = -0.5;
bool   DepthWriteEnable < string UIName = "Depth Write Enable"; > = true;
bool   AlphaTestEnable  < string UIName = "Alpha Test Enable"; >  = false;
bool   CullingEnable    < string UIName = "Culling Enable"; >     = true;
int    BlendMode        < string UIName = "Blend mode (0: opaque, 1: alpha, 2: additive)"; int UIMin = 0; int UIMax = 2; > = 1;

texture Texture_0 < string UIName = "Base Texture"; >;
sampler2D Texture_0Sampler < string Texture = "Texture_0"; > = sampler_state
{
    Texture = <Texture_0>; MinFilter = 2; MagFilter = 2; MipFilter = 2; MipMapLodBias = -1.0; AddressU = 1; AddressV = 1;
};

#endif

// ============================================================================
// Vertex Structures & 0/1/2-Bone Soft Skinning
// ============================================================================

struct VSInputShell
{
    float4 position0    : POSITION0;
#if (SHELL_MAX_BONES >= 2)
    float4 position1    : POSITION1;
    float4 blendweight  : BLENDWEIGHT;
#endif
#if defined(SHELL_MODE_HOLOGRAPHIC)
    float4 normal0      : NORMAL0;
    #if (SHELL_MAX_BONES >= 2)
    float4 normal1      : NORMAL1;
    #endif
    float4 texcoord0    : TEXCOORD0;
#endif
    int4   blendindices : BLENDINDICES;
    float4 color0       : COLOR0;
};

struct VSOutputShell
{
    float4 Position      : POSITION;
    float3 WorldPE       : TEXCOORD0;
#if defined(SHELL_MODE_HOLOGRAPHIC)
    float2 TexCoord0     : TEXCOORD1;
    float3 WorldPos      : TEXCOORD2;
    float  SignedFresnel : TEXCOORD3;
#elif defined(SHELL_MODE_CHRONO_RIFT)
    float3 WorldPos      : TEXCOORD1;
    float  PointSize     : PSIZE;
#endif
    float  Opacity       : TEXCOORD4;
};

struct VSOutputShellDepth
{
    float4 Position : POSITION;
    float2 ClipZW   : TEXCOORD0;
    float  Opacity  : TEXCOORD1;
};

// Transforms shell vertex position, optional normal (Holographic only), and bone opacity
void TransformShellVertex(
    VSInputShell i,
    uniform int  BonePerVertex,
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
#if defined(SHELL_MODE_HOLOGRAPHIC)
        outWorldN   = mul(i.normal0.xyz, (float3x3)World);
#endif
    }
    else if (BonePerVertex == 1)
    {
        int    boneIdx  = i.blendindices.x * 2;
        float4 boneQuat = WorldBones[boneIdx];
        float4 boneOff  = WorldBones[boneIdx + 1];
        outWorldPos     = QuaternionRotateVector(boneQuat, i.position0.xyz) + boneOff.xyz;
        outBoneAlpha    = boneOff.w;
#if defined(SHELL_MODE_HOLOGRAPHIC)
        outWorldN       = QuaternionRotateVector(boneQuat, i.normal0.xyz);
#endif
    }
#if (SHELL_MAX_BONES >= 2)
    else
    {
        int2   boneIdx = i.blendindices.xy * 2;
        float4 q0      = WorldBones[boneIdx.x];
        float4 off0    = WorldBones[boneIdx.x + 1];
        float4 q1      = WorldBones[boneIdx.y];
        float4 off1    = WorldBones[boneIdx.y + 1];
        float3 wp0     = QuaternionRotateVector(q0, i.position0.xyz) + off0.xyz;
        float3 wp1     = QuaternionRotateVector(q1, i.position1.xyz) + off1.xyz;
        outWorldPos    = wp0 * i.blendweight.x + wp1 * i.blendweight.y;
        outBoneAlpha   = off0.w * i.blendweight.x + off1.w * i.blendweight.y;
    #if defined(SHELL_MODE_HOLOGRAPHIC)
        float3 wn0     = QuaternionRotateVector(q0, i.normal0.xyz);
        float3 wn1     = QuaternionRotateVector(q1, i.normal1.xyz);
        outWorldN      = wn0 * i.blendweight.x + wn1 * i.blendweight.y;
    #endif
    }
#endif
}

VSOutputShell VS_Shell(VSInputShell i, uniform int BonePerVertex)
{
    VSOutputShell Out;
    float3 worldPos;
    float3 worldN;
    float  boneAlpha;
    TransformShellVertex(i, BonePerVertex, worldPos, worldN, boneAlpha);

    Out.Position = mul(float4(worldPos, 1.0), ViewProjection);
    Out.WorldPE  = worldPos - EyePosition;
    Out.Opacity  = i.color0.a * boneAlpha * OpacityOverride;
#if defined(SHELL_MODE_HOLOGRAPHIC)
    float3 viewDir    = normalize(-Out.WorldPE);
    float  sharpness  = max(abs(EdgeFadeOut), HOLO_EDGE_MIN_SHARPNESS);
    Out.TexCoord0     = i.texcoord0.xy;
    Out.WorldPos      = worldPos;
    Out.SignedFresnel = dot(viewDir, normalize(worldN)) / sharpness;
#elif defined(SHELL_MODE_CHRONO_RIFT)
    Out.WorldPos  = worldPos;
    Out.PointSize = CHRONO_POINT_SIZE;
#endif
    return Out;
}

#if defined(SHELL_MODE_FORMATION_PREVIEW) || defined(SHELL_MODE_CHRONO_RIFT)
VSOutputShellDepth VS_ShellDepth(VSInputShell i, uniform int BonePerVertex)
{
    VSOutputShellDepth Out;
    float3 worldPos;
    float3 dummyN;
    float  boneAlpha;
    TransformShellVertex(i, BonePerVertex, worldPos, dummyN, boneAlpha);

    float4 clipPos = mul(float4(worldPos, 1.0), ViewProjection);
    Out.Position   = clipPos;
    Out.ClipZW     = clipPos.zw;
    Out.Opacity    = i.color0.a * boneAlpha * OpacityOverride;
    return Out;
}

float4 PS_ShellDepth(VSOutputShellDepth i) : COLOR
{
    clip(i.Opacity - COMMON_ALPHA_CUTOUT_REF);
    return (i.ClipZW.x / i.ClipZW.y);
}
#endif

// ============================================================================
// Mode-Specific Pixel Shaders (Zero Shroud)
// ============================================================================

#if defined(SHELL_MODE_FORMATION_PREVIEW)

float4 PS_ShellPass1(VSOutputShell i) : COLOR
{
    clip(i.Opacity - COMMON_ALPHA_CUTOUT_REF);
    float fresnel = GetFacetFresnelCheap(i.WorldPE);
    float alpha   = lerp(FPREV_SHELL_CORE_ALPHA, FPREV_SHELL_RIM_ALPHA, fresnel) * i.Opacity * Opacity;
    return float4(FPREV_SHELL_COLOR, saturate(alpha));
}

#elif defined(SHELL_MODE_CHRONO_RIFT)

float3 GetChronoFactionColorLinear()
{
    float3 base = (HasRecolorColors) ? (RecolorColor) : (CHRONO_NEUTRAL_COLOR);
    return base * base;
}

float4 PS_ShellPass0(VSOutputShell i) : COLOR
{
    clip(i.Opacity - COMMON_ALPHA_CUTOUT_REF);
    float3 cell  = floor((i.WorldPos + float3(0.0, 0.0, -Time * CHRONO_SPARK_SPEED)) * CHRONO_SPARK_CELL_SIZE);
    float  spark = frac(sin(dot(cell, float3(12.9898, 78.233, 37.719))) * 43758.5453);
    float  gate  = (spark > 0.625) ? (spark) : (0.0);
    return float4(GetChronoFactionColorLinear() * (gate * CHRONO_SPARK_GAIN * i.Opacity), 1.0);
}

float4 PS_ShellPass1(VSOutputShell i) : COLOR
{
    clip(i.Opacity - COMMON_ALPHA_CUTOUT_REF);
    float  fresnel    = GetFacetFresnelCheap(i.WorldPE);
    float3 shellColor = GetChronoFactionColorLinear() * CHRONO_SHELL_TINT_WEIGHT;
    float  intensity  = (CHRONO_FACET_BASE + fresnel * CHRONO_FACET_RIM_GAIN) * i.Opacity;
    return float4(shellColor * intensity, 1.0);
}

#else // SHELL_MODE_HOLOGRAPHIC

float4 PS_ShellPass1(VSOutputShell i, uniform bool enableAlphaTest) : COLOR
{
    float4 tex = tex2D(Texture_0Sampler, i.TexCoord0);
    if (enableAlphaTest)
    {
        clip(tex.a * i.Opacity - COMMON_ALPHA_CUTOUT_REF);
    }

    tex.rgb *= tex.rgb;
    float3 gridDist     = abs(frac(i.WorldPos * HOLO_GRID_FREQ) - 0.5);
    float  gridMin      = min(gridDist.x, min(gridDist.y, gridDist.z));
    float  gridLine     = 1.0 - smoothstep(0.0, HOLO_GRID_WIDTH, gridMin);
    float  edgeAlpha    = (EdgeFadeOut < 0.0) ? (1.0) : (0.0);
    float  fresnel      = smoothstep(0.0, 1.0, abs(i.SignedFresnel));
    float  rimFactor    = 1.0 - fresnel;
    float3 factionColor = (HasRecolorColors) ? (RecolorColor) : (float3(0.1, 1.0, 0.1));
    float3 shellColor   = tex.rgb + factionColor * (HOLO_BASE_FILL + rimFactor * HOLO_RIM_BOOST + gridLine * HOLO_GRID_BOOST);

    float alpha = lerp(edgeAlpha, HOLO_CENTER_OPACITY, fresnel) * i.Opacity;
    if (BlendMode == 1)
    {
        alpha *= tex.a;
    }
    return float4(max(shellColor, 0.0), saturate(alpha));
}

#endif

// ============================================================================
// Shader Arrays & Techniques
// ============================================================================

int Shell_VSchooserExpr()
{
    return clamp(NumJointsPerVertex, 0, SHELL_MAX_BONES);
}

#if (SHELL_MAX_BONES >= 2)
VertexShader VS_Shell_Arr[3] = { compile vs_3_0 VS_Shell(0), compile vs_3_0 VS_Shell(1), compile vs_3_0 VS_Shell(2) };
    #if defined(SHELL_MODE_FORMATION_PREVIEW) || defined(SHELL_MODE_CHRONO_RIFT)
VertexShader VS_ShellDepth_Arr[3] = { compile vs_2_0 VS_ShellDepth(0), compile vs_2_0 VS_ShellDepth(1), compile vs_2_0 VS_ShellDepth(2) };
    #endif
#else
VertexShader VS_Shell_Arr[2] = { compile vs_3_0 VS_Shell(0), compile vs_3_0 VS_Shell(1) };
    #if defined(SHELL_MODE_FORMATION_PREVIEW) || defined(SHELL_MODE_CHRONO_RIFT)
VertexShader VS_ShellDepth_Arr[2] = { compile vs_2_0 VS_ShellDepth(0), compile vs_2_0 VS_ShellDepth(1) };
    #endif
#endif

#if defined(SHELL_MODE_HOLOGRAPHIC)
int Shell_AlphaTestExpr()
{
    return (AlphaTestEnable) ? (1) : (0);
}
PixelShader PS_HoloPass1_Arr[2] = { compile ps_3_0 PS_ShellPass1(false), compile ps_3_0 PS_ShellPass1(true) };
#endif

technique Default
{
    pass P0
    {
        VertexShader     = VS_Shell_Arr[ Shell_VSchooserExpr() ];
#if defined(SHELL_MODE_CHRONO_RIFT)
        PixelShader      = compile ps_3_0 PS_ShellPass0();
        FillMode         = POINT;
        ZEnable          = true; ZFunc = 4; ZWriteEnable = false; CullMode = 1;
        AlphaTestEnable  = false; AlphaBlendEnable = true; SrcBlend = 2; DestBlend = 2;
        ColorWriteEnable = 15; StencilEnable = false;
#elif defined(SHELL_MODE_FORMATION_PREVIEW)
        // Pure-shader SOLID shell (no FillMode = WIREFRAME to eliminate D3D9 state leak)
        PixelShader      = compile ps_3_0 PS_ShellPass1();
        FillMode         = SOLID;
        ZEnable          = true; ZFunc = 4; ZWriteEnable = (DepthWriteEnable); CullMode = (CullingEnable ? 2 : 1);
        AlphaTestEnable  = false; AlphaBlendEnable = true; SrcBlend = 5; DestBlend = 6;
        ColorWriteEnable = 15; StencilEnable = false;
#else
        // Pure-shader SOLID 3D grid + SignedFresnel (no FillMode = WIREFRAME to eliminate D3D9 state leak)
        PixelShader      = PS_HoloPass1_Arr[ Shell_AlphaTestExpr() ];
        FillMode         = SOLID;
        ZEnable          = true; ZFunc = 4; ZWriteEnable = false; CullMode = (CullingEnable ? 2 : 1);
        AlphaTestEnable  = false; AlphaBlendEnable = true; SrcBlend = 5; DestBlend = (BlendMode == 2 ? 2 : 6);
        ColorWriteEnable = 15; StencilEnable = false;
#endif
    }

#if defined(SHELL_MODE_CHRONO_RIFT)
    pass P1
    {
        VertexShader     = VS_Shell_Arr[ Shell_VSchooserExpr() ];
        FillMode         = SOLID;                                    // Explicitly reset FillMode to prevent D3D9 state leak
        PixelShader      = compile ps_3_0 PS_ShellPass1();
        ZEnable          = true; ZFunc = 4; ZWriteEnable = false; CullMode = 2;
        AlphaTestEnable  = false; AlphaBlendEnable = true; SrcBlend = 2; DestBlend = 2;
        ColorWriteEnable = 15; StencilEnable = false;
    }
#endif
}

// Empty 0-pass shadow technique prevents fallback to Default during renderShadowCasters (GT-19)
technique _CreateShadowMap
{
}

#if defined(SHELL_MODE_FORMATION_PREVIEW) || defined(SHELL_MODE_CHRONO_RIFT)
technique _CreateDepthMap
{
    pass P0
    {
        VertexShader     = VS_ShellDepth_Arr[ Shell_VSchooserExpr() ];
        PixelShader      = compile ps_2_0 PS_ShellDepth();
        FillMode         = SOLID;
        ZEnable          = true; ZFunc = 4;
    #if defined(SHELL_MODE_CHRONO_RIFT)
        ZWriteEnable     = false; CullMode = 2;
    #else
        ZWriteEnable     = (DepthWriteEnable); CullMode = (CullingEnable ? 2 : 1);
    #endif
        AlphaTestEnable  = false; AlphaBlendEnable = false; ColorWriteEnable = 15;
        StencilEnable    = false;
    }
}
#endif

#endif // FORWARD_SPECIAL_SHELL_FXH
