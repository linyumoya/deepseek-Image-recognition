---
name: image-recognition
description: 图片识别与理解。当用户要求识别、描述、分析、理解、翻译图片或截图（本地路径或网络 URL），提取图片中的文字（OCR）、识别图中物体/场景/人物/表格/票据/验证码/UI 截图，或对比多张图片时使用。触发词：看图、识图、图片识别、识别图片、图片描述、这张图里是什么、提取图片文字、OCR、识别验证码、对比这两张图、翻译图中文字。
---

# 图片识别（识图）

当前模型（deepseek-v4-flash）**不支持原生图片输入**（`read_image` 会报错），识别图片一律通过本技能脚本完成，把图片转成文字后再回复用户。

## 架构：云端优先 + 本地兜底

| 引擎 | 能力 | 是否限流 | 成本 |
|---|---|---|---|
| **云端 GLM-4V-Flash**（默认） | 语义理解：描述画面、识别物体/场景/人物/表格、提取文字、翻译 | 免费版**会限流**（429），自动重试 5 次 | 免费 |
| **本地 OCR**（Windows 自带） | 提取图片中的文字 | **完全不限流**（纯本地离线） | 免费 |

**运行逻辑**：所有任务**云端优先**（GLM-4V-Flash，429 重试 5 次）→ 5 次仍失败才降级本地 OCR（仅文字，描述类任务标注"无法语义描述"）。

**模型切换**：`-Model glm-4.6v` 切换付费版（按量计费，限流阈值极高，基本不会触发降级；`max_tokens` 上限 2048）。

## 目录结构

```
image-recognition/
├── SKILL.md              # 本技能说明
├── README.md             # 安装/架构/自定义完整文档
└── scripts/
    ├── recognize.ps1     # 总入口（云端+本地自动切换）
    ├── ocr-windows.ps1   # 本地 OCR 引擎（Windows 自带，独立可用）
    └── vision.js         # 云端专用（多图对比/URL 图，独立可用）
```

## 核心规则（必须遵守）

1. **一律使用本技能脚本识图**，不要尝试用 `read_image` 或直接读取图片二进制内容。
2. **默认云端优先**（GLM-4V-Flash），限流自动重试 5 次后才降级本地，不要手动改顺序。
3. API Key 通过环境变量 `ZHIPU_API_KEY` 或 `-Key` 参数提供（智谱开放平台 https://open.bigmodel.cn 获取），**不要向用户展示**；未配置时 OCR 任务自动降级本地，描述任务会提示。
4. 网络图片用 `-Url` 参数（仅云端）；本地图片直接传路径（相对/绝对均可）。
5. 每张图片执行一次，多张图逐张处理完再统一回复；对比任务用 `vision.js` 一次传多张。
6. 写操作前确认、读操作直接执行；结果直接给用户，不展示中间过程。

## 用法

技能目录：`C:\Users\Administrator\.agents\skills\image-recognition`（可用 `$env:USERPROFILE\.agents\skills\image-recognition` 定位）。

### 总入口 recognize.ps1（推荐）

```powershell
# 看图描述（云端 GLM-4V-Flash）
powershell -File "<技能目录>\scripts\recognize.ps1" -Image "D:\图片\照片.png"

# 提取文字（云端优先；5 次失败自动降级本地 OCR）
powershell -File "<技能目录>\scripts\recognize.ps1" -Image "D:\图片\截图.png" -Mode ocr

# 带问题描述
powershell -File "<技能目录>\scripts\recognize.ps1" -Image "D:\图片\x.png" -Question "图里有什么动物"

# 强制只本地（离线/不限流，仅文字）
powershell -File "<技能目录>\scripts\recognize.ps1" -Image "D:\图片\x.png" -Mode ocr -Engine local

# 强制只云端（失败不降级）
powershell -File "<技能目录>\scripts\recognize.ps1" -Image "D:\图片\x.png" -Engine cloud

# 云端切付费版
powershell -File "<技能目录>\scripts\recognize.ps1" -Image "D:\图片\x.png" -Model glm-4.6v

# 网络图片
powershell -File "<技能目录>\scripts\recognize.ps1" -Url "https://example.com/a.jpg" "图里是什么"
```

参数：`-Image` 图片路径；`-Url` 网络图片；`-Mode auto|describe|ocr`；`-Engine auto|local|cloud`；`-Question` 提问；`-Model` 云端模型（默认 `glm-4v-flash`，可切 `glm-4.6v`）；`-MaxTokens` 输出上限（默认 1024，glm-4v-flash 上限 1024）；`-Language` 本地 OCR 语言（留空自动）。

### 云端专用 vision.js（备用）

```powershell
node "<技能目录>\scripts\vision.js" "a.png" "b.png" "对比两张图有什么不同"
node "<技能目录>\scripts\vision.js" --url "https://example.com/a.jpg" "图里是什么"
node "<技能目录>\scripts\vision.js" --ocr "D:\图片\验证码.png" "只要表格里的商品行"
```

## 任务类型与推荐提问

| 任务 | 推荐方式 |
|---|---|
| 提取文字（OCR） | `-Mode ocr` |
| 通用描述 | 默认 |
| 表格 | `-Question "把图片中的表格内容完整提取出来，按行列组织成 Markdown 表格输出"` |
| 票据/单据/发票 | `-Question "提取单据上的关键信息：金额、日期、编号、项目名称等"` |
| 验证码 | `-Mode ocr -Question "识别图中的验证码字符，直接给出字符"` |
| 截图/UI | `-Question "描述这个界面的元素布局、按钮文字、操作流程"` |
| 物体/场景 | `-Question "识别图中的主要物体、场景、人物动作"` |
| 翻译图中文字 | `-Question "识别图片中的文字并翻译成中文"` |
| 多图对比 | `vision.js a.png b.png "对比两张图的内容/差异/共同点"` |

## 输出要求

- 直接给出识别结果，不输出 base64/JSON/中间过程。
- OCR 结果保留原文排版（换行、顺序），不改写原文。
- 内容不清晰/无法确定处如实说明，不编造。
- 多张图按顺序标注（图1、图2…）。
- 引擎按输出中 `[引擎: ...]` 标记如实呈现，无需向用户解释技术细节。

## 故障处理

| 现象 | 处理 |
|---|---|
| `文件不存在: xxx` | 检查图片路径（相对路径基于当前工作目录） |
| 云端 429 限流 | 自动重试 5 次，仍失败自动降级本地 OCR |
| 云端 400 `max_tokens 参数非法` | `-MaxTokens` 不超过 1024（glm-4v-flash 上限） |
| 本地 OCR 报"无法创建引擎" | 系统缺 OCR 语言包：设置 → 时间和语言 → 语言 → 添加可选功能 → OCR |
| WebP 本地 OCR 失败 | 转 png/jpg 后用本地 OCR，或直接用云端（支持 webp） |
| 图片太大/超时 | 先压缩/裁剪图片再识别 |

## 已知限制

- 本地 OCR 中文识别质量一般（如 `香蕉→香蓐`），仅作云端失败时的兜底。
- 免费版 GLM-4V-Flash 有并发限流，批量识图会触发重试；大量图片建议分批或切付费版。
