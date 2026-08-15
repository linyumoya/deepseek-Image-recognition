# DeepSeek Image Recognition

给 DSH（DeepSeek Harness）代理提供图片识别能力的技能包：**云端 GLM-4V-Flash 优先 + Windows 本地 OCR 兜底**，自动切换、限流自动重试、无需安装任何第三方依赖。

> 背景：部分代理模型（如 deepseek-v4-flash）不支持原生图片输入。本技能通过视觉模型 API / 本地 OCR 把图片转成文字，让代理"看懂"图片。

## ✨ 特性

- 🖼️ **双引擎自动切换**：云端 GLM-4V-Flash（语义理解）优先，失败自动降级 Windows 本地 OCR（纯离线）
- 🔄 **限流自动重试**：429/5xx/网络错误重试 5 次（间隔递增），4xx 参数错误立即失败不浪费时间
- 🌐 **支持网络图片**：`-Url` 直接识别网络链接图片
- 📋 **OCR 模式**：提取图片文字（中文效果好），可附加自定义问题
- 🔀 **多图对比**：`vision.js` 一次传入多张图对比
- 🔑 **Key 安全**：仅从环境变量 `ZHIPU_API_KEY` 或 `-Key` 参数读取，代码内无硬编码密钥
- 🪶 **零依赖**：仅需 Node.js / Windows 自带 OCR，无需 npm install

## 📦 目录结构

```
image-recognition/
├── SKILL.md              # DSH 技能说明（自动注册用）
├── README.md             # 本文档
└── scripts/
    ├── recognize.ps1     # 总入口：云端+本地自动切换（推荐）
    ├── ocr-windows.ps1   # 本地 OCR 引擎（Windows 10/11 自带，独立可用）
    └── vision.js         # 云端专用：多图对比/URL 图（独立可用）
```

## 🚀 安装

### 作为 DSH Skill 使用（推荐）

1. 克隆或下载本仓库：
   ```powershell
   git clone https://github.com/linyumoya/deepseek-Image-recognition.git
   ```
2. 把 `image-recognition` 文件夹放入 DSH 技能目录：
   ```
   %USERPROFILE%\.agents\skills\image-recognition
   ```
3. 重启 DSH 会话（或新建会话），技能自动出现在技能目录中。

### 独立使用

不需要 DSH，直接运行脚本即可（见下方用法）。

## 🔑 配置 API Key

云端识别（GLM-4V-Flash）需要一个智谱开放平台 Key：

