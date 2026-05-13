<#
.SYNOPSIS
    Import PowerShell runbooks to Azure Automation Account.

.DESCRIPTION
    This script imports all patching runbooks to the Automation Account:
    - Main-PatchOrchestrator.ps1
    - PrePatch-HealthCheck.ps1
    - PostPatch-Validation.ps1
    - Rollback-Handler.ps1
    - Notification-Handler.ps1

.PARAMETER AutomationAccount
    Name of the Automation Account

.PARAMETER ResourceGroup
    Name of the resource group

.PARAMETER RunbooksPath
    Path to the runbooks directory (default: ../runbooks)

.EXAMPLE
    .\import-runbooks.ps1 -AutomationAccount "aa-vm-patching" -ResourceGroup "rg-patching-automation"

.NOTES
    Author: Cloud Operations Team
    Version: 1.0
#>

param(
    [Parameter(Mandatory=$true)]
    [string]$AutomationAccount,
    
    [Parameter(Mandatory=$true)]
    [string]$ResourceGroup,
    
    [Parameter(Mandatory=$false)]
    [string]$RunbooksPath = "../runbooks"
)

$ErrorActionPreference = "Stop"

Write-Host "=========================================="
Write-Host "Import Runbooks to Automation Account"
Write-Host "=========================================="
Write-Host ""

# Check if Az module is installed
if (-not (Get-Module -ListAvailable -Name Az.Automation)) {
    Write-Error "Az.Automation module not found. Please install: Install-Module -Name Az.Automation"
    exit 1
}

# Connect to Azure
Write-Host "Connecting to Azure..."
try {
    $context = Get-AzContext
    if (-not $context) {
        Connect-AzAccount
    }
    Write-Host "✓ Connected to Azure" -ForegroundColor Green
} catch {
    Write-Error "Failed to connect to Azure: $_"
    exit 1
}

# Verify Automation Account exists
Write-Host "`nVerifying Automation Account..."
try {
    $aa = Get-AzAutomationAccount -ResourceGroupName $ResourceGroup -Name $AutomationAccount
    Write-Host "✓ Automation Account found: $AutomationAccount" -ForegroundColor Green
} catch {
    Write-Error "Automation Account not found: $AutomationAccount"
    exit 1
}

# Get list of runbooks to import
$runbookFiles = @(
    @{Name = "Main-PatchOrchestrator"; File = "Main-PatchOrchestrator.ps1"; Description = "Main orchestrator for VM patching"},
    @{Name = "PrePatch-HealthCheck"; File = "PrePatch-HealthCheck.ps1"; Description = "Pre-patch health validation"},
    @{Name = "PostPatch-Validation"; File = "PostPatch-Validation.ps1"; Description = "Post-patch validation and verification"},
    @{Name = "Rollback-Handler"; File = "Rollback-Handler.ps1"; Description = "Automated rollback on failure"},
    @{Name = "Notification-Handler"; File = "Notification-Handler.ps1"; Description = "Send notifications via email/Teams"}
)

Write-Host "`n=========================================="
Write-Host "Importing Runbooks"
Write-Host "=========================================="

$successCount = 0
$failCount = 0

foreach ($runbook in $runbookFiles) {
    $runbookPath = Join-Path $RunbooksPath $runbook.File
    
    Write-Host "`nImporting: $($runbook.Name)"
    Write-Host "  File: $runbookPath"
    Write-Host "  Description: $($runbook.Description)"
    
    if (-not (Test-Path $runbookPath)) {
        Write-Warning "  ✗ File not found: $runbookPath"
        $failCount++
        continue
    }
    
    try {
        # Check if runbook already exists
        $existingRunbook = Get-AzAutomationRunbook `
            -ResourceGroupName $ResourceGroup `
            -AutomationAccountName $AutomationAccount `
            -Name $runbook.Name `
            -ErrorAction SilentlyContinue
        
        if ($existingRunbook) {
            Write-Host "  Runbook exists, updating..." -ForegroundColor Yellow
            
            # Import updated runbook
            Import-AzAutomationRunbook `
                -ResourceGroupName $ResourceGroup `
                -AutomationAccountName $AutomationAccount `
                -Path $runbookPath `
                -Name $runbook.Name `
                -Type PowerShell `
                -Force `
                -Published | Out-Null
            
            Write-Host "  ✓ Runbook updated and published" -ForegroundColor Green
        } else {
            Write-Host "  Creating new runbook..."
            
            # Import new runbook
            Import-AzAutomationRunbook `
                -ResourceGroupName $ResourceGroup `
                -AutomationAccountName $AutomationAccount `
                -Path $runbookPath `
                -Name $runbook.Name `
                -Type PowerShell `
                -Published | Out-Null
            
            Write-Host "  ✓ Runbook imported and published" -ForegroundColor Green
        }
        
        # Update runbook description
        Set-AzAutomationRunbook `
            -ResourceGroupName $ResourceGroup `
            -AutomationAccountName $AutomationAccount `
            -Name $runbook.Name `
            -Description $runbook.Description `
            -LogProgress $true `
            -LogVerbose $true | Out-Null
        
        $successCount++
        
    } catch {
        Write-Error "  ✗ Failed to import runbook: $_"
        $failCount++
    }
}

# Summary
Write-Host "`n=========================================="
Write-Host "Import Summary"
Write-Host "=========================================="
Write-Host "Total Runbooks: $($runbookFiles.Count)"
Write-Host "Successfully Imported: $successCount" -ForegroundColor Green
Write-Host "Failed: $failCount" -ForegroundColor $(if ($failCount -gt 0) {'Red'} else {'Green'})"
Write-Host ""

if ($successCount -eq $runbookFiles.Count) {
    Write-Host "✓ All runbooks imported successfully!" -ForegroundColor Green
    Write-Host ""
    Write-Host "Next Steps:" -ForegroundColor Cyan
    Write-Host "1. Verify runbooks in Azure Portal > Automation Account > Runbooks"
    Write-Host "2. Run setup-schedules.ps1 to configure patching schedules"
    Write-Host "3. Test runbooks with a pilot VM group"
} else {
    Write-Warning "Some runbooks failed to import. Please review errors above."
    exit 1
}

Write-Host "=========================================="

# Made with Bob
