/* ============================================================================
COMMON.FXH — Authoritative Fixed Register Contract & Core SAS Globals
[ALLOW_INCLUDE: YES] (Must be included first by DeferredCommon.fxh or standalone .FX)

- Purpose:
  Defines the shared SM 3.0 / fx_2_0 global SAS parameters, fixed engine
  register bindings (c0..c10, c89..c127, vs c128..c255), and bone skinning helpers.
- Completed:
  * Trimmed 3ds Max preview clutter; locked World (c124) without unmanaged=true
    so both rigid batching and single-draw paths populate c124..c126.
  * Locked WorldBones[128] (vs c128) with safe even-index rounding.
- Planned:
  * Keep register layout frozen while upgrading G-Buffer/PBR material shaders.
- Caveats:
  * NEVER occupy or shift c0..c10, c89..c127, or vs c128..c255.
  * Max #include depth across the repo is <= 2 (no #include "*.hlsl").
============================================================================ */

#ifndef COMMON_FXH
#define COMMON_FXH

// Permanent engine target macro (kept in source rather than compiler CLI flags)
#ifndef _WW3D_
#define _WW3D_
#endif

// ============================================================================
// Optional Global Feature Toggles (uncomment to enable across all shaders)
// ============================================================================
// #define ENV_CUSTOM               // Use custom cubemap (Lanyi.EnvironmentTexture) in Skybox & DeferredSunAmbient

//common shader global variables
//must be the very first

//#pragma warning(disable: 4008)

string DefaultParameterScopeBlock = "material"; 




// 如果FX文件没有专门修改这个，那就引用common 里的SAS GLOBAL

#ifndef SPECIAL_SAS_HEADER

int _SasGlobal : SasGlobal  
<
    int3 SasVersion = int3(1, 0, 0);
    string UIWidget = "None";
    int MaxSupportedInstancingMode = 1;
    int MaxLocalLights = 0;
> = 0;

#endif //SPECIAL_SAS_HEADER



//下面是引擎自己加的constant，按寄存器编号排序吧================


//阵营色，最前面的寄存器
#ifdef FORBID_FACTION_COLOR 

shared float3 RecolorColorDummy : register(c0) 
<bool unmanaged = 1;> = {1,1,1};

#else //默认有阵营色 除非专门禁用

shared float3 RecolorColor : register(c0) 
<   
    bool unmanaged = true;
> = { 1 , 1 , 1 };

#endif

//透明度整体修改
shared float OpacityOverride 
: register(c1) 
<   bool unmanaged = true;> = 1;
// TODO : use SAS constant to let expression read it
//though maybe not available on pc, seems like a console feature

//染色与鼠标点击变亮
shared float3 TintColor 
: register(c2) 
<   bool unmanaged = true;> = float3(1, 1, 1);

//只能给粒子用，不能给任何其它物体shader用，否则会出问题
shared float3 NoCloudMultiplier  
: register(c3) 
<   bool unmanaged = true;> = 1 ;

//地编环境光
shared float3 AmbientLightColor 
: register(c4) 
<   bool unmanaged = true;> = 0;

//阳光和两个accent light ,C5-C10
shared struct{ float3 Color; float3 Direction;} 
DirectionalLight[3] 
: register(c5)
<   bool unmanaged = 1;> = { 
1.0, 1.0, 1.0,   0, 0, 1, 
0.4, 0.5, 0.6,   0, 1, 0, 
0.3, 0.2, 0.1,   1, 0, 0 };


//==== from here , sm 2.0 end, below can only used by sm 3.0 ====

//可以接受最近8个武器特效的点光源, 2X8 FLOAT4 , C89-C112
shared struct PointLightSetup {float3 Color; float3 Position; float2 Range_Inner_Outer;} 
PointLight[8] 
: register(c89)
<    bool unmanaged = true;>;

//世界空间到阴影空间的矩阵  C113-116
shared float4x4 ShadowMapWorldToShadow 
: register(c113)
<    bool unmanaged = true;>;

//用来设置云的UV, C117-118
shared struct {float4 WorldPositionMultiplier_XYZZ; float2 CurrentOffsetUV;} Cloud 
: register(c117) 
<    bool unmanaged = true;>;
// 计算云的贴图的 UV 坐标
float2 GetCloudUV(float4 worldPos) 
{
    float4 multipliedCloudUV = worldPos.xyzz * Cloud.WorldPositionMultiplier_XYZZ;
    return multipliedCloudUV.xy - multipliedCloudUV.zw + Cloud.CurrentOffsetUV;
};


//从world到view再到projection的矩阵，最后perspective division到clip space? C119-122
shared float4x4 ViewProjection : ViewProjection 
: register(c119)
<    bool unmanaged = true;>;

//游戏里摄像机的世界坐标，用来算世界空间里的视线向量
shared float3 EyePosition 
: register(c123)
<    bool unmanaged = true;>;

//物体空间到世界空间矩阵，这个好像只能给没绑骨骼的mesh用, C124-C127
shared float4x3 World : World 
: register(c124);
// chatgpt said the function use it as row major standard,
// but decompiler say its column major?

//骨骼在世界空间里的信息共64组，每两个float4记一个骨骼，按 4+3+1 记录旋转，位移，透明度
float4 WorldBones[128] //shared  ? C128-C255
: register(vs, c128); //调用骨骼时记得index x2


