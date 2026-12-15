<#
.SYNOPSIS
  Watches ANTIGRAVITY_TASK.md in Google Drive and runs Antigravity CLI (agy).

.DESCRIPTION
  When Muse updates ANTIGRAVITY_TASK.md in a Drive app folder, this script
  detects the change and runs agy -p in the matching project folder.
  First run only records a baseline. Later changes trigger execution.

.PARAMETER DriveRoot
  Google Drive sync folder. Auto-detected when empty.

.PARAMETER PollSeconds
  Poll interval in seconds. Default 30.

.PARAMETER InstallStartup
  Register in Windows Startup and exit.
#>
param(
    [string]$DriveRoot = "",
    [int]$PollSeconds = 30,
    [switch]$InstallStartup
)

$ErrorActionPreference = "Continue"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

function U([int[]]$Codes) { return -join ($Codes | ForEach-Object { [char]$_ }) }

$StateDir  = Join-Path $env:LOCALAPPDATA "MuseAntigravityWatcher"
$StateFile = Join-Path $StateDir "state.json"
$LogFile   = Join-Path $StateDir "watcher.log"
New-Item -ItemType Directory -Force -Path $StateDir | Out-Null

function Write-Log([string]$Message) {
    $line = "[{0}] {1}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $Message
    Write-Host $line
    Add-Content -Path $LogFile -Value $line -Encoding UTF8
}

$Oi      = U @(0xc624,0xc774)
$Maesil  = U @(0xb9e4,0xc2e4)
$Daechu  = U @(0xb300,0xcd94)
$Face    = U @(0xc5bc,0xad74,0xace0,0xc815,0xc6c0,0xc9e4,0xc0dd,0xc131,0xae30)
$Gotcha  = U @(0xac13,0xcc60)
$Dakku   = U @(0xb2e4,0xafb8,0xb85c,0xadf8)
$MyDrive = U @(0xb0b4,0x20,0xb4dc,0xb77c,0xc774,0xbe0c)
$AppDev  = U @(0xc571,0xac1c,0xbc1c)
$DaechuProject = U @(0xb300,0xcd94,0xd504,0xb85c,0xc81d,0xd2b8)

$ProjectMap = @{}
$ProjectMap[$Oi]     = "D:\oi-project"
$ProjectMap[$Maesil] = "D:\" + $Maesil
$ProjectMap[$Daechu] = "D:\" + $DaechuProject
$ProjectMap[$Face]   = "$env:USERPROFILE\.gemini\antigravity\scratch\BabyTimeLapse"
$ProjectMap[$Gotcha] = "$env:USERPROFILE\.gemini\antigravity-ide\scratch\gotcha\gotcha-app"
$ProjectMap[$Dakku]  = "$env:USERPROFILE\.gemini\antigravity\scratch\DakkuLog"

function Find-DriveRoots {
    if ($DriveRoot -and (Test-Path $DriveRoot)) { return @($DriveRoot) }
    $roots = @()
    foreach ($drive in (Get-PSDrive -PSProvider FileSystem)) {
        foreach ($name in @($MyDrive, "My Drive")) {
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
        $appDevDir = Get-ChildItem -Path $root -Directory -Filter $AppDev -ErrorAction SilentlyContinue | Select-Object -First 1
        $searchRoot = if ($appDevDir) { $appDevDir.FullName } else { $root }
        $files += Get-ChildItem -Path $searchRoot -Recurse -Filter "ANTIGRAVITY_TASK.md" -ErrorAction SilentlyContinue
    }
    return $files
}

function Load-State {
    if (Test-Path $StateFile) {
        try {
            $obj = Get-Content $StateFile -Raw -Encoding UTF8 | ConvertFrom-Json
            $hash = @{}
            foreach ($prop in $obj.PSObject.Properties) { $hash[$prop.Name] = $prop.Value }
            return $hash
        } catch { return @{} }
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
    Write-Log "Registered in Startup: $shortcutPath"
    Write-Host "It will auto-run on next boot. Run this script without options to start now."
    exit 0
}

$agy = Get-Command agy -ErrorAction SilentlyContinue
if (-not $agy) {
    Write-Host "Antigravity CLI (agy) not found." -ForegroundColor Yellow
    Write-Host "Install it, log in once, then run this script again:"
    Write-Host "  irm https://antigravity.google/cli/install.ps1 | iex"
    Write-Host "  agy"
    exit 1
}
Write-Log "agy found: $($agy.Source)"

$roots = Find-DriveRoots
if (-not $roots -or $roots.Count -eq 0) {
    Write-Host "Google Drive sync folder not found." -ForegroundColor Yellow
    Write-Host "Check Google Drive desktop app, or pass -DriveRoot explicitly."
    exit 1
}
Write-Log ("Drive roots: " + ($roots -join ", "))

$state = Load-State
$firstRun = ($state.Count -eq 0)
if ($firstRun) {
    Write-Log "First run: recording baseline only. Later changes will trigger execution."
}
Write-Log "Watching. Press Ctrl+C to stop."

while ($true) {
    try {
        $taskFiles = Find-TaskFiles $roots
        foreach ($file in $taskFiles) {
            $hash = (Get-FileHash -Path $file.FullName -Algorithm SHA256).Hash
            $key = $file.FullName
            if ($state[$key] -eq $hash) { continue }

            $state[$key] = $hash
            Save-State $state

            if ($firstRun) {
                Write-Log "Baseline: $($file.FullName)"
                continue
            }

            $appName = Split-Path (Split-Path $file.FullName -Parent) -Leaf
            $projectDir = $ProjectMap[$appName]
            if (-not $projectDir -or -not (Test-Path $projectDir)) {
                $projectDir = Split-Path $file.FullName -Parent
                Write-Log "Project folder not found, using task folder: $projectDir"
            }

            Write-Log "Change detected: $($file.FullName)"
            Write-Log "Running Antigravity: app=$appName folder=$projectDir"

            $prompt = "Read the ANTIGRAVITY_TASK.md task file and follow its instructions in order. Task file path: $($file.FullName). Rules: only do what the task file says; do not guess unknown items, mark them as needs-confirmation; never upload keystores, passwords, or API keys to Drive or documents; when done, write or update ANTIGRAVITY_RESULT.md in the same folder with results, deliverables, and open questions."

            Push-Location $projectDir
            try {
                & agy -p $prompt 2>&1 | ForEach-Object { Write-Log "agy: $_" }
                Write-Log "Antigravity finished (exit=$LASTEXITCODE): $appName"
            } catch {
                Write-Log "Antigravity error: $($_.Exception.Message)"
            } finally {
                Pop-Location
            }
        }
        $firstRun = $false
    } catch {
        Write-Log "Watch error: $($_.Exception.Message)"
    }
    Start-Sleep -Seconds $PollSeconds
}
