/* ============================================================================
GpuParticlePerpendicularBottom.FX — Bottom-Anchored Perpendicular Geometry Particle
[ALLOW_INCLUDE: NO - Standalone FX]

- Purpose:
  Renders two perpendicular quads anchored at the bottom pivot (z = 0) with
  VPOS soft-particle depth fade, Gamma 2.0, and shadow casting.
- Completed:
  * Fixed BUG-20: offset pivot along +Z (float3(0, 0, 0.5)) instead of +X.
  * Added Gamma 2.0 linearization and VPOS soft-particle fade (scale = 1.5);
    disabled soft fade when IsReflectionPass is true.
  * Dropped _M / _L techniques and Fog; set ColorWriteEnable = 7, FillMode = SOLID,
    StencilEnable = false.
- Planned:
  * None.
- Caveats:
  * Uses ExpressionEvaluator = "Particle" for SrcBlend / DestBlend / AlphaTestEnable.
============================================================================ */

#define FORWARD_PARTICLE_GEOMETRY
#define GEOMETRY_PIVOT_Z_OFFSET 0.5
#include "ForwardParticle.fxh"

technique Default
{
    pass P0
    <
        string ExpressionEvaluator = "Particle";
    >
    {
        VertexShader = VS_Geometry_Arr[ clamp(GeometryUpdate.RotationType - 1, 0, 2) ];
        PixelShader  = PS_Geometry_Arr[ GetSoftBlendModeExpr() ];

        FillMode         = SOLID;
        ZEnable          = true;
        ZFunc            = LessEqual;
        ZWriteEnable     = false;
        CullMode         = None;
        ColorWriteEnable = 7;
        StencilEnable    = false;
        PARTICLE_SETUP_ALPHA_BLEND_AND_TEST;
    }
}

technique _CreateShadowMap
{
    pass P0
    <
        string ExpressionEvaluator = "GPUParticle_CreateShadowMap";
    >
    {
        VertexShader = VS_GeometryShadow_Arr[ clamp(GeometryUpdate.RotationType - 1, 0, 2) ];
        PixelShader  = PSCreateShadowMap_Array[ min(Draw.ShaderType, ShaderType_Multiply) ];

        FillMode         = SOLID;
        ZEnable          = true;
        ZFunc            = LessEqual;
        ZWriteEnable     = true;
        CullMode         = None;
        AlphaBlendEnable = false;
        AlphaTestEnable  = false;
        ColorWriteEnable = 15;
        StencilEnable    = false;
    }
}
