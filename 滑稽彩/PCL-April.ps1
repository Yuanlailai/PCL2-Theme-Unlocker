param([string]$LauncherPath)
$ErrorActionPreference='Stop'
$configPath=Join-Path $PSScriptRoot 'config.json'

function Test-LauncherPath($path) {
    return ($path -is [string] -and $path -match '^[A-Za-z]:\\' -and
        [IO.Path]::GetExtension($path) -ieq '.exe' -and [IO.File]::Exists($path))
}

function Select-LauncherFile {
    Add-Type -AssemblyName System.Windows.Forms
    $dialog = New-Object System.Windows.Forms.OpenFileDialog
    try {
        $dialog.Title = '请选择 PCL 启动器（*.exe）（取消将退出）'
        $dialog.Filter = '可执行文件 (*.exe)|*.exe'
        $dialog.InitialDirectory = $PSScriptRoot
        $dialog.RestoreDirectory = $true
        $dialog.CheckFileExists = $true
        while ($dialog.ShowDialog() -eq [Windows.Forms.DialogResult]::OK) {
            if (Test-LauncherPath $dialog.FileName) { return $dialog.FileName }
            [void][Windows.Forms.MessageBox]::Show('请选择本机磁盘上的 .exe 文件。','文件不匹配')
        }
    } finally { $dialog.Dispose() }
}

