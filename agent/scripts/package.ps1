# Builds the agent installer: LHM DLLs, icon, PyInstaller folder, then Inno Setup.
#
#   cd agent
#   powershell -ExecutionPolicy Bypass -File scripts\package.ps1
#
# Needs the dev environment (pip install -e ".[dev,windows]" plus pyinstaller) and
# Inno Setup 6 (https://jrsoftware.org/isdl.php) for the last step.
$ErrorActionPreference = 'Stop'
Set-Location (Split-Path $PSScriptRoot -Parent)

$py = if (Test-Path .venv\Scripts\python.exe) { '.venv\Scripts\python.exe' } else { 'python' }
$version = & $py -c "import pcpulse_agent; print(pcpulse_agent.__version__)"

& $py scripts\fetch_lhm.py
if ($LASTEXITCODE) { throw 'fetch_lhm.py failed' }
& $py scripts\make_icon.py
if ($LASTEXITCODE) { throw 'make_icon.py failed' }
& $py -m PyInstaller --noconfirm pcpulse_agent.spec
if ($LASTEXITCODE) { throw 'PyInstaller failed' }
Write-Host "Agent folder: dist\PCPulseAgent"

$iscc = Get-Command iscc -ErrorAction SilentlyContinue
if (-not $iscc) {
    $candidates = @("${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe", "$env:ProgramFiles\Inno Setup 6\ISCC.exe",
                    "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe")
    $iscc = $candidates | Where-Object { Test-Path $_ } | Select-Object -First 1
}
if (-not $iscc) {
    Write-Warning 'Inno Setup 6 not found: skipping the installer. Install it, or run iscc installer\pcpulse_agent.iss yourself.'
    exit 0
}
& $iscc "/DAppVersion=$version" installer\pcpulse_agent.iss
if ($LASTEXITCODE) { throw 'iscc failed' }
Write-Host "Installer: installer\Output\PCPulseAgentSetup-$version.exe"