//===============================
//下面的constant没有写定的寄存器，不过也是引擎看SAS和semantic注入的

//用于设置迷雾坐标
shared struct {float4 ScaleUV_OffsetUV;} Shroud  //为什么它有struct而不是一整个float4？
<   string UIWidget="None"; string SasBindAddress = "Terrain.Shroud";> 
= { 1, 1, 0, 0 };
// 计算迷雾贴图的 UV 坐标
float2 GetShroudUV(float4 worldPos) 
{ return (worldPos.xy + Shroud.ScaleUV_OffsetUV.zw) * Shroud.ScaleUV_OffsetUV.xy; };


//阴影图一个像素在阴影采样坐标里的长度，可用于模糊阴影边缘，其实只有最后一位有用
shared float4 Shadowmap_Zero_Zero_OneOverMapSize_OneOverMapSize 
<   string UIWidget ="None"; string SasBindAddress = "Sas.Shadow[0].Zero_Zero_OneOverMapSize_OneOverMapSize";>;


//当前帧要接收几个点光源。// register i0 ?
int NumPointLights //: register(vs, i0) : register(ps, i0)
<   string UIWidget="None"; string SasBindAddress = "Sas.NumPointLights";> = 0 ;

//0=无蒙皮，1=硬绑定，2=软绑定 // no register, needed by shader array
int NumJointsPerVertex
<   string UIWidget="None"; string SasBindAddress = "Sas.Skeleton.NumJointsPerVertex";> = 0;

//有阵营色  // register b0 ? shader array?
bool HasRecolorColors 
<   string UIWidget="None"; string SasBindAddress = "WW3D.HasRecolorColors";> =1 ;

//全局画质与 Mesh 阴影接收开关 // register b1 ? shader array?
bool HasShadow 
<   string UIWidget="None"; string SasBindAddress = "Sas.HasShadow";> = 0 ;

//当前帧距离游戏开局的秒数，可以用来做呼吸灯
float Time : Time;

// ============================================================================
// Shared Compile-Time Constants (no constant register slots consumed)
// ============================================================================

static const float  COMMON_ALPHA_CUTOUT_REF   = 0.375;              // Standard RA3 0x60 AlphaTest threshold
static const float  COMMON_OPACITY_OPAQUE_REF = 255.0 / 256.0;      // UNORM opaque opacity threshold
static const float3 COMMON_LUMA_WEIGHT        = float3(5, 6, 5) / 16.0; // Dyadic luma weights

// ============================================================================
// G-Buffer Software Stencil (RT1.a MatID) Mapping & Helpers
// Maps 8-bit UNORM integer IDs (0..255) in RT1.a to material categories.
// Edit this mapping table to reassign MatIDs across all shaders in one place.
// ============================================================================

// Core pipeline routing IDs
static const int COMMON_MATID_SKY             = 0;                  // Empty background sky (clipped in deferred passes)
static const int COMMON_MATID_GROUND          = 1;                  // Ground baseline (closer PCF shadow start bias)
static const int COMMON_MATID_UNLIT           = 255;                // Unlit direct copy-through ID (outputs RT0 linear directly, skips point lights)

// Material category -> Software Stencil ID mapping
static const int COMMON_MATID_TERRAIN         = COMMON_MATID_GROUND; // Terrain tiles (Terrain.FX)
static const int COMMON_MATID_GROUND_OBJECT   = 2;                  // Ground-like objects (ObjectsRoads, ObjectsTerrain, ObjectsGenericLightmapReflection)
static const int COMMON_MATID_COMMUNITY_PBR   = 3;                  // Community PBR materials (ObjectsPBR, full baseColorLinear envF0)
static const int COMMON_MATID_BASIC_NEUTRAL   = 4;                  // Neutral BasicW3D props (BasicW3D, BasicW3DSupportHDR)
static const int COMMON_MATID_OBJECT_NEUTRAL  = 5;                  // Neutral Objects/Buildings (Generic, NormalMapped, Lightmap)
static const int COMMON_MATID_TREE            = 5;                  // Foliage & trees (Tree, TreeSway)
static const int COMMON_MATID_FROZEN_NEUTRAL  = 5;                  // Neutral Frozen objects & buildings
static const int COMMON_MATID_INFANTRY        = 6;                  // Faction Infantry (Infantry)
static const int COMMON_MATID_FROZEN_INFANTRY = 6;                  // Frozen Infantry (InfantryFrozen)
static const int COMMON_MATID_OBJECT_FACTION  = 7;                  // Faction Objects, Buildings, Treads, IronCurtain, Tesla, JapanBuildup
static const int COMMON_MATID_FROZEN_FACTION  = 7;                  // Faction Frozen objects & buildings

// Encodes integer MatID (0..255) into 8-bit UNORM RT1.a value
float EncodeGBufferMatID(int matId)
{
    return (float)matId / 255.0;
}

// Decodes exact 8-bit integer MatID from UNORM8 G-Buffer RT1.a
int DecodeGBufferMatID(float encodedMatId)
{
    return (int)round(encodedMatId * 255.0);
}







// Pure math / quaternion / PCF / octahedron helpers live in usefulmath.hlsl.

#endif // COMMON_FXH