# Runs PSScriptAnalyzer and writes its findings as JSON, for report.py.
#
#   psscriptanalyzer.ps1 <the module's directory> <file with one path per line> <out.json>
#
# Left out: PSAvoidUsingWriteHost. Scripts here talk to the person who runs
# them, and Write-Host is what does that.
param([string]$Module, [string]$List, [string]$Out)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $Module 'PSScriptAnalyzer.psd1')
$found = @(foreach ($path in Get-Content $List) {
        Invoke-ScriptAnalyzer -Path $path -ExcludeRule PSAvoidUsingWriteHost | ForEach-Object {
            [ordered]@{
                rule = $_.RuleName; severity = "$($_.Severity)"; message = $_.Message
                path = ($path -replace '^\./', ''); line = $_.Line; column = $_.Column
            }
        }
    })
ConvertTo-Json -InputObject $found -Depth 3 | Set-Content -Path $Out -Encoding utf8NoBOM
