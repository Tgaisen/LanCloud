# LanCloud 代理统一入口
#
# 设计要点（改动前先读）：
#   1. 自己裁剪输出，只打印结论 + 末尾几行。这样调用方不需要 `| Select-Object -Last N`，
#      命令字符串因此永久稳定 —— ~/.codex/rules/default.rules 里的免批准规则就按这些
#      字符串整串匹配，命令一变就得加规则，规则文件会重新膨胀。
#   2. 一律带 --no-pub：隐式 pub get 又慢又需要联网，沙箱内会直接失败。
#      唯一例外是 Android release 的 --config-only 平台注册刷新；实际构建仍 no-pub。
#   3. 动词是固定白名单。新增动词必须同时在 rules 文件里加一条，否则会弹批准。
#   4. build-* 只做原始编译；package-* 生成可分发产物并写入 outputs。
#   5. --live 是可选实时输出模式；默认仍缓存并只打印结论与末尾，避免日志膨胀。
#
# 用法：tools\agent.cmd <动词> [参数...]
#   analyze [文件...]   有未提交改动就只分析这些文件，否则全量（冷缓存约 1 分钟）
#   test    [文件...] [--full]
#                       推断受影响测试；无关非 Dart 改动跳过，--full 强制全量
#                       全量参考 4–8 分钟，默认 4 路并发
#   coverage [文件...] 生成 coverage\lcov.info；全量参考 6–8 分钟，默认 4 路并发
#   LANCLOUD_TEST_CONCURRENCY 可覆盖 test / coverage 并发数（正整数）
#   golden-update      更新 test\golden 下的 golden 基准图
#   integration-test [设备] 运行 integration_test，默认 Windows 桌面（约 1–3 分钟）
#   format  [目录...]   格式化 Dart 代码，默认 lib test integration_test tool
#   gen-l10n           生成本地化代码
#   pub-get             pub get（需要联网，会被沙箱拦，属预期）
#   build-android [参数] 默认 --debug 并拆 ABI；构建可能数分钟
#   build-windows [参数] 直接编译 Windows 应用，默认 --debug；可能数分钟
#   package-android     正式拆 ABI 构建并校验 release 签名；可能数分钟
#   package-windows     正式构建 Windows x64 便携版；可能数分钟
#   install-build-android   把 build 目录中匹配设备 ABI 的 APK 装到设备
#   install-package-android 把 outputs 中匹配设备 ABI 的 APK 装到设备
#   logcat              拉最近 500 行并筛 flutter 相关
#   devices / doctor / emulators / run ...   透传给 flutter
#   --live              附加到长任务后实时输出原生命令日志

param(
  [Parameter(Position = 0)][string]$Verb = 'help',
  [Parameter(ValueFromRemainingArguments = $true)][string[]]$Rest
)

# PowerShell 的 -File 模式会把 `--debug` 绑定成脚本公共参数，而不是放进
# ValueFromRemainingArguments。这里显式还原，避免 Flutter 命令静默改用 release。
if ($PSBoundParameters.ContainsKey('Debug') -and $Rest -notcontains '--debug') {
  $Rest = @($Rest) + @('--debug')
}
$liveOutput = @($Rest | Where-Object { $_ -eq '--live' }).Count -gt 0
$Rest = @($Rest | Where-Object { $_ -ne '--live' })

$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }

$tools   = $PSScriptRoot
$root    = Split-Path -Parent $tools
Import-Module (Join-Path $tools 'toolchain.psm1') -Force
$toolchain = Get-LanCloudToolchain
$flutter = $toolchain.Flutter
$dart = $toolchain.Dart
$adb = $toolchain.Adb
$powershell = (Get-Process -Id $PID).Path
$ErrorActionPreference = 'Continue'
$script:ExitCode = 0
$script:LiveOutput = $liveOutput

function Write-AgentOutputLine {
  param(
    [object]$Value,
    [System.Collections.Generic.List[string]]$Lines,
    [switch]$Live
  )
  $text =
    if ($Value -is [System.Management.Automation.ErrorRecord]) {
      $Value.Exception.Message
    } else {
      [string]$Value
    }
  foreach ($line in ($text -split "\r?\n")) {
    if ($line -notmatch '\S') { continue }
    $Lines.Add($line)
    if (!$Live) { continue }
    Write-Output $line
  }
}

