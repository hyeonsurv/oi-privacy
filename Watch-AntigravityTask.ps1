<#
.SYNOPSIS
  Google Drive의 ANTIGRAVITY_TASK.md 변경을 감지해 Antigravity CLI(agy)를 자동 실행합니다.

.DESCRIPTION
  Muse가 Drive 앱 폴더의 ANTIGRAVITY_TASK.md를 갱신하면,
  이 스크립트가 변경을 감지하고 해당 프로젝트 폴더에서 agy -p 를 실행합니다.
  Antigravity는 작업 지시 파일을 읽고 진행한 뒤 ANTIGRAVITY_RESULT.md에 결과를 남깁니다.

  처음 실행하면 기존 파일은 기준선으로만 기록하고 실행하지 않습니다.
  이후 파일이 바뀌면 그때부터 자동 실행합니다.

.PARAMETER DriveRoot
  Google Drive 동기화 폴더 경로. 비워두면 자동으로 찾습니다.
  예: -DriveRoot "G:\내 드라이브"

.PARAMETER PollSeconds
  확인 주기(초). 기본값 30.

.PARAMETER InstallStartup
  Windows 시작 프로그램에 등록하고 종료합니다.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File .\Watch-AntigravityTask.ps1

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File .\Watch-AntigravityTask.ps1 -InstallStartup
#>
param(
    [string]$DriveRoot = "",
    [int]$PollSeconds = 30,
    [switch]$InstallStartup
)

$ErrorActionPreference = "Continue"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$StateDir  = Join-Path $env:LOCALAPPDATA "MuseAntigravityWatcher"
$StateFile = Join-Path $StateDir "state.json"
$LogFile   = Join-Path $StateDir "watcher.log"
New-Item -ItemType Directory -Force -Path $StateDir | Out-Null

function Write-Log([string]$Message) {
    $line = "[{0}] {1}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $Message
    Write-Host $line
    Add-Content -Path $LogFile -Value $line -Encoding UTF8
}

# 앱 폴더 이름 -> 로컬 프로젝트 경로
$ProjectMap = @{
    "오이"               = "D:\oi-project"
    "매실"               = "D:\매실"
    "대추"               = "D:\대추프로젝트"
    "얼굴고정움짤생성기" = "$env:USERPROFILE\.gemini\antigravity\scratch\BabyTimeLapse"
    "갓챠"               = "$env:USERPROFILE\.gemini\antigravity-ide\scratch\gotcha\gotcha-app"
    "다꾸로그"           = "$env:USERPROFILE\.gemini\antigravity\scratch\DakkuLog"
}

function Find-DriveRoots {
    if ($DriveRoot -and (Test-Path $DriveRoot)) { return @($DriveRoot) }
    $roots = @()
    foreach ($drive in (Get-PSDrive -PSProvider FileSystem)) {
        foreach ($name in @("내 드라이브", "My Drive")) {
            $candidate = Join-Path $drive.Root $name
            if (Test-Path $candidate) { $roots += $candidate }
        }
    }
    foreach ($candidate in @(
        (Join-Path $env:USERPROFILE "Google Drive"),
        (Join-Path $env:USERPROFILE "GoogleDrive")
    )) {
        if (Test-Path $candidate) { $roots += $candidate }
    }
    return ($roots | Select-Object -Unique)
}

function Find-TaskFiles($Roots) {
    $files = @()
    foreach ($root in $Roots) {
        $appDev = Get-ChildItem -Path $root -Directory -Filter "앱개발" -ErrorAction SilentlyContinue | Select-Object -First 1
        $searchRoot = if ($appDev) { $appDev.FullName } else { $root }
        $files += Get-ChildItem -Path $searchRoot -Recurse -Filter "ANTIGRAVITY_TASK.md" -ErrorAction SilentlyContinue
    }
    return $files
}

function Load-State {
    if (Test-Path $StateFile) {
        try { return (Get-Content $StateFile -Raw -Encoding UTF8 | ConvertFrom-Json -AsHashtable) }
        catch { return @{} }
    }
    return @{}
}

function Save-State($State) {
    $State | ConvertTo-Json | Set-Content -Path $StateFile -Encoding UTF8
}

