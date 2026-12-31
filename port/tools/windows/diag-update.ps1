# The body of windows.yml's "update the user setup in place" step, with a time mark before each stage.
$ErrorActionPreference = 'Stop'
function Step($text) { Write-Host "[$(Get-Date -Format HH:mm:ss)] $text" }

$arch = 'x64'
$release = (Get-Content port/product.json | ConvertFrom-Json).release
$env:OUT = "$env:RUNNER_TEMP\update-base"; $env:RELEASE = $release - 1; $env:UPDATE_URL = 'http://127.0.0.1:47321'
Step "building the setup of release $($release - 1)"
bun port/tools/windows/user-setup
if ($LASTEXITCODE) { throw 'the lower release setup failed' }
Remove-Item Env:OUT, Env:RELEASE, Env:UPDATE_URL
$feed = "$env:RUNNER_TEMP\update-feed"
New-Item -ItemType Directory -Force "$feed\latest\download", "$feed\download\pre-release" | Out-Null
Copy-Item (Get-Item native/target/RSCodeUserSetup-$arch-*.exe).FullName "$feed\setup.exe"
$entry = Get-Content "native/target/win32-$arch-user-prerelease.json" | ConvertFrom-Json
$entry.url = 'http://127.0.0.1:47321/setup.exe'
$entry | ConvertTo-Json | Set-Content "$feed\latest\download\win32-$arch-user.json"
$entry | ConvertTo-Json | Set-Content "$feed\download\pre-release\win32-$arch-user-prerelease.json"
$server = Start-Process bun -ArgumentList 'port/tools/release/update-feed', $feed, '47321' -PassThru -NoNewWindow
$lower = Get-Item "$env:RUNNER_TEMP\update-base\RSCodeUserSetup-$arch-*.exe"
Step "installing $($lower.Name)"
$setup = Start-Process $lower.FullName -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/MERGETASKS=!runcode' -PassThru
if (-not $setup.WaitForExit(300000)) { throw 'the lower release setup did not finish in 5 minutes' }
$app = "$env:LOCALAPPDATA\Programs\RSCode"
$installed = { try { (Get-Content "$app\resources\app\product.json" -Raw | ConvertFrom-Json).release } catch { $null } }
if ((& $installed) -ne $release - 1) { throw "installed release $(& $installed), not $($release - 1)" }
Step "installed release $(& $installed), starting the update"
$tests = "$PWD\port\fixtures\extensions\update-tests"
$log = "$env:RUNNER_TEMP\update.log"
$run = Start-Process "$app\rscode.exe" -PassThru -RedirectStandardOutput $log -RedirectStandardError "$log.err" -ArgumentList `
  '--user-data-dir', "$env:RUNNER_TEMP\update-data", '--skip-welcome', "--extensionDevelopmentPath=`"$tests`"", "--extensionTestsPath=`"$tests\tests`""
$exited = $run.WaitForExit(300000)
Step "the app exited: $exited"
Get-Content $log, "$log.err" | Select-String '\[update\]|error' | Select-Object -Last 40
$relaunched = $null
for ($i = 0; $exited -and $i -lt 300 -and -not $relaunched; $i++) {
  Start-Sleep 1
  $relaunched = Get-Process rscode -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$app\*" }
}
Get-ChildItem $env:TEMP -Filter 'Setup Log*.txt' | Sort-Object LastWriteTime | Select-Object -Last 1 | Get-Content -Tail 15
Step "relaunched: $($relaunched.Path), installed release $(& $installed)"
Get-Process | Where-Object { $_.Path -like "$app\*" } | Stop-Process -Force
Step 'app processes stopped'
Stop-Process $server
if (-not $exited) { throw 'the app did not restart to update in 5 minutes' }
if (-not $relaunched) { throw 'the setup did not start the new release in 5 minutes' }
if ((& $installed) -ne $release) { throw "the update left release $(& $installed), not $release" }
Step 'uninstalling'
$uninstall = Start-Process "$app\unins000.exe" -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART' -PassThru
if (-not $uninstall.WaitForExit(300000)) { throw 'the uninstall did not finish in 5 minutes' }
Step 'done'
