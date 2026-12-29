# RA3-Deferred-Render

[English](#english) | [简体中文](#简体中文)

<a id="english"></a>

## English

This project upgrades opaque geometry rendering in Command & Conquer: Red Alert 3 (version 1.12, Windows PC) from forward shading to deferred shading. It does not modify the game executable. Everything runs through SCRAPE pipeline scripts and Direct3D 9 HLSL shaders using a four-target G-Buffer, fullscreen deferred lighting, and local point light accumulation while preserving vanilla water, decal, translucent, particle, post-processing, and HUD ordering.

### Improvements Over Vanilla Red Alert 3

- Deferred rendering without modifying the game executable. Hardware MSAA is turned off at frame entry, and opaque geometry writes into a four-target 32-bit-per-channel G-Buffer. A fullscreen pass linearizes hardware depth each frame into the engine depth texture instead of redrawing scene geometry.
- Modular Shader Model 3.0 codebase. HLSL/ now contains 80 active FX shaders and 8 shared header files, covering deferred materials, special shells, terrain tracks, decals, sky, water, particles, lasers, weapon effects, outlines, occlusion, and post-processing. A standalone four-quadrant debug shader is also included for inspecting G-Buffer channels.
- Sun, sky, and community PBR lighting. The main deferred lighting pass uses early depth rejection, explicit N·H sun specular with grazing fade, procedural sky reflections (with optional custom cubemap support via ENV_CUSTOM), filtered shadows with separate ground and object bias, and centralized shroud sampling. ObjectsPBR.FX adds custom PBR material support with base color, roughness, metalness, faction recolor, emissive mask, and ordered dither transparency.
- Local lighting and terrain fixes. Objects, buildings, infantry, and terrain accumulate local point lights using hardware stencil bit 2 to prevent double lighting. The terrain tangent flip and slope self-shadowing bugs are fixed, terrain point lighting splits into surface and overlay subpasses to stop cliff light bleed, terrain tracks blend directly into the G-Buffer, and terrain water reflections run in two depth-prefilled passes.
- Updated sky, water, underwater, particles, and VFX. Sky.FX replaces the old skybox with far-plane early-Z fading and reflection support. Ocean water uses zero-refraction additive blending, reprojected reflections, separate Fresnel terms, and soft shadows. Particles, lasers, lightning, muzzle flashes, tracers, trails, rain, decals, outlines, occlusion silhouettes, distorters, and the stealthed overlay have all been upgraded to Shader Model 3.0 with vanilla bugs fixed.
- Updated post-processing. The old six-texture bloom is replaced with a two-layer half-float temporal Kawase bloom with a soft-knee threshold and bright highlight boost. Screen distortion adds a small deadzone clamp to remove vanilla's subtle full-screen bilinear shift. Final compositing unifies bloom addition, rational tone mapping, and 3D LUT color grading.
- 3ds Max preview shaders. MAX_PREVIEW/ includes standalone forward preview shaders and a shared header compatible with both 3ds Max 9 and 3ds Max 2023.
- Build and validation scripts. Double-click compile_and_pack_big.py (English prompts) or compile_and_pack_big_zh.py (Chinese prompts) to auto-discover shaders in HLSL/, compile with fxc.exe, validate runtime loading with d3dx9_35.dll using the exact RA3 1.12 skip-constants list, run optional SCRAPE checks when Node.js is installed, pack a BIG4 archive, and optionally copy it to your Mods folder.

### Getting Started

If you just want to try the mod, download a pre-compiled package from the Releases page and place it in your Red Alert 3 Mods folder.

To build from source, double-click compile_and_pack_big.py at the repository root. Prompts accept 1 to run, 0 to skip, or Enter for the default:

1. Scan and compile (1 / 0): Auto-discovers all .FX/.fx files in HLSL/ and ingame.scrapeo. Choose 0 to skip compiling and pack existing .fxo files in COMPILED/. When compiling, you can optionally clean COMPILED/ first and enter space-separated extra preprocessor macros (for example ENV_CUSTOM, without /D or -D).
2. Pack BIG4 (1 / 0): Lists all .fxo and .scrapeo files in COMPILED/ and asks whether to pack them into COMPILED/mrttestmod_1.0.big.
3. Local install (1 / 0): Asks whether to copy the .big file to Documents\Red Alert 3\Mods\mrttestmod. It does not create or modify any .skudef file.

For non-interactive CLI builds, run python compile_and_pack_big.py with flags such as --compile-only, --skip-compile, --clean, -D MACRO, -y, and --no-pause.

Requirements: Windows, Python 3.10 or newer, and d3dx9_35.dll from the DirectX End-User Runtime. Node.js is only needed if you modify ingame.scrapeo and want to run tools/check_scrape.js (skipped automatically if Node.js is absent). Mod name and version can be changed at the top of compile_and_pack_big.py (keep mod names to 15 ASCII characters or fewer due to an engine limit).

### Repository Contents

- ingame.scrapeo: Per-frame deferred rendering pipeline script.
- HLSL/: 80 active FX shaders and 8 shared header files.
- MAX_PREVIEW/: 6 standalone preview FX shaders and 1 shared header for 3ds Max 9 and 2023.
- compile_and_pack_big.py: English interactive and CLI compiler, validator, BIG4 packer, and local installer.
- compile_and_pack_big_zh.py: Chinese interactive launcher that wraps compile_and_pack_big.py.
- tools/: Bundled fxc.exe, check_scrape.js, and validate_fxo_d3dx.py.

### Known Issues

- Hardware MSAA must remain disabled in the game settings because it might conflicts with the deferred G-Buffer pipeline. Will implenment FXAA later.
- Only high-quality Shader Model 3.0 techniques are implemented. Medium and low LOD techniques are omitted. (you can simply uninstall the mod to get back to low quality, and this will NOT hinder multiplayer sync with installed players)
- Particle, laser, VFX, lighting, roughness, shadow bias, bloom, and tone mapping values are still undergoing live visual and HDR balance tuning in game.
- Vertex displacement distortion can occur on ocean waves when the camera moves very close to the water surface. Original game has this problem too and was more severe, this mod fixed as much as i can, but not yet completely solved this issue.
- Shadow map rendering currently tests the L16 format, which may need to fall back to R16F or R32F on some older drivers or hardware.
- The ambient occlusion channel in ObjectsPBR.FX is reserved and currently unused.
- Only vanilla Red Alert 3 version 1.12 is targeted. Uprising-exclusive engine features are not supported. However shaders from Uprising is implemented already.

### License and Attribution

Please read LICENSE before using this repository. Individual human developers may download, compile, run personally, fork, and submit pull requests on GitHub. Commercial use, redistribution outside GitHub forks, automated crawling or scraping, AI model training, and using automated coding agents to copy or rewrite this code are prohibited without prior written permission.

This project references publicly available Red Alert 3 and Command & Conquer 4 shader and SCRAPE materials owned by Electronic Arts Inc. strictly for non-commercial research and community modding. The bundled fxc.exe compiler is a Microsoft DirectX SDK tool subject to Microsoft's terms.

---

<a id="简体中文"></a>

## 简体中文

本项目在不修改游戏主程序的前提下，将命令与征服：红色警戒 3（Windows PC，1.12 原版）的不透明几何体渲染从前向渲染升级为延迟渲染。项目完全通过 SCRAPE 管线脚本与 Direct3D 9 HLSL 着色器实现四目标 G-Buffer、全屏延迟光照与局域点光源累加，同时保留原版水面、贴花、半透明、粒子、后处理与 HUD 的渲染顺序。

### 相对原版的改进

- 帧入口强制关闭硬件 MSAA，不透明几何体写入四目标 32 位 G-Buffer；每帧用全屏 Pass 将NDC深度线性化到引擎深度纹理，替代原版代价较高的几何体重绘。
- 模块化 Shader Model 3.0 着色器结构。HLSL/ 当前包含 80 个活跃 FX 着色器与 8 个公共头文件，涵盖延迟材质、特殊特效壳、地形车辙、贴花、天空、水面、粒子、激光、武器特效、描边、遮挡剪影、屏幕扭曲与后处理，并附带独立的四象限 G-Buffer 调试视图。
- 太阳、天空与社区 PBR 光照。主延迟光照 Pass 使用早期深度剔除、带掠射衰减的显式 N·H 太阳高光、程序化天空反射（可选通过 ENV_CUSTOM 启用自定义环境贴图）、区分地面与物体的过滤阴影偏移，以及集中的战争迷雾采样。ObjectsPBR.FX 为自定义资产提供 PBR 材质支持（粗糙度、金属度、可调法线强度、自发光、有序抖动透明）。
- 局域光与地形问题修复。物体、建筑、步兵与地形通过硬件模板位 bit 2 避免重复受光；修复了原版地形切线翻转与斜坡自阴影问题；地形点光源拆分为表面与覆盖层两遍，解决悬崖灯光穿模；车辙直接混合进 G-Buffer；水面地形反射改为双 Pass 深度预填。
- 天空、水面、水下、粒子与特效全面升级。Sky.FX 替代旧天空盒，支持远平面早期深度过渡与水面反射；海面使用零折射加法混合、重投影反射、独立菲涅尔与软阴影；粒子、激光、闪电、枪口火光、曳光弹、拖尾、雨滴、贴花、描边、遮挡剪影、扭曲物体以及隐身覆盖层均已升级至 Shader Model 3.0 并修复原版缺陷。
- 后处理管线更新。旧版六贴图 Bloom 替换为双层时序跨帧采样 Kawase Bloom，带柔和阈值与超亮增益；屏幕扭曲增加死区裁切，消除原版因UNORM精度问题的全屏偏移，增加热浪卷积模糊；最终合成统一处理 Bloom 叠加、连续可导函数的色调映射、过曝渐近压制、修正采样边缘的 3D LUT 调色。
- 3ds Max 预览着色器。MAX_PREVIEW/ 提供独立的前向预览着色器与公共头文件，兼容 3ds Max 9 与 3ds Max 2023。
- 自动化编译与校验脚本。双击 compile_and_pack_big.py（英文提示）或 compile_and_pack_big_zh.py（中文提示）即可自动扫描 HLSL/ 下的着色器、调用 fxc.exe 编译、通过 d3dx9_35.dll 按 RA3 1.12 精确 skip-constants 列表做运行时校验、在安装了 Node.js 时执行 SCRAPE 静态检查、打包 BIG4，并可选复制到 Mods 目录。

### 快速开始

如果只是体验，可以直接在 Releases 页面下载预编译包并放入红色警戒 3 的 Mods 文件夹。

如需自行从源码构建，双击仓库根目录的 compile_and_pack_big_zh.py（中文提示）或 compile_and_pack_big.py（英文提示）。所有确认项均输入 1 执行、0 跳过，直接回车使用默认值：

1. 扫描与编译（1 / 0）：自动发现 HLSL/ 中的所有 .FX/.fx 文件与 ingame.scrapeo。选 0 可跳过编译直接打包 COMPILED/ 中已有的 .fxo；选 1 时可先清理 COMPILED/，并按需输入空格分隔的额外预处理器宏（例如日冕天空盒适配的宏定义 ENV_CUSTOM ）不要带 /D 或 -D。
2. 打包 BIG4（1 / 0）：列出 COMPILED/ 下的 .fxo 与 .scrapeo，询问是否打包为 COMPILED/mrttestmod_1.0.big。
3. 本地安装（1 / 0）：询问是否将生成的 .big 复制到 我的文档\Red Alert 3\Mods\mrttestmod。不会创建或修改任何 .skudef 文件。

命令行非交互构建可运行 python compile_and_pack_big.py，常用参数包括 --compile-only、--skip-compile、--clean、-D MACRO、-y 、 --no-pause 。

环境要求：Windows、Python 3.10 及以上版本，以及 DirectX 最终用户运行库中的 d3dx9_35.dll。Node.js 仅在修改 ingame.scrapeo 且需要运行 tools/check_scrape.js 时才需要（未安装时脚本会自动跳过）。Mod 名称与版本可在 compile_and_pack_big.py 顶部修改（受引擎限制，Mod 名称请控制在 15 个 ASCII 字符以内）。

### 仓库内容

- ingame.scrapeo：每帧延迟渲染管线控制脚本。
- HLSL/：80 个活跃 FX 着色器与 8 个公共头文件。
- MAX_PREVIEW/：面向 3ds Max 9 与 2023 的 6 个独立预览 FX 着色器与 1 个公共头文件。
- compile_and_pack_big.py：英文交互及命令行编译、校验、打包与本地安装脚本。
- compile_and_pack_big_zh.py：调用 compile_and_pack_big.py 的中文交互启动脚本。
- tools/：内置 fxc.exe、check_scrape.js 与 validate_fxo_d3dx.py。

### 已知问题

- 必须保持硬件 MSAA 关闭，开启抗锯齿会与延迟 G-Buffer 管线冲突。尚未加入新的反锯齿方法，以后计划加入FXAA。
- 当前仅实现高画质 Shader Model 3.0 技术，暂不提供中低画质 LOD。
- 粒子、激光、特效、光照、粗糙度、阴影偏移、Bloom 与色调映射参数仍在实机目视与 HDR 平衡调优中，欢迎针对的反馈。
- 相机非常贴近水面时，海面立体波浪可能出现明显的顶点偏移畸变（这个问题原版更严重，已经一定程度修复，但还没彻底解决）
- 阴影贴图目前测试 L16 格式，在部分驱动或硬件上可能需要回退至 R16F 或 R32F。
- ObjectsPBR.FX 的环境光遮蔽通道目前保留未使用，以后计划加入全屏后处理的即时SSAO 以弥补大量移动物体无法烘焙AO的问题。
- 仅面向原版 1.12 （或许支持1.13）不支持起义时刻独占的引擎特性。


### 许可与致谢

使用本仓库前请阅读 LICENSE 文件。个人开发者可下载、自行编译运行、在 GitHub 上 Fork 并提交 Pull Request。未经事先书面许可，禁止商业使用、在 GitHub Fork 之外再分发、自动化抓取、AI 模型训练以及使用自动化编程代理复制或重写本代码。

本项目参考了 Electronic Arts Inc. 公开的红色警戒 3 与命令与征服 4 的着色器及 SCRAPE 资料，特别感谢社区贡献者 岚依 菠萝 双子 提供的大量针对引擎的前期研究与测试。

仅用于非商业研究与社区 Mod 开发。内置的 fxc.exe 属于 Microsoft DirectX SDK 工具，受微软相关条款约束。

