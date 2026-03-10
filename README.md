# DSL Jenkins

Automated Jenkins job backup and restoration using XML to DSL conversion. A custom GitHub Copilot agent (`@dsl-converter`) reads Jenkins XML job configurations directly and converts them to Job DSL Groovy scripts — no Python or external scripts required.

## Quick Start

**Got Jenkins XML exports? Convert them with the Copilot agent!**

1. Place your XML export ZIP file in `xml-exports/`
2. Open GitHub Copilot Chat and invoke:

```
@dsl-converter Convert MyJobs.zip
```

3. The agent converts all XML files to DSL and outputs a ready-to-upload ZIP.

**What you get:**

- Automatic ZIP extraction and validation
- Prompt-based XML to DSL conversion (no Python needed)
- Single combined `.groovy` file with all jobs
- Single ZIP in `output/` folder: `MyJobs_dsl_DDMMYYYY_HHmm.zip`
- Automatic cleanup of temporary files

---

## Purpose

The DSL Jenkins project provides:

- **Disaster Recovery** — Backup Jenkins jobs as code
- **Automated Conversion** — XML to DSL transformation via Copilot agent
- **Ready-to-Upload Packages** — Single ZIP output for Jenkins

## Features

- **Single combined output** — All jobs in one `.groovy` file
- **1:1 conversion** — Every XML element maps to its DSL equivalent
- **Pipeline-managed detection** — Identifies jobs with `properties()` in Jenkinsfile
- **Original ZIP order** — Jobs appear in the same order as in the source ZIP
- Pipeline Jobs (inline CPS scripts and SCM-based Jenkinsfiles)
- Freestyle Jobs (shell steps, artifact archiving)
- Build parameters (choice, string, boolean, password)
- Build triggers and cron schedules (cron, scm, githubPush)
- SCM / Git configuration with credentials
- Log rotation settings
- Concurrent build control
- Node / label assignment

---

## How to Export Jobs from Jenkins

Before converting, you need XML files from Jenkins. Choose the method that works best:

### Method 1: Jenkins Web UI (Easiest)

1. Open your Jenkins job in browser
2. Click **Configure**
3. Scroll to bottom left → Click **"View Configuration as XML"**
4. Copy all XML content
5. Save as `job-name/config.xml` in your export directory
6. ZIP all job folders and place in `xml-exports/`

**Best for:** Quick single job export, testing

### Method 2: REST API - PowerShell (Recommended for Multiple Jobs)

**Single job export:**

```powershell
$jenkinsUrl = "https://your-jenkins-url"
$jobName = "your-job-name"
$user = "your-username"
$token = "your-api-token"

$pair = "$user:$token"
$bytes = [System.Text.Encoding]::ASCII.GetBytes($pair)
$base64 = [System.Convert]::ToBase64String($bytes)

Invoke-WebRequest `
    -Uri "$jenkinsUrl/job/$jobName/config.xml" `
    -Headers @{Authorization="Basic $base64"} `
    -OutFile "xml-exports\$jobName\config.xml"
```

**Batch export (multiple jobs):**

```powershell
$jenkinsUrl = "https://your-jenkins-url"
$user = "your-username"
$token = "your-api-token"

$jobs = @("job-1", "job-2", "job-3")

$pair = "$user:$token"
$bytes = [System.Text.Encoding]::ASCII.GetBytes($pair)
$base64 = [System.Convert]::ToBase64String($bytes)

