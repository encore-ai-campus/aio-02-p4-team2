[CmdletBinding()]
param(
    [ValidateSet('Gui', 'Cli')]
    [string]$Mode = 'Gui',
    [string[]]$Request,
    [string]$BrunoExecutable
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$collection = Join-Path $root 'bruno'
$config = Join-Path $root '.env'
$defaults = [ordered]@{ POLICYFLOW_N8N_PORT = '15678'; POLICYFLOW_MOCK_PORT = '18000' }

$fromConfig = @{}
if (Test-Path -LiteralPath $config -PathType Leaf) {
    foreach ($line in Get-Content -LiteralPath $config) {
        if ($line -match '^\s*(?:export\s+)?(?<name>POLICYFLOW_(?:N8N|MOCK)_PORT)\s*=\s*(?<value>.*)$') {
            $fromConfig[$Matches.name] = $Matches.value
        }
    }
}
$ports = @{}
foreach ($name in $defaults.Keys) {
    $value = [Environment]::GetEnvironmentVariable($name, 'Process')
    if ($null -eq $value -and $fromConfig.ContainsKey($name)) {
        $entry = $fromConfig[$name]
        if ($entry -notmatch '^(?:"(?<quoted>\d*)"|''(?<quoted>\d*)''|(?<number>\d*))(?:\s+#.*|\s*)$' -and
            $entry -notmatch '^\s*#') {
            throw ".env의 $name 항목에 숫자 포트를 입력해 주세요."
        }
        $value = if ($Matches.quoted) { $Matches.quoted } else { $Matches.number }
    }
    if ([string]::IsNullOrEmpty($value)) { $value = $defaults[$name] }
    $port = 0
    if ($value -notmatch '^\d+$' -or -not [int]::TryParse($value, [ref]$port) -or
        $port -lt 1 -or $port -gt 65535) {
        throw "$name 항목은 1~65535 사이의 숫자여야 합니다."
    }
    $ports[$name] = [string]$port
}

if ($Mode -eq 'Gui') {
    if (Get-Process -Name 'Bruno' -ErrorAction SilentlyContinue) {
        throw '열려 있는 Bruno를 종료한 뒤 이 스크립트로 다시 열어 주세요.'
    }
    if (-not $BrunoExecutable) {
        $command = Get-Command 'Bruno.exe' -ErrorAction SilentlyContinue
        $BrunoExecutable = if ($command) { $command.Source } else {
            @(
                (Join-Path $env:LOCALAPPDATA 'Programs/bruno/Bruno.exe')
                (Join-Path $env:ProgramFiles 'Bruno/Bruno.exe')
            ) | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
        }
    }
    if (-not $BrunoExecutable -or -not (Test-Path -LiteralPath $BrunoExecutable -PathType Leaf)) {
        throw 'Bruno 데스크톱 앱을 설치하거나 -BrunoExecutable로 실행 파일의 전체 경로를 지정해 주세요.'
    }
} elseif (-not $Request) {
    throw 'CLI 실행에는 -Request로 실행할 Bruno 요청 파일을 지정해 주세요.'
}

$previous = @{}
Push-Location -LiteralPath $collection
try {
    foreach ($name in $defaults.Keys) {
        $previous[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
        [Environment]::SetEnvironmentVariable($name, $ports[$name], 'Process')
    }
    if ($Mode -eq 'Gui') {
        Start-Process -FilePath $BrunoExecutable -WorkingDirectory $collection
        return
    }
    $bru = Get-Command bru -CommandType Application,ExternalScript -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($bru) {
        & $bru.Source run @Request --env Local
    } else {
        & npx.cmd --offline --yes --package '@usebruno/cli@4.3.0' bru run @Request --env Local
    }
    if ($global:LASTEXITCODE -ne 0) {
        throw "Bruno CLI가 종료 코드 $global:LASTEXITCODE 를 반환했습니다."
    }
} finally {
    foreach ($name in $previous.Keys) {
        if ($null -eq $previous[$name]) {
            Remove-Item -LiteralPath "Env:$name" -ErrorAction SilentlyContinue
        } else {
            [Environment]::SetEnvironmentVariable($name, $previous[$name], 'Process')
        }
    }
    Pop-Location
}
