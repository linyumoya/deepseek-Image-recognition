# 本地 OCR 引擎 — 调用 Windows 自带 OCR（Windows.Media.Ocr）
# 完全本地运行：免费、离线、不限流。支持 png/jpg/gif/bmp/tiff（WebP 请先转格式）。
#
# 用法:
#   pwsh -File ocr-windows.ps1 -Image <图片路径>
#   pwsh -File ocr-windows.ps1 -Image <图片路径> -Language zh-Hans-CN
#
# 依赖: Windows 10/11 自带 OCR 语言包；无需任何安装。

param(
  [Parameter(Mandatory = $true)][string]$Image,
  [string]$Language = ""   # 留空使用系统语言（中文系统默认中文 OCR）
)

$ErrorActionPreference = "Stop"

if (-not (Test-Path $Image)) {
  Write-Error "文件不存在: $Image"
  exit 1
}
$full = (Resolve-Path $Image).Path

try {
  # 加载 WinRT 支持程序集与类型
  Add-Type -AssemblyName System.Runtime.WindowsRuntime
  [Windows.Storage.StorageFile, Windows.Storage, ContentType = WindowsRuntime] | Out-Null
  [Windows.Media.Ocr.OcrEngine, Windows.Foundation, ContentType = WindowsRuntime] | Out-Null
  [Windows.Graphics.Imaging.BitmapDecoder, Windows.Graphics, ContentType = WindowsRuntime] | Out-Null
  [Windows.Storage.Streams.RandomAccessStream, Windows.Storage.Streams, ContentType = WindowsRuntime] | Out-Null
  [Windows.Globalization.Language, Windows.Globalization, ContentType = WindowsRuntime] | Out-Null

  # AsTask 适配：把 WinRT 异步操作转成 .NET Task
  $asTaskGeneric = ([System.WindowsRuntimeSystemExtensions].GetMethods() |
    Where-Object { $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and
      $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' })[0]

  function Await($op, $resultType) {
    $asTask = $asTaskGeneric.MakeGenericMethod($resultType)
    $task = $asTask.Invoke($null, @($op))
    $task.Wait(-1) | Out-Null
    return $task.Result
  }

  $file = Await ([Windows.Storage.StorageFile]::GetFileFromPathAsync($full)) ([Windows.Storage.StorageFile])
  $stream = Await ($file.OpenAsync([Windows.Storage.FileAccessMode]::Read)) ([Windows.Storage.Streams.IRandomAccessStream])
  $decoder = Await ([Windows.Graphics.Imaging.BitmapDecoder]::CreateAsync($stream)) ([Windows.Graphics.Imaging.BitmapDecoder])
  $bitmap = Await ($decoder.GetSoftwareBitmapAsync()) ([Windows.Graphics.Imaging.SoftwareBitmap])

  if ($Language) {
    $lang = New-Object Windows.Globalization.Language($Language)
    $engine = [Windows.Media.Ocr.OcrEngine]::TryCreateFromLanguage($lang)
  } else {
    $engine = [Windows.Media.Ocr.OcrEngine]::TryCreateFromUserProfileLanguages()
  }
  if (-not $engine) {
    Write-Error "无法创建 OCR 引擎：系统未安装 OCR 语言包（设置 → 时间和语言 → 语言 → 添加可选功能 → OCR）"
    exit 1
  }

  $result = Await ($engine.RecognizeAsync($bitmap)) ([Windows.Media.Ocr.OcrResult])
  if ($result -and $result.Lines -and $result.Lines.Count -gt 0) {
    ($result.Lines | ForEach-Object { $_.Text }) -join "`n"
  } else {
    Write-Output "[本地OCR] 未识别到文字"
  }
} catch {
  Write-Error "本地OCR失败: $($_.Exception.Message)"
  exit 1
}