1. 注册/登录 [智谱开放平台](https://open.bigmodel.cn)（GLM-4V-Flash 免费）
2. 创建 API Key
3. 设置环境变量（永久生效）：
   ```powershell
   [Environment]::SetEnvironmentVariable("ZHIPU_API_KEY", "你的key", "User")
   ```
   或临时使用：
   ```powershell
   $env:ZHIPU_API_KEY = "你的key"
   ```
   也可以不设环境变量，运行时传 `-Key 你的key`（不推荐，会留在命令历史中）。

> 未配置 Key 时：描述类任务会提示缺少 Key；OCR 任务自动降级本地 OCR（无需 Key）。

## 📖 用法

### 总入口 recognize.ps1（推荐）

```powershell
# 看图描述（云端 GLM-4V-Flash，限流自动重试 5 次）
powershell -File scripts\recognize.ps1 -Image "D:\图片\照片.png"

# 提取文字（云端优先；失败自动降级本地 OCR）
powershell -File scripts\recognize.ps1 -Image "D:\图片\截图.png" -Mode ocr

# 带问题描述
powershell -File scripts\recognize.ps1 -Image "D:\图片\x.png" -Question "图里有什么动物"

# 强制只用本地 OCR（离线/不限流，仅文字）
powershell -File scripts\recognize.ps1 -Image "D:\图片\x.png" -Mode ocr -Engine local

# 强制只用云端（失败不降级）
powershell -File scripts\recognize.ps1 -Image "D:\图片\x.png" -Engine cloud

# 云端切付费版（按量计费，基本不限流）
powershell -File scripts\recognize.ps1 -Image "D:\图片\x.png" -Model glm-4.6v

# 网络图片（仅云端）
powershell -File scripts\recognize.ps1 -Url "https://example.com/a.jpg" "图里是什么"

# 临时指定 Key
powershell -File scripts\recognize.ps1 -Image "x.png" -Key "你的key"
```

#### 参数一览

| 参数 | 说明 | 默认值 |
|---|---|---|
| `-Image` | 本地图片路径（相对/绝对） | 空 |
| `-Url` | 网络图片链接（仅云端） | 空 |
| `-Mode` | `auto` / `describe`（描述）/ `ocr`（提取文字） | `auto` |
| `-Engine` | `auto`（云端优先+本地兜底）/ `local`（纯本地）/ `cloud`（纯云端） | `auto` |
| `-Question` | 自定义提问 | 空 |
| `-Model` | 云端模型：`glm-4v-flash`（免费）/ `glm-4.6v`（付费） | `glm-4v-flash` |
| `-MaxTokens` | 输出上限（glm-4v-flash 上限 1024，glm-4.6v 可用 2048） | `1024` |
| `-Language` | 本地 OCR 语言（留空跟随系统，如 `zh-Hans-CN`） | 空 |
| `-Key` | 临时 API Key（优先于环境变量） | 空 |

### 云端专用 vision.js（多图对比 / URL）

```powershell
# 多图对比
node scripts\vision.js "a.png" "b.png" "对比两张图有什么不同"

# 网络图片
node scripts\vision.js --url "https://example.com/a.jpg" "图里是什么"

# OCR + 自定义问题
node scripts\vision.js --ocr "D:\图片\验证码.png" "只要表格里的商品行"
```

### 本地 OCR 独立使用（无需 Key、完全离线）

```powershell
powershell -File scripts\ocr-windows.ps1 -Image "D:\图片\截图.png"
```

## 🏗️ 架构

```
用户图片
   │
   ▼
recognize.ps1（总入口）
   │
   ├─ 云端优先: GLM-4V-Flash（智谱视觉模型）
   │     ├─ 语义理解: 描述/识别物体/表格/翻译
   │     ├─ OCR: 文字提取（中文零错字）
   │     └─ 429/5xx/网络错误 → 重试 5 次（3s/6s/9s/12s/15s）
   │
   └─ 仍失败 → 降级本地 OCR（ocr-windows.ps1）
         └─ Windows.Media.Ocr：免费、离线、不限流（仅文字，中文质量一般）
```

## 🧪 测试

```powershell
# 1. 生成测试图（中文表格）
powershell -Command "Add-Type -AssemblyName System.Drawing; $b=New-Object System.Drawing.Bitmap(900,500); $g=[System.Drawing.Graphics]::FromImage($b); $g.Clear([System.Drawing.Color]::White); $f=New-Object System.Drawing.Font('Microsoft YaHei',28); $g.DrawString('订单明细 - 测试', $f, [System.Drawing.Brushes]::Black, 40, 30); $b.Save('test.png')"

# 2. 云端描述
powershell -File scripts\recognize.ps1 -Image "test.png"

# 3. OCR
powershell -File scripts\recognize.ps1 -Image "test.png" -Mode ocr

# 4. 本地 OCR（无 Key 也能跑）
powershell -File scripts\recognize.ps1 -Image "test.png" -Mode ocr -Engine local
```

## ⚠️ 已知限制

- 本地 OCR 中文识别质量一般（如 `香蕉→香蓐`），仅作云端失败时的兜底
- 免费版 GLM-4V-Flash 有并发限流，批量识图会触发重试；大量图片建议分批或切付费版 `glm-4.6v`
- 本地 OCR 不支持 WebP（需转 png/jpg）；云端支持
- 本地 OCR 依赖 Windows 10/11 及系统 OCR 语言包（设置 → 时间和语言 → 语言 → 添加可选功能 → OCR）

## 📄 License

MIT