function Invoke-Flutter {
  param(
    [string[]]$FlutterArgs,
    [int]$Tail = 15,
    [int]$FailureTail = 160,
    [switch]$OnlyIssues,
    [switch]$FailureDetails,
    [System.Collections.Generic.List[string]]$OutputLines
  )
  $lines = $null
  if ($null -ne $OutputLines) {
    $lines = $OutputLines
  } else {
    $lines = New-Object System.Collections.Generic.List[string]
  }
  & $flutter @FlutterArgs 2>&1 |
    ForEach-Object {
      Write-AgentOutputLine `
        -Value $_ `
        -Lines $lines `
        -Live:$script:LiveOutput
    }
  $script:ExitCode = $LASTEXITCODE
  if ($OnlyIssues -and !$script:LiveOutput) {
    $hits = $lines | Where-Object {
      $_ -match '(error|warning|info)\s+(?:\u2022|-)\s+'
    }
    if ($hits) { $hits | Select-Object -First 300 | ForEach-Object { $_.Trim() } }
  }
  if ($script:ExitCode -ne 0 -and $FailureDetails -and !$script:LiveOutput) {
    $lineArray = @($lines)
    $indexes = New-Object System.Collections.Generic.List[int]
    $pattern = '(^e:\s|error:|FAILURE:|What went wrong|Execution failed|Caused by:|Unresolved reference|Compilation error|Exception:|Could not (resolve|find)|BUILD FAILED)'
    for ($i = 0; $i -lt $lineArray.Count; $i++) {
      if ($lineArray[$i] -notmatch $pattern) { continue }
      $from = [Math]::Max(0, $i - 2)
      $to = [Math]::Min($lineArray.Count - 1, $i + 6)
      for ($j = $from; $j -le $to; $j++) {
        if ($indexes -notcontains $j) { $indexes.Add($j) }
      }
    }
    if ($indexes.Count -gt 0) {
      Write-Output '---- failure details ----'
      $indexes.Sort()
      foreach ($index in $indexes) { $lineArray[$index] }
    }
  }
  $effectiveTail =
    if ($script:ExitCode -ne 0 -and $FailureDetails) {
      [Math]::Max($Tail, $FailureTail)
    } else {
      $Tail
    }
  if (!$script:LiveOutput) {
    $lines | Select-Object -Last $effectiveTail
  }
  Write-Output "---- exit=$($script:ExitCode)"
}

function Invoke-Dart {
  param(
    [string[]]$DartArgs,
    [int]$Tail = 12
  )
  $lines = New-Object System.Collections.Generic.List[string]
  & $dart @DartArgs 2>&1 |
    ForEach-Object {
      Write-AgentOutputLine `
        -Value $_ `
        -Lines $lines `
        -Live:$script:LiveOutput
    }
  $script:ExitCode = $LASTEXITCODE
  if (!$script:LiveOutput) {
    $lines | Select-Object -Last $Tail
  }
  Write-Output "---- exit=$($script:ExitCode)"
}

