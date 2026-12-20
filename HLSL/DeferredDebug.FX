/* ============================================================================
DeferredDebug.FX — Standalone 4-Quadrant G-Buffer Inspector
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  Fullscreen G-Buffer diagnostic inspector separated from DeferredSunAmbient.FX:
  Top-Left:  RT0 BaseColor (2x UNORM-aligned Gamma 2.0 decoded to linear)
  Top-Right: RT2 Octahedron WorldNormal (N * 0.5 + 0.5)
  Bot-Left:  RT1 PBR Material (R=Specularity, G=Metalness, B=Roughness, A=MatID)
  Bot-Right: WW3D.DepthTexture normalized linear View Space Z
- Completed:
  * Extracted debug preview into standalone FX so DeferredSunAmbient.FX stays clean.
- Planned:
  * Add optional MatID == 6 community PBR channel breakdown when introduced.
- Caveats:
  * Invoked via SCRAPE renderfullquad; zero ShroudTexture sampling.
============================================================================ */

#define SPECIAL_SAS_HEADER
#define FORBID_FACTION_COLOR
#include "COMMON.FXH"

#define DEFERRED_NEED_GBUFFER_READ
#include "DeferredUtil.fxh"

int _SasGlobal : SasGlobal
<
    string UIWidget = "None";
    int3   SasVersion = int3(1, 0, 0);
    int    MaxLocalLights = 0;
> = 0;

static const float DEBUG_DEPTH_VIS_SCALE = 1.0 / 1024.0;            // Normalizes View Space Z into [0, 1] debug ramp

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

struct VSOutputDebug
{
    float4 Position : POSITION;
    float2 ScreenUV : TEXCOORD0;
};

// Fullscreen quad Vertex Shader aligned by SCRAPE renderfullquad
VSOutputDebug VS_DeferredDebug(float3 Position : POSITION, float2 TexCoord : TEXCOORD0)
{
    VSOutputDebug Out;
    Out.Position = float4(Position.xy, 0.0, 1.0);
    Out.ScreenUV = TexCoord;                                        // Engine renderfullquad pre-offsets XY by (-1/W, +1/H)
    return Out;
}

// 4-Quadrant G-Buffer diagnostic visualization Pixel Shader
float4 PS_DeferredDebug(VSOutputDebug In) : COLOR
{
    float2 uv    = In.ScreenUV;
    float4 rt0   = tex2D(GBuffer0Sampler, uv);
    float4 rt1   = tex2D(GBuffer1Sampler, uv);
    float4 rt2   = tex2D(GBuffer2Sampler, uv);
    float  viewZ = tex2D(DepthTextureSampler, uv).r;

    if (uv.y < 0.5)
    {
        if (uv.x < 0.5)
        {
            return float4(DecodeGBufferAlbedoLinear(rt0), 1.0);     // Top-Left: Linear BaseColor
        }
        float3 worldN = DecodeOctahedronNormal(rt2.rg * 2.0 - 1.0);
        return float4(worldN * 0.5 + 0.5, 1.0);                     // Top-Right: WorldNormal
    }

    if (uv.x < 0.5)
    {
        return float4(rt1.rgb, 1.0);                                // Bot-Left: Specularity / Metalness / Roughness
    }

    float depthVis = saturate(viewZ * DEBUG_DEPTH_VIS_SCALE);
    return float4(depthVis, depthVis, depthVis, 1.0);               // Bot-Right: Linear ViewZ
}

technique Default
{
    pass p0
    {
        VertexShader     = compile vs_3_0 VS_DeferredDebug();
        PixelShader      = compile ps_3_0 PS_DeferredDebug();
        ZEnable          = false;
        ZWriteEnable     = false;
        CullMode         = None;
        AlphaTestEnable  = false;
        AlphaBlendEnable = false;
        ColorWriteEnable = 15;
        StencilEnable    = false;
    }
}
