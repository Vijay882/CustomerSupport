param(
    [switch]$Deploy,
    [string]$Region,
    [string]$PrereqsStackName = 'CustomerSupportPrereqs'
)

$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot

if ($Region) {
    $env:AWS_REGION = $Region
    $env:AWS_DEFAULT_REGION = $Region
} else {
    $configuredRegion = & aws configure get region 2>$null
    if ($LASTEXITCODE -eq 0 -and $configuredRegion) {
        $Region = $configuredRegion.Trim()
        $env:AWS_REGION = $Region
        $env:AWS_DEFAULT_REGION = $Region
    }
}

function Run($dir, $cmd) {
    Push-Location $dir
    try {
        Invoke-Expression $cmd
        if ($LASTEXITCODE -ne 0) { throw "Failed: $cmd" }
    } finally { Pop-Location }
}

# CloudFormation prerequisites are deployed separately because they may already exist.
# if ($Deploy) {
#     Write-Host '==> CloudFormation prerequisites'
#     $regionArgs = @()
#     if ($Region) {
#         $regionArgs = @('--region', $Region)
#     }
#     & aws cloudformation deploy `
#         --template-file "$root\prereqs-v2.yaml" `
#         --stack-name $PrereqsStackName `
#         @regionArgs
#     if ($LASTEXITCODE -ne 0) { throw 'Failed to deploy CloudFormation prerequisites' }
# }

Write-Host '==> Python agent deps'
Run "$root\app\CustomerSupport" 'uv sync'

Write-Host '==> CDK deps'
Run "$root\agentcore\cdk" 'npm install'

Write-Host '==> CDK build'
Run "$root\agentcore\cdk" 'npm run build'

Write-Host '==> CDK synth'
Run "$root\agentcore\cdk" 'npx cdk synth'

if ($Deploy) {
    Write-Host '==> Deploy'
    Run "$root\agentcore\cdk" 'npx cdk deploy --require-approval never'
}