function Invoke-ProjectScript {
  param(
    [string]$Path,
    [string[]]$ScriptArgs,
    [int]$Tail = 160
  )
  if (!(Test-Path -LiteralPath $Path)) {
    Write-Output "找不到脚本：$Path"
    $script:ExitCode = 1
    return
  }
  $lines = New-Object System.Collections.Generic.List[string]
  & $powershell -NoProfile -ExecutionPolicy Bypass -File $Path @ScriptArgs 2>&1 |
    ForEach-Object {
      Write-AgentOutputLine `
        -Value $_ `
        -Lines $lines `
        -Live:$script:LiveOutput
    }
  $script:ExitCode = $LASTEXITCODE
  if (!$script:LiveOutput) {
    $lines | Select-Object -Last $Tail
  }
  Write-Output "---- exit=$($script:ExitCode)"
}

function Get-DirtyPaths {
  $raw = & git -C $root status --porcelain --untracked-files=all 2>$null
  $paths = foreach ($l in $raw) {
    if ($null -eq $l -or $l.Length -lt 4) { continue }
    $p = $l.Substring(3).Trim() -replace '^.* -> ', ''
    if ($p) { $p -replace '\\', '/' }
  }
  @($paths | Select-Object -Unique)
}

function Get-DirtyDart {
  @(Get-DirtyPaths | Where-Object { $_ -match '^(lib|test)/.+\.dart$' })
}

function Get-FullTestReasons {
  param([string[]]$Dirty)
  $reasons = New-Object System.Collections.Generic.List[string]
  foreach ($d in @($Dirty)) {
    if ([string]::IsNullOrWhiteSpace($d)) { continue }
    if ($d -match '^test/.+\.dart$') { continue }
    if ($d -in @(
        'pubspec.yaml',
        'pubspec.lock',
        'pubspec_overrides.yaml',
        'l10n.yaml',
        'dart_test.yaml'
      )) {
      $reasons.Add('依赖或测试配置变更')
      continue
    }
    if ($d -match '^lib/.+\.arb$') {
      $reasons.Add('本地化文案变更')
      continue
    }
    if ($d -like 'assets/*') {
      $reasons.Add('应用资源变更')
      continue
    }
    if ($d -like 'test/*') {
      $reasons.Add('测试夹具或 Golden 变更')
    }
  }
  @($reasons | Select-Object -Unique)
}

function Resolve-Tests {
  param([string[]]$Dirty)
  $testDir = Join-Path $root 'test'
  if (-not (Test-Path $testDir)) { return @() }
  $all = @(Get-ChildItem $testDir -Filter '*_test.dart' -File -Recurse |
    Select-Object -ExpandProperty FullName)
  $picked = New-Object System.Collections.Generic.List[string]
  foreach ($d in $Dirty) {
    if ($d -like 'test*') {
      $full = Join-Path $root $d
      foreach ($t in $all) {
        if ($picked -contains $t) { continue }
        if ($t -eq $full) { $picked.Add($t); continue }
        $needle = [System.IO.Path]::GetFileName($d)
        if (Select-String -Path $t -Pattern $needle -SimpleMatch -Quiet -ErrorAction SilentlyContinue) {
          $picked.Add($t)
        }
      }
      continue
    }
    if ($d -notlike 'lib*') { continue }
    $base   = [System.IO.Path]::GetFileNameWithoutExtension($d)
    $needle = [System.IO.Path]::GetFileName($d)
    foreach ($t in $all) {
      if ($picked -contains $t) { continue }
      if ([System.IO.Path]::GetFileName($t) -eq "${base}_test.dart") { $picked.Add($t); continue }
      if (Select-String -Path $t -Pattern $needle -SimpleMatch -Quiet -ErrorAction SilentlyContinue) { $picked.Add($t) }
    }
  }
  @($picked | Select-Object -Unique)
}

function Resolve-BuildArgs {
  param([string[]]$Arguments)
  $extra = @($Arguments | Where-Object { $_ })
  $hasBuildMode = @(
    $extra | Where-Object { $_ -in @('--debug', '--profile', '--release') }
  ).Count -gt 0
  if (-not $hasBuildMode) {
    $extra = @('--debug') + $extra
  }
  @($extra)
}

function Resolve-AndroidBuildArgs {
  param([string[]]$Arguments)
  $universal = $Arguments -contains '--universal'
  $filtered = @(
    $Arguments |
      Where-Object { $_ -notin @('--install', '--universal') }
  )
  $extra = @(Resolve-BuildArgs -Arguments $filtered)
  if ($universal) {
    return @($extra | Where-Object { $_ -ne '--split-per-abi' })
  }
  if ($extra -notcontains '--split-per-abi') {
    $extra += '--split-per-abi'
  }
  @($extra)
}

function Resolve-TestConcurrency {
  param([string]$Raw)
  if ([string]::IsNullOrWhiteSpace($Raw)) { return 4 }
  $parsed = 0
  if (-not [int]::TryParse($Raw.Trim(), [ref]$parsed) -or $parsed -le 0) {
    return $null
  }
  return $parsed
}

function Add-BuildTimeArg {
  param([string[]]$Arguments)
  $filtered = @(
    $Arguments |
      Where-Object { $_ -notlike '--dart-define=BUILD_TIME=*' }
  )
  $buildTime = [DateTime]::UtcNow.ToString(
    "yyyy-MM-dd'T'HH:mm:ss'Z'",
    [System.Globalization.CultureInfo]::InvariantCulture
  )
  @($filtered + "--dart-define=BUILD_TIME=$buildTime")
}

# 构建输出是否明确指向 Windows 文件占用 / 锁定。
function Test-BuildOutputLocked {
  param([System.Collections.Generic.List[string]]$Lines)
  $pattern = '(?i)(being used by another process|used by another process|file is locked by|the process cannot access the file|ERROR_SHARING_VIOLATION|LNK1104:.*lancloud\.exe|无法访问.*进程|正由另一进程使用|另一个程序正在使用|文件被.*锁定)'
  foreach ($line in @($Lines)) {
    if ([string]::IsNullOrWhiteSpace($line)) { continue }
    if ($line -match $pattern) {
      return $true
    }
  }
  return $false
}

# 只返回从当前仓库 build\windows 启动的实例，避免误关其他目录的同名应用。
function Get-OpenProjectInstances {
  param([Parameter(Mandatory = $true)][string]$ProjectRoot)
  $buildRoot = [System.IO.Path]::GetFullPath((Join-Path $ProjectRoot 'build\windows'))
  $buildPrefix = $buildRoot.TrimEnd([char[]]@('\', '/')) + [System.IO.Path]::DirectorySeparatorChar
  $found = New-Object System.Collections.Generic.List[object]
  foreach ($process in @(Get-Process -Name 'lancloud' -ErrorAction SilentlyContinue)) {
    try {
      $process.Refresh()
      if ($process.HasExited) { continue }
      $path = $process.Path
    } catch {
      continue
    }
    if ([string]::IsNullOrWhiteSpace($path)) { continue }
    try {
      $fullPath = [System.IO.Path]::GetFullPath($path)
    } catch {
      continue
    }
    if (!$fullPath.StartsWith($buildPrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
      continue
    }
    $found.Add([pscustomobject]@{
      Process = $process
      Id = $process.Id
      Path = $fullPath
    })
  }
  return $found.ToArray()
}

# 先请求正常关闭；5 秒内未退出才强制结束，并确认进程是否已消失。
function Stop-OpenProjectInstances {
  param([object[]]$Instances)
  $ids = @($Instances | ForEach-Object { $_.Id })
  foreach ($instance in @($Instances)) {
    try {
      $instance.Process.Refresh()
      if (!$instance.Process.HasExited) {
        $null = $instance.Process.CloseMainWindow()
      }
    } catch { }
  }
  $graceDeadline = [datetime]::UtcNow.AddSeconds(5)
  do {
    $running = @($ids | Where-Object {
      $null -ne (Get-Process -Id $_ -ErrorAction SilentlyContinue)
    })
    if ($running.Count -eq 0) { break }
    Start-Sleep -Milliseconds 100
  } while ([datetime]::UtcNow -lt $graceDeadline)

  $forcedIds = New-Object System.Collections.Generic.List[int]
  foreach ($id in @($ids)) {
    if ($null -eq (Get-Process -Id $id -ErrorAction SilentlyContinue)) { continue }
    Stop-Process -Id $id -Force -ErrorAction SilentlyContinue
    $forcedIds.Add([int]$id)
    $process = Get-Process -Id $id -ErrorAction SilentlyContinue
    if ($null -ne $process) {
      try { $null = $process.WaitForExit(3000) } catch { }
    }
  }

  $remainingIds = @($ids | Where-Object {
    $null -ne (Get-Process -Id $_ -ErrorAction SilentlyContinue)
  })
  $closedIds = @($ids | Where-Object { $remainingIds -notcontains $_ })
  return [pscustomobject]@{
    ClosedIds = $closedIds
    ForcedIds = @($forcedIds.ToArray())
    RemainingIds = $remainingIds
  }
}

function Show-Help {
  $lines = Get-Content $PSCommandPath
  $inUsage = $false
  foreach ($line in $lines) {
    if ($line -eq '# 用法：tools\agent.cmd <动词> [参数...]') {
      $inUsage = $true
    }
    if (!$inUsage) {
      continue
    }
    if ($line -notlike '#*') {
      break
    }
    $line -replace '^#\s?', ''
  }
}

function Get-ApkAbi {
  param([string]$Name)
  foreach ($abi in @('arm64-v8a', 'armeabi-v7a', 'x86_64')) {
    if ($Name -match [regex]::Escape($abi)) {
      return $abi
    }
  }
  return $null
}

function Resolve-DeviceApkAbi {
  param([string]$Abi)
  switch -Regex ($Abi.ToLowerInvariant()) {
    '^arm64' { return 'arm64-v8a' }
    '^armeabi' { return 'armeabi-v7a' }
    '^x86_64' { return 'x86_64' }
    default { return $null }
  }
}

function Select-CompatibleApk {
  param(
    [object[]]$Candidates,
    [string]$Abi
  )
  $specific = @(
    $Candidates |
      Where-Object { (Get-ApkAbi -Name $_.Name) -eq $Abi } |
      Sort-Object LastWriteTime -Descending |
      Select-Object -First 1
  )
  $universal = @(
    $Candidates |
      Where-Object { !(Get-ApkAbi -Name $_.Name) } |
      Sort-Object LastWriteTime -Descending |
      Select-Object -First 1
  )
  if ($specific.Count -eq 0) {
    if ($universal.Count -gt 0) {
      return $universal[0]
    }
    return $null
  }
  if ($universal.Count -eq 0 -or
      $specific[0].LastWriteTime -ge $universal[0].LastWriteTime) {
    return $specific[0]
  }
  return $universal[0]
}

function Install-AndroidApks {
  param(
    [ValidateSet('build', 'package')][string]$Source,
    [switch]$DryRun,
    [datetime]$Since = [datetime]::MinValue
  )
  if (!$adb) {
    Write-Output '找不到 adb；检查 C:\dev\android-sdk\platform-tools\adb.exe'
    $script:ExitCode = 1
    return
  }

  if ($Source -eq 'build') {
    $apkDir = Join-Path $root 'build\app\outputs\flutter-apk'
    $candidates = @(Get-ChildItem -LiteralPath $apkDir -File -Filter '*.apk' -ErrorAction SilentlyContinue)
    $sourceLabel = 'build'
    if ($Since -gt [datetime]::MinValue) {
      $builtCandidates = @(
        $candidates |
          Where-Object { $_.LastWriteTime -ge $Since.AddSeconds(-2) }
      )
      if ($builtCandidates.Count -gt 0) {
        $candidates = $builtCandidates
        $sourceLabel = '本次 build'
      }
    }
  } else {
    $apkDir = Join-Path $root 'outputs'
    $versionText = Get-Content -Raw -LiteralPath (Join-Path $root 'pubspec.yaml')
    $versionMatch = [regex]::Match($versionText, '(?m)^version:\s*([^+\s]+)\+')
    if (!$versionMatch.Success) {
      Write-Output '无法从 pubspec.yaml 读取当前版本号'
      $script:ExitCode = 1
      return
    }
    $version = $versionMatch.Groups[1].Value
    $prefix = "LanCloud_android_${version}_"
    $candidates = @(
      Get-ChildItem -LiteralPath $apkDir -File -Filter '*.apk' -ErrorAction SilentlyContinue |
        Where-Object { $_.Name.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase) }
    )
    $sourceLabel = "outputs（$version）"
  }

  if ($candidates.Count -eq 0) {
    $action = if ($Source -eq 'build') { 'build-android' } else { 'package-android' }
    Write-Output "找不到可安装的 APK；先运行 $action"
    $script:ExitCode = 1
    return
  }

  $rawDevices = & $adb devices 2>&1
  if ($LASTEXITCODE -ne 0) {
    Write-Output 'adb devices 执行失败'
    $script:ExitCode = 1
    return
  }
  $devices = @(
    $rawDevices |
      ForEach-Object {
        if ($_.ToString() -match '^(\S+)\s+device(?:\s|$)') {
          $Matches[1]
        }
      }
  )
  if ($devices.Count -eq 0) {
    Write-Output '没有已授权的 Android 设备'
    $script:ExitCode = 1
    return
  }

  foreach ($serial in $devices) {
    $rawAbi = (& $adb -s $serial shell getprop ro.product.cpu.abi 2>$null | Out-String).Trim()
    if (!$rawAbi) {
      $rawAbi = (& $adb -s $serial shell getprop ro.product.cpu.abilist 2>$null |
        Out-String).Trim().Split(',')[0]
    }
    $deviceAbi = Resolve-DeviceApkAbi -Abi $rawAbi
    if (!$deviceAbi) {
      Write-Output "跳过 $serial：不支持的 ABI $rawAbi（当前只提供 arm64-v8a / armeabi-v7a / x86_64）"
      $script:ExitCode = 1
      continue
    }

    $apk = Select-CompatibleApk -Candidates $candidates -Abi $deviceAbi
    if (!$apk) {
      Write-Output "设备 $serial（$deviceAbi）在 $sourceLabel 中没有兼容 APK"
      $script:ExitCode = 1
      continue
    }
    $relative = $apk.FullName.Substring($root.Length).TrimStart('\')
    if ($DryRun) {
      Write-Output "[dry-run] $serial（$deviceAbi）← $relative"
      continue
    }

    Write-Output "安装 $relative 到 $serial（$deviceAbi）"
    $installOutput = @(& $adb -s $serial install -r -d $apk.FullName 2>&1)
    $installExit = $LASTEXITCODE
    $installOutput | Select-Object -Last 3
    if ($installExit -ne 0) {
      Write-Output "安装失败：$serial（exit $installExit）"
      $script:ExitCode = 1
    }
  }
}

switch ($Verb) {
  'analyze' {
    $targets = @($Rest | Where-Object { $_ })
    if (-not $targets) { $targets = Get-DirtyDart | Where-Object { $_ -like 'lib*' } }
    if ($targets.Count -gt 0) {
      Write-Output "增量分析 $($targets.Count) 个文件"
      Invoke-Flutter -FlutterArgs (@('analyze', '--fatal-infos', '--no-pub') + $targets) -OnlyIssues -Tail 2
    } else {
      Write-Output '无未提交的 lib 改动，跑全量（冷缓存约 1 分钟；热缓存通常更快）'
      Invoke-Flutter -FlutterArgs @('analyze', '--fatal-infos', '--no-pub') -OnlyIssues -Tail 2
    }
  }
  'test' {
    $concurrency = Resolve-TestConcurrency -Raw $env:LANCLOUD_TEST_CONCURRENCY
    if ($null -eq $concurrency) {
      Write-Output 'LANCLOUD_TEST_CONCURRENCY 必须是大于 0 的整数'
      $script:ExitCode = 1
      break
    }
    $forceFull = $Rest -contains '--full'
    $targets = @($Rest | Where-Object { $_ -and $_ -ne '--full' })
    if ($forceFull -and $targets.Count -gt 0) {
      Write-Output '--full 不能与测试文件路径同时使用'
      $script:ExitCode = 1
      break
    }
    $runFull = $forceFull
    if (-not $runFull -and $targets.Count -eq 0) {
      $dirty = @(Get-DirtyPaths)
      if ($dirty.Count -eq 0) {
        $runFull = $true
        Write-Output "工作区无改动，跑全量（并发 $concurrency；参考约 4–8 分钟）"
      } else {
        $reasons = @(Get-FullTestReasons -Dirty $dirty)
        if ($reasons.Count -gt 0) {
          $runFull = $true
          Write-Output "检测到全局测试输入变更（$($reasons -join '、')），跑全量（并发 $concurrency；参考约 4–8 分钟）"
        } else {
          $dirtyDart = @(Get-DirtyDart)
          $targets = @(Resolve-Tests -Dirty $dirtyDart)
          if ($dirtyDart.Count -eq 0) {
            Write-Output '未发现需要运行 Flutter 测试的改动，跳过测试；可加 --full 强制全量。'
            if ($dirty -like 'android/*') { Write-Output 'Android 壳层改动请运行 tools\agent.cmd build-android 验证。' }
            if ($dirty -like 'windows/*') { Write-Output 'Windows 壳层改动请运行 tools\agent.cmd build-windows 验证。' }
            if ($dirty -like 'integration_test/*') { Write-Output '集成测试改动请运行 tools\agent.cmd integration-test 验证。' }
            Write-Output '---- exit=0'
            break
          }
          if ($targets.Count -eq 0) {
            $runFull = $true
            Write-Output "Dart 改动无法映射到测试文件，跑全量（并发 $concurrency；参考约 4–8 分钟）"
          }
        }
      }
    }
    if ($forceFull) {
      Write-Output "按 --full 运行全量（并发 $concurrency；参考约 4–8 分钟）"
    }
    # Windows 命令行长度有限；宽改动按小批运行，避免路径列表超过上限，
    # 同时减少一次性并行读写大量测试 dill。
    if ($runFull) {
      Invoke-Flutter `
        -FlutterArgs @('test', '--no-pub', "--concurrency=$concurrency") `
        -Tail 16 `
        -FailureDetails
    } elseif ($targets.Count -gt 60) {
      $batchSize = 24
      $batchCount = [int][Math]::Ceiling($targets.Count / [double]$batchSize)
      Write-Output "受影响测试文件较多（$($targets.Count) 个），分 $batchCount 批运行（并发 $concurrency；耗时随范围变化，可能数分钟）"
      for ($batchIndex = 0; $batchIndex -lt $batchCount; $batchIndex++) {
        $start = $batchIndex * $batchSize
        $end = [Math]::Min($start + $batchSize, $targets.Count)
        $batch = @($targets[$start..($end - 1)])
        Write-Output "第 $($batchIndex + 1)/$batchCount 批（$($start + 1)-$end / $($targets.Count)）"
        Invoke-Flutter `
          -FlutterArgs (@('test', '--no-pub', "--concurrency=$concurrency") + $batch) `
          -Tail 16 `
          -FailureDetails
        if ($script:ExitCode -ne 0) { break }
      }
    } elseif ($targets.Count -gt 0) {
      Write-Output "运行 $($targets.Count) 个受影响的测试文件（并发 $concurrency）"
      Invoke-Flutter `
        -FlutterArgs (@('test', '--no-pub', "--concurrency=$concurrency") + $targets) `
        -Tail 16 `
        -FailureDetails
    }
  }
  'coverage' {
    $concurrency = Resolve-TestConcurrency -Raw $env:LANCLOUD_TEST_CONCURRENCY
    if ($null -eq $concurrency) {
      Write-Output 'LANCLOUD_TEST_CONCURRENCY 必须是大于 0 的整数'
      $script:ExitCode = 1
      break
    }
    $targets = @($Rest | Where-Object { $_ })
    if ($targets.Count -gt 0) {
      Write-Output "生成 $($targets.Count) 个测试文件的覆盖率（并发 $concurrency；耗时随范围变化）"
    } else {
      Write-Output "生成全量测试覆盖率（并发 $concurrency；参考约 6–8 分钟，受缓存与并发影响）"
    }
    Invoke-Flutter `
      -FlutterArgs (@('test', '--no-pub', "--concurrency=$concurrency", '--coverage') + $targets) `
      -Tail 16 `
      -FailureDetails
  }
  'golden-update' {
    if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) {
      Write-Output 'Golden 基准图由 Windows 生成；golden-update 仅支持 Windows。'
      $script:ExitCode = 1
    } else {
      Invoke-Flutter `
        -FlutterArgs @('test', '--no-pub', '--update-goldens', 'test\golden') `
        -Tail 16 `
        -FailureDetails
    }
  }
  'integration-test' {
    $device = ($Rest | Where-Object { $_ -and $_.Trim() } | Select-Object -First 1)
    if ([string]::IsNullOrWhiteSpace($device)) { $device = 'windows' }
    if ($device.Trim().ToLowerInvariant() -eq 'windows') {
      Write-Output '运行 Windows 桌面集成测试（参考约 1–3 分钟；首次编译或清理后可能更久）'
    } else {
      Write-Output "运行 $device 集成测试（耗时取决于构建与设备安装，可能数分钟）"
    }
    Invoke-Flutter `
      -FlutterArgs @('test', '--no-pub', 'integration_test', '-d', $device) `
      -Tail 20 `
      -FailureDetails
  }
  'format' {
    $targets = @($Rest | Where-Object { $_ })
    if ($targets.Count -eq 0) {
      $targets = @('lib', 'test', 'integration_test', 'tool')
    }
    Invoke-Dart -DartArgs (@('format') + $targets) -Tail 12
  }
  'gen-l10n' {
    Invoke-Flutter -FlutterArgs (@('gen-l10n') + @($Rest | Where-Object { $_ })) -Tail 6
  }
  'pub-get' {
    Invoke-Flutter -FlutterArgs (@('pub', 'get') + @($Rest | Where-Object { $_ })) -Tail 6
  }
  'build-android' {
    $rawArgs = @($Rest | Where-Object { $_ })
    $installAfterBuild = $rawArgs -contains '--install'
    $showHelp = $rawArgs -contains '--help' -or $rawArgs -contains '-h'
    $buildArgs = @(Resolve-AndroidBuildArgs -Arguments $rawArgs)
    $buildArgs = @(Add-BuildTimeArg -Arguments $buildArgs)
    $buildStartedAt = Get-Date
    if (!$showHelp) {
      Write-Output '开始 Android 构建（可能数分钟；首次构建、Release 与多 ABI 更久）'
    }
    # Flutter 3.50 的 --no-pub release 构建会排除 dev dependency 插件，
    # 却可能保留带 integration_test 的旧 registrant。配置阶段必须允许 Flutter
    # 执行平台工具生成；实际 APK 构建仍使用 --no-pub。
    if ($buildArgs -contains '--release' -and !$showHelp) {
      Invoke-Flutter `
        -FlutterArgs @('build', 'apk', '--config-only', '--release') `
        -Tail 12 `
        -FailureDetails
    }
    if ($script:ExitCode -eq 0) {
      Invoke-Flutter -FlutterArgs (@('build', 'apk', '--no-pub') + $buildArgs) -Tail 20 -FailureDetails
    }
    if ($installAfterBuild -and !$showHelp -and $script:ExitCode -eq 0) {
      Install-AndroidApks -Source build -Since $buildStartedAt
    }
  }
  'build-windows' {
    $buildArgs = @(Resolve-BuildArgs -Arguments $Rest)
    $buildArgs = @(Add-BuildTimeArg -Arguments $buildArgs)
    if ($buildArgs -notcontains '--help' -and $buildArgs -notcontains '-h') {
      Write-Output '开始 Windows 构建（参考约 1–3 分钟；受缓存与构建模式影响）'
    }
    $buildOutput = New-Object System.Collections.Generic.List[string]
    Invoke-Flutter -FlutterArgs (@('build', 'windows', '--no-pub') + $buildArgs) -Tail 20 -FailureDetails -OutputLines $buildOutput
    if ($script:ExitCode -ne 0 -and (Test-BuildOutputLocked -Lines $buildOutput)) {
      $instances = @(Get-OpenProjectInstances -ProjectRoot $root)
      if ($instances.Count -eq 0) {
        Write-Output '检测到构建文件被占用，但未找到从当前项目 build 目录运行的应用实例；不会关闭其他进程。'
      } else {
        Write-Output '检测到构建文件被已打开的项目实例占用，尝试关闭：'
        foreach ($instance in $instances) {
          Write-Output "  PID $($instance.Id)：$($instance.Path)"
        }
        $closed = Stop-OpenProjectInstances -Instances $instances
        if ($closed.ForcedIds.Count -gt 0) {
          Write-Output "项目实例未在 5 秒内退出，已强制关闭 PID $($closed.ForcedIds -join '、')"
        }
        if ($closed.RemainingIds.Count -eq 0) {
          Write-Output "已关闭项目实例 PID $($closed.ClosedIds -join '、')，继续 Windows 构建"
          Invoke-Flutter -FlutterArgs (@('build', 'windows', '--no-pub') + $buildArgs) -Tail 20 -FailureDetails
        } else {
          Write-Output "未能关闭项目实例 PID $($closed.RemainingIds -join '、')；请手动关闭后重试。"
        }
      }
    }
  }
  'package-android' {
    $scriptArgs = @($Rest | Where-Object { $_ })
    if ($scriptArgs -notcontains '-SkipPubGet') {
      $scriptArgs += '-SkipPubGet'
    }
    if ($scriptArgs -notcontains '-DryRun') {
      Write-Output '开始 Android 正式打包（含校验与签名检查；可能数分钟）'
    }
    Invoke-ProjectScript `
      -Path (Join-Path $tools 'release\build_android.ps1') `
      -ScriptArgs $scriptArgs
  }
  'package-windows' {
    $scriptArgs = @($Rest | Where-Object { $_ })
    if ($scriptArgs -notcontains '-SkipPubGet') {
      $scriptArgs += '-SkipPubGet'
    }
    if ($scriptArgs -notcontains '-DryRun') {
      Write-Output '开始 Windows 正式打包（含构建与便携版压缩；可能数分钟）'
    }
    Invoke-ProjectScript `
      -Path (Join-Path $tools 'release\build_windows.ps1') `
      -ScriptArgs $scriptArgs
  }
  'install-build-android' {
    Install-AndroidApks -Source build -DryRun:($Rest -contains '-DryRun')
  }
  'install-package-android' {
    Install-AndroidApks -Source package -DryRun:($Rest -contains '-DryRun')
  }
  'logcat' {
    if (!$adb) {
      Write-Output '找不到 adb；检查 C:\dev\android-sdk\platform-tools\adb.exe'
      $script:ExitCode = 1
      break
    }
    & $adb logcat -d -t 500 2>&1 |
      Select-String -Pattern 'flutter|DioException|FormatException|Lanzou|SocketException|FATAL' |
      Select-Object -Last 30 | ForEach-Object { $_.Line }
    Write-Output "---- exit=$LASTEXITCODE"
  }
  'help' {
    Show-Help
  }
  { $_ -in @('gen', 'pubget', 'build-apk', 'install', 'install-android') } {
    Write-Output '动词已重命名：gen→gen-l10n，pubget→pub-get，build-apk→build-android；install/install-android→install-build-android 或 install-package-android'
    $script:ExitCode = 1
  }
  default {
    # 透传：devices / doctor / emulators / run 等（这些会弹一次批准）
    Invoke-Flutter -FlutterArgs (@($Verb) + @($Rest | Where-Object { $_ })) -Tail 20
  }
}

exit $script:ExitCode
