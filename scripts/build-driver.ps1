<#
=============================================================================
 build-driver.ps1 - fetch pinned virtio-win, apply viogpu-custom changes,
 build viogpudo, and test-sign it. Run inside an EWDK build environment
 (LaunchBuildEnv.cmd) or with -EwdkRoot pointing at a mounted EWDK.

 Host = your Windows dev box or the GitHub Actions windows runner.
=============================================================================
#>
[CmdletBinding()]
param(
    # --- CONFIG BLOCK (overridable from the command line) --------------------
    [string]$ConfigFile = (Join-Path $PSScriptRoot "..\config.env"),
    [string]$WorkDir    = (Join-Path $PSScriptRoot "..\.build\driver"),
    [string]$EwdkRoot   = $env:EWDK_ROOT,     # e.g. D:\  (root of mounted EWDK)
    [string]$Arch       = "x64",
    [string]$Configuration = "Release"
    # -------------------------------------------------------------------------
)
$ScriptVersion = "0.1.0"
$ErrorActionPreference = "Stop"
Write-Host "[build-driver] version $ScriptVersion"

# --- parse config.env --------------------------------------------------------
$cfg = @{}
Get-Content $ConfigFile | ForEach-Object {
    $l = $_.Trim()
    if ($l -and -not $l.StartsWith("#") -and $l.Contains("=")) {
        $k,$v = $l.Split("=",2); $cfg[$k.Trim()] = $v.Trim().Trim('"')
    }
}
$root = Resolve-Path (Join-Path $PSScriptRoot "..")
Write-Host "[build-driver] virtio-win ref $($cfg.VIRTIO_WIN_REF)  VEN=$($cfg.PCI_VENDOR_ID) DEV=$($cfg.PCI_DEVICE_ID)"

# --- fetch pinned virtio-win -------------------------------------------------
New-Item -ItemType Directory -Force -Path $WorkDir | Out-Null
$src = Join-Path $WorkDir "virtio-win"
if (-not (Test-Path (Join-Path $src ".git"))) { git init -q $src; git -C $src remote add origin $cfg.VIRTIO_WIN_REPO }
git -C $src fetch --depth 1 origin $cfg.VIRTIO_WIN_REF
git -C $src checkout -q -f FETCH_HEAD
git -C $src clean -fdq

# --- apply patch + identity --------------------------------------------------
Get-ChildItem (Join-Path $root "patches\viogpu\*.patch") | ForEach-Object {
    Write-Host "[build-driver] apply $($_.Name)"
    git -C $src apply --check $_.FullName
    git -C $src apply $_.FullName
}
# apply-identity.sh is bash+python3 (both ship on the GitHub windows runner)
bash (Join-Path $root "scripts/apply-identity.sh") $src

# --- build viogpudo ----------------------------------------------------------
# Expect msbuild on PATH (EWDK LaunchBuildEnv sets this up). If -EwdkRoot is
# given, source its environment first.
if ($EwdkRoot) { & (Join-Path $EwdkRoot "BuildEnv\SetupBuildEnv.cmd") | Out-Null }
$proj = Join-Path $src "viogpu\viogpudo\viogpudo.vcxproj"
msbuild $proj /p:Configuration=$Configuration /p:Platform=$Arch /p:SignMode=Off /m

# --- locate output + test-sign ----------------------------------------------
$out = Get-ChildItem -Path $src -Recurse -Filter viogpudo.sys |
       Where-Object { $_.FullName -match "$Arch" } | Select-Object -First 1
if (-not $out) { throw "viogpudo.sys not found after build" }
$outDir = $out.Directory.FullName
Write-Host "[build-driver] built: $($out.FullName)"

$cert = New-SelfSignedCertificate -Type CodeSigningCert -Subject "CN=viogpu-custom test" `
        -CertStoreLocation Cert:\CurrentUser\My -KeyUsage DigitalSignature -KeyExportPolicy Exportable
$inf = Join-Path $outDir "viogpudo.inf"
if (-not (Test-Path $inf)) { Copy-Item (Join-Path $src "viogpu\viogpudo\viogpudo.inf") $outDir -EA SilentlyContinue }
inf2cat /driver:$outDir /os:10_X64 /verbose
$signtool = (Get-ChildItem "$env:WindowsSdkDir\bin\*\x64\signtool.exe" -EA SilentlyContinue | Select-Object -First 1)
if (-not $signtool) { $signtool = "signtool" }
& $signtool sign /fd sha256 /a /s My /n "viogpu-custom test" (Join-Path $outDir "viogpudo.cat")
& $signtool sign /fd sha256 /a /s My /n "viogpu-custom test" $out.FullName

Write-Host "[build-driver] signed with local test certificate."
Write-Host "[build-driver] On the TEST guest (admin cmd), enable test signing + trust the cert, then install the .inf."
