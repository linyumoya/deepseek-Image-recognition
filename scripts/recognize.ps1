# 图片识别总入口 — 云端 GLM-4V-Flash 优先，限流重试 5 次后降级本地 OCR
#
# 用法:
#   powershell -File recognize.ps1 -Image <图片路径>                       # 看图描述（云端优先）
#   powershell -File recognize.ps1 -Image <图片路径> -Mode ocr             # 提取文字（云端优先）
#   powershell -File recognize.ps1 -Image <图片路径> -Question "图里有什么动物"
#   powershell -File recognize.ps1 -Image <图片路径> -Engine local -Mode ocr   # 强制只本地（完全离线/不限流）
#   powershell -File recognize.ps1 -Image <图片路径> -Engine cloud -Mode ocr   # 强制只云端（失败不降级）
#   powershell -File recognize.ps1 -Image <图片路径> -Model glm-4.6v       # 云端用付费版（按量计费，基本不限流）
#   powershell -File recognize.ps1 -Url <图片链接> "图里是什么"             # 网络图片（仅云端）
#   powershell -File recognize.ps1 -Image x.png -Key <KEY>                 # 临时指定 Key（或用环境变量 ZHIPU_API_KEY）
#
# 引擎说明:
#   cloud  = 智谱 GLM-4V-Flash（免费）：能理解语义/描述画面/提取文字；429/5xx/网络错误自动重试 5 次
#   local  = Windows 自带 OCR：免费、离线、不限流（仅文字提取）
#   auto   = 默认。所有任务云端优先；云端重试 5 次仍失败才降级本地 OCR。
#            描述任务降级时本地只能给文字（无语义理解），会明确标注。
#
# 配置: 环境变量 ZHIPU_API_KEY（智谱开放平台 https://open.bigmodel.cn 获取），或用 -Key 参数。

param(
  [string]$Image = "",
  [string]$Url = "",
  [string]$Mode = "auto",       # auto | describe | ocr
  [string]$Engine = "auto",     # auto | local | cloud
  [string]$Question = "",
  [string]$Model = "glm-4v-flash",  # 免费版；切 glm-4.6v 用付费版（基本不限流）
  [int]$MaxTokens = 1024,           # glm-4v-flash 上限 1024；glm-4.6v 可用 2048
  [string]$Language = "",           # 本地 OCR 语言，留空自动
  [string]$Key = ""                 # 临时 API Key；优先于环境变量 ZHIPU_API_KEY
)

$ErrorActionPreference = "Stop"
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$RetryTimes = 5   # 云端可重试错误（429/5xx/网络错误）的最大重试次数

# 参数校验
if (-not $Url -and -not $Image) {
  Write-Error "请指定 -Image <图片路径> 或 -Url <图片链接>"
  exit 1
}
if ($Url -and $Engine -eq "local") {
  Write-Error "网络图片无法使用本地 OCR，请去掉 -Engine local 或用 -Engine auto/cloud"
  exit 1
}
if ($Image -and -not (Test-Path $Image)) {
  Write-Error "文件不存在: $Image"
  exit 1
}
if ($Mode -eq "auto") { $Mode = "describe" }

$ApiKey = if ($Key) { $Key } elseif ($env:ZHIPU_API_KEY) { $env:ZHIPU_API_KEY } else { "" }

# ---------- 本地 OCR（Windows 自带，不限流） ----------
# 返回识别文字；失败（文件损坏/无法解码/引擎不可用）时抛出错误信息
function Invoke-LocalOcr([string]$imgPath) {
  $out = & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $ScriptDir "ocr-windows.ps1") -Image $imgPath $(if ($Language) { @("-Language", $Language) } else { @() }) 2>&1
  $code = $LASTEXITCODE
  $lines = @($out | ForEach-Object { if ($_ -is [string]) { $_ } })
  if ($code -ne 0) {
    $err = ($lines | Where-Object { $_ -notmatch "^\[本地OCR\]" }) -join "`n"
    throw $(if ($err) { $err } else { "本地OCR失败（退出码 $code）" })
  }
  $text = ($lines | Where-Object { $_ -and $_ -notmatch "^\[本地OCR\]" }) -join "`n"
  return $text
}

