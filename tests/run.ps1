<#
    run.ps1 - Syntax-check the addon and run every tests\test_*.lua under Lua 5.1,
    through WowTestKit's runner at the commit tests\kit.pin names (its README).

    Usage:
        pwsh tests/run.ps1
        pwsh tests/run.ps1 -Lua "C:\path\to\lua5.1.exe"
        pwsh tests/run.ps1 -KitDev        # the ..\WowTestKit working copy instead of the pin
#>

param(
    [string]$Lua = "C:\Program Files (x86)\Lua\5.1\lua.exe",
    [switch]$KitDev
)

$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent $PSScriptRoot

. (Join-Path $PSScriptRoot "kit.ps1")
$kit = Get-WowTestKit -RepoRoot $RepoRoot -KitDev:$KitDev

# The TOC's files are syntax-checked by the kit (the TOC is the list, so a new
# file cannot go unchecked). A probe's files join -Extra when the probe exists.
$extra = @()
$probeToc = Join-Path $RepoRoot "Tools\GlassHouseProbe\GlassHouseProbe.toc"
if (Test-Path -LiteralPath $probeToc) {
    $extra = @(Get-Content $probeToc | ForEach-Object { $_.Trim() } |
        Where-Object { $_ -notmatch "^#" -and $_ -match "[.]lua$" } | ForEach-Object { "Tools\GlassHouseProbe\$_" })
}
& (Join-Path $kit "scripts\run.ps1") -RepoRoot $RepoRoot -Toc "GlassHouse.toc" -Extra $extra -Lua $Lua
exit $LASTEXITCODE
