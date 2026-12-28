param([int]$Limit=99,[switch]$CheckOnly)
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
$status=Join-Path $PSScriptRoot 'progress.txt'
$stopFile=Join-Path $PSScriptRoot 'STOP'
$lock=[Threading.Mutex]::new($false,'Local\PCL2FanLauncher99')
if(!$lock.WaitOne(0)){Write-Host '已有任务运行中';exit 1}
function Report([string]$message){
  $msg="$(Get-Date -Format 'HH:mm:ss')  $message"
  Write-Host $msg
  Add-Content -LiteralPath $status -Value $msg -Encoding UTF8
}
function ReadLaunchLog {
 if(Test-Path -LiteralPath $log){$stream=[IO.File]::Open($log,"Open","Read","ReadWrite,Delete");try{$reader=[IO.StreamReader]::new($stream,[Text.Encoding]::UTF8);return $reader.ReadToEnd()}finally{$stream.Dispose()}}
 return ''
}
function CheckLog([string]$body){
 if($body -match '铁杆粉.*已解锁|解锁隐藏主题：6(?!\d)'){return 'done'}
 if($i -eq 0 -and $body -match '切换主要页面：(Launch|Setup),' -and $body -notmatch '切换主要页面：(?!Launch|Setup)'){$body=$body.Replace("切换主要页面","已浏览页面")};if($body -match '弹窗：|按下按钮|切换主要页面|启动游戏流程|开始启动游戏|\[Launch\]|程序发生严重错误'){return 'busy'}
 if($body -match '第三阶段加载用时' -and $body.Contains('程序路径：') -and $body.ToLowerInvariant().Contains($exe.ToLowerInvariant())){return 'ready'}
 return 'waiting'
}
function GetLauncher {
 $list=@(Get-Process -Name ([WildcardPattern]::Escape([IO.Path]::GetFileNameWithoutExtension($exe))) -ErrorAction SilentlyContinue | Where-Object {$_.Path -eq $exe})
 if($list.Count -gt 1){throw '有多个 PCL2 实例，请只保留一个。'}
 if($list.Count){return $list[0]}
}
try{
 $exe=Get-LauncherPath
 if(!$exe){Write-Host '已取消选择，未启动 PCL2。';return}
 $dir=[IO.Path]::GetDirectoryName($exe)
 $log=Join-Path $dir 'PCL\Log1.txt'
 if($CheckOnly){Write-Host (CheckLog (ReadLaunchLog));return}
 if(Test-Path -LiteralPath $stopFile){Report '发现 STOP 文件。请先移走它再运行。';return}
 if((Test-Path -LiteralPath $status) -and (Select-String -LiteralPath $status -SimpleMatch 'SUCCESS' -Quiet)){Write-Host '已有成功记录，跳过重复运行。';return}
 $p=GetLauncher
 Report '开始累计启动次数。双击 Stop.cmd 可停止。'
 for($i=0;$i -le $Limit;$i++){
  if(Test-Path -LiteralPath $stopFile){Report '已按要求停止。';return}
  if($null -ne $p){
   $deadline=(Get-Date).AddSeconds(25)
   do{
    if($p.HasExited){throw '启动器已被关闭，停止重开。'}
    if(Test-Path -LiteralPath $stopFile){Report '已停止。';return}
    $body=ReadLaunchLog
    $state=CheckLog $body
    if($state -eq 'done'){Report "SUCCESS 铁杆粉已解锁，本轮重开 $i 次。";return}
    if($state -eq 'busy'){throw '检测到弹窗或操作，已暂停并保留启动器。'}
    if($state -eq 'ready' -and (Get-Item -LiteralPath $log).LastWriteTime -ge $p.StartTime.AddSeconds(-1) -and ((Get-Date)-$p.StartTime).TotalSeconds -ge 3){break}
    Start-Sleep -Milliseconds 350
   }while((Get-Date) -lt $deadline)
   if((Get-Date) -ge $deadline){throw '等待启动器加载超时。'}
   if($i -ge $Limit){Report '达到次数上限，未检测到解锁提示，请检查个性化页面。';return}
   if((GetLauncher).Id -ne $p.Id -or $p.HasExited){throw '进程已变化，停止。'}
   if((CheckLog (ReadLaunchLog)) -ne 'ready'){throw '日志状态发生变化，已停止。'}
   if(!$p.CloseMainWindow() -or !$p.WaitForExit(10000)){throw '无法正常关闭，未强制结束进程。'}
   Start-Sleep -Milliseconds 350
  }
  if(Test-Path -LiteralPath $stopFile){Report '已停止。';return}
  if(GetLauncher){throw '发现另一个启动器，停止。'}
  $p=Start-Process -FilePath $exe -WorkingDirectory $dir -WindowStyle Minimized -PassThru
  Start-Sleep -Milliseconds 1450
  Report "第 $($i+1) 次打开 PCL2，进程 $($p.Id)"
 }
}catch{Report "停止。$($_.Exception.Message)";exit 1}
finally{$lock.ReleaseMutex();$lock.Dispose()}



