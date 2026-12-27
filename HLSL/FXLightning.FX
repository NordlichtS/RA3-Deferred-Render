/* ============================================================================
FXLightning.FX — Displaced Unlit Lightning & Proton Collider Beam (SM 3.0)
[ALLOW_INCLUDE: YES - Shared source included by FXProtonCollider.FX]

- Purpose:
  Unlit displaced dual-scrolling beam shader for superweapons and lightning FX.
  Included by FXProtonCollider.FX with #define SUPPORT_PROTONCOLLIDER 1.
- Completed:
  * Migrated to SM 3.0 (vs_3_0 / ps_3_0) using COMMON.FXH directly (depth <= 2).
  * Converted Texture_0 to Gamma 2.0 (c * c) and removed distance Fog.
  * Fixed BUG-02 (AlphaTestEnable = false, FillMode = SOLID, StencilEnable = false).
  * Fixed BUG-14 (UniqueWorldCoord world-space XY mapping) and added frac() UV scroll
    on both DiffuseCoordOffset and DisplaceSpeed.
  * Set ColorWriteEnable = 7 to protect FrameRenderTarget alpha channel.
- Planned:
  * None.
- Caveats:
  * Preserves exact EA spelling EmissiveHDRMultipler (no 'i').
  * Keep #include depth <= 2 (do not include DeferredUtil.fxh here).
  * Skip-list constants (OpacityOverride, RecolorColor, etc.) must not be used in
    pass states or preshaders.
============================================================================ */

#include "COMMON.FXH"

// ============================================================================
// Centralized Constants
// ============================================================================

static const float FXLIGHTNING_DEG_TO_RAD       = 0.017453;
static const float FXLIGHTNING_DISPLACE_SPEED_K = 0.01;
static const float FXLIGHTNING_WORLD_COORD_K    = 0.01;
static const float FXLIGHTNING_RECOLOR_DESAT    = 0.35;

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

float EmissiveHDRMultipler
<
    string UIName = "EmissiveHDRMultipler";
    string UIWidget = "Slider";
    float  UIMax = 200.0;
> = 1.0;

bool MultiTextureEnable
<
    string UIName = "MultiTextureEnable";
> = false;

float4 DiffuseCoordOffset
<
    string UIName = "DiffuseCoordOffset";
    string UIWidget = "Slider";
    float  UIMax = 1.0;
    float  UIMin = 0.0;
    float  UIStep = 1.0 / 1024.0;
> = float4(0.0, 0.0, 1.0, 1.0);

#if !defined(SUPPORT_PROTONCOLLIDER)
bool MultiplyBlendEnable
<
    string UIName = "MultiplyBlendEnable";
> = false;

float EdgeFadeOut
<
    string UIName = "EdgeFadeOut";
    string UIWidget = "Slider";
> = 0.0;
#endif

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
    float  UIStep = 1.0 / 1024.0 ;
> = 0.01;

float UniqueWorldCoordStrength
<
    string UIName = "UniqueWorldCoordStrength";
    string UIWidget = "Slider";
    float  UIMax = 1.0;
    float  UIMin = 0.0;
    float  UIStep = 0.01;
> = 1.0;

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

#if defined(SUPPORT_PROTONCOLLIDER)
texture Texture_2 < string UIName = "Texture_2(Mask)"; >;
sampler2D Texture_2Sampler < string Texture = "Texture_2"; > = sampler_state
{
    Texture   = <Texture_2>;
    MinFilter = Linear;
    MagFilter = Linear;
    MipFilter = Linear;
    AddressU  = Clamp;
    AddressV  = Clamp;
};

bool UV2Enable
<
    string UIName = "UV2Enable(Mask UV2)";
> = false;
#endif

bool UseRecolorColors
<
    string UIName = "UseRecolorColors(House Color)";
> = false;

bool CullingEnable
<
    string UIName = "CullingEnable";
> = true;

// ============================================================================
// Vertex & Pixel Shaders (SM 3.0)
// ============================================================================

struct VSInput
{
    float3 Position    : POSITION0;
    float3 Normal      : NORMAL0;
    float2 TexCoord0   : TEXCOORD0;
    float2 TexCoord1   : TEXCOORD1;
    float4 VertexColor : COLOR0;
};

struct VSOutput
{
    float4 Position         : POSITION;
    float4 DiffuseColor     : TEXCOORD0;
    float4 DiffuseTexCoord  : TEXCOORD1;
    float4 DisplaceTexCoord : TEXCOORD2;
#if defined(SUPPORT_PROTONCOLLIDER)
    float3 MaskTexCoord     : TEXCOORD3;
#endif
};