foreach ($job in $jobs) {
    New-Item -ItemType Directory -Path "xml-exports\$job" -Force | Out-Null
    Invoke-WebRequest `
        -Uri "$jenkinsUrl/job/$job/config.xml" `
        -Headers @{Authorization="Basic $base64"} `
        -OutFile "xml-exports\$job\config.xml"
    Write-Host "Exported: $job"
}

# Create ZIP for agent
Compress-Archive -Path "xml-exports\*" -DestinationPath "xml-exports\my-jobs.zip"
```

**Best for:** Bulk exports, automation, scripting

### Method 3: Jenkins CLI

```powershell
# Download Jenkins CLI JAR
Invoke-WebRequest -Uri "http://jenkins-url/jnlpJars/jenkins-cli.jar" -OutFile "jenkins-cli.jar"

# Export single job
java -jar jenkins-cli.jar -s http://jenkins-url/ -auth user:token get-job "job-name" > xml-exports\job-name\config.xml

# Export all jobs
$jobs = java -jar jenkins-cli.jar -s http://jenkins-url/ -auth user:token list-jobs
foreach ($job in $jobs) {
    New-Item -ItemType Directory -Path "xml-exports\$job" -Force | Out-Null
    java -jar jenkins-cli.jar -s http://jenkins-url/ -auth user:token get-job $job > "xml-exports\$job\config.xml"
}
```

**Best for:** Environments where REST API is restricted

---

## Project Structure

```
DSL_Jenkins_New/
├── README.md                            # This file
├── .github/
│   └── agents/
│       └── dsl-converter.md             # Copilot agent definition & mapping rules
├── tools/
│   └── convert_zip_to_combined_dsl.ps1  # Main PowerShell converter (used by agent)
├── xml-exports/                         # Input: Place ZIP files here
└── output/                              # Output: Ready-to-upload ZIPs
```

## Usage

### Converting Jobs

1. **Export jobs from Jenkins** (see methods above)
2. **Create ZIP** with job folders containing `config.xml`
3. **Place ZIP** in `xml-exports/` folder
4. **Run** `@dsl-converter Convert <filename>.zip` in Copilot Chat
5. **Upload** the output ZIP to Jenkins

### Output Format

```
output/<filename>_dsl_DDMMYYYY_HHmm.zip
└── jenkins-jobs-DDMMYYYY_HHmm.groovy   # Single combined DSL file
```

The combined `.groovy` file contains:

- Header with source filename and generation timestamp
- All job definitions in original ZIP order
- `// Job: {name}` comment before each job
- `// NOTE: Pipeline-managed properties detected` for jobs with `properties()` in script
- `// NOTE: Cannot determine if pipeline-managed (Jenkinsfile in SCM)` for cpsScm jobs

### Parameterization

```
@dsl-converter Convert Downloads.zip      → output/Downloads_dsl_10032026_1030.zip
@dsl-converter Convert jenkins.zip        → output/jenkins_dsl_10032026_1030.zip
```

---

## Supported Features

### ✅ Fully Supported

- **Job types:** Freestyle, Pipeline
- **SCM:** Git (URL, credentials, branches)
- **Triggers:** SCM polling, Cron schedules, GitHub webhooks
- **Parameters:** String, Boolean, Choice, Password
- **Build steps:** Shell commands
- **Publishers:** Archive artifacts
- **Properties:** Build discarder (log rotation), Disable concurrent builds

### ⚠️ Partially Supported

- Complex Pipeline scripts (copied as-is, may need review)
- Custom plugin configurations (may need manual adjustment)

### ❌ Not Supported

- Maven projects (placeholder comments generated)
- Matrix projects

---

## Prerequisites

- VS Code with GitHub Copilot (agent mode)
- Windows PowerShell 5.1+ (for ZIP extraction/archiving)
- Jenkins with Job DSL Plugin (for deployment)

## Agent Documentation

- **[.github/agents/dsl-converter.md](.github/agents/dsl-converter.md)** — Full agent definition with XML to DSL mapping rules

---

## Troubleshooting

| Problem                      | Solution                                                       |
| ---------------------------- | -------------------------------------------------------------- |
| ZIP file not found           | Verify the file exists in `xml-exports/`                       |
| ZIP extraction fails         | Check ZIP integrity                                            |
| DSL syntax error             | Check HTML entity decoding and quote escaping                  |
| Cron not working             | Validate cron format — preserved exactly as in XML             |
| XML 1.1 parse error          | Converter auto-converts to XML 1.0 declaration                 |
| Unsupported job type         | Maven jobs get placeholder comments; convert manually          |
| Permission denied (Jenkins)  | Verify API token (not password), check job view permissions    |
| Invalid XML / parsing error  | Re-download from Jenkins, validate at xmlvalidation.com        |
| DSL works but job has errors | Check required plugins installed, verify credentials IDs exist |

## Best Practices

1. **Naming Convention:** Use meaningful names for exports (e.g., `clarins-jobs.zip`)
2. **Test incrementally:** Convert 1 job first, test in Jenkins, then batch convert
3. **Always review generated DSL** before deploying to production
4. **Keep backups** until DSL is verified working in Jenkins

---

## Resources

- [Job DSL Plugin Documentation](https://jenkinsci.github.io/job-dsl-plugin/)
- [Job DSL Playground](https://job-dsl.herokuapp.com/)
- [Jenkins Pipeline Documentation](https://www.jenkins.io/doc/book/pipeline/)

---

**Ready to convert?** Open Copilot Chat and run: `@dsl-converter Convert <your-file>.zip`
