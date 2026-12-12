[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Invoke-NestedPwsh.ps1')

$repositoryRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$launchGuard = Join-Path $repositoryRoot 'build/Test-NestedPwshLaunch.ps1'
& $launchGuard -SelfTest
if ($LASTEXITCODE -ne 0) { throw 'Nested PowerShell launch guard self-test failed.' }
& $launchGuard
if ($LASTEXITCODE -ne 0) { throw 'Nested PowerShell launch guard failed.' }
$validatorPath = Join-Path $PSScriptRoot 'Validate-ReleaseContract.ps1'
$resolverPath = Join-Path $PSScriptRoot 'Resolve-ReleaseVersion.ps1'
$documentedExamplePath = Join-Path $PSScriptRoot 'Test-DocumentedExample.ps1'
$visualStudioArtifactsPath = Join-Path $PSScriptRoot 'Test-VisualStudioArtifacts.ps1'
$scratchRoot = [IO.Path]::GetTempPath()
$fixtureRoot = Join-Path $scratchRoot "logleak-release-contract-$([guid]::NewGuid().ToString('N'))"
$releaseDate = '2026-09-16'

function New-Fixture {
    param(
        [Parameter(Mandatory)][string] $Path,
        [Parameter(Mandatory)][string] $Changelog,
        [string] $SourceVersion = '0.1.0',
        [string] $InstallVersion = $SourceVersion,
        [string] $ShippingPackageVersion = '0.1.0',
        [Parameter(Mandatory)][string] $TelemetryVersion,
        [Parameter(Mandatory)][string] $LoggingVersion
    )

    New-Item -ItemType Directory -Force -Path (Join-Path $Path 'build') | Out-Null
    New-Item -ItemType Directory -Force -Path (Join-Path $Path 'src/KeelMatrix.LogLeak') | Out-Null

    @"
<Project>
  <PropertyGroup>
    <Version>$SourceVersion</Version>
    <PackageVersion>`$(Version)</PackageVersion>
  </PropertyGroup>
</Project>
"@ | Set-Content -LiteralPath (Join-Path $Path 'Directory.Build.props') -Encoding utf8NoBOM

    @"
<Project>
  <ItemGroup>
    <PackageVersion Include="KeelMatrix.LogLeak" Version="[$ShippingPackageVersion]" />
    <PackageVersion Include="KeelMatrix.Telemetry" Version="$TelemetryVersion" />
    <PackageVersion Include="Microsoft.Extensions.Logging.Abstractions" Version="$LoggingVersion" />
  </ItemGroup>
</Project>
"@ | Set-Content -LiteralPath (Join-Path $Path 'Directory.Packages.props') -Encoding utf8NoBOM

    @"
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <PackageId>KeelMatrix.LogLeak</PackageId>
  </PropertyGroup>
  <ItemGroup>
    <PackageReference Include="KeelMatrix.Telemetry" />
    <PackageReference Include="Microsoft.Extensions.Logging.Abstractions" />
  </ItemGroup>
</Project>
"@ | Set-Content -LiteralPath (Join-Path $Path 'src/KeelMatrix.LogLeak/KeelMatrix.LogLeak.csproj') -Encoding utf8NoBOM

    @"
# KeelMatrix.LogLeak

Install with `dotnet add package KeelMatrix.LogLeak --version $InstallVersion`.
"@ | Set-Content -LiteralPath (Join-Path $Path 'README.md') -Encoding utf8NoBOM
    $Changelog | Set-Content -LiteralPath (Join-Path $Path 'CHANGELOG.md') -Encoding utf8NoBOM
}

function Invoke-Scenario {
    param(
        [Parameter(Mandatory)][string] $Name,
        [Parameter(Mandatory)][string] $Changelog,
        [Parameter(Mandatory)][bool] $ShouldPass,
        [string] $Tag = 'v0.1.0',
        [string] $Version = '0.1.0',
        [string] $SourceVersion = '0.1.0',
        [string] $InstallVersion = $SourceVersion,
        [string] $ShippingPackageVersion = '0.1.0',
        [string] $TelemetryVersion = '[0.1.1, 0.2.0)',
        [string] $LoggingVersion = '8.0.3',
        [string] $ReleaseKind = 'FirstPublic',
        [string] $ExpectedDiagnostic
    )

    $scenarioRoot = Join-Path $fixtureRoot ($Name -replace '[^A-Za-z0-9-]', '-')
    New-Fixture $scenarioRoot $Changelog $SourceVersion $InstallVersion $ShippingPackageVersion -TelemetryVersion $TelemetryVersion -LoggingVersion $LoggingVersion

    $arguments = @(
        '-NoProfile',
        '-File', $validatorPath,
        '-RepositoryRoot', $scenarioRoot,
        '-Version', $Version,
        '-Tag', $Tag,
        '-ExpectedReleaseDate', $releaseDate,
        '-ReleaseKind', $ReleaseKind
    )
    $command = "pwsh " + (($arguments | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } }) -join ' ')
    $stopwatch = [Diagnostics.Stopwatch]::StartNew()
    $output = @(Invoke-NestedPwsh -ArgumentList $arguments 2>&1 | Out-String)
    $exitCode = $LASTEXITCODE
    $stopwatch.Stop()

    Write-Host "[$Name]"
    Write-Host "Command: $command"
    if ($output.Count -gt 0 -and $output.Trim() -ne '') {
        Write-Host $output.Trim()
    }
    Write-Host "Exit code: $exitCode; duration $($stopwatch.Elapsed.ToString('hh\:mm\:ss\.fff'))"

    if ($ShouldPass -and $exitCode -ne 0) {
        throw "Scenario '$Name' should pass but exited $exitCode."
    }
    if (-not $ShouldPass -and $exitCode -eq 0) {
        throw "Scenario '$Name' should fail but passed."
    }
    if ($ExpectedDiagnostic -and $output -notmatch [regex]::Escape($ExpectedDiagnostic)) {
        throw "Scenario '$Name' did not contain expected diagnostic '$ExpectedDiagnostic'."
    }
}

function Test-ReleaseResolver {
    $outputPath = Join-Path $fixtureRoot 'resolver-output.txt'
    $head = (& git -C $repositoryRoot rev-parse HEAD).Trim()
    $commitDate = (& git -C $repositoryRoot show -s --format=%cs $head).Trim()
    $arguments = @(
        '-NoProfile',
        '-File', $resolverPath,
        '-RepositoryRoot', $repositoryRoot,
        '-Tag', 'v0.1.1',
        '-RefType', 'tag',
        '-ExpectedCommit', $head,
        '-OutputPath', $outputPath,
        '-TagCommitOverride', $head,
        '-CommitDateOverride', $commitDate
    )
    $stopwatch = [Diagnostics.Stopwatch]::StartNew()
    $output = @(Invoke-NestedPwsh -ArgumentList $arguments 2>&1 | Out-String)
    $exitCode = $LASTEXITCODE
    $stopwatch.Stop()

    Write-Host '[release-resolver]'
    if ($output.Count -gt 0 -and $output.Trim() -ne '') {
        Write-Host $output.Trim()
    }
    Write-Host "Exit code: $exitCode; duration $($stopwatch.Elapsed.ToString('hh\:mm\:ss\.fff'))"
    if ($exitCode -ne 0) {
        throw "Release resolver should pass but exited $exitCode."
    }

    $values = @{}
    foreach ($line in @(Get-Content -LiteralPath $outputPath)) {
        $parts = $line -split '=', 2
        if ($parts.Count -eq 2) {
            $values[$parts[0]] = $parts[1]
        }
    }

    $version = [string] $values['version']
    if ($version -ne '0.1.1') {
        throw "Release resolver output version '$version'; expected '0.1.1'."
    }
    $expectedArtifacts = @(
        "KeelMatrix.LogLeak.$version.nupkg"
        "KeelMatrix.LogLeak.$version.snupkg"
    ) | Sort-Object
    $actualArtifactNames = @(
        "KeelMatrix.LogLeak.$($values['version']).nupkg"
        "KeelMatrix.LogLeak.$($values['version']).snupkg"
    ) | Sort-Object
    if (Compare-Object -ReferenceObject $expectedArtifacts -DifferenceObject $actualArtifactNames) {
        throw "Release artifact naming did not follow resolver output."
    }
}

function Test-WorkflowTrigger {
    $workflowPath = Join-Path $repositoryRoot '.github/workflows/release.yml'
    $workflowText = Get-Content -LiteralPath $workflowPath -Raw
    $tagPatternMatch = [regex]::Match(
        $workflowText,
        '(?m)^\s*tags:\s*\r?\n\s*-\s*[''\"](?<pattern>[^''\"]+)[''\"]\s*$'
    )
    if (-not $tagPatternMatch.Success) {
        throw "Could not read the release tag pattern from '$workflowPath'."
    }

    $tagPattern = $tagPatternMatch.Groups['pattern'].Value
    $releaseDocumentationPath = Join-Path $repositoryRoot 'docs/RELEASE.md'
    $releaseDocumentation = Get-Content -LiteralPath $releaseDocumentationPath -Raw
    $documentationContainsPattern = $releaseDocumentation.Contains($tagPattern)
    $releaseTag = 'v0.1.1'
    $nonReleaseTag = 'release-0.1.1'
    $releaseTagMatches = $releaseTag -like $tagPattern
    $nonReleaseMatches = $nonReleaseTag -like $tagPattern
    $workflowUsesSubsequentContract = $workflowText.Contains('-ReleaseKind Subsequent', [StringComparison]::Ordinal)
    $documentationUsesSubsequentContract = $releaseDocumentation.Contains('-ReleaseKind Subsequent', [StringComparison]::Ordinal)

    Write-Host '[workflow-trigger]'
    Write-Host "Workflow: $workflowPath"
    Write-Host "Pattern: '$tagPattern'"
    Write-Host "Release '$releaseTag' matches: $releaseTagMatches"
    Write-Host "Non-release '$nonReleaseTag' matches: $nonReleaseMatches"
    Write-Host "Release documentation contains pattern: $documentationContainsPattern"
    Write-Host "Workflow uses subsequent release contract: $workflowUsesSubsequentContract"
    Write-Host "Release documentation uses subsequent release contract: $documentationUsesSubsequentContract"

    if (-not $documentationContainsPattern) {
        throw "Release documentation '$releaseDocumentationPath' does not contain workflow tag pattern '$tagPattern'."
    }
    if (-not $releaseTagMatches) {
        throw "Release workflow tag pattern '$tagPattern' does not match intended tag '$releaseTag'."
    }
    if (-not $workflowUsesSubsequentContract -or -not $documentationUsesSubsequentContract) {
        throw 'The published package release must validate with ReleaseKind Subsequent.'
    }
    if ($nonReleaseMatches) {
        throw "Release workflow tag pattern '$tagPattern' unexpectedly matches non-release tag '$nonReleaseTag'."
    }
}

$plannedChangelog = @'
# Changelog

## [Unreleased]

### Added

- Provides bounded sentinel verification.
'@

$finalizedChangelog = @"
# Changelog

## [Unreleased]

## [0.1.0] - $releaseDate

### Added

- Provides bounded sentinel verification for captured logging fields.
"@

$subsequentChangelog = @"
# Changelog

## [Unreleased]

## [0.1.1] - $releaseDate

### Changed

- Delegate telemetry failure handling to the shared client.
"@

$remediationPhrases = @(
    'now',
    'no longer',
    'not yet published',
    'previously',
    'formerly',
    'used to',
    'fixed',
    'fixes',
    'fixing',
    'correction',
    'corrected',
    'resolved',
    'resolution',
    'addressed',
    'addressing',
    'this removes',
    'this fixes',
    'changed from',
    'rectified',
    'rectifying',
    'replaces',
    'replacing',
    'revised',
    'revising',
    'supersedes',
    'superseded',
    'overrides',
    'rewritten',
    'unlike the earlier',
    'compared with the earlier',
    'in contrast to the previous',
    'rather than the prior'
)

$capabilityWording = @(
    'Provides bounded sentinel verification for captured logging fields.',
    'Supports structured logging fields.',
    'Reports safe finding metadata.',
    'Uses deterministic capture limits.',
    'Bounded exception and scope support.'
)

try {
    New-Item -ItemType Directory -Force -Path $fixtureRoot | Out-Null
    & $visualStudioArtifactsPath -RepositoryRoot $repositoryRoot
    if ($LASTEXITCODE -ne 0) {
        throw "Visual Studio developer-local path guard exited $LASTEXITCODE."
    }
    & $documentedExamplePath -RepositoryRoot $repositoryRoot
    Test-WorkflowTrigger
    Test-ReleaseResolver
    Invoke-Scenario -Name 'planned-unreleased-rejected' -Changelog $plannedChangelog -ShouldPass $false -ExpectedDiagnostic 'no finalized'
    Invoke-Scenario -Name 'finalized-consistent-passes' -Changelog $finalizedChangelog -ShouldPass $true
    $invalidTelemetry = [ordered]@{
        'exact-pin' = '[0.1.1]'
        'old-floor' = '[0.1.0, 0.2.0)'
        'excludes-minimum' = '(0.1.1, 0.2.0)'
        'requires-later-patch' = '[0.1.2, 0.2.0)'
        'includes-next-minor' = '[0.1.1, 0.2.0]'
        'unbounded' = '0.1.1'
    }
    foreach ($case in $invalidTelemetry.GetEnumerator()) {
        Invoke-Scenario -Name "telemetry-$($case.Key)-rejected" -Changelog $finalizedChangelog -ShouldPass $false -TelemetryVersion $case.Value -ExpectedDiagnostic 'Telemetry range'
    }
    Invoke-Scenario -Name 'other-dependency-range-rejected' -Changelog $finalizedChangelog -ShouldPass $false -LoggingVersion '[8.0.3, 9.0.0)' -ExpectedDiagnostic 'non-exact'
    Invoke-Scenario -Name 'subsequent-release-passes' -Changelog $subsequentChangelog -ShouldPass $true -ReleaseKind Subsequent -Tag 'v0.1.1' -Version '0.1.1' -SourceVersion '0.1.1' -InstallVersion '0.1.1' -ShippingPackageVersion '0.1.1'
    Invoke-Scenario -Name 'changelog-package-mismatch-rejected' -Changelog $finalizedChangelog -ShouldPass $false -SourceVersion '0.1.1' -InstallVersion '0.1.1' -ExpectedDiagnostic "source property 'Version'"
    Invoke-Scenario -Name 'shipping-package-version-mismatch-rejected' -Changelog $finalizedChangelog -ShouldPass $false -ShippingPackageVersion '0.1.1' -ExpectedDiagnostic "central shipping package 'KeelMatrix.LogLeak'"
    for ($index = 0; $index -lt $remediationPhrases.Count; $index++) {
        $phrase = $remediationPhrases[$index]
        $changelog = @"
# Changelog

## [Unreleased]

## [0.1.0] - $releaseDate

### Added

- Provides the initial capability; $phrase.
"@
        Invoke-Scenario -Name "first-release-remediation-$index" -Changelog $changelog -ShouldPass $false
    }
    for ($index = 0; $index -lt $capabilityWording.Count; $index++) {
        $changelog = @"
# Changelog

## [Unreleased]

## [0.1.0] - $releaseDate

### Added

- $($capabilityWording[$index])
"@
        Invoke-Scenario -Name "first-release-capability-$index" -Changelog $changelog -ShouldPass $true
    }
    Write-Host 'Release contract scenarios passed.'
}
finally {
    if (Test-Path -LiteralPath $fixtureRoot) {
        Remove-Item -LiteralPath $fixtureRoot -Recurse -Force
    }
}
