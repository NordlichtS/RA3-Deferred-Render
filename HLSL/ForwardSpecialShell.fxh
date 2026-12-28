/* ============================================================================
ForwardSpecialShell.fxh — Pure Forward Translucent Special Shell Family
[ALLOW_INCLUDE: YES] (Include ONLY from *FormationPreview.FX, *ChronoRift.FX, BasicW3DHolographic.FX, ObjectsStealthed.FX)

- Purpose:
  Unified pure-forward translucent shell shaders excluded from G-Buffer:
  1) SHELL_MODE_FORMATION_PREVIEW (StaticSort1, 0 textures, 0 vertex normals, relative-world 3D oblique grid + scanline, no faction color, _CreateDepthMap)
  2) SHELL_MODE_CHRONO_RIFT       (StaticSort2, 0 textures, 0 vertex normals, POINT + SOLID + _CreateDepthMap)
  3) SHELL_MODE_HOLOGRAPHIC       (StaticSort3, 0 textures, 0 vertex normals, relative-world 3D oblique grid + scroll + faction color)
  4) SHELL_MODE_STEALTHED         (StaticSort3, 0 textures, 0 vertex normals, absolute-world 3D oblique grid + interlaced VPOS.y Fresnel + faction color + alpha blend)
- Completed:
  * Added SHELL_MODE_STEALTHED (PS_Stealthed) sharing EvaluateHoloGridMask() and GetFacetFresnelCheap().
  * Split PS_HoloGrid (scroll + faction color) and PS_FormationPreview (scanline + cheap edge CA).
  * Tuned HOLO_GRID_SCROLL_SPEED = 4.0, HOLO_FRESNEL_POWER = 2, HOLO_MIN_FLOOR = 0, HOLO_BRIGHTNESS = 1.
  * Relative-world-space object center from World[3] (0-bone) or WorldBones[1].xyz (skinned).
- Planned:
  * Calibrate linear HDR brightness, Fresnel power, and CA strength against PostFX_Bloom in-game.
- Caveats:
  * Callers MUST define SHELL_MODE_* and SHELL_RENDER_BIN before #include (plus SHELL_SUPPORT_2BONE for 2-bone meshes and FORBID_FACTION_COLOR for FormationPreview).
  * Always reset FillMode = SOLID on P1 after P0 POINT (ChronoRift) to prevent D3D9 state leak.
  * Skip-list constants (OpacityOverride etc.) must not be used in pass states/preshaders.
============================================================================ */

#ifndef FORWARD_SPECIAL_SHELL_FXH
#define FORWARD_SPECIAL_SHELL_FXH

#define SPECIAL_SAS_HEADER
#include "COMMON.FXH"
#include "DeferredUtil.fxh"

int _SasGlobal : SasGlobal
<
    string UIWidget = "None";
    int3   SasVersion = int3(1, 0, 0);
    int    MaxSupportedInstancingMode = 1;
    int    MaxLocalLights = 0;
    string RenderBin = SHELL_RENDER_BIN;
> = 0;

// ============================================================================
// Mode-Specific Constants (Zero Shroud)
// ============================================================================

#if defined(SHELL_MODE_CHRONO_RIFT)

static const float  CHRONO_POINT_SIZE        = 3.0;
static const float  CHRONO_SPARK_SPEED       = 1.25;
static const float  CHRONO_SPARK_CELL_SIZE   = 8.0;
static const float  CHRONO_SPARK_GAIN        = 1.875;
static const float3 CHRONO_NEUTRAL_COLOR     = float3(0.625, 0.875, 1.0);
static const float3 CHRONO_SHELL_TINT_WEIGHT = float3(0.5, 0.75, 1.0);
static const float  CHRONO_FACET_BASE        = 0.375;
static const float  CHRONO_FACET_RIM_GAIN    = 1.375;

#else // SHELL_MODE_HOLOGRAPHIC || SHELL_MODE_FORMATION_PREVIEW

// Shared holographic grid & brightness parameters
static const float  HOLO_GRID_INV_PERIOD     = 1.0 / 4.0;   // 4 world units per cubic cell
static const float  HOLO_GRID_Z_SCALE        = 1.5;         // Match vertical proportion to 45-degree oblique XY
static const float  HOLO_GRID_SCROLL_SPEED   = 4.0;         // Upward (+Z) grid scroll speed in world units/sec
static const int    HOLO_FRESNEL_POWER       = 2;         // Fresnel falloff exponent (1 = sin^2, 2 = sin^4; higher = clearer center)
static const float  HOLO_MIN_FLOOR           = 0 ;  // Minimum face-on block brightness (0 = fully transparent straight-on)
static const float  HOLO_BRIGHTNESS          = 1 ;         // Overall additive emissive multiplier

