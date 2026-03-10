param(
    [Parameter(Mandatory = $true)]
    [string]$InputZipName,
    [Parameter(Mandatory = $true)]
    [string]$Timestamp
)

$ErrorActionPreference = 'Stop'

function Decode-Text {
    param([string]$Text)
    if ($null -eq $Text) { return '' }
    return [System.Net.WebUtility]::HtmlDecode($Text)
}

function Escape-Single {
    param([string]$Text)
    $decoded = Decode-Text $Text
    return ($decoded -replace "'", "\\'")
}

function Escape-Triple {
    param([string]$Text)
    $decoded = Decode-Text $Text
    return ($decoded -replace "'''", "\\'\\'\\'")
}

function Node-Text {
    param(
        [xml]$Xml,
        [string]$XPath
    )
    $n = $Xml.SelectSingleNode($XPath)
    if ($null -eq $n) { return '' }
    return $n.InnerText
}

function Node-TextFrom {
    param(
        $Node,
        [string]$XPath
    )
    if ($null -eq $Node) { return '' }
    $n = $Node.SelectSingleNode($XPath)
    if ($null -eq $n) { return '' }
    return $n.InnerText
}

function Add-Line {
    param([System.Text.StringBuilder]$Builder, [string]$Line)
    [void]$Builder.AppendLine($Line)
}

# Step 0: pre-cleanup handled by caller; cleanup temp again here for safety
Remove-Item 'temp-extracted' -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item 'temp-entry-order.txt' -Force -ErrorAction SilentlyContinue

# Step 1: validate input
$inputZipPath = Join-Path 'xml-exports' $InputZipName
if (-not (Test-Path -LiteralPath $inputZipPath)) {
    throw "Input ZIP not found in xml-exports: $InputZipName"
}

# Step 2: extract
$tempDir = 'temp-extracted'
Expand-Archive -Path $inputZipPath -DestinationPath $tempDir -Force

# Step 2b: preserve ZIP order and pre-validate
Add-Type -AssemblyName System.IO.Compression.FileSystem
$zip = [System.IO.Compression.ZipFile]::OpenRead((Resolve-Path $inputZipPath))
$xmlEntries = $zip.Entries | Where-Object { $_.Name -eq 'config.xml' }
$entryPaths = @($xmlEntries | ForEach-Object { $_.FullName })
$zip.Dispose()
$entryPaths | Out-File 'temp-entry-order.txt' -Encoding UTF8

$missing = @()
foreach ($entry in $entryPaths) {
    $fullPath = Join-Path $tempDir $entry
    if (-not (Test-Path -LiteralPath $fullPath)) { $missing += $entry }
}
Write-Host "Valid XML files: $($entryPaths.Count - $missing.Count) of $($entryPaths.Count)"

# Step 3: convert into single combined groovy
if (-not (Test-Path 'output')) { New-Item -ItemType Directory -Path 'output' | Out-Null }
$combinedGroovy = "output/jenkins-jobs-$Timestamp.groovy"
$sb = New-Object System.Text.StringBuilder

Add-Line $sb '// Generated Jenkins Job DSL'
Add-Line $sb "// Source: $InputZipName"
Add-Line $sb "// Generated on: $Timestamp"
Add-Line $sb '//'
Add-Line $sb '// This file contains all Jenkins job definitions from the XML export'
Add-Line $sb '// Import this file into Jenkins using the Job DSL plugin'
Add-Line $sb ''

