/* ============================================================================
Terrain.FX — Direct World-Space Terrain, Road, Scorch & Pseudo-Tiled PointLight
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  Renders terrain tiles, roads, scorch marks into 4-MRT/3-MRT G-Buffer,
  evaluates two-subpass pseudo-tiled PointLight[8] with Stencil bit 2 NotEqual/Replace
  (TerrainPointLightMRT: ZFunc=EQUAL N.H surface; TerrainPointLightOverlay: ZFunc=GREATEREQUAL
  R.L Group B objects above terrain with VS dark-chunk culling),
  and renders dual-pass water reflections (TerrainTileRefl).
- Completed:
  * Fixed inverted terrain tangent basis in VS, set MipMapLodBias=-0.5, and
    migrated RT0 to zero-PS-sqrt 2x encoding (baseSrgb * sqrt(0.5)).
  * Added VS_CreateShadowMap worldPos.z -= 4.0 test for slope self-shadowing.
  * Added dual-pass TerrainTileRefl (P0 CCW black depth prefill + P1 CW reflection).
  * Removed cyan test grid from PS_FallbackForward; aligned with linear-HDR flat-normal forward lighting.
- Planned:
  * Verify worldPos.z -= 4.0 shadow shift in-game; align RT1/RT2 with final PBR G-Buffer spec.
- Caveats:
  * MUST preserve legacy *SamplerSampler double-suffix names (BaseSamplerClampedSampler,
    BaseSamplerWrappedSampler, NormalSamplerClampedSampler, NormalSamplerWrappedSampler,
    MacroSamplerSampler, ShroudSamplerSampler, CloudSamplerSampler) for C++ binding.
  * Terrain uses 8-bit UNORM normal maps: DO NOT apply 5-bit DXT deadzone compensation.
  * RoadMRT/ScorchMRT use ColorWriteEnable=7 and ColorWriteEnable1=7; subsequent passes must restore =15.
============================================================================ */

#define SPECIAL_SAS_HEADER
#define FORBID_FACTION_COLOR
#include "COMMON.FXH"

int _SasGlobal : SasGlobal
<
    string UIWidget = "None";
    int3 SasVersion = int3(1, 0, 0);
    int MaxLocalLights = 8;
> = 0;

// ============================================================================
// Inlined G-Buffer Constants & Helpers (no external .hlsl includes)
// ============================================================================

static const float TERRAIN_RT0_SCALE_SRGB       = 0.5;              // 0.5x sRGB scaling for 4x linear [0, 4] RT0 encoding (0 PS sqrt)
static const float TERRAIN_MAX_ROUGHNESS        = 1 ;      // Maximum linear roughness for matte terrain (specMask = 0)
static const float TERRAIN_PLIGHT_HALF_FADE_THRESHOLD = 1.0 / 64.0; // Grazing fade guard on |L + V|^2 for N.H specular
static const float TERRAIN_SHADOW_CASTER_Z_BIAS = 4.0;              // Test offset: lowers terrain shadow caster Z vs slope self-shadow noise
static const float TERRAIN_MinPerceptualRough_Dark   = 0.625;            // ~0.39 linear roughness when squared (no PS sqrt)
static const float TERRAIN_MinPerceptualRough_Bright = 0.35;             // ~0.1225 linear roughness when squared (no PS sqrt)
static const float TERRAIN_BumpScale                 = 1.5;



struct GBufferMRTOut
{
    float4 RT0 : COLOR0;
    float4 RT1 : COLOR1;
    float4 RT2 : COLOR2;
    float4 RT3 : COLOR3;
};

struct GBufferMRTBlendOut
{
    float4 RT0 : COLOR0;
    float4 RT1 : COLOR1;
    float4 RT2 : COLOR2;
};

float2 EncodeOctahedronNormal(float3 normal)
{
    float invL1Norm  = 1.0 / dot(abs(normal), float3(1, 1, 1));
    float foldAmount = max(-normal.z, 0.0);
    float2 foldOffset = float2(
        (normal.x >= 0.0) ? (foldAmount) : (-foldAmount),
        (normal.y >= 0.0) ? (foldAmount) : (-foldAmount)
    );
    return (normal.xy + foldOffset) * invL1Norm;
}

float3 DecodeOctahedronNormal(float2 encodedOct)
{
    float3 octNormal = float3(encodedOct.x, encodedOct.y, 1.0 - abs(encodedOct.x) - abs(encodedOct.y));
    float  unfoldAmt = saturate(-octNormal.z);
    octNormal.xy    += float2(
        (octNormal.x >= 0.0) ? (-unfoldAmt) : (unfoldAmt),
        (octNormal.y >= 0.0) ? (-unfoldAmt) : (unfoldAmt)
    );
    return normalize(octNormal);
}

GBufferMRTOut EncodeGBufferStandard(
    float3 baseColorSrgb,
    float3 worldNormal,
    float  specularity,
    float  pseudoMetalness,
    float  roughness,
    float  ndcDepth,
    float  pseudoStencil
)
{
    GBufferMRTOut output;
    output.RT0 = float4(saturate(baseColorSrgb * TERRAIN_RT0_SCALE_SRGB), 1.0); // 2x Gamma 2.0 encoding (0 PS sqrt)
    output.RT1 = float4(saturate(specularity), saturate(pseudoMetalness), saturate(roughness), pseudoStencil);
    output.RT2 = float4(EncodeOctahedronNormal(worldNormal) * 0.5 + 0.5, 0.0, 1.0);
    output.RT3 = float4(saturate(ndcDepth), 0.0, 0.0, 1.0);
    return output;
}

GBufferMRTBlendOut EncodeGBufferOverlay3MRT(
    float3 baseColorSrgb,
    float3 worldNormal,
    float  specularity,
    float  pseudoMetalness,
    float  roughness,
    float  opacity
)
{
    GBufferMRTBlendOut output;
    output.RT0 = float4(saturate(baseColorSrgb * TERRAIN_RT0_SCALE_SRGB), opacity); // 2x Gamma 2.0 encoding (0 PS sqrt)
    output.RT1 = float4(saturate(specularity), saturate(pseudoMetalness), saturate(roughness), opacity);
    output.RT2 = float4(EncodeOctahedronNormal(worldNormal) * 0.5 + 0.5, 0.0, opacity);
    return output;
}

float3 DecodeGBufferAlbedoLinear(float4 rt0)
{
    float3 srgb = rt0.rgb * (2.0 * 255.0 / 256.0);                  // Rescale 8-bit UNORM [0, 0.5] to sRGB [0, 2] with UNORM alignment
    return srgb * srgb;                                             // Decode Gamma 2.0 sRGB albedo to linear [0, ~4]
}

