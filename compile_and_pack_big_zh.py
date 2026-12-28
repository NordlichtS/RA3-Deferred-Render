"""Chinese interactive launcher for compile_and_pack_big.py.

Imports the main build/pack script directly so future updates only need to be
made in compile_and_pack_big.py. Only the user-facing console prompts are
localized to Simplified Chinese.
"""

from __future__ import annotations

import compile_and_pack_big as builder

PROMPTS_ZH: dict[str, str] = {
    "confirm_suffix": "[1=执行 / 0=跳过，默认 {default}]",
    "confirm_invalid": "  请输入 1（执行）或 0（跳过）。",
    "compile_prompt": "是否现在重新编译 Shader 并校验 SCRAPEO？",
    "clean_prompt": "编译前是否清理 COMPILED/ 中已有的 {count} 个文件？",
    "cli_macros": "命令行传入的额外宏：{macros}",
    "macro_prompt": "需要为所有 Shader 额外 #define 的 MACRO（仅用空格分隔，例如 ENV_CUSTOM，直接回车不添加）：",
    "macro_invalid": "  [输入无效] {error}",
    "macro_err_sep": "仅允许使用空格分隔（禁止制表符或换行）。",
    "macro_err_comma": "仅允许使用空格分隔宏（禁止使用逗号或分号）。",
    "macro_err_prefix": "无效的宏 '{tok}'：请不要带 /D 或 -D 前缀。",
    "macro_err_format": "无效的宏 '{tok}'：格式应为 NAME 或 NAME=VALUE。",
    "pack_prompt": "\n是否将以上 {count} 个文件打包为 COMPILED/{big_filename}？",
    "copy_prompt": "\n是否将 {big_filename} 复制安装到 {install_dir}？",
    "exit_pause": "\n按回车键退出...",
}


if __name__ == "__main__":
    raise SystemExit(builder.main(prompts=PROMPTS_ZH))
