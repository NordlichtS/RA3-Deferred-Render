/* ============================================================================
ObjectsAlliedTread.FX — Tread-Scrolling Units (Custom Tread UV Scroll VS, No PointLight Loop)
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose: Tank/vehicle tread-scrolling shader (scrolls UV.x by bone/vertex alpha, resets vAlpha=1).
- Completed: Migrated to DeferredObjectBuilding.fxh with OBJ_DISABLE_POINTLIGHT_LOOP (0-pass
  LightPass {} eliminating tread/hull Z-fighting) and removed ShroudUV.
- Planned: Inherits unified G-Buffer/PBR updates from DeferredObjectBuilding.fxh.
- Caveats: Uses #define OBJ_CUSTOM_VS; any new VSOutputObjGBuffer fields must be set here too.
============================================================================ */

#define OBJ_CUSTOM_VS
#define OBJ_DISABLE_POINTLIGHT_LOOP
#include "DeferredObjectBuilding.fxh"

int VSchooserExpr()
{
    return clamp(NumJointsPerVertex, 0, 1);
}

// Custom Tread G-Buffer Vertex Shader (scrolls TexCoord0.x by bone/vertex alpha)
VSOutputObjGBuffer VS_TreadGBuffer(VSInputObj i, uniform int BonePerVertex)
{
    VSOutputObjGBuffer Out;
    float3 worldPos;
    float  vAlpha;
    TransformObjVertex(i, BonePerVertex, true, worldPos, Out.WorldN, Out.WorldT, Out.WorldB, vAlpha);

    float4 mainUV = float4(i.texcoord0.xy, i.texcoord1.xy);
    mainUV.x     += vAlpha;                                         // Scroll tread UV along +U using bone/vertex alpha
    vAlpha        = 1.0;

    float4 clipPos  = mul(float4(worldPos, 1.0), ViewProjection);
    Out.Position    = clipPos;
    Out.ClipZW      = clipPos.zw;
    Out.MainTexUV   = mainUV;
    Out.WorldPE     = worldPos - EyePosition;
    Out.VertexAlpha = vAlpha;
    Out.TintSrgb    = sqrt(max(TintColor, 0.0)) * 0.5;
    return Out;
}

// Custom Tread Minimal Forward Vertex Shader (zero Shroud)
VSOutputObjForward VS_TreadForwardMinimal(VSInputObj i, uniform int BonePerVertex)
{
    VSOutputObjForward Out;
    float3 worldPos;
    float3 dummyN, dummyT, dummyB;
    float  vAlpha;
    TransformObjVertex(i, BonePerVertex, false, worldPos, dummyN, dummyT, dummyB, vAlpha);

    float4 mainUV = float4(i.texcoord0.xy, i.texcoord1.xy);
    mainUV.x     += vAlpha;
    vAlpha        = 1.0;

    Out.Position    = mul(float4(worldPos, 1.0), ViewProjection);
    Out.MainTexUV   = mainUV;
    Out.WorldPE     = worldPos - EyePosition;
    Out.VertexAlpha = vAlpha;
    return Out;
}

// Custom Tread ShadowMap Vertex Shader (vs_2_0)
VSOutputObjShadow VS_TreadShadow(VSInputObj i, uniform int BonePerVertex)
{
    VSOutputObjShadow Out;
    float3 worldPos;
    float3 dummyN, dummyT, dummyB;
    float  vAlpha;
    TransformObjVertex(i, BonePerVertex, false, worldPos, dummyN, dummyT, dummyB, vAlpha);

    float4 mainUV = float4(i.texcoord0.xy, i.texcoord1.xy);
    mainUV.x     += vAlpha;
    vAlpha        = 1.0;

    Out.Position    = mul(float4(worldPos, 1.0), ViewProjection);
    Out.ClipZW      = Out.Position.zw;
    Out.MainTexUV   = mainUV;
    Out.VertexAlpha = vAlpha;
    return Out;
}

VertexShader VS_GBuffer_Arr[2] = { compile vs_3_0 VS_TreadGBuffer(0),        compile vs_3_0 VS_TreadGBuffer(1) };
VertexShader VS_Fwd_Arr[2]     = { compile vs_3_0 VS_TreadForwardMinimal(0), compile vs_3_0 VS_TreadForwardMinimal(1) };
VertexShader VS_Shadow_Arr[2]  = { compile vs_2_0 VS_TreadShadow(0),         compile vs_2_0 VS_TreadShadow(1) };

technique Default
{
    pass p0
    {
        VertexShader     = VS_Fwd_Arr[ VSchooserExpr() ];
        PixelShader      = compile ps_3_0 PS_ObjDefault();
        ZEnable          = true; ZFunc = 4; ZWriteEnable = true; CullMode = 2;
        AlphaTestEnable  = false; AlphaBlendEnable = true; SrcBlend = 5; DestBlend = 6; ColorWriteEnable = 15;
        StencilEnable    = false;
    }
}

technique GBuffer
{
    pass p0
    {
        VertexShader     = VS_GBuffer_Arr[ VSchooserExpr() ];
        PixelShader      = compile ps_3_0 PS_ObjGBuffer();
        ZEnable          = true; ZFunc = 4; ZWriteEnable = true; CullMode = 2;
        AlphaTestEnable  = false; AlphaBlendEnable = false; ColorWriteEnable = 15;
        // StencilEnable intentionally omitted: C++ renderUnits writes bits 0..1, 3..6 and resets StencilEnable=0
    }
}

// Empty 0-pass LightPass: avoids Z-fighting with hull; local PointLights handled by TerrainPointLightMRT (Stencil bit 2 == 0)
technique LightPass
{
}

technique PropEmissive
{
}

technique Skip
{
}

technique _CreateShadowMap
{
    pass p0
    {
        VertexShader     = VS_Shadow_Arr[ VSchooserExpr() ];
        PixelShader      = compile ps_2_0 PS_ObjShadowOpaque();
        ZEnable          = true; ZFunc = 4; ZWriteEnable = true; CullMode = 2;
        AlphaTestEnable  = false; AlphaBlendEnable = false; ColorWriteEnable = 15;
        StencilEnable    = false;
    }
}