float3 DecodeGBufferNormal(float4 rt2)
{
    return DecodeOctahedronNormal(rt2.rg * 2.0 - 1.0);
}

// ============================================================================
// SAS Bound Global Parameters (not already in COMMON.FXH)
// ============================================================================

float2 MapCellSize
<   string UIWidget = "None";
    string SasBindAddress = "Terrain.Map.CellSize"; > = float2(10.0, 10.0);

bool IsTerrainAtlasEnabled
<   string UIWidget = "None";
    string SasBindAddress = "Terrain.IsTerrainAtlasEnabled"; > = false;

float4x4 ViewI : ViewInverse;

float2 FrameBufferSize
<   string UIWidget = "None";
    string SasBindAddress = "WW3D.FrameBufferSize"; > = float2(1920.0, 1080.0);

// ============================================================================
// Textures & Samplers (Preserve exact vanilla *SamplerSampler double-suffix names)
// ============================================================================

texture MacroSampler
<   string UIWidget = "None";
    string SasBindAddress = "Terrain.MacroTexture"; >;
sampler2D MacroSamplerSampler
<   string Texture = "MacroSampler";
    string UIWidget = "None";
    string SasBindAddress = "Terrain.MacroTexture"; > = sampler_state
{
    Texture       = <MacroSampler>;
    MinFilter     = 2;
    MagFilter     = 2;
    MipFilter     = 2;
    //MipMapLodBias = -0.5;
    AddressU      = 1;
    AddressV      = 1;
};

texture ShroudSampler
<   string UIWidget = "None";
    string SasBindAddress = "Terrain.Shroud.Texture"; >;
sampler2D ShroudSamplerSampler
<   string Texture = "ShroudSampler";
    string UIWidget = "None";
    string SasBindAddress = "Terrain.Shroud.Texture"; > = sampler_state
{
    Texture   = <ShroudSampler>;
    MinFilter = 2;
    MagFilter = 2;
    MipFilter = 0;
    AddressU  = 3;
    AddressV  = 3;
};

texture CloudSampler
<   string UIWidget = "None";
    string SasBindAddress = "Terrain.Cloud.Texture"; >;
sampler2D CloudSamplerSampler
<   string Texture = "CloudSampler";
    string UIWidget = "None";
    string SasBindAddress = "Terrain.Cloud.Texture"; > = sampler_state
{
    Texture   = <CloudSampler>;
    MinFilter = 2;
    MagFilter = 2;
    MipFilter = 1;
    AddressU  = 1;
    AddressV  = 1;
};

texture ShadowMap
<   string UIWidget = "None";
    string SasBindAddress = "Sas.Shadow[0].ShadowMap"; >;
sampler2D ShadowMapSampler
<   string Texture = "ShadowMap";
    string UIWidget = "None";
    string SasBindAddress = "Sas.Shadow[0].ShadowMap"; > = sampler_state
{
    Texture   = <ShadowMap>;
    MinFilter = 1;
    MagFilter = 1;
    MipFilter = 0;
    AddressU  = 3;
    AddressV  = 3;
};

texture BaseSamplerClamped
<   string UIWidget = "None";
    string SasBindAddress = "Terrain.BaseTexture";
    int WW3DDynamicSet = 2; >;
sampler2D BaseSamplerClampedSampler
<   string Texture = "BaseSamplerClamped";
    string UIWidget = "None";
    string SasBindAddress = "Terrain.BaseTexture";
    int WW3DDynamicSet = 2; > = sampler_state
{
    Texture       = <BaseSamplerClamped>;
    MinFilter     = 2;
    MagFilter     = 2;
    MipFilter     = 2;
    MipMapLodBias = -0.5;
    AddressU      = 3;
    AddressV      = 3;
};

texture BaseSamplerWrapped
<   string UIWidget = "None";
    string SasBindAddress = "Terrain.BaseTexture";
    int WW3DDynamicSet = 2; >;
sampler2D BaseSamplerWrappedSampler
<   string Texture = "BaseSamplerWrapped";
    string UIWidget = "None";
    string SasBindAddress = "Terrain.BaseTexture";
    int WW3DDynamicSet = 2; > = sampler_state
{
    Texture       = <BaseSamplerWrapped>;
    MinFilter     = 2;
    MagFilter     = 2;
    MipFilter     = 2;
    MipMapLodBias = -0.5;
    AddressU      = 1;
    AddressV      = 1;
};

texture NormalSamplerClamped
<   string UIWidget = "None";
    string SasBindAddress = "Terrain.NormalTexture";
    int WW3DDynamicSet = 2; >;
sampler2D NormalSamplerClampedSampler
<   string Texture = "NormalSamplerClamped";
    string UIWidget = "None";
    string SasBindAddress = "Terrain.NormalTexture";
    int WW3DDynamicSet = 2; > = sampler_state
{
    Texture       = <NormalSamplerClamped>;
    MinFilter     = 2;
    MagFilter     = 2;
    MipFilter     = 3;//2
    //MipMapLodBias = -0.5;
    AddressU      = 3;
    AddressV      = 3;
};

texture NormalSamplerWrapped
<   string UIWidget = "None";
    string SasBindAddress = "Terrain.NormalTexture";
    int WW3DDynamicSet = 2; >;
sampler2D NormalSamplerWrappedSampler
<   string Texture = "NormalSamplerWrapped";
    string UIWidget = "None";
    string SasBindAddress = "Terrain.NormalTexture";
    int WW3DDynamicSet = 2; > = sampler_state
{
    Texture       = <NormalSamplerWrapped>;
    MinFilter     = 2;
    MagFilter     = 2;
    MipFilter     = 3;//2
    //MipMapLodBias = -0.5; // 
    AddressU      = 1;
    AddressV      = 1;
};

// G-Buffer samplers for TerrainPointLightMRT pseudo-tiled deferred point-light pass (POINT + CLAMP)
texture GBuffer0Tex
<   string UIWidget = "None";
    string SasBindAddress = "Deferred.GBuffer0"; >;
sampler2D GBuffer0Sampler
<   string Texture = "GBuffer0Tex";
    string UIWidget = "None";
    string SasBindAddress = "Deferred.GBuffer0"; > = sampler_state
{
    Texture   = <GBuffer0Tex>;
    MinFilter = 1;
    MagFilter = 1;
    MipFilter = 0;
    AddressU  = 3;
    AddressV  = 3;
};

texture GBuffer1Tex
<   string UIWidget = "None";
    string SasBindAddress = "Deferred.GBuffer1"; >;
sampler2D GBuffer1Sampler
<   string Texture = "GBuffer1Tex";
    string UIWidget = "None";
    string SasBindAddress = "Deferred.GBuffer1"; > = sampler_state
{
    Texture   = <GBuffer1Tex>;
    MinFilter = 1;
    MagFilter = 1;
    MipFilter = 0;
    AddressU  = 3;
    AddressV  = 3;
};

texture GBuffer2Tex
<   string UIWidget = "None";
    string SasBindAddress = "Deferred.GBuffer2"; >;
sampler2D GBuffer2Sampler
<   string Texture = "GBuffer2Tex";
    string UIWidget = "None";
    string SasBindAddress = "Deferred.GBuffer2"; > = sampler_state
{
    Texture   = <GBuffer2Tex>;
    MinFilter = 1;
    MagFilter = 1;
    MipFilter = 0;
    AddressU  = 3;
    AddressV  = 3;
};

texture DepthTexture
<   string UIWidget = "None";
    string SasBindAddress = "WW3D.DepthTexture"; >;
sampler2D DepthTextureSampler
<   string Texture = "DepthTexture";
    string UIWidget = "None";
    string SasBindAddress = "WW3D.DepthTexture"; > = sampler_state
{
    Texture   = <DepthTexture>;
    MinFilter = 1;
    MagFilter = 1;
    MipFilter = 0;
    AddressU  = 3;
    AddressV  = 3;
};

// ============================================================================
// Terrain Rendering Modes & Fallback Constants
// ============================================================================

static const int RenderingMode_TerrainTile = 0;
static const int RenderingMode_Cliff       = 1;
static const int RenderingMode_Road        = 2;
static const int RenderingMode_Scorch      = 3;

static const float  TERRAIN_CLIFF_INTERP_Z_MIN    = 0.70;    // Replace when interpolated vertex normal Z > 0.7
static const float  TERRAIN_CLIFF_FLAT_Z_MAX      = 0.64;    // And geometric flat face normal Z < 0.64
static const float  TERRAIN_PLIGHT_HDR_MAX        = 256.0;    // Safe FP16 upper bound for additive local light output

// ============================================================================
// High-Quality Vertex Shaders (vs_3_0)
// ============================================================================

struct VSOutputDefault
{
    float4 Position                      : POSITION;
    float4 Color_Accent_Blend            : COLOR0;
    float4 BaseTexCoord_BlendWeight      : TEXCOORD0;
    float4 BlendTex1Coord_BlendTex2Coord : TEXCOORD1;
    float4 ShroudCloudUV                 : TEXCOORD2;
    float4 ShadowMapClipSpace            : TEXCOORD3;
    float3 WorldPE                       : TEXCOORD4;
    float3 WorldN                        : TEXCOORD5;
    float3 WorldT                        : TEXCOORD6;
    float3 WorldB                        : TEXCOORD7;
    float2 ClipZW                        : TEXCOORD8;
};

VSOutputDefault VS_Default(
    float3 Position     : POSITION,
    float3 Normal       : NORMAL,
    float4 Color        : COLOR0,
    float2 BaseTexCoord : TEXCOORD0,
    float3 Tangent      : TANGENT,
    float3 Binormal     : BINORMAL,
    uniform int  renderingMode,
    uniform bool isTextureAtlasEnabled
)
{
    VSOutputDefault o;

    float4 worldPosition = float4(Position.xyz, 1.0);
    o.Position = mul(worldPosition, ViewProjection);
    o.WorldPE  = Position - EyePosition;
    o.ClipZW   = o.Position.zw;

    float3 unitNormal = normalize(Normal);
    o.WorldN = unitNormal;
    o.Color_Accent_Blend = float4(0.0, 0.0, 0.0, Color.w);

    if (renderingMode == RenderingMode_Scorch)
    {
        // Negated tangent basis matching RA3 normal map orientation
        o.WorldB = -Binormal;
        o.WorldT = -Tangent;
    }
    else
    {
        // Orthogonal tangent basis matching RA3 terrain normal map orientation
        o.WorldB = float3(unitNormal.z, 0.0, -unitNormal.x);
        o.WorldT = float3(0.0, unitNormal.z, -unitNormal.y);
    }

    o.BaseTexCoord_BlendWeight      = float4(BaseTexCoord, 0.0, 0.0);
    o.BlendTex1Coord_BlendTex2Coord = float4(0, 0, 0, 0);

    o.ShroudCloudUV.xy = (worldPosition.xy + Shroud.ScaleUV_OffsetUV.zw) * Shroud.ScaleUV_OffsetUV.xy;
    float4 multipliedCloudUV = worldPosition.xyzz * Cloud.WorldPositionMultiplier_XYZZ;
    o.ShroudCloudUV.zw = multipliedCloudUV.xy - multipliedCloudUV.zw + Cloud.CurrentOffsetUV;

    o.ShadowMapClipSpace = mul(worldPosition, ShadowMapWorldToShadow);
    return o;
}

VSOutputDefault VS_TerrainTile(
    float4 Position_BlendWeight1 : POSITION,
    float4 Normal_BlendWeight2   : NORMAL0,
    float2 BaseTexCoord          : TEXCOORD0,
    float2 BlendTex1Coord        : TEXCOORD1,
    float2 BlendTex2Coord        : TEXCOORD2,
    float3 Tangent               : TANGENT,
    float3 Binormal              : BINORMAL,
    uniform bool isTextureAtlasEnabled
)
{
    VSOutputDefault Out;
    float3 Position     = Position_BlendWeight1.xyz;
    float3 Normal       = Normal_BlendWeight2.xyz;
    float  BlendWeight1 = 0.0;
    float  BlendWeight2 = 0.0;

    if (isTextureAtlasEnabled)
    {
        Normal         = (Normal_BlendWeight2.xyz / 100.0) - 1.0;
        BaseTexCoord   = (BaseTexCoord   / 30000.0);
        BlendTex1Coord = (BlendTex1Coord / 30000.0);
        BlendTex2Coord = (BlendTex2Coord / 30000.0);
        BlendWeight1   = Position_BlendWeight1.w - 1.0;
        BlendWeight2   = Normal_BlendWeight2.w   - 1.0;
    }

    Out = VS_Default(
        Position,
        Normal,
        float4(1, 1, 1, 1),
        BaseTexCoord,
        Tangent,
        Binormal,
        RenderingMode_TerrainTile,
        isTextureAtlasEnabled
    );

    if (isTextureAtlasEnabled)
    {
        Out.BaseTexCoord_BlendWeight.z       = BlendWeight2;
        Out.BaseTexCoord_BlendWeight.w       = BlendWeight1;
        Out.BlendTex1Coord_BlendTex2Coord.xy = BlendTex1Coord.xy;
        Out.BlendTex1Coord_BlendTex2Coord.zw = BlendTex2Coord.yx;
    }

    return Out;
}