# ---------- 云端 GLM 视觉模型 ----------
# 仅对可重试错误（429/5xx/网络错误）重试；4xx 参数错误立即失败
function Invoke-CloudVision([string]$imgUrl, [string]$prompt) {
  if (-not $ApiKey) {
    throw "缺少 API Key：请设置环境变量 ZHIPU_API_KEY（https://open.bigmodel.cn 获取），或用 -Key 参数"
  }
  $body = @{
    model = $Model
    messages = @(@{
      role = "user"
      content = @(
        @{ type = "image_url"; image_url = @{ url = $imgUrl } },
        @{ type = "text"; text = $prompt }
      )
    })
    stream = $false
    max_tokens = $MaxTokens
  } | ConvertTo-Json -Depth 10

  $lastErr = $null
  for ($attempt = 1; $attempt -le $RetryTimes; $attempt++) {
    try {
      $resp = Invoke-RestMethod -Uri "https://open.bigmodel.cn/api/paas/v4/chat/completions" -Method Post `
        -Headers @{ "Authorization" = "Bearer $ApiKey" } `
        -ContentType "application/json; charset=utf-8" `
        -Body ([Text.Encoding]::UTF8.GetBytes($body)) -TimeoutSec 120
      return $resp.choices[0].message.content
    } catch {
      $lastErr = $_.Exception.Message
      $status = $null
      try { $status = [int]$_.Exception.Response.StatusCode } catch {}
      $retryable = ($status -eq 429 -or ($status -ge 500 -and $status -le 599) -or $null -eq $status)
      if ($retryable -and $attempt -lt $RetryTimes) {
        Write-Warning "云端限流或出错($lastErr)，$($attempt * 3) 秒后重试（$attempt/$RetryTimes）..."
        Start-Sleep -Seconds ($attempt * 3)
      } else {
        throw "云端识图失败: $lastErr"
      }
    }
  }
  throw "云端识图失败: $lastErr"
}

function ConvertTo-DataUri([string]$imgPath) {
  if (-not (Test-Path $imgPath)) { throw "文件不存在: $imgPath" }
  $full = (Resolve-Path $imgPath).Path
  $b64 = [Convert]::ToBase64String([IO.File]::ReadAllBytes($full))
  $ext = [IO.Path]::GetExtension($full).TrimStart(".").ToLower()
  $mime = @{ jpg = "jpeg"; jpeg = "jpeg"; png = "png"; gif = "gif"; webp = "webp"; bmp = "bmp" }
  $m = if ($mime.ContainsKey($ext)) { $mime[$ext] } else { "jpeg" }
  return "data:image/$m;base64,$b64"
}

# ---------- 主流程 ----------
$isOcrTask = ($Mode -eq "ocr")
$canFallbackLocal = ($Engine -ne "cloud" -and -not $Url)

# 强制本地模式
if ($Engine -eq "local" -and -not $Url) {
  try {
    $localText = Invoke-LocalOcr $Image
    if ($localText) {
      Write-Output "[引擎: 本地OCR(不限流)]"
      Write-Output $localText
    } else {
      Write-Output "[本地OCR] 未识别到文字（强制本地模式，不降级云端）"
    }
  } catch {
    Write-Error "本地OCR失败: $($_.Exception.Message)"
    exit 1
  }
  exit 0
}

# 云端优先
$prompt = if ($isOcrTask) {
  "请识别并提取图片中的所有文字，逐行逐段输出，保持原有排版和顺序。只输出图片中的文字本身，不要添加任何解释或评论。"
} elseif ($Question) {
  $Question
} else {
  "请用中文详细描述这张图片的内容：画面里有什么、文字内容、布局、颜色等，尽量完整。"
}
if ($Question -and $isOcrTask) { $prompt = $prompt + "`n另外：$Question" }

$imgUrl = if ($Url) { $Url } else { ConvertTo-DataUri $Image }
try {
  $cloudText = Invoke-CloudVision $imgUrl $prompt
  Write-Output "[引擎: 云端GLM($Model)]"
  Write-Output $cloudText
} catch {
  $err = $_.Exception.Message
  if (-not $canFallbackLocal) {
    Write-Error "$err（强制云端模式，不降级）"
    exit 1
  }
  # 云端重试仍失败 → 降级本地 OCR
  Write-Warning "云端不可用（$err），降级到本地 OCR..."
  try {
    $localText = Invoke-LocalOcr $Image
  } catch {
    Write-Error "云端识图失败且本地 OCR 出错: $err / $($_.Exception.Message)"
    exit 1
  }
  if ($localText) {
    if ($isOcrTask) {
      Write-Output "[引擎: 云端失败→本地OCR]"
    } else {
      Write-Output "[引擎: 云端失败→本地OCR(仅文字，无法语义描述)]"
    }
    Write-Output $localText
  } else {
    Write-Error "云端识图失败且本地 OCR 也无结果: $err"
    exit 1
  }
}
