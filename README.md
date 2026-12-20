# RA3-Deferred-Render

将《命令与征服：红色警戒 3》（**Red Alert 3 v1.12，Windows PC 版**）的 Opaque Geometry 渲染从原版 **Forward Shading** 改造为 **Deferred Shading**。

在不修改闭源游戏引擎可执行文件（`ra3_1.12.game`）的前提下，纯粹通过 **SCRAPE Pipeline Script（`ingame.scrapeo`）** 与 **Direct3D 9 HLSL Effect（`fx_2_0` / `vs_3_0` / `ps_3_0`）** 实现 4×32bpp `MRT G-Buffer`、全屏延迟着色与局部光照叠加，覆盖 **45 个 `.FX` Shader 与 7 个公共 `.FXH`/`.fxh` 头文件**，同时保持原版 `Water`、`Decal`、Translucent、`Particle`、`PostFX` 与 `HUD` 的正确渲染层级。

> 本项目基于 EA 公开的 RA3 / C&C4 Shader 与 SCRAPE 源码，仅用于非商业、学术研究与社区 Mod 技术探索。

---

## 相比原版 RA3 的主要改进

- **4×32bpp MRT Deferred Pipeline（零 `ra3_1.12.game` 修改）**
  - 入口强制关闭硬件 `MSAA` 并接管 4-MRT `G-Buffer`（`RT0..1` `A8R8G8B8`、`RT2` `G16R16`、`RT3` `R32F` NDC `z/w`），全屏 `LinearizeDepth` Pass 每帧线性化写入 `WW3D.DepthTexture`，取代原版昂贵的几何重绘 `updateDepthMap`。
  - 按材质家族模块化拆分 7 个 `.FXH`/`.fxh` 头文件（`COMMON.FXH`、`DeferredUtil.fxh`、`DeferredBasicW3D.fxh`、`DeferredTree.fxh`、`DeferredObjectBuilding.fxh`、`DeferredFrozen.fxh`、`ForwardSpecialShell.fxh`），统一高画质 `vs_3_0` / `ps_3_0` 编译管线。
  - 提供独立四象限调试检视器 `DeferredDebug.FX`（`BaseColor` / `WorldNormal` / `PBR Material` / 线性深度）。
- **PBR / IBL 延迟光照与独立社区 PBR 材质通道**
  - `DeferredSunAmbient.FX` 结合 Hardware Early-Z（`Z = 1.0`, `GREATER`）实现全屏太阳高光（显式 `N·H` + grazing fade）、程序化天空/动态云 IBL 反射（可选 `ENV_CUSTOM` 自定义 CubeMap）、`TrilinearShadowPCF` 阴影采样（地面与物体独立偏移）以及全局唯一 `Shroud` 迷雾采样。
  - 新增 `ObjectsPBR.FX`（`MatID = 6`），为社区定制资产提供标准 PBR 贴图工作流（`BaseColor` / `Roughness` / `Metalness` / 阵营色遮罩 / 线性自发光 / `4×4` Ordered Bayer Dither 透明过渡）。
- **局部光源与 `Terrain` / 特殊材质修复**
  - `DeferredObjectLightPass` + `DeferredPropEmissivePass` 结合硬件 `Stencil bit 2` 与 `TerrainPointLightMRT` 实现物体/建筑/步兵与地形局域点光无冲突叠加。
  - 修复原版 `Terrain.FX` 切线基翻转与斜坡自阴影问题，实现双 Pass 水面地形反射（`TerrainTileRefl`），并重构冰冻（`Frozen`）、超时空裂隙（`ChronoRift`）、铁幕（`IronCurtain`）、磁暴（`Tesla`）、全息/阵型预览等特殊材质壳。
- **程序化天空盒、水体与水下效果重构**
  - `Skybox.FX` 提供双层程序化天空渐变与 `z = 1024` 3D 动态云层（同步支持 `WaterReflection` 倒影）。
  - `Ocean.FX` / `OceanNoVertexTexture.FX` 采用零折射 `ONE/ONE` 加法水体、`Vfar→Rfar→Rdown` 反射重投影、独立水面与太阳菲涅尔、双层太阳高光与 `PCF 2×2` 阴影。
  - `DeferredUnderwater.FX` 采用双 Pass 线性 `DepthLUT` 衰减与水下焦散（`4-corner` 水面投影 Hardware Early-Z 消除 `1/w` UV 畸变）。
- **后处理画质与稳定性升级**
  - `PostFX_Bloom.FX` 以双层 `256×256 + 64×64` FP16 时序 `Kawase` Bloom（`3×3` 双线性降采样 + `[0.5, 2.0]` `C1` Bezier Soft-Knee + 超亮通道增益）取代原版 6 纹理/11 Pass Bloom。
  - `PostFX_Distortion.FX` 引入 `1/128` 死区裁切，消除原版 `UNORM8` 中性值量化导致的整屏 `~0.5–1.2 px` 双线性偏移。
  - `PostFX_LookupTable.FX` 统一双层 Bloom 合成、参数化有理色调映射与 `3D LUT` 调色链路（`Linear HDR -> Bloom -> ToneMap -> 3D LUT`）。
- **自动化编译与 D3DX9 运行时校验**
  - 提供交互式 / CLI 构建脚本 `compile_and_pack_big.py`，集成 SCRAPE 行长/语法静态检查（`tools/check_scrape.js`）、`fxc.exe` 编译、模拟 `ra3_1.12.game` `pSkipConstants` 的 `d3dx9_35.dll` 加载校验（`tools/validate_fxo_d3dx.py`）与 `BIG4` 打包部署。

---

## 目录结构（仅包含复现构建所需最小集）

| 路径 | 说明 |
|---|---|
| `ingame.scrapeo` | 延迟渲染帧管线 SCRAPE 控制器（每行 `< 256` 字节） |
| `HLSL/` | 45 个活跃 `.FX` Shader 与 7 个公共 `.FXH`/`.fxh` 头文件 |
| `compile_and_pack_big.py` | 编译、校验、`BIG4` 打包与本地部署脚本 |
| `tools/fxc.exe` | HLSL Effect 编译器（`fx_2_0` / `vs_3_0` / `ps_3_0`） |
| `tools/check_scrape.js` | SCRAPE 语法与 `< 256` 字节行长校验脚本 |
| `tools/validate_fxo_d3dx.py` | `d3dx9_35.dll` 运行时加载与 `pSkipConstants` 校验脚本 |

---

## 快速构建与校验

环境要求：Windows、Python 3.10+、Node.js（用于 `check_scrape.js`）、系统 `d3dx9_35.dll`（DirectX End-User Runtime，用于运行时加载校验）。

```powershell
# 仅执行 SCRAPE 校验、45 个 .FX 编译与 D3DX9 加载校验（不打包不部署）
python compile_and_pack_big.py --compile-only -y --no-pause

# 交互式编译、打包 BIG4（输出至 COMPILED/）并可选安装至 RA3 Mods 目录
python compile_and_pack_big.py
```

> 说明：打包后的默认 Mod 名与目标目录定义在 `compile_and_pack_big.py` 顶部的 `MOD_NAME` / `MOD_VERSION`（RA3 v1.12 硬限制 Mod 名 `<= 15` 个 ASCII 字符，部署过程不会创建或修改 `.skudef`）。