VSOutputDefault VS_TerrainScorch(
    float4 Position_BlendWeight1 : POSITION,
    float4 Normal_unpack         : NORMAL0,
    float4 Color                 : COLOR0,
    float2 BaseTexCoord          : TEXCOORD0,
    float4 Tangent_unpack        : TANGENT,
    float4 Binormal_unpack       : BINORMAL
)
{
    float3 Position = Position_BlendWeight1.xyz;
    float3 Normal   = (Normal_unpack.xyz   * 255.0 / 100.0) - 1.0;
    float3 Tangent  = (Tangent_unpack.xyz  * 255.0 / 100.0) - 1.0;
    float3 Binormal = (Binormal_unpack.xyz * 255.0 / 100.0) - 1.0;
    BaseTexCoord = (BaseTexCoord / 30000.0);

    return VS_Default(
        Position,
        Normal,
        Color,
        BaseTexCoord,
        Tangent,
        Binormal,
        RenderingMode_Scorch,
        false
    );
}

// ============================================================================
// G-Buffer Surface Sampling & MRT Pixel Shaders
// ============================================================================

void SampleTerrainGBufferSurface(
    VSOutputDefault   i,
    uniform int       renderingMode,
    uniform sampler2D baseSampler,
    uniform sampler2D normalSampler,
    uniform bool      isTextureAtlasEnabled,
    out float3        outBaseColorSrgb,
    out float3        outWorldNormal,
    out float         outSpecularity,
    out float         outPseudoMetalness,
    out float         outRoughness,
    out float         outOpacity
)
{


    // Compute camera-facing geometric flat normal outside dynamic branches for steep-cliff correction
    float3 flatN = normalize(cross(ddx(i.WorldPE), ddy(i.WorldPE)));
    if (dot(flatN, -i.WorldPE) < 0.0)
    {
        flatN = -flatN;
    }

    float3 WorldP = i.WorldPE + EyePosition;
    float2 BaseTexCoord     = i.BaseTexCoord_BlendWeight.xy;
    float4 baseTextureValue = tex2D(baseSampler, BaseTexCoord);

    float2 macroUV    = WorldP.xy / (MapCellSize.xy * 64.0);
    float3 macroColor = tex2D(MacroSamplerSampler, macroUV).rgb;
    float2 blendWeight = saturate(i.BaseTexCoord_BlendWeight.wz);

    if ((renderingMode == RenderingMode_TerrainTile) && (isTextureAtlasEnabled))
    {
        float4 texColor1 = tex2D(baseSampler, i.BlendTex1Coord_BlendTex2Coord.xy);
        float4 texColor2 = tex2D(baseSampler, i.BlendTex1Coord_BlendTex2Coord.wz);
        baseTextureValue = lerp(baseTextureValue, texColor1, blendWeight.x);
        baseTextureValue = lerp(baseTextureValue, texColor2, blendWeight.y);
    }

    outBaseColorSrgb = baseTextureValue.xyz * macroColor;           // Keep in Gamma 2.0 sRGB space (0 squaring in PS)

    outOpacity = i.Color_Accent_Blend.w;
    if ((renderingMode == RenderingMode_Road) || (renderingMode == RenderingMode_Scorch))
    {
        outOpacity *= baseTextureValue.w;
    }
    if (renderingMode == RenderingMode_TerrainTile)
    {
        outOpacity = 1.0;
    }

    float2 normalmap = 0;
    float  specMask  = 0;

    if ((renderingMode == RenderingMode_Road) || (renderingMode == RenderingMode_Scorch))
    {
        float4 normal_specular = tex2D(normalSampler, BaseTexCoord);
        // Terrain normal maps are 8-bit UNORM: exempt from 5-bit DXT deadzone snapping
        normalmap = normal_specular.xy * 2.0 - 1.0;
        if (renderingMode != RenderingMode_Scorch)
        {
            specMask = normal_specular.w;
        }
    }
    else
    {
        float4 normal_specular = tex2D(normalSampler, BaseTexCoord);
        if ((renderingMode == RenderingMode_TerrainTile) && (isTextureAtlasEnabled))
        {
            float4 normal_specular1 = tex2D(normalSampler, i.BlendTex1Coord_BlendTex2Coord.xy);
            float4 normal_specular2 = tex2D(normalSampler, i.BlendTex1Coord_BlendTex2Coord.wz);
            specMask = baseTextureValue.w;
            normal_specular = lerp(normal_specular, normal_specular1, blendWeight.x);
            normal_specular = lerp(normal_specular, normal_specular2, blendWeight.y);
        }
        else if (renderingMode == RenderingMode_TerrainTile)
        {
            specMask = baseTextureValue.w;
        }
        else
        {
            specMask = normal_specular.z;
        }
        // Terrain normal maps are 8-bit UNORM: exempt from 5-bit DXT deadzone snapping
        normalmap = normal_specular.xy * 2.0 - 1.0;
    }

    outWorldNormal = i.WorldN + (normalmap.x * i.WorldB + normalmap.y * i.WorldT) * TERRAIN_BumpScale; // EncodeOctahedronNormal handles L1 norm

    // Replace steep-cliff interpolated normal with flat face normal (ignores normal map)
    if ((i.WorldN.z > TERRAIN_CLIFF_INTERP_Z_MIN) && (flatN.z < TERRAIN_CLIFF_FLAT_Z_MAX))
    {
        outWorldNormal = flatN;
    }

    float macroLuma          = saturate(dot(macroColor, macroColor) * (1.0 / 3.0));
    float minPerceptualRough = lerp(TERRAIN_MinPerceptualRough_Dark, TERRAIN_MinPerceptualRough_Bright, macroLuma);
    float clampedSpec        = saturate(specMask);
    float perceptualRough    = lerp(TERRAIN_MAX_ROUGHNESS, minPerceptualRough, clampedSpec);
    outSpecularity           = saturate((1.0 / perceptualRough) * 0.5 * (1.0 - perceptualRough) * 0.25); // 0.25x [0, 16] dielectric peak
    outPseudoMetalness       = 0.0;
    outRoughness             = perceptualRough * perceptualRough;
}