// Formation preview scanline & edge chromatic aberration parameters
static const float  FPREV_SCAN_INV_PERIOD    = 1.0 / 32.0;  // Large vertical scanline interval (32 world units)
static const float  FPREV_SCAN_SPEED         = 1.5;         // Fast upward (+Z) scanline speed (cycles/sec)
static const float  FPREV_SCAN_SHARPNESS     = 8.0;         // Scanline sharpening slope (1/8 period bright band)
static const float  FPREV_SCAN_BOOST         = 0.75;        // Scanline brightness boost
static const float  FPREV_CA_STRENGTH        = 4.0;         // Edge R/B chromatic aberration strength (0 = pure white)

// Stealthed overlay parameters (alpha blend, absolute world grid, interlaced VPOS.y Fresnel)
static const float  STEALTH_BRIGHTNESS       = 1.0;         // Linear faction color multiplier
static const float  STEALTH_OPACITY_SCALE    = 1.0;         // Overall alpha opacity multiplier

#endif

// ============================================================================
// Vertex Structures & 0/1/2-Bone Soft Skinning
// ============================================================================

struct VSInputShell
{
    float4 position0    : POSITION0;
#if defined(SHELL_SUPPORT_2BONE)
    float4 position1    : POSITION1;
    float4 blendweight  : BLENDWEIGHT;
#endif
    float4 blendindices : BLENDINDICES;
    float4 color0       : COLOR0;
};

#if defined(SHELL_MODE_CHRONO_RIFT)
struct VSOutputShell
{
    float4 Position  : POSITION;
    float3 WorldPE   : TEXCOORD0;
    float3 WorldPos  : TEXCOORD1;
    float  PointSize : PSIZE;
    float  Opacity   : TEXCOORD4;
};
#else // SHELL_MODE_HOLOGRAPHIC || SHELL_MODE_FORMATION_PREVIEW || SHELL_MODE_STEALTHED
struct VSOutputHoloGrid
{
    float4 Position     : POSITION;
    float3 WorldPE      : TEXCOORD0;
    float3 GridWorldPos : TEXCOORD1;
    float  Opacity      : TEXCOORD2;
};
#endif

struct VSOutputShellDepth
{
    float4 Position : POSITION;
    float2 ClipZW   : TEXCOORD0;
    float  Opacity  : TEXCOORD1;
};

// Transforms shell vertex position, relative-world offset from object center, and bone opacity
void TransformShellVertex(
    VSInputShell i,
    uniform int  BonePerVertex,
    out float3   outWorldPos,
    out float3   outRelWorldPos,
    out float    outBoneAlpha
)
{
    outBoneAlpha = 1.0;

    if (BonePerVertex == 0)
    {
        outRelWorldPos = mul(i.position0.xyz, (float3x3)World);
        outWorldPos    = outRelWorldPos + World[3];                     // Object center at World[3]
    }
    else if (BonePerVertex == 1)
    {
        int    boneIdx  = (int)floor(i.blendindices.x) * 2;
        float4 boneQuat = WorldBones[boneIdx];
        float4 boneOff  = WorldBones[boneIdx + 1];
        outWorldPos     = QuaternionRotateVector(boneQuat, i.position0.xyz) + boneOff.xyz;
        outRelWorldPos  = outWorldPos - WorldBones[1].xyz;              // Object center at bone 0 displacement
        outBoneAlpha    = boneOff.w;
    }
#if defined(SHELL_SUPPORT_2BONE)
    else
    {
        int2   boneIdx = (int2)floor(i.blendindices.xy) * 2;
        float4 q0      = WorldBones[boneIdx.x];
        float4 off0    = WorldBones[boneIdx.x + 1];
        float4 q1      = WorldBones[boneIdx.y];
        float4 off1    = WorldBones[boneIdx.y + 1];
        float3 wp0     = QuaternionRotateVector(q0, i.position0.xyz) + off0.xyz;
        float3 wp1     = QuaternionRotateVector(q1, i.position1.xyz) + off1.xyz;
        outWorldPos    = wp0 * i.blendweight.x + wp1 * i.blendweight.y;
        outRelWorldPos = outWorldPos - WorldBones[1].xyz;               // Object center at bone 0 displacement
        outBoneAlpha   = off0.w * i.blendweight.x + off1.w * i.blendweight.y;
    }
#endif
}