VSOutput VS_FXLightning(VSInput Input)
{
    VSOutput Out;

    float3 worldPosition = mul(float4(Input.Position, 1.0), World).xyz;
    float3 worldNormal   = mul(Input.Normal, (float3x3)World);

    // Animate displacement texture coordinates with frac() wrap to avoid long-session drift
    float  displaceOffset    = frac(DisplaceSpeed * Time * FXLIGHTNING_DISPLACE_SPEED_K);
    float2 displaceTexCoords = Input.TexCoord0 * DisplaceScalar;
    if (UniqueWorldCoordEnable)
    {
        displaceTexCoords = (worldPosition.xy * UniqueWorldCoordScalar * FXLIGHTNING_WORLD_COORD_K) * UniqueWorldCoordStrength;
    }

    // Build 2D divergence rotation matrix
    float cosAngle = 0.0;
    float sinAngle = 0.0;
    sincos(DisplaceDivergenceAngle * FXLIGHTNING_DEG_TO_RAD, sinAngle, cosAngle);
    float2x2 uvCoordRotate = { cosAngle, -sinAngle, sinAngle, cosAngle };

    float2 displaceDiverge    = mul(displaceTexCoords, uvCoordRotate);
    displaceDiverge.x        += displaceOffset;
    float2 displaceDivergeInv = mul(displaceTexCoords, transpose(uvCoordRotate));
    displaceDivergeInv.x     += displaceOffset;

    float4 vertexColor = Input.VertexColor;
#if !defined(SUPPORT_PROTONCOLLIDER)
    float3 worldEyeDir  = normalize(EyePosition - worldPosition);
    float  viewingAngle = abs(dot(worldEyeDir, worldNormal));
    float  fadeOut      = (EdgeFadeOut > 0.0) ? (smoothstep(0.0, EdgeFadeOut, viewingAngle)) : (1.0);
    vertexColor.w      *= fadeOut;
    vertexColor.xyz    *= OpacityOverride;
#endif

    Out.Position     = mul(float4(worldPosition, 1.0), ViewProjection);
    Out.DiffuseColor = vertexColor * float4(ColorDiffuse, 1.0);
#if !defined(SUPPORT_PROTONCOLLIDER)
    if (MultiplyBlendEnable)
    {
        Out.DiffuseColor = vertexColor * float4(1.0 - ColorDiffuse, 1.0);
    }
#endif

    float2 scaledUV0 = Input.TexCoord0 * DiffuseCoordOffset.zw;
    float2 uvOffset  = frac(DiffuseCoordOffset.xy * Time);
    Out.DiffuseTexCoord = scaledUV0.xyxy + uvOffset.xyxy;
    if (MultiTextureEnable)
    {
        Out.DiffuseTexCoord.zw = scaledUV0 * DiffuseCoordOffset.zw - uvOffset;
    }
    Out.DisplaceTexCoord = float4(displaceDiverge, displaceDivergeInv);

#if defined(SUPPORT_PROTONCOLLIDER)
    Out.MaskTexCoord.xy = Input.TexCoord1;
    Out.MaskTexCoord.z  = OpacityOverride * 3.0 - 1.0;
#endif

    return Out;
}

float4 PS_FXLightning(VSOutput In) : COLOR
{
    float4 color = In.DiffuseColor * EmissiveHDRMultipler;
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

#if !defined(SUPPORT_PROTONCOLLIDER)
    if (MultiplyBlendEnable)
    {
        color = 0.5 - color;
    }
#endif

    if (UseRecolorColors && HasRecolorColors)
    {
        color.rgb = dot(color.rgb, COMMON_LUMA_WEIGHT) * lerp(RecolorColor, 1, FXLIGHTNING_RECOLOR_DESAT);
    }

#if defined(SUPPORT_PROTONCOLLIDER)
    color.a = 1.0;
    float3 maskDiffuse = tex2D(Texture_2Sampler, In.DiffuseTexCoord.xy - In.MaskTexCoord.z).rgb;
    if (UV2Enable)
    {
        maskDiffuse = tex2D(Texture_2Sampler, In.MaskTexCoord.xy - In.MaskTexCoord.z).rgb;
    }
    color.rgb *= maskDiffuse;
#endif

    // Overbrighten matching vanilla additive/multiply response
    color.rgb += color.rgb;

    return color;
}

// ============================================================================
// Techniques
// ============================================================================

technique Default
{
    pass P0
    {
        VertexShader = compile vs_3_0 VS_FXLightning();
        PixelShader  = compile ps_3_0 PS_FXLightning();

        FillMode         = SOLID;
        ZEnable          = true;
        ZFunc            = LessEqual;
        ZWriteEnable     = false;
        AlphaTestEnable  = false;
        AlphaBlendEnable = true;
        CullMode         = (CullingEnable ? 2 : 1);                 // 2=CW, 1=NONE

#if !defined(SUPPORT_PROTONCOLLIDER)
        SrcBlend  = (MultiplyBlendEnable ? 9 : 2);                  // 9=DESTCOLOR, 2=ONE
        DestBlend = (MultiplyBlendEnable ? 1 : 2);                  // 1=ZERO, 2=ONE
#else
        SrcBlend  = One;
        DestBlend = One;
#endif

        ColorWriteEnable = 7;
        StencilEnable    = false;
    }
}
