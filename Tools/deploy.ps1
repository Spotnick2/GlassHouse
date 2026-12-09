<#
    deploy.ps1 - Copy Glass House (and optionally GlassHouseProbe) into the Forever AddOns folder.

    The repo keeps "## Version: @project-version@" for the packager; the deployed
    copy gets "dev". The repo copy is never modified.

    Libs\LibStub and Libs\LibAHTab are in the repo and listed in the TOC, so
    they deploy like the addon's own files. When LibAccountSync-1.0 arrives
    (milestone 3), this script resolves it at its .pkgmeta pin
    through References\Tools\Use-LibAt.ps1 (-Pin -KeepSet -PassThru), as
    GlassMail's does, and runs the library's own deploy.ps1 first.

    Usage:
        pwsh Tools/deploy.ps1               # Glass House
        pwsh Tools/deploy.ps1 -Probe        # ...and GlassHouseProbe
        pwsh Tools/deploy.ps1 -ProbeOnly    # just GlassHouseProbe
        pwsh Tools/deploy.ps1 -AddOnsPath "D:\...\_forever_\Interface\AddOns"

    GlassHouseProbe is a ForeverProbe module: -Probe and -ProbeOnly go through
    ForeverProbe's own deploy.ps1 -Module ($env:FOREVERPROBE, else
    ..\ForeverProbe), which checks the module before copying anything, deploys
    the host, then the module, stamps its TOC (## X-FP-Commit) and lints its
    globals.
#>

param(
    [string]$AddOnsPath = "C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns",
    [switch]$Probe,
    [switch]$ProbeOnly
)

$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent $PSScriptRoot
if (-not (Test-Path $AddOnsPath)) { Write-Error "AddOns path not found: $AddOnsPath"; exit 1 }
$ForeverProbe = if ($env:FOREVERPROBE) { $env:FOREVERPROBE } else { Join-Path (Split-Path -Parent $RepoRoot) "ForeverProbe" }

function Deploy-Addon {
    $dest = Join-Path $AddOnsPath "GlassHouse"
    Write-Host "Deploying Glass House -> $dest" -ForegroundColor Cyan
    New-Item -ItemType Directory -Force -Path $dest | Out-Null
    # The TOC is the list of what ships (subfolders included).
    $lua = @(Get-Content -LiteralPath (Join-Path $RepoRoot "GlassHouse.toc") | ForEach-Object { $_.Trim() } |
        Where-Object { $_ -notmatch "^#" -and $_ -match "[.]lua$" })
    # Our own textures ship too (Media\*.tga), once there are some.
    $media = @(Get-ChildItem -LiteralPath (Join-Path $RepoRoot "Media") -Filter *.tga -File -ErrorAction SilentlyContinue |
        ForEach-Object { "Media\" + $_.Name })
    $files = @("GlassHouse.toc", "LICENSE") + $lua + $media
    foreach ($f in $files) {
        $src = Join-Path $RepoRoot $f
        $to = Join-Path $dest $f
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $to) | Out-Null
        if ($f -like "*.toc") {
            (Get-Content -LiteralPath $src -Raw) -replace '## Version: @project-version@', '## Version: dev' |
                Set-Content -LiteralPath $to -NoNewline
        } else {
            Copy-Item -LiteralPath $src -Destination $to -Force
        }
        Write-Host "  $f"
    }
    # A file removed from the repo must not linger where the client finds it.
    $keep = $files | ForEach-Object { $_.Replace("/", "\") }
    Get-ChildItem -LiteralPath $dest -File -Recurse | Where-Object { $_.FullName -notlike (Join-Path $dest "Libs\*") } |
        ForEach-Object {
            $rel = $_.FullName.Substring($dest.Length + 1)
            if ($keep -notcontains $rel) {
                Write-Host "  removing stale $rel" -ForegroundColor DarkYellow
                Remove-Item -LiteralPath $_.FullName -Force
            }
        }
}

# The probe and its host, through ForeverProbe's own deploy -Module: it checks
# the module (TOC dependency, listed files, luac -p) before copying anything,
# then deploys the host, then the module, stamps its TOC and lints its globals.
function Deploy-Probe {
    $module = Join-Path $RepoRoot "Tools\GlassHouseProbe"
    if (-not (Test-Path -LiteralPath (Join-Path $module "GlassHouseProbe.toc"))) {
        Write-Error "No probe at $module yet; nothing was deployed for the probe."; exit 1
    }
    $fpDeploy = Join-Path $ForeverProbe "Tools\deploy.ps1"
    if (-not (Test-Path -LiteralPath $fpDeploy)) {
        Write-Error "ForeverProbe checkout not found at $ForeverProbe (clone github.com/Spotnick2/ForeverProbe there, or set `$env:FOREVERPROBE)"
        exit 1
    }
    # An older ForeverProbe has no -Module: PowerShell would take the unknown
    # argument silently and deploy the host alone.
    $fpParams = $null
    try { $fpParams = (Get-Command -Name $fpDeploy -ErrorAction Stop).Parameters } catch { }
    if (-not $fpParams -or -not $fpParams.ContainsKey("Module")) {
        Write-Error ("ForeverProbe at $ForeverProbe has no deploy.ps1 -Module: pull it or point `$env:FOREVERPROBE " +
            "at a current checkout. Nothing was deployed for the probe.")
        exit 1
    }
    & pwsh -NoProfile -File $fpDeploy -AddOnsPath $AddOnsPath -Module $module
    if ($LASTEXITCODE -ne 0) {
        Write-Error ("ForeverProbe's deploy failed (exit $LASTEXITCODE). A refusal from its checks copied " +
            "nothing; a failure while copying may have left ForeverProbe or GlassHouseProbe partly deployed. " +
            "Its output above says which.")
        exit 1
    }
}

if (-not $ProbeOnly) { Deploy-Addon }
if ($Probe -or $ProbeOnly) { Deploy-Probe }

Write-Host ""
Write-Host "/reload to load it." -ForegroundColor Yellow
Write-Host "In game:  /console scriptErrors 1   then   /gh   (probe: /fp steps; its lines in /fp)" -ForegroundColor Green
