#!/usr/bin/env pwsh
# Asks osv.dev for known vulnerabilities of what is compiled into the programs: the lists artifacts/components/<platform>.json, which the builds write
# with Add-Component. Fails for one that is not in vulnerabilities.json, where the reason is why it does not concern a platform.
param([string]$folder = "$PSScriptRoot/artifacts/components", [string]$known = "$PSScriptRoot/vulnerabilities.json")
$ErrorActionPreference = 'Stop'
$service = 'https://api.osv.dev/v1'

function Send-Query([object[]]$queries) {
    $body = ConvertTo-Json @{ queries = $queries } -Depth 5 -Compress
    $answer = Invoke-RestMethod "$service/querybatch" -Method Post -Body $body -ContentType 'application/json' -MaximumRetryCount 3 -RetryIntervalSec 5
    if (@($answer.results).Count -ne $queries.Count) { throw "$service gave $(@($answer.results).Count) answers to $($queries.Count) questions." }
    return , @($answer.results)
}

$lists = @(Get-ChildItem $folder -Filter *.json | Sort-Object Name)
if (-not $lists) { throw "$folder has no list of components." }
$exceptions = @(Get-Content $known -Raw | ConvertFrom-Json)
$used = [Collections.Generic.HashSet[object]]::new()
$details = @{}
$failed = 0
foreach ($list in $lists) {
    $platform = $list.BaseName
    $components = @(Get-Content $list -Raw | ConvertFrom-Json)
    if (-not $components) { throw "$list is empty." }
    "> ${platform}: $($components.Count) components"
    $open = @($components.ForEach({ @{ component = $_; query = @{ version = $_.version; package = @{ ecosystem = $_.ecosystem; name = $_.name } } } }))
    while ($open) {
        $part = @($open | Select-Object -First 500)
        $open = @($open | Select-Object -Skip 500)
        $results = Send-Query $part.ForEach({ $_.query })
        for ($i = 0; $i -lt $part.Count; $i++) {
            $component = $part[$i].component
            foreach ($id in @($results[$i].vulns).Where({ $_ }).ForEach({ $_.id })) {
                if (-not $details[$id]) { $details[$id] = Invoke-RestMethod "$service/vulns/$id" -MaximumRetryCount 3 -RetryIntervalSec 5 }
                $names = @($id) + @($details[$id].aliases)
                $exception = $exceptions.Where({ $_.platform -ceq $platform -and $_.component -ceq $component.name -and $_.id -cin $names }, 'First')[0]
                $text = "$($component.name) $($component.version) in $($component.usedBy -join ', '): $id $($details[$id].summary)"
                if ($exception) { [void]$used.Add($exception); "known: $text`n       $($exception.reason)" }
                else { $failed++; "FOUND: $text`n       https://osv.dev/vulnerability/$id" }
            }
            # A long answer comes in pages.
            if ($results[$i].next_page_token) { $part[$i].query.page_token = $results[$i].next_page_token; $open += $part[$i] }
        }
    }
}
foreach ($exception in $exceptions.Where({ $_.platform -cin $lists.BaseName -and -not $used.Contains($_) })) { "no longer needed in vulnerabilities.json: $($exception.id) for $($exception.component)" }
if ($failed) { throw "$failed known vulnerabilities: take a newer version, or say in vulnerabilities.json why it does not concern the platform." }
'No vulnerability that concerns the programs is known.'
