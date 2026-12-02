[CmdletBinding()]
param([Parameter(Mandatory)] [string[]] $Path)

$ErrorActionPreference = 'Stop'

$secretPattern = '(?i)sk-[\w-]{20,}|\b\d{6,}:[\w-]{25,}\b|\b(?:Bearer|Basic)\s+[A-Za-z0-9._+/=-]{12,}\b|postgres(?:ql)?://[^:@\s]+:[^@\s]+@'
$literalCredentialKey = '^(?:x[-_])?(?:api[-_]?key|admin[-_]?key|access[-_]?token|auth[-_]?token|bot[-_]?token|hmac[-_]?secret|password|secret|authorization)$'
$nonDemoEmail = '(?i)[A-Z0-9._%+-]+@(?!example\.com\b)[A-Z0-9.-]+\.[A-Z]{2,}'

function Assert-CleanExport {
    param($Value)

    if ($Value -is [System.Collections.IDictionary]) {
        if ($Value['name'] -is [string] -and $Value['name'] -match $literalCredentialKey -and
            $Value['value'] -is [string] -and $Value['value'].Length -gt 0 -and
            $Value['value'] -notmatch '^\s*=\{\{') {
            throw 'An inline authentication header was found.'
        }
        foreach ($key in $Value.Keys) {
            if ($key -in @('credentials', 'pinData')) {
                throw "Remove the '$key' property before sharing the export."
            }
            $entry = $Value[$key]
            if ($key -match $literalCredentialKey -and $entry -is [string] -and
                $entry.Length -gt 0 -and $entry -notmatch '^\s*=\{\{') {
                throw 'An inline credential-like value was found.'
            }
            if ($key -in @('telegram_user_id', 'chat_id', 'birth_date') -and
                $null -ne $entry -and [string]$entry -match '^\d{4,}(?:-\d{2}-\d{2})?$') {
                throw 'A literal personal field was found.'
            }
            Assert-CleanExport $entry
        }
    }
    elseif ($Value -is [array]) {
        foreach ($entry in $Value) { Assert-CleanExport $entry }
    }
    elseif ($Value -is [string] -and ($Value -match $secretPattern -or $Value -match $nonDemoEmail)) {
        throw 'A secret or non-demo email pattern was found.'
    }
}

foreach ($sourcePath in $Path) {
    $item = Get-Item -LiteralPath $sourcePath
    $files = if ($item.PSIsContainer) {
        Get-ChildItem -LiteralPath $item.FullName -File -Filter '*.json'
    } else {
        $item
    }
    if (-not $files) { throw 'No workflow JSON files were found.' }

    foreach ($file in $files) {
        try {
            $workflow = ConvertFrom-Json -AsHashtable -NoEnumerate -Depth 100 -InputObject (
                [System.IO.File]::ReadAllText($file.FullName)
            )
        } catch {
            throw 'The workflow export is not valid JSON.'
        }
        $entries = @($workflow)
        if ($entries.Count -eq 0 -or @($entries | Where-Object {
            $_ -isnot [System.Collections.IDictionary] -or $_.nodes -isnot [array]
        }).Count -gt 0) {
            throw 'Expected an n8n workflow object or array of workflow objects.'
        }
        Assert-CleanExport $workflow
        Write-Output ("Checked " + $file.Name)
    }
}