function Get-LauncherPath {
    if ([IO.File]::Exists($configPath)) {
        try {
            $saved = [IO.File]::ReadAllText($configPath) | ConvertFrom-Json
            if (Test-LauncherPath $saved.launcherPath) { return $saved.launcherPath }
        } catch { }
        Write-Host '配置无效或启动器已移动，请重新选择。'
    }
    $selected = Select-LauncherFile
    if (!$selected) { return }
    $json = @{ launcherPath = $selected } | ConvertTo-Json
    [IO.File]::WriteAllText($configPath, $json, [Text.Encoding]::UTF8)
    Write-Host '启动器路径已保存至 config.json。'
    return $selected
}
# 管理员进程只运行固定的校时逻辑，不读取配置，不启动任何应用。
$clockTask = {
    $ErrorActionPreference = 'Stop'
    $start = [DateTime]::UtcNow
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $april = [DateTime]::new((Get-Date).Year,4,1,12,0,0)
    try {
        Set-Date -Date $april | Out-Null
        Start-Sleep -Seconds 8
    } finally {
        for ($i=0; $i -lt 3; $i++) {
            try {
                Set-Date -Date ($start.Add($watch.Elapsed).ToLocalTime()) | Out-Null
                if ([Math]::Abs(([DateTime]::UtcNow-$start).TotalSeconds-$watch.Elapsed.TotalSeconds) -lt 2) { break }
            } catch { Start-Sleep -Milliseconds 200 }
        }
        if ([Math]::Abs(([DateTime]::UtcNow-$start).TotalSeconds-$watch.Elapsed.TotalSeconds) -ge 2) { exit 2 }
    }
}
$ErrorActionPreference='Stop'
$clickExe=$null
$mutex=[Threading.Mutex]::new($false,'Local\PCLAprilLauncher')
if (!$mutex.WaitOne(0)) {throw '已有任务运行中。'}
try {
    if ($LauncherPath) {
        if (!(Test-LauncherPath $LauncherPath)) {throw '路径无效。'}
        $exe=$LauncherPath
    } else { $exe=Get-LauncherPath }
    if (!$exe) {return}
    $dir=[IO.Path]::GetDirectoryName($exe)
    $log=Join-Path $dir 'PCL\Log1.txt'
    if (Get-Process | Where-Object {$_.Path -eq $exe}) {throw '请先退出 PCL，再运行此脚本。'}
    if ([Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {throw '请使用普通权限运行此脚本。'}
    Write-Host '自动点击也可能启动 Minecraft。请确认可以启动游戏。'
    $autoClick = (Read-Host '尝试自动点击移动的启动按钮？输入 Y 开启，直接回车手动点击') -eq 'Y'
    $clickExe = $null
    if ($autoClick) {
        try {
            $runtime = [Runtime.InteropServices.RuntimeEnvironment]::GetRuntimeDirectory()
            $compiler = Join-Path $runtime 'csc.exe'
            $src = Join-Path $PSScriptRoot 'AprilClick.cs'
            $bin = Join-Path ([IO.Path]::GetTempPath()) ("PCL-April-" + [Guid]::NewGuid().ToString('N') + ".exe")
            & $compiler /nologo /target:winexe "/out:$bin" "/r:${runtime}WPF\UIAutomationClient.dll" "/r:${runtime}WPF\UIAutomationTypes.dll" "/r:${runtime}WPF\WindowsBase.dll" $src
            if ($LASTEXITCODE -eq 0 -and [IO.File]::Exists($bin)) { $clickExe = $bin }
        } catch { Write-Host '未能编译点击助手，将使用手动模式。' }
    }
    Write-Host '将临时把系统时间设为本年 4 月 1 日中午，约 8 秒后自动恢复。请勿关机。'
    $original=[DateTime]::UtcNow
    $timer=[Diagnostics.Stopwatch]::StartNew()
    $ps=Join-Path $PSHOME 'powershell.exe'
    $helper=Start-Process -FilePath $ps -Verb RunAs -WindowStyle Hidden -ArgumentList ('-NoProfile -NonInteractive -Command "'+$clockTask.ToString()+'"') -PassThru
    try {
        while (!$helper.HasExited -and $timer.Elapsed.TotalSeconds -lt 180) {
            $now=Get-Date
            if ($now.Month -eq 4 -and $now.Day -eq 1 -and $now.Hour -eq 12 -and $now.Minute -eq 0 -and $now.Second -lt 7) {
                $p=Start-Process -FilePath $exe -WorkingDirectory $dir -PassThru
                break
            }
            Start-Sleep -Milliseconds 100
        }
    } finally {
        $helper.WaitForExit()
        $offset=([DateTime]::UtcNow-$original).TotalSeconds-$timer.Elapsed.TotalSeconds
        if ([Math]::Abs($offset) -ge 3 -or $helper.ExitCode -eq 2) {throw '系统时间未能确认恢复，请立即检查 Windows 日期和时间！'}
        Write-Host '已核对系统时间。'
    }
    if (!$p -or $p.HasExited) {throw '未能在 4 月 1 日启动 PCL。'}
    $clicked = $false
    if ($clickExe) {
        Write-Host '正在识别移动按钮，请保持 PCL 在前台，暂时不要移动鼠标。'
        try {
            $clicker=Start-Process -FilePath $clickExe -ArgumentList "$($p.Id) `"$exe`"" -PassThru
            if (!$clicker.WaitForExit(6000)) {
                $clicker.Kill()
                $clicker.WaitForExit()
            } else { $clicked = $clicker.ExitCode -eq 0 }
        } catch { Write-Host '点击助手未完成。' }
    }
    if ($clicked) { Write-Host '已尝试点击一次，等待解锁日志。如果按钮还在移动，可手动补点。' }
    else { Write-Host '若出现小白旗，请手动点击会移动的启动按钮，不要点白旗。该操作也可能启动游戏。' }
    $timer.Restart()
    while (!$p.HasExited -and $timer.Elapsed.TotalSeconds -lt 180) {
        if ([IO.File]::Exists($log)) {
            try {
                $stream=[IO.File]::Open($log,'Open','Read','ReadWrite,Delete')
                try { $body=[IO.StreamReader]::new($stream,[Text.Encoding]::UTF8).ReadToEnd() } finally { $stream.Dispose() }
                if ($body -match '滑稽彩.*已解锁|解锁隐藏主题：12(?!\d)' -and $body.ToLowerInvariant().Contains($exe.ToLowerInvariant())) {
                    Write-Host '已检测到滑稽彩解锁日志。'
                    return
                }
            } catch [IO.IOException] {}
        }
        Start-Sleep -Milliseconds 500
    }
    Write-Host '未检测到解锁日志，请在设置的个性化页面确认。'
} finally {
    if ($clickExe -and $clickExe -eq $bin) { Remove-Item -LiteralPath $clickExe -ErrorAction SilentlyContinue }
    $mutex.ReleaseMutex(); $mutex.Dispose()
}