#if defined(SHELL_MODE_CHRONO_RIFT)
VSOutputShell VS_Shell(VSInputShell i, uniform int BonePerVertex)
{
    VSOutputShell Out;
    float3 worldPos;
    float3 dummyRelPos;
    float  boneAlpha;
    TransformShellVertex(i, BonePerVertex, worldPos, dummyRelPos, boneAlpha);

    Out.Position  = mul(float4(worldPos, 1), ViewProjection);
    Out.WorldPE   = worldPos - EyePosition;
    Out.WorldPos  = worldPos;
    Out.PointSize = CHRONO_POINT_SIZE;
    Out.Opacity   = i.color0.a * boneAlpha * OpacityOverride;
    return Out;
}
#else // SHELL_MODE_HOLOGRAPHIC || SHELL_MODE_FORMATION_PREVIEW || SHELL_MODE_STEALTHED
VSOutputHoloGrid VS_HoloGrid(VSInputShell i, uniform int BonePerVertex)
{
    VSOutputHoloGrid Out;
    float3 worldPos;
    float3 relWorldPos;
    float  boneAlpha;
    TransformShellVertex(i, BonePerVertex, worldPos, relWorldPos, boneAlpha);

    Out.Position     = mul(float4(worldPos, 1), ViewProjection);
    Out.WorldPE      = worldPos - EyePosition;
#if defined(SHELL_MODE_STEALTHED)
    Out.GridWorldPos = worldPos;                                    // Absolute world space for stealthed grid
#else
    Out.GridWorldPos = relWorldPos;                                 // Relative to object center
#endif
    Out.Opacity      = boneAlpha * OpacityOverride;
    return Out;
}
#endif