$orderedEntries = Get-Content 'temp-entry-order.txt'
foreach ($entry in $orderedEntries) {
    $xmlPath = Join-Path $tempDir $entry
    if (-not (Test-Path -LiteralPath $xmlPath)) { continue }

    $raw = Get-Content -LiteralPath $xmlPath -Raw
    $raw = $raw -replace '(<\?xml\s+version=")1\.1(")', '${1}1.0${2}'
    $raw = $raw -replace "(<\?xml\s+version=')1\.1(')", '${1}1.0${2}'

    try {
        [xml]$x = $raw
    } catch {
        Add-Line $sb "// Job: $entry"
        Add-Line $sb '// Unsupported/invalid XML: parse error'
        Add-Line $sb ''
        Add-Line $sb ''
        continue
    }

    $jobName = ($entry -replace '/config.xml$', '' -replace '\\config.xml$', '')
    $root = $x.DocumentElement.Name

    if ($root -eq 'flow-definition') {
        $def = $x.SelectSingleNode('/flow-definition/definition')
        if ($def -ne $null) {
            $defClass = $def.GetAttribute('class')
            if ($defClass -like '*CpsFlowDefinition*') {
                $script = Node-TextFrom $def 'script'
                if ($script -match 'properties\s*\(') {
                    Add-Line $sb '// NOTE: Pipeline-managed properties detected'
                }
            } elseif ($defClass -like '*CpsScmFlowDefinition*') {
                Add-Line $sb '// NOTE: Cannot determine if pipeline-managed (Jenkinsfile in SCM)'
            }
        }
    }

    Add-Line $sb "// Job: $jobName"

    if ($root -eq 'flow-definition') {
        Add-Line $sb "pipelineJob('$([string](Escape-Single $jobName))') {"
    } elseif ($root -eq 'project') {
        Add-Line $sb "job('$([string](Escape-Single $jobName))') {"
    } else {
        Add-Line $sb "// Unsupported job type: $root"
        Add-Line $sb ''
        Add-Line $sb ''
        continue
    }

    $description = Node-Text $x '/*/description'
    if (-not [string]::IsNullOrWhiteSpace($description)) {
        Add-Line $sb "    description('''$([string](Escape-Triple $description))''')"
    }

    $assignedNode = Node-Text $x '/*/assignedNode'
    if (-not [string]::IsNullOrWhiteSpace($assignedNode)) {
        Add-Line $sb "    label('$([string](Escape-Single $assignedNode))')"
    }

    $paramNodes = $x.SelectNodes('//parameterDefinitions/*')
    if ($paramNodes -ne $null -and $paramNodes.Count -gt 0) {
        Add-Line $sb '    parameters {'
        foreach ($p in $paramNodes) {
            $pname = [string](Escape-Single (Node-TextFrom $p 'name'))
            $pdesc = [string](Escape-Single (Node-TextFrom $p 'description'))
            switch ($p.Name) {
                'hudson.model.ChoiceParameterDefinition' {
                    $choiceNodes = $p.SelectNodes('choices//string')
                    $choices = @()
                    foreach ($c in $choiceNodes) { $choices += "'" + [string](Escape-Single $c.InnerText) + "'" }
                    if ($choices.Count -eq 0) { $choices = @("''") }
                    Add-Line $sb "        choiceParam('$pname', [$($choices -join ', ')], '$pdesc')"
                }
                'hudson.model.StringParameterDefinition' {
                    $defVal = [string](Escape-Single (Node-TextFrom $p 'defaultValue'))
                    Add-Line $sb "        stringParam('$pname', '$defVal', '$pdesc')"
                }
                'hudson.model.PasswordParameterDefinition' {
                    Add-Line $sb "        password('$pname', '', '$pdesc')"
                }
                'hudson.model.BooleanParameterDefinition' {
                    $defBool = (((Node-TextFrom $p 'defaultValue') -eq 'true')).ToString().ToLower()
                    Add-Line $sb "        booleanParam('$pname', $defBool, '$pdesc')"
                }
                default { }
            }
        }
        Add-Line $sb '    }'
    }

    $bd = $x.SelectSingleNode('/*/properties/jenkins.model.BuildDiscarderProperty/strategy')
    if ($bd -ne $null) {
        $numToKeep = Node-TextFrom $bd 'numToKeepStr|numToKeep'
        $daysToKeep = Node-TextFrom $bd 'daysToKeepStr|daysToKeep'
        $artifactNumToKeep = Node-TextFrom $bd 'artifactNumToKeepStr|artifactNumToKeep'
        $artifactDaysToKeep = Node-TextFrom $bd 'artifactDaysToKeepStr|artifactDaysToKeep'
        if ([string]::IsNullOrWhiteSpace($numToKeep)) { $numToKeep = '-1' }
        if ([string]::IsNullOrWhiteSpace($daysToKeep)) { $daysToKeep = '-1' }
        if ([string]::IsNullOrWhiteSpace($artifactNumToKeep)) { $artifactNumToKeep = '-1' }
        if ([string]::IsNullOrWhiteSpace($artifactDaysToKeep)) { $artifactDaysToKeep = '-1' }

        Add-Line $sb '    logRotator {'
        Add-Line $sb "        numToKeep($numToKeep)"
        Add-Line $sb "        daysToKeep($daysToKeep)"
        Add-Line $sb "        artifactNumToKeep($artifactNumToKeep)"
        Add-Line $sb "        artifactDaysToKeep($artifactDaysToKeep)"
        Add-Line $sb '    }'
    }

    $disable = $x.SelectSingleNode('/*/properties/*[contains(name(),"DisableConcurrentBuildsJobProperty")]')
    if ($disable -ne $null) { Add-Line $sb '    disableConcurrentBuilds()' }

    if ($root -eq 'flow-definition') {
        $triggerNodes = $x.SelectNodes('/flow-definition/properties/org.jenkinsci.plugins.workflow.job.properties.PipelineTriggersJobProperty/triggers/*')
    } else {
        $triggerNodes = $x.SelectNodes('/project/triggers/*')
    }

    if ($triggerNodes -ne $null -and $triggerNodes.Count -gt 0) {
        Add-Line $sb '    triggers {'
        foreach ($t in $triggerNodes) {
            switch ($t.Name) {
                'hudson.triggers.TimerTrigger' {
                    $spec = [string](Escape-Single (Node-TextFrom $t 'spec'))
                    if (-not [string]::IsNullOrWhiteSpace($spec)) { Add-Line $sb "        cron('$spec')" }
                }
                'hudson.triggers.SCMTrigger' {
                    $spec = [string](Escape-Single (Node-TextFrom $t 'spec'))
                    if (-not [string]::IsNullOrWhiteSpace($spec)) { Add-Line $sb "        scm('$spec')" }
                }
                'com.cloudbees.jenkins.GitHubPushTrigger' {
                    Add-Line $sb '        githubPush()'
                }
                default { }
            }
        }
        Add-Line $sb '    }'
    }

    if ($root -eq 'flow-definition') {
        $defNode = $x.SelectSingleNode('/flow-definition/definition')
        if ($defNode -ne $null) {
            $defClass = $defNode.GetAttribute('class')
            if ($defClass -like '*CpsFlowDefinition*') {
                $script = [string](Escape-Triple (Node-TextFrom $defNode 'script'))
                $sandbox = (((Node-TextFrom $defNode 'sandbox') -eq 'true')).ToString().ToLower()
                Add-Line $sb '    definition {'
                Add-Line $sb '        cps {'
                Add-Line $sb "            script('''$script''')"
                Add-Line $sb "            sandbox($sandbox)"
                Add-Line $sb '        }'
                Add-Line $sb '    }'
            } elseif ($defClass -like '*CpsScmFlowDefinition*') {
                $url = [string](Escape-Single (Node-TextFrom $defNode 'scm/userRemoteConfigs/hudson.plugins.git.UserRemoteConfig/url|scm/userRemoteConfigs/*/url'))
                $cred = [string](Escape-Single (Node-TextFrom $defNode 'scm/userRemoteConfigs/hudson.plugins.git.UserRemoteConfig/credentialsId|scm/userRemoteConfigs/*/credentialsId'))
                $branch = [string](Escape-Single (Node-TextFrom $defNode 'scm/branches/hudson.plugins.git.BranchSpec/name|scm/branches/*/name'))
                if ([string]::IsNullOrWhiteSpace($branch)) { $branch = '*/master' }
                $scriptPath = [string](Escape-Single (Node-TextFrom $defNode 'scriptPath'))

                Add-Line $sb '    definition {'
                Add-Line $sb '        cpsScm {'
                Add-Line $sb '            scm {'
                Add-Line $sb '                git {'
                Add-Line $sb '                    remote {'
                if (-not [string]::IsNullOrWhiteSpace($url)) { Add-Line $sb "                        url('$url')" }
                if (-not [string]::IsNullOrWhiteSpace($cred)) { Add-Line $sb "                        credentials('$cred')" }
                Add-Line $sb '                    }'
                Add-Line $sb "                    branch('$branch')"
                Add-Line $sb '                }'
                Add-Line $sb '            }'
                if (-not [string]::IsNullOrWhiteSpace($scriptPath)) { Add-Line $sb "            scriptPath('$scriptPath')" }
                Add-Line $sb '            lightweight(true)'
                Add-Line $sb '        }'
                Add-Line $sb '    }'
            }
        }
    }

    if ($root -eq 'project') {
        $scmNode = $x.SelectSingleNode('/project/scm')
        if ($scmNode -ne $null -and ($scmNode.GetAttribute('class') -like '*GitSCM*')) {
            $url = [string](Escape-Single (Node-Text $x '/project/scm/userRemoteConfigs/hudson.plugins.git.UserRemoteConfig/url|/project/scm/userRemoteConfigs/*/url'))
            $cred = [string](Escape-Single (Node-Text $x '/project/scm/userRemoteConfigs/hudson.plugins.git.UserRemoteConfig/credentialsId|/project/scm/userRemoteConfigs/*/credentialsId'))
            $branch = [string](Escape-Single (Node-Text $x '/project/scm/branches/hudson.plugins.git.BranchSpec/name|/project/scm/branches/*/name'))
            if ([string]::IsNullOrWhiteSpace($branch)) { $branch = '*/master' }

            Add-Line $sb '    scm {'
            Add-Line $sb '        git {'
            Add-Line $sb '            remote {'
            if (-not [string]::IsNullOrWhiteSpace($url)) { Add-Line $sb "                url('$url')" }
            if (-not [string]::IsNullOrWhiteSpace($cred)) { Add-Line $sb "                credentials('$cred')" }
            Add-Line $sb '            }'
            Add-Line $sb "            branch('$branch')"
            Add-Line $sb '        }'
            Add-Line $sb '    }'
        }

        $shellNodes = $x.SelectNodes('/project/builders/hudson.tasks.Shell/command')
        if ($shellNodes -ne $null -and $shellNodes.Count -gt 0) {
            Add-Line $sb '    steps {'
            foreach ($sn in $shellNodes) {
                $cmd = [string](Escape-Single $sn.InnerText)
                Add-Line $sb "        shell('$cmd')"
            }
            Add-Line $sb '    }'
        }

        $artifactNodes = $x.SelectNodes('/project/publishers/hudson.tasks.ArtifactArchiver/artifacts')
        if ($artifactNodes -ne $null -and $artifactNodes.Count -gt 0) {
            Add-Line $sb '    publishers {'
            foreach ($an in $artifactNodes) {
                $pat = [string](Escape-Single $an.InnerText)
                if (-not [string]::IsNullOrWhiteSpace($pat)) {
                    Add-Line $sb '        archiveArtifacts {'
                    Add-Line $sb "            pattern('$pat')"
                    Add-Line $sb '        }'
                }
            }
            Add-Line $sb '    }'
        }
    }

    Add-Line $sb '}'
    Add-Line $sb ''
    Add-Line $sb ''
}

$combinedGroovyFullPath = Join-Path (Get-Location) $combinedGroovy
[System.IO.File]::WriteAllText($combinedGroovyFullPath, $sb.ToString(), [System.Text.UTF8Encoding]::new($false))
Write-Host "Generated: $combinedGroovy"

# Step 4: archive
$outputZip = "output/$($InputZipName -replace '\.zip$','')_dsl_$Timestamp.zip"
Compress-Archive -Path $combinedGroovy -DestinationPath $outputZip -Force
Write-Host "Archive: $outputZip"

# Step 5: cleanup
Remove-Item 'temp-extracted' -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item 'temp-entry-order.txt' -Force -ErrorAction SilentlyContinue
Get-ChildItem -Path '.' -Filter 'temp*.txt' -File | Remove-Item -Force -ErrorAction SilentlyContinue
Get-ChildItem 'output' -Directory | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue

$groovyFiles = Get-ChildItem 'output/jenkins-jobs-*.groovy' | Sort-Object LastWriteTime -Descending
if ($groovyFiles.Count -gt 1) { $groovyFiles | Select-Object -Skip 1 | Remove-Item -Force }

Write-Host 'Cleanup done'
