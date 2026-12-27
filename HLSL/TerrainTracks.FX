/* ============================================================================
TerrainTracks.FX — 2-MRT Deferred Vehicle & Tread Tracks (SM 3.0)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  Blends vehicle tire/tread tracks directly into G-Buffer RT0 (0.5x Gamma 2.0
  albedo) and RT1 (matte roughness/specularity) during renderDeferredGBufferAndSunAmbient.
- Completed:
  * Converted to 2-MRT COLOR0/COLOR1 output matching Terrain.FX encoding.
  * Used ColorWriteEnable = 7 and ColorWriteEnable1 = 7 to preserve existing terrain/ground MatID in RT1.a.
  * Upgraded to vs_3_0 / ps_3_0 (dropped Default_M) with DepthBias = -16/65536.
- Planned:
  * None.
- Caveats:
  * Requires RT2 and RT3 unbound (NULL) by SCRAPE before renderTerrainTracks
    and restored immediately afterward.
============================================================================ */

#define SPECIAL_SAS_HEADER
#define FORBID_FACTION_COLOR
#include "COMMON.FXH"

int _SasGlobal : SasGlobal
<
    string UIWidget = "None";
    int3 SasVersion = int3(1, 0, 0);
    int MaxSupportedInstancingMode = 1;
    int MaxLocalLights = 0;
> = 0;

// ============================================================================
// Constants & Sampler
// ============================================================================

static const float TRACK_RT0_SCALE_SRGB = 0.5; // Matches Terrain.FX TERRAIN_RT0_SCALE_SRGB

texture Texture_0
<
    string UIWidget = "None";
    string SasBindAddress = "WW3D.MiscTexture";
    int WW3DDynamicSet = 2;
>;
sampler2D Texture_0Sampler
<
    string Texture = "Texture_0";
    string UIWidget = "None";
    string SasBindAddress = "WW3D.MiscTexture";
    int WW3DDynamicSet = 2;
> = sampler_state
{
    Texture   = <Texture_0>;
    AddressU  = 3; // Clamp
    AddressV  = 3; // Clamp
    MinFilter = 2; // Linear
    MagFilter = 2; // Linear
    MipFilter = 2; // Linear
};

// ============================================================================
// Vertex & Pixel Shaders (2-MRT G-Buffer Blend)
// ============================================================================

struct VSOutput
{
    float4 Position     : POSITION;
    float4 DiffuseColor : COLOR0;
    float2 BaseTexCoord : TEXCOORD0;
};

struct TerrainTracksMRTOut
{
    float4 RT0 : COLOR0; // A8R8G8B8: 0.5x Gamma 2.0 albedo, A = opacity
    float4 RT1 : COLOR1; // A8R8G8B8: (0, 0, 1) matte spec/metal/roughness, A = opacity (masked by CWE1=7)
};

VSOutput VS_TerrainTracks(float3 Position : POSITION, float2 TexCoord0 : TEXCOORD0, float4 Color : COLOR0)
{
    VSOutput Out;
    Out.Position     = mul(float4(Position, 1.0), ViewProjection);
    Out.DiffuseColor = Color;
    Out.BaseTexCoord = TexCoord0;
    return Out;
}

TerrainTracksMRTOut PS_TerrainTracks(VSOutput In)
{
    float4 baseSample = tex2D(Texture_0Sampler, In.BaseTexCoord);
    float3 albedoSrgb = saturate(baseSample.rgb * In.DiffuseColor.rgb * TRACK_RT0_SCALE_SRGB);
    float  opacity    = saturate(baseSample.a * In.DiffuseColor.a);

    TerrainTracksMRTOut output;
    output.RT0 = float4(albedoSrgb, opacity); // 0.5x Gamma 2.0 albedo
    output.RT1 = float4(0.0, 0.0, 1.0, opacity); // Matte roughness=1, spec=0, metal=0; RT1.a masked by CWE=7
    return output;
}

// ============================================================================
// Technique (Default Only, No SCRAPE Override)
// ============================================================================

technique Default
{
    pass P0
    {
        VertexShader     = compile vs_3_0 VS_TerrainTracks();
        PixelShader      = compile ps_3_0 PS_TerrainTracks();
        FillMode         = SOLID;
        ZEnable          = true;
        ZWriteEnable     = false;
        ZFunc            = 4; // LessEqual
        CullMode         = 2; // CW
        DepthBias        = (-16.0 / 65536.0f);
        AlphaTestEnable  = false;
        AlphaBlendEnable = true;
        SrcBlend         = 5; // SrcAlpha
        DestBlend        = 6; // InvSrcAlpha
        ColorWriteEnable = 7;
        ColorWriteEnable1 = 7; // Preserve RT1.a MatID
        StencilEnable    = false;
    }
}