#if defined(SHELL_MODE_FORMATION_PREVIEW) || defined(SHELL_MODE_CHRONO_RIFT)
VSOutputShellDepth VS_ShellDepth(VSInputShell i, uniform int BonePerVertex)
{
    VSOutputShellDepth Out;
    float3 worldPos;
    float3 dummyRelPos;
    float  boneAlpha;
    TransformShellVertex(i, BonePerVertex, worldPos, dummyRelPos, boneAlpha);

    float4 clipPos = mul(float4(worldPos, 1), ViewProjection);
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

#if defined(SHELL_MODE_CHRONO_RIFT)

float3 GetChronoFactionColorLinear()
{
    float3 base = (HasRecolorColors) ? (RecolorColor) : (CHRONO_NEUTRAL_COLOR);
    return base * base;
}

float4 PS_ShellPass0(VSOutputShell i) : COLOR
{
    clip(i.Opacity - COMMON_ALPHA_CUTOUT_REF);
    float3 cell  = floor((i.WorldPos + float3(0, 0, -Time * CHRONO_SPARK_SPEED)) * CHRONO_SPARK_CELL_SIZE);
    float  spark = frac(sin(dot(cell, float3(12.9898, 78.233, 37.719))) * 43758.5453);
    float  gate  = (spark > 0.625) ? (spark) : (0);
    return float4(GetChronoFactionColorLinear() * (gate * CHRONO_SPARK_GAIN * i.Opacity), 1);
}

float4 PS_ShellPass1(VSOutputShell i) : COLOR
{
    clip(i.Opacity - COMMON_ALPHA_CUTOUT_REF);
    float  fresnel    = GetFacetFresnelCheap(i.WorldPE);
    float3 shellColor = GetChronoFactionColorLinear() * CHRONO_SHELL_TINT_WEIGHT;
    float  intensity  = (CHRONO_FACET_BASE + fresnel * CHRONO_FACET_RIM_GAIN) * i.Opacity;
    return float4(shellColor * intensity, 1);
}

#else // SHELL_MODE_HOLOGRAPHIC || SHELL_MODE_FORMATION_PREVIEW

// Evaluates 3D oblique cubic grid mask in relative world space (1 at block center, 0 on seams)
float EvaluateHoloGridMask(float3 gridCoord)
{
    gridCoord.xy = mul(gridCoord.xy, float2x2(1, -1, 1, 1));        // 45-degree oblique rotation
    gridCoord.z *= HOLO_GRID_Z_SCALE;                               // Match vertical proportion to oblique XY
    gridCoord    = frac(gridCoord * HOLO_GRID_INV_PERIOD) * 2 - 1;
    gridCoord   *= gridCoord;
    return (1 - max(gridCoord.z, max(gridCoord.x, gridCoord.y)));
}

#if defined(SHELL_MODE_FORMATION_PREVIEW)

float4 PS_FormationPreview(VSOutputHoloGrid i) : COLOR
{
    // Relative-world 3D oblique grid (no vertical scroll) + facet Fresnel
    float blockMask = EvaluateHoloGridMask(i.GridWorldPos);
    float fresnel   = pow(GetFacetFresnelCheap(i.WorldPE), HOLO_FRESNEL_POWER);
    float intensity = min(blockMask, fresnel);

    // Fast large-interval upward vertical scanline (no pow)
    float scanPhase = frac(i.GridWorldPos.z * FPREV_SCAN_INV_PERIOD - Time * FPREV_SCAN_SPEED);
    float scanLine  = saturate(scanPhase * FPREV_SCAN_SHARPNESS - (FPREV_SCAN_SHARPNESS - 1.0));
    intensity      += scanLine * blockMask * FPREV_SCAN_BOOST;

    // Cheap edge chromatic aberration: R/B shift along screen-X intensity slope, pure white at center
    float  caShift  = ddx(intensity) * fresnel * FPREV_CA_STRENGTH;
    float3 caTint   = max(float3(1 + caShift, 1, 1 - caShift), 0);

    float finalLum  = max(intensity, HOLO_MIN_FLOOR * blockMask) * HOLO_BRIGHTNESS * i.Opacity;
    return float4(caTint * finalLum, 1);
}

#elif defined(SHELL_MODE_STEALTHED)

float4 PS_Stealthed(VSOutputHoloGrid i, float2 vpos : VPOS) : COLOR
{
    // Absolute-world 3D oblique grid (static, no scanline)
    float blockMask   = EvaluateHoloGridMask(i.GridWorldPos);

    // Interlaced VPOS.y scanline pattern: power 1 on even rows, power 2 on odd rows
    float fresnelBase = GetFacetFresnelCheap(i.WorldPE);
    float isOddRow    = frac((vpos.y + 0.5) * 0.5);                 // ~0.25 even, ~0.75 odd
    float fresnel     = (isOddRow >= 0.5) ? (fresnelBase * fresnelBase) : (fresnelBase);

    // Faction tint (Gamma 2.0 sRGB -> Linear HDR), alpha driven by Fresnel * grid * boneAlpha * OpacityOverride
    float3 rawColor   = GetFactionColorSafe();
    float3 baseColor  = rawColor * rawColor;
    float  alpha      = saturate(fresnel * blockMask * i.Opacity * STEALTH_OPACITY_SCALE);
    return float4(baseColor * STEALTH_BRIGHTNESS, alpha);
}

#else // SHELL_MODE_HOLOGRAPHIC

float4 PS_HoloGrid(VSOutputHoloGrid i) : COLOR
{
    // Relative-world 3D oblique grid with upward (+Z) scroll + facet Fresnel
    float3 gridCoord = i.GridWorldPos;
    gridCoord.z     -= Time * HOLO_GRID_SCROLL_SPEED;
    float blockMask  = EvaluateHoloGridMask(gridCoord);
    float fresnel    = pow(GetFacetFresnelCheap(i.WorldPE), HOLO_FRESNEL_POWER);
    float intensity  = max(min(blockMask, fresnel), HOLO_MIN_FLOOR * blockMask) * HOLO_BRIGHTNESS;

    // Faction tint (Gamma 2.0 sRGB -> Linear HDR)
    float3 rawColor  = GetFactionColorSafe();
    float3 baseColor = rawColor * rawColor;
    return float4(baseColor * intensity * i.Opacity, 1);
}

#endif

#endif

// ============================================================================
// Shader Arrays & Techniques
// ============================================================================

int Shell_VSchooserExpr()
{
#if defined(SHELL_SUPPORT_2BONE)
    return clamp(NumJointsPerVertex, 0, 2);
#else
    return clamp(NumJointsPerVertex, 0, 1);
#endif
}

#if defined(SHELL_SUPPORT_2BONE)
    #if defined(SHELL_MODE_CHRONO_RIFT)
VertexShader VS_Shell_Arr[3]      = { compile vs_3_0 VS_Shell(0), compile vs_3_0 VS_Shell(1), compile vs_3_0 VS_Shell(2) };
VertexShader VS_ShellDepth_Arr[3] = { compile vs_2_0 VS_ShellDepth(0), compile vs_2_0 VS_ShellDepth(1), compile vs_2_0 VS_ShellDepth(2) };
    #else
VertexShader VS_HoloGrid_Arr[3]   = { compile vs_3_0 VS_HoloGrid(0), compile vs_3_0 VS_HoloGrid(1), compile vs_3_0 VS_HoloGrid(2) };
        #if defined(SHELL_MODE_FORMATION_PREVIEW)
VertexShader VS_ShellDepth_Arr[3] = { compile vs_2_0 VS_ShellDepth(0), compile vs_2_0 VS_ShellDepth(1), compile vs_2_0 VS_ShellDepth(2) };
        #endif
    #endif
#else
    #if defined(SHELL_MODE_CHRONO_RIFT)
VertexShader VS_Shell_Arr[2]      = { compile vs_3_0 VS_Shell(0), compile vs_3_0 VS_Shell(1) };
VertexShader VS_ShellDepth_Arr[2] = { compile vs_2_0 VS_ShellDepth(0), compile vs_2_0 VS_ShellDepth(1) };
    #else
VertexShader VS_HoloGrid_Arr[2]   = { compile vs_3_0 VS_HoloGrid(0), compile vs_3_0 VS_HoloGrid(1) };
        #if defined(SHELL_MODE_FORMATION_PREVIEW)
VertexShader VS_ShellDepth_Arr[2] = { compile vs_2_0 VS_ShellDepth(0), compile vs_2_0 VS_ShellDepth(1) };
        #endif
    #endif
#endif

technique Default
{
    pass P0
    {
#if defined(SHELL_MODE_CHRONO_RIFT)
        VertexShader     = VS_Shell_Arr[ Shell_VSchooserExpr() ];
        PixelShader      = compile ps_3_0 PS_ShellPass0();
        FillMode         = POINT;
        ZEnable          = true; ZFunc = 4; ZWriteEnable = false; CullMode = 1;
        AlphaTestEnable  = false; AlphaBlendEnable = true; SrcBlend = 2; DestBlend = 2;
        ColorWriteEnable = 15; StencilEnable = false;
#elif defined(SHELL_MODE_FORMATION_PREVIEW)
        VertexShader     = VS_HoloGrid_Arr[ Shell_VSchooserExpr() ];
        PixelShader      = compile ps_3_0 PS_FormationPreview();
        FillMode         = SOLID;
        ZEnable          = true; ZFunc = 2; ZWriteEnable = false; CullMode = 2; // ZFunc = 2 (LESS, no equal)
        AlphaTestEnable  = false; AlphaBlendEnable = true; SrcBlend = 2; DestBlend = 2; // ONE + ONE additive
        ColorWriteEnable = 7; StencilEnable = false;
#elif defined(SHELL_MODE_STEALTHED)
        VertexShader     = VS_HoloGrid_Arr[ Shell_VSchooserExpr() ];
        PixelShader      = compile ps_3_0 PS_Stealthed();
        FillMode         = SOLID;
        ZEnable          = true; ZFunc = 2; ZWriteEnable = false; CullMode = 2; // ZFunc = 2 (LESS, no equal)
        AlphaTestEnable  = false; AlphaBlendEnable = true; SrcBlend = 5; DestBlend = 6; // SRCALPHA / INVSRCALPHA
        ColorWriteEnable = 7; StencilEnable = false;
#else // SHELL_MODE_HOLOGRAPHIC
        VertexShader     = VS_HoloGrid_Arr[ Shell_VSchooserExpr() ];
        PixelShader      = compile ps_3_0 PS_HoloGrid();
        FillMode         = SOLID;
        ZEnable          = true; ZFunc = 2; ZWriteEnable = false; CullMode = 2; // ZFunc = 2 (LESS, no equal)
        AlphaTestEnable  = false; AlphaBlendEnable = true; SrcBlend = 2; DestBlend = 2; // ONE + ONE additive
        ColorWriteEnable = 7; StencilEnable = false;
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
        ZEnable          = true; ZFunc = 4; ZWriteEnable = false; CullMode = 2;
        AlphaTestEnable  = false; AlphaBlendEnable = false; ColorWriteEnable = 15;
        StencilEnable    = false;
    }
}
#endif

#endif // FORWARD_SPECIAL_SHELL_FXH