GBufferMRTOut PS_GBuffer4MRT(
    VSOutputDefault   i,
    uniform int       renderingMode,
    uniform sampler2D baseSampler,
    uniform sampler2D normalSampler,
    uniform bool      isTextureAtlasEnabled
)
{
    float3 baseColorSrgb;
    float3 worldNormal;
    float  specularity;
    float  pseudoMetalness;
    float  roughness;
    float  opacity;

    SampleTerrainGBufferSurface(
        i, renderingMode, baseSampler, normalSampler, isTextureAtlasEnabled,
        baseColorSrgb, worldNormal, specularity, pseudoMetalness, roughness, opacity
    );

    float pseudoStencil = EncodeGBufferMatID(COMMON_MATID_TERRAIN);
    float ndcDepth = i.ClipZW.x / i.ClipZW.y;

    return EncodeGBufferStandard(
        baseColorSrgb,
        worldNormal,
        specularity,
        pseudoMetalness,
        roughness,
        ndcDepth,
        pseudoStencil
    );
}

GBufferMRTBlendOut PS_GBufferOverlay3MRT(
    VSOutputDefault   i,
    uniform int       renderingMode,
    uniform sampler2D baseSampler,
    uniform sampler2D normalSampler
)
{
    float3 baseColorSrgb;
    float3 worldNormal;
    float  specularity;
    float  pseudoMetalness;
    float  roughness;
    float  opacity;

    SampleTerrainGBufferSurface(
        i, renderingMode, baseSampler, normalSampler, false,
        baseColorSrgb, worldNormal, specularity, pseudoMetalness, roughness, opacity
    );

    return EncodeGBufferOverlay3MRT(
        baseColorSrgb,
        worldNormal,
        specularity,
        pseudoMetalness,
        roughness,
        opacity
    );
}

// Minimal linear-HDR flat-normal forward PS for TerrainTile/Cliff/Road/Scorch & WaterReflection (zero Shroud)
float4 PS_FallbackForward(
    VSOutputDefault   i,
    uniform int       renderingMode,
    uniform sampler2D baseSampler,
    uniform bool      isTextureAtlasEnabled
) : COLOR
{
    float2 BaseTexCoord     = i.BaseTexCoord_BlendWeight.xy;
    float4 baseTextureValue = tex2D(baseSampler, BaseTexCoord);

    if ((renderingMode == RenderingMode_TerrainTile) && (isTextureAtlasEnabled))
    {
        float2 blendWeight = saturate(i.BaseTexCoord_BlendWeight.wz);
        float4 texColor1   = tex2D(baseSampler, i.BlendTex1Coord_BlendTex2Coord.xy);
        float4 texColor2   = tex2D(baseSampler, i.BlendTex1Coord_BlendTex2Coord.wz);
        baseTextureValue   = lerp(baseTextureValue, texColor1, blendWeight.x);
        baseTextureValue   = lerp(baseTextureValue, texColor2, blendWeight.y);
    }

    float3 WorldP        = i.WorldPE + EyePosition;
    float2 macroUV       = WorldP.xy / (MapCellSize.xy * 64.0);
    float3 macroColor    = tex2D(MacroSamplerSampler, macroUV).rgb;
    float3 baseColorSrgb = baseTextureValue.xyz * macroColor;
    float3 baseLinear    = baseColorSrgb * baseColorSrgb;            // Gamma 2.0 sRGB -> linear

    float opacity = i.Color_Accent_Blend.w;
    if ((renderingMode == RenderingMode_Road) || (renderingMode == RenderingMode_Scorch))
    {
        opacity *= baseTextureValue.w;
    }
    if (renderingMode == RenderingMode_TerrainTile)
    {
        opacity = 1.0;
    }

    float3 flatN = normalize(cross(ddy(i.WorldPE), ddx(i.WorldPE))); // Right-handed outward facet normal
    if (dot(flatN, -i.WorldPE) < 0.0)
    {
        flatN = -flatN;
    }

    float  sunLambert = saturate(dot(flatN, DirectionalLight[0].Direction));
    float3 fillLight  = 0.5 * (
        DirectionalLight[1].Color * (dot(flatN, DirectionalLight[1].Direction) * 0.5 + 0.5) +
        DirectionalLight[2].Color * (dot(flatN, DirectionalLight[2].Direction) * 0.5 + 0.5)
    );
    float3 litColor   = baseLinear * (DirectionalLight[0].Color * sunLambert + fillLight + AmbientLightColor);
    return float4(clamp(litColor, 0.0, TERRAIN_PLIGHT_HDR_MAX), opacity);
}

// ============================================================================
// High-Quality Techniques (proven FXFXH/TERRAIN.FX states only)
// ============================================================================

VertexShader VS_TerrainTile_Array[2] =
{
    compile vs_3_0 VS_TerrainTile(false),
    compile vs_3_0 VS_TerrainTile(true)
};

PixelShader PS_TerrainTile_Forward_Array[2] =
{
    compile ps_3_0 PS_FallbackForward(RenderingMode_TerrainTile, BaseSamplerClampedSampler, false),
    compile ps_3_0 PS_FallbackForward(RenderingMode_TerrainTile, BaseSamplerClampedSampler, true)
};

PixelShader PS_TerrainTile_MRT_Array[2] =
{
    compile ps_3_0 PS_GBuffer4MRT(RenderingMode_TerrainTile, BaseSamplerClampedSampler, NormalSamplerClampedSampler, false),
    compile ps_3_0 PS_GBuffer4MRT(RenderingMode_TerrainTile, BaseSamplerClampedSampler, NormalSamplerClampedSampler, true)
};

// Original-name forward fallback techniques (used by WaterReflection / non-MRT paths)
technique TerrainTile
{
    pass P0
    {
        VertexShader     = (VS_TerrainTile_Array[IsTerrainAtlasEnabled]);
        PixelShader      = (PS_TerrainTile_Forward_Array[IsTerrainAtlasEnabled]);
        ZEnable          = true;
        ZWriteEnable     = true;
        ZFunc            = 4;
        CullMode         = 2;
        AlphaTestEnable  = false;
        AlphaBlendEnable = false;
        ColorWriteEnable = 15;
        StencilEnable    = false;
    }
}

technique Cliff
{
    pass P0
    {
        VertexShader     = compile vs_3_0 VS_Default(RenderingMode_Cliff, false);
        PixelShader      = compile ps_3_0 PS_FallbackForward(RenderingMode_Cliff, BaseSamplerWrappedSampler, false);
        ZEnable          = true;
        ZWriteEnable     = false;
        ZFunc            = 4;
        CullMode         = 2;
        AlphaTestEnable  = false;
        AlphaBlendEnable = true;
        SrcBlend         = 5;
        DestBlend        = 6;
        ColorWriteEnable = 15;
        StencilEnable    = false;
    }
}