if ($InstallStartup) {
    $startup = [Environment]::GetFolderPath("Startup")
    $shortcutPath = Join-Path $startup "MuseAntigravityWatcher.lnk"
    $shell = New-Object -ComObject WScript.Shell
    $shortcut = $shell.CreateShortcut($shortcutPath)
    $shortcut.TargetPath = "powershell.exe"
    $shortcut.Arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Minimized -File `"$PSCommandPath`""
    $shortcut.WorkingDirectory = Split-Path $PSCommandPath
    $shortcut.Save()
    Write-Log "시작 프로그램에 등록했어요: $shortcutPath"
    Write-Host "다음 부팅부터 자동으로 실행돼요. 지금 바로 시작하려면 이 스크립트를 옵션 없이 실행하세요."
    exit 0
}

# agy 확인
$agy = Get-Command agy -ErrorAction SilentlyContinue
if (-not $agy) {
    Write-Host ""
    Write-Host "Antigravity CLI(agy)를 찾을 수 없어요." -ForegroundColor Yellow
    Write-Host "PowerShell에서 아래 명령으로 설치한 뒤, agy를 한 번 실행해 로그인하세요."
    Write-Host ""
    Write-Host "  irm https://antigravity.google/cli/install.ps1 | iex"
    Write-Host "  agy"
    Write-Host ""
    Write-Host "설치와 로그인이 끝나면 이 스크립트를 다시 실행하세요."
    exit 1
}
Write-Log "agy 확인: $($agy.Source)"

$roots = Find-DriveRoots
if (-not $roots -or $roots.Count -eq 0) {
    Write-Host ""
    Write-Host "Google Drive 동기화 폴더를 찾을 수 없어요." -ForegroundColor Yellow
    Write-Host "Google Drive 데스크톱 앱이 설치·로그인돼 있는지 확인하거나,"
    Write-Host "경로를 직접 지정하세요. 예:"
    Write-Host ""
    Write-Host "  powershell -ExecutionPolicy Bypass -File .\Watch-AntigravityTask.ps1 -DriveRoot `"G:\내 드라이브`""
    exit 1
}
Write-Log ("Drive 폴더: " + ($roots -join ", "))

$state = Load-State
$firstRun = ($state.Count -eq 0)
if ($firstRun) {
    Write-Log "첫 실행이라 기존 작업 파일은 기준선으로만 기록해요. 이후 변경부터 자동 실행합니다."
}
Write-Log "감시를 시작해요. 종료하려면 Ctrl+C를 누르세요."

while ($true) {
    try {
        $taskFiles = Find-TaskFiles $roots
        foreach ($file in $taskFiles) {
            $hash = (Get-FileHash -Path $file.FullName -Algorithm SHA256).Hash
            $key = $file.FullName
            if ($state[$key] -eq $hash) { continue }

            $isNew = -not $state.ContainsKey($key)
            $state[$key] = $hash
            Save-State $state

            if ($firstRun) {
                Write-Log "기준선 기록: $($file.FullName)"
                continue
            }

            $appName = Split-Path (Split-Path $file.FullName -Parent) -Leaf
            $projectDir = $ProjectMap[$appName]
            if (-not $projectDir -or -not (Test-Path $projectDir)) {
                $projectDir = Split-Path $file.FullName -Parent
                Write-Log "프로젝트 경로를 찾지 못해 작업 파일 폴더에서 실행해요: $projectDir"
            }

            Write-Log "변경 감지: $($file.FullName)"
            Write-Log "Antigravity 실행: 앱=$appName, 폴더=$projectDir"

            $prompt = @"
Google Drive의 ANTIGRAVITY_TASK.md 작업 지시 파일을 읽고, 적힌 작업 순서대로 진행해줘.
작업 지시 파일 경로: $($file.FullName)

규칙:
- 지시 파일에 적힌 내용만 수행하고, 모르는 항목은 추측하지 말고 확인 필요로 남겨줘.
- 키스토어, 비밀번호, API 키 같은 비밀 정보는 Drive나 문서에 올리지 마.
- 작업이 끝나면 같은 폴더에 ANTIGRAVITY_RESULT.md를 작성하거나 갱신해서 결과, 산출물, 확인 필요 항목을 남겨줘.
"@

            Push-Location $projectDir
            try {
                & agy -p $prompt 2>&1 | ForEach-Object { Write-Log "agy: $_" }
                Write-Log "Antigravity 실행 종료 (exit=$LASTEXITCODE): $appName"
            }
            catch {
                Write-Log "Antigravity 실행 오류: $($_.Exception.Message)"
            }
            finally {
                Pop-Location
            }
        }
        $firstRun = $false
    }
    catch {
        Write-Log "감시 오류: $($_.Exception.Message)"
    }
    Start-Sleep -Seconds $PollSeconds
}