technique Road
{
    pass P0
    {
        VertexShader     = compile vs_3_0 VS_Default(RenderingMode_Road, false);
        PixelShader      = compile ps_3_0 PS_FallbackForward(RenderingMode_Road, BaseSamplerWrappedSampler, false);
        ZEnable          = true;
        ZWriteEnable     = false;
        ZFunc            = 4;
        CullMode         = 2;
        AlphaTestEnable  = false;
        AlphaBlendEnable = true;
        SrcBlend         = 5;
        DestBlend        = 6;
        DepthBias        = (-32.0 / 65536.0f);
        ColorWriteEnable = 15;
        StencilEnable    = false;
    }
}

technique Scorch
{
    pass P0
    {
        VertexShader     = compile vs_3_0 VS_TerrainScorch();
        PixelShader      = compile ps_3_0 PS_FallbackForward(RenderingMode_Scorch, BaseSamplerClampedSampler, false);
        ZEnable          = true;
        ZWriteEnable     = false;
        ZFunc            = 4;
        CullMode         = 2;
        AlphaTestEnable  = false;
        AlphaBlendEnable = true;
        SrcBlend         = 5;
        DestBlend        = 6;
        DepthBias        = (-16.0 / 65536.0f);
        ColorWriteEnable = 15;
        StencilEnable    = false;
    }
}

// Explicit MRT techniques invoked via SCRAPE setshaderoverride
technique TerrainTileMRT
{
    pass P0
    {
        VertexShader     = (VS_TerrainTile_Array[IsTerrainAtlasEnabled]);
        PixelShader      = (PS_TerrainTile_MRT_Array[IsTerrainAtlasEnabled]);
        FillMode         = SOLID;
        ZEnable          = true;
        ZWriteEnable     = true;
        ZFunc            = 4;
        CullMode         = 2;
        AlphaTestEnable  = false;
        AlphaBlendEnable = false;
        ColorWriteEnable = 15;
        ColorWriteEnable1 = 15;
        StencilEnable    = false;
    }
}

technique RoadMRT
{
    pass P0
    {
        VertexShader     = compile vs_3_0 VS_Default(RenderingMode_Road, false);
        PixelShader      = compile ps_3_0 PS_GBufferOverlay3MRT(RenderingMode_Road, BaseSamplerWrappedSampler, NormalSamplerWrappedSampler);
        FillMode         = SOLID;
        ZEnable          = true;
        ZWriteEnable     = false;
        ZFunc            = 4;
        CullMode         = 2;
        AlphaTestEnable  = false;
        AlphaBlendEnable = true;
        SrcBlend         = 5;
        DestBlend        = 6;
        DepthBias        = (-32.0 / 65536.0f);
        ColorWriteEnable = 7;
        ColorWriteEnable1 = 7;
        StencilEnable    = false;
    }
}

technique ScorchMRT
{
    pass P0
    {
        VertexShader     = compile vs_3_0 VS_TerrainScorch();
        PixelShader      = compile ps_3_0 PS_GBufferOverlay3MRT(RenderingMode_Scorch, BaseSamplerClampedSampler, NormalSamplerClampedSampler);
        FillMode         = SOLID;
        ZEnable          = true;
        ZWriteEnable     = false;
        ZFunc            = 4;
        CullMode         = 2;
        AlphaTestEnable  = false;
        AlphaBlendEnable = true;
        SrcBlend         = 5;
        DestBlend        = 6;
        DepthBias        = (-16.0 / 65536.0f);
        ColorWriteEnable = 7;
        ColorWriteEnable1 = 7;
        StencilEnable    = false;
    }
}

// ============================================================================
// Pseudo-Tiled Deferred Point Lights (TerrainPointLightMRT, vs_3_0 / ps_3_0)
// ============================================================================

struct VSOutputTerrainPointLight
{
    float4 Position : POSITION;
    float3 WorldPE  : TEXCOORD0;
};

VSOutputTerrainPointLight VS_TerrainPointLight(float4 Position_BlendWeight1 : POSITION)
{
    VSOutputTerrainPointLight Out;
    Out.Position = mul(float4(Position_BlendWeight1.xyz, 1.0), ViewProjection);
    Out.WorldPE  = Position_BlendWeight1.xyz - EyePosition;        // Camera-relative ray for linear DepthTexture reconstruction
    return Out;
}

VSOutputTerrainPointLight VS_TerrainPointLightOverlay(float4 Position_BlendWeight1 : POSITION)
{
    VSOutputTerrainPointLight Out;
    if (NumPointLights <= 0)
    {
        Out.Position = float4(0.0, 0.0, -2.0, 1.0);                // Cull dark chunks in VS (zero fillrate; never steals Stencil bit 2)
        Out.WorldPE  = float3(0.0, 0.0, 0.0);
        return Out;
    }
    Out.Position = mul(float4(Position_BlendWeight1.xyz, 1.0), ViewProjection);
    Out.WorldPE  = Position_BlendWeight1.xyz - EyePosition;        // Camera-relative ray for linear DepthTexture reconstruction
    return Out;
}

float4 PS_TerrainPointLightMRT(VSOutputTerrainPointLight In, float2 vpos : VPOS, uniform bool useHalfVector) : COLOR
{
    // Early exit returning 0 (zero clip() unlocks Hardware Early-Z/Stencil & stamps bit 2 on dark foreground chunks)
    if (NumPointLights <= 0)
    {
        return float4(0.0, 0.0, 0.0, 0.0);
    }

    // Reconstruct pixel-exact screen UV from VPOS and sample G-Buffer + linear DepthTexture
    float2 uv    = (vpos + 0.5) / FrameBufferSize;                  // Screen UV in [0, 1] (+V Down)
    float4 rt0   = tex2Dlod(GBuffer0Sampler, float4(uv, 0.0, 0.0));
    float4 rt1   = tex2Dlod(GBuffer1Sampler, float4(uv, 0.0, 0.0));
    float4 rt2   = tex2Dlod(GBuffer2Sampler, float4(uv, 0.0, 0.0));
    int    matId = DecodeGBufferMatID(rt1.a);                       // Unpack exact 8-bit integer MatID from RT1.a
    if ((matId == COMMON_MATID_SKY) || (matId == COMMON_MATID_UNLIT))
    {
        return float4(0.0, 0.0, 0.0, 0.0);                          // Skip sky and unlit pixels without texkill
    }

    // Reconstruct camera-relative WorldPos from linear View-Z DepthTexture and chunk ray
    float  sceneViewZ     = tex2Dlod(DepthTextureSampler, float4(uv, 0.0, 0.0)).x; // Linear view-space Z depth
    float  rayViewZ       = dot(In.WorldPE, ViewI[2].xyz);          // View-space Z component of eye-to-chunk ray
    float3 worldPosRelEye = In.WorldPE * (sceneViewZ / rayViewZ);   // Scale ray to scene depth
    float3 worldPos       = EyePosition + worldPosRelEye;           // Reconstruct WorldPos

    // Decode G-Buffer albedo, normal, PBR channels and hoist loop-invariant lighting terms
    float3 baseColorLinear     = DecodeGBufferAlbedoLinear(rt0);
    float3 worldNormal         = DecodeGBufferNormal(rt2);
    float  s                   = rt1.r * 4.0;                       // Rescale 0.25x encoded face-on specularity [0, 1] -> [0, 4]
    float  specPeak            = s * s;                             // Decode Gamma 2.0 linear face-on specular peak [0, 16]
    float  metalness           = rt1.g;                             // Decode pseudo-metalness
    float  linearRoughness     = (rt1.b * 255.0 + 1.0) / 256.0;     // Non-zero linear roughness in [1/256, 1.0]
    float3 diffuseAlbedo       = baseColorLinear * (1.0 - metalness); // Energy-conserving diffuse albedo
    float3 viewDir             = normalize(-worldPosRelEye);        // Surface-to-camera direction
    float3 reflectDir          = float3(0.0, 0.0, 0.0);
    if (!useHalfVector)
    {
        float nDotV            = saturate(dot(worldNormal, viewDir));
        reflectDir             = 2.0 * nDotV * worldNormal - viewDir; // View reflection vector R (matches DeferredUtil.fxh)
    }
    float  specOOA             = 1.0 / (linearRoughness * linearRoughness); // Parabolic cosine fit slope 1 / alpha^2
    float  oneMinusSpecOOA     = 1.0 - specOOA;                     // Hoisted MAD bias for parabolic specular lobe

    // Accumulate up to 8 chunk-local PointLights (diffuse + zero-Fresnel N.H or R.L specular irradiance)
    float3 plDiffLight = float3(0, 0, 0);
    float3 plSpecLight = float3(0, 0, 0);
    int    lightCount  = min(8, NumPointLights);
    for (int itpl = 0; itpl < lightCount; itpl++)
    {
        float3 plPos      = PointLight[itpl].Position - worldPos;   // Surface-to-light vector
        float3 plColor    = PointLight[itpl].Color;                 // Point light HDR color
        float  plRangeMax = PointLight[itpl].Range_Inner_Outer.y;   // Outer cutoff radius

        float3 plRelative = plPos / plRangeMax;                     // Normalize into unit-radius light space
        float  plDist     = length(plRelative);                     // Normalized distance in [0..1]
        if (plDist > 1.0)
        {
            continue;                                               // Skip pixels outside light radius
        }

        float3 plDir      = plRelative / plDist;                    // Unit light direction in radius space
        float  plTilt     = dot(plDir, worldNormal);                // Lambert cosine
        if (plTilt <= 0.0)
        {
            continue;                                               // Skip back-facing pixels
        }

        float  plRem      = 1.0 - plDist;                           // Remaining normalized distance to outer boundary
        float  decay      = pow(plRem, 3.0) * (1.0 + 3.0 * plDist); // Asymmetric quartic Hermite: (1-d)^3 * (1+3d)
        float3 plAtten    = plColor * decay;                        // Distance-attenuated incident light color

        plDiffLight      += plAtten * plTilt;                       // Diffuse irradiance weighted by Lambert
        if (useHalfVector)
        {
            float3 halfRaw   = plDir + viewDir;                                                // Unnormalized point-light halfway vector
            float  halfLenSq = max(dot(halfRaw, halfRaw), TERRAIN_PLIGHT_HALF_FADE_THRESHOLD); // Grazing guard & zero-div safety
            float3 halfVec   = halfRaw * rsqrt(halfLenSq);                                     // Safe normalized half-vector H
            float  dotNH     = saturate(dot(worldNormal, halfVec));                            // One-sided N.H cosine
            float  plLobe    = saturate(dotNH * specOOA + oneMinusSpecOOA);                    // Parabolic N.H specular lobe
            plSpecLight     += plAtten * (plLobe * plLobe * plLobe);                           // Cubic N.H tail matching EvaluateParabolicSunSpec
        }
        else
        {
            float  plLobe    = saturate(dot(reflectDir, plDir) * specOOA + oneMinusSpecOOA);   // Parabolic R.L specular lobe (matches DeferredUtil.fxh)
            plSpecLight     += plAtten * (plLobe * plLobe);                                    // Squared R.L tail matching other objects
        }
    }

    // Combine diffuse and specular contributions once outside the loop
    float3 totalLight = plDiffLight * diffuseAlbedo + plSpecLight * specPeak;
    return float4(clamp(totalLight, 0.0, TERRAIN_PLIGHT_HDR_MAX), 1.0);
}

technique TerrainPointLightMRT
{
    pass P0
    {
        VertexShader     = compile vs_3_0 VS_TerrainPointLight();
        PixelShader      = compile ps_3_0 PS_TerrainPointLightMRT(true);
        FillMode         = SOLID;
        ZEnable          = true;
        ZWriteEnable     = false;
        ZFunc            = 3;                                  // D3DCMP_EQUAL: exact foreground terrain surface only
        CullMode         = 2;
        AlphaTestEnable  = false;
        AlphaBlendEnable = true;
        SrcBlend         = 2;
        DestBlend        = 2;
        ColorWriteEnable = 15;
        StencilEnable    = true;
        StencilFunc      = NotEqual;                           // Passes iff bit 2 == 0
        StencilPass      = Replace;                            // Marks bit 2 = 1 (preserves bits 0..1, 3..7)
        StencilFail      = Keep;
        StencilZFail     = Keep;
        StencilRef       = 4;
        StencilMask      = 4;
        StencilWriteMask = 4;
    }
}

technique TerrainPointLightOverlay
{
    pass P0
    {
        VertexShader     = compile vs_3_0 VS_TerrainPointLightOverlay();
        PixelShader      = compile ps_3_0 PS_TerrainPointLightMRT(false);
        FillMode         = SOLID;
        ZEnable          = true;
        ZWriteEnable     = false;
        ZFunc            = 7;                                  // D3DCMP_GREATEREQUAL: Group B objects above terrain + 1-ULP safety net
        CullMode         = 2;
        AlphaTestEnable  = false;
        AlphaBlendEnable = true;
        SrcBlend         = 2;
        DestBlend        = 2;
        ColorWriteEnable = 15;
        StencilEnable    = true;
        StencilFunc      = NotEqual;                           // Passes iff bit 2 == 0 (skips Group A + already-lit terrain/cliff)
        StencilPass      = Replace;                            // Marks bit 2 = 1 to prevent cliff-edge double-lighting
        StencilFail      = Keep;
        StencilZFail     = Keep;
        StencilRef       = 4;
        StencilMask      = 4;
        StencilWriteMask = 4;
    }
}

#ifdef ENABLE_TERRAIN_PIT_MASK_1B
// ============================================================================
// Backup Strategy 1B: Hardware Early-Z Pit Water-Avoidance Mask (Excluded by Default)
// Compile with /D ENABLE_TERRAIN_PIT_MASK_1B to activate.
// Usage in SCRAPE:
//   setshaderoverride TerrainShader TerrainPitMask1B
//   renderTerrain
//   clearshaderoverride TerrainShader
// Clear Stencil bit 2 afterwards via DeferredSunAmbientShader ClearStencilBit2.
// ============================================================================

static const float TERRAIN_PIT_MASK_1B_DEPTH_BIAS = 2.0 / 65536.0;

float4 PS_TerrainPitMask1B() : COLOR
{
    return float4(0, 0, 0, 0);
}

technique TerrainPitMask1B
{
    pass P0
    {
        VertexShader     = compile vs_3_0 VS_TerrainPointLight();
        PixelShader      = compile ps_3_0 PS_TerrainPitMask1B();
        FillMode         = SOLID;
        CullMode         = 2;
        ZEnable          = true;
        ZWriteEnable     = false;
        ZFunc            = 2;                                  // D3DCMP_LESS: passes only where terrain + bias < D24S8 (cut pits)
        DepthBias        = TERRAIN_PIT_MASK_1B_DEPTH_BIAS;
        AlphaTestEnable  = false;
        AlphaBlendEnable = false;
        ColorWriteEnable = 0;
        StencilEnable    = true;
        StencilFunc      = Always;
        StencilPass      = Replace;
        StencilFail      = Keep;
        StencilZFail     = Keep;
        StencilRef       = 4;
        StencilMask      = 4;
        StencilWriteMask = 4;
    }

    // State-restore pass (ZFunc = NEVER -> 0 pixels pass; resets DepthBias, ColorWriteEnable, StencilEnable)
    pass P1
    {
        VertexShader     = compile vs_3_0 VS_TerrainPointLight();
        PixelShader      = compile ps_3_0 PS_TerrainPitMask1B();
        FillMode         = SOLID;
        CullMode         = 2;
        ZEnable          = true;
        ZWriteEnable     = false;
        ZFunc            = 1;
        DepthBias        = 0;
        AlphaTestEnable  = false;
        AlphaBlendEnable = false;
        ColorWriteEnable = 15;
        StencilEnable    = false;
    }
}
#endif // ENABLE_TERRAIN_PIT_MASK_1B

// Minimal 1-instruction black PS for TerrainTileRefl P0 backface depth prefill (triggers underwater Early-Z)
float4 PS_TerrainReflBlack() : COLOR
{
    return float4(0.0, 0.0, 0.0, 1.0);
}

// Dual-pass WaterReflection terrain technique: P0 backface depth prefill + P1 frontface terrain
technique TerrainTileRefl
{
    pass P0
    {
        VertexShader     = compile vs_3_0 VS_TerrainPointLight();
        PixelShader      = compile ps_3_0 PS_TerrainReflBlack();
        ZEnable          = true;
        ZWriteEnable     = true;
        ZFunc            = 4;
        CullMode         = 3;
        AlphaTestEnable  = false;
        AlphaBlendEnable = false;
        ColorWriteEnable = 15;
        StencilEnable    = false;
    }
    pass P1
    {
        VertexShader     = (VS_TerrainTile_Array[IsTerrainAtlasEnabled]);
        PixelShader      = (PS_TerrainTile_Forward_Array[IsTerrainAtlasEnabled]);
        ZEnable          = true;
        ZWriteEnable     = true;
        ZFunc            = 4;
        CullMode         = 2;
        AlphaTestEnable  = false;
        AlphaBlendEnable = false;
        ColorWriteEnable = 15;
        StencilEnable    = false;
    }
}

// ============================================================================
// Shadow & Depth Map Techniques (vs_2_0 / ps_2_0)
// ============================================================================

struct VSOutput_CreateShadowMap
{
    float4 Position  : POSITION;
    float4 ClipSpace : TEXCOORD0;
};

VSOutput_CreateShadowMap VS_CreateShadowMap(float4 Position : POSITION, uniform bool applyShadowBias)
{
    VSOutput_CreateShadowMap Out;
    float3 worldPos = Position.xyz;
    if (applyShadowBias)
    {
        // In-game test offset: lower terrain shadow caster Z to trade slope self-shadow noise vs shadow shift
        worldPos.z -= TERRAIN_SHADOW_CASTER_Z_BIAS;
    }
    Out.Position  = mul(float4(worldPos, 1.0), ViewProjection);
    Out.ClipSpace = Out.Position;
    return Out;
}

float4 PS_CreateShadowMap(VSOutput_CreateShadowMap In) : COLOR
{
    return (In.ClipSpace.z / In.ClipSpace.w);
}

technique _CreateShadowMap
{
    pass P0
    {
        VertexShader     = compile vs_2_0 VS_CreateShadowMap(true);
        PixelShader      = compile ps_2_0 PS_CreateShadowMap();
        ZEnable          = true;
        ZWriteEnable     = true;
        ZFunc            = 4;
        CullMode         = 2;
        AlphaTestEnable  = false;
        AlphaBlendEnable = false;
        StencilEnable    = false;
    }
}

technique _CreateDepthMap
{
    pass P0
    {
        VertexShader     = compile vs_2_0 VS_CreateShadowMap(false);
        PixelShader      = compile ps_2_0 PS_CreateShadowMap();
        ZEnable          = true;
        ZWriteEnable     = true;
        ZFunc            = 4;
        CullMode         = 2;
        AlphaTestEnable  = false;
        AlphaBlendEnable = false;
        StencilEnable    = false;
    }
}
