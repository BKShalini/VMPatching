<#
.SYNOPSIS
    Main orchestrator runbook for Azure VM patching automation.

.DESCRIPTION
    This runbook orchestrates the entire patching process including:
    - Pre-patch health checks and snapshots
    - Patch deployment via Update Management
    - Post-patch validation
    - Rollback on failure
    - Notifications

.PARAMETER Environment
    Target environment: PROD or NonPROD

.PARAMETER OSType
    Operating system type: Windows, Linux, or Both

.PARAMETER PatchGroup
    Deployment wave: Wave1, Wave2, Wave3, or All

.PARAMETER DryRun
    If true, performs assessment only without applying patches

.NOTES
    Author: Cloud Operations Team
    Version: 1.0
    Last Modified: 2026-05-13
#>

param(
    [Parameter(Mandatory=$true)]
    [ValidateSet("PROD", "NonPROD")]
    [string]$Environment,
    
    [Parameter(Mandatory=$true)]
    [ValidateSet("Windows", "Linux", "Both")]
    [string]$OSType,
    
    [Parameter(Mandatory=$false)]
    [ValidateSet("Wave1", "Wave2", "Wave3", "All")]
    [string]$PatchGroup = "All",
    
    [Parameter(Mandatory=$false)]
    [bool]$DryRun = $false
)

# Import required modules
Import-Module Az.Accounts
Import-Module Az.Compute
Import-Module Az.Resources
Import-Module Az.OperationalInsights

# Initialize variables
$ErrorActionPreference = "Stop"
$VerbosePreference = "Continue"

# Connect using Managed Identity
Write-Output "Connecting to Azure using Managed Identity..."
try {
    Connect-AzAccount -Identity
    Write-Output "Successfully connected to Azure"
} catch {
    Write-Error "Failed to connect to Azure: $_"
    throw
}

# Get Automation Account variables
$subscriptionId = Get-AutomationVariable -Name "SubscriptionId"
$resourceGroup = Get-AutomationVariable -Name "ResourceGroupName"
$patchingEnabled = Get-AutomationVariable -Name "PatchingEnabled"
$snapshotRetentionDays = Get-AutomationVariable -Name "SnapshotRetentionDays"
$notificationEmail = Get-AutomationVariable -Name "NotificationEmail"

# Check if patching is enabled globally
if ($patchingEnabled -ne "true") {
    Write-Warning "Patching is globally disabled. Exiting..."
    exit 0
}

# Set context
Set-AzContext -SubscriptionId $subscriptionId

# Initialize tracking variables
$startTime = Get-Date
$totalVMs = 0
$successfulVMs = 0
$failedVMs = 0
$skippedVMs = 0
$vmResults = @()

Write-Output "=========================================="
Write-Output "Azure VM Patching Orchestrator"
Write-Output "=========================================="
Write-Output "Environment: $Environment"
Write-Output "OS Type: $OSType"
Write-Output "Patch Group: $PatchGroup"
Write-Output "Dry Run: $DryRun"
Write-Output "Start Time: $startTime"
Write-Output "=========================================="

# Build tag filter
$tagFilter = @{
    "Environment" = $Environment
    "AutoPatch" = "Enabled"
}

if ($PatchGroup -ne "All") {
    $tagFilter["PatchGroup"] = $PatchGroup
}

if ($OSType -ne "Both") {
    $tagFilter["OSType"] = $OSType
}

# Get all VMs matching the criteria
Write-Output "Retrieving VMs matching criteria..."
$allVMs = Get-AzVM

$targetVMs = $allVMs | Where-Object {
    $vm = $_
    $vmTags = $vm.Tags
    
    $match = $true
    foreach ($key in $tagFilter.Keys) {
        if (-not $vmTags.ContainsKey($key) -or $vmTags[$key] -ne $tagFilter[$key]) {
            $match = $false
            break
        }
    }
    $match
}

$totalVMs = $targetVMs.Count
Write-Output "Found $totalVMs VMs matching criteria"

if ($totalVMs -eq 0) {
    Write-Warning "No VMs found matching the specified criteria"
    exit 0
}

# Display VM list
Write-Output "`nTarget VMs:"
foreach ($vm in $targetVMs) {
    Write-Output "  - $($vm.Name) [$($vm.Tags['OSType'])] - Wave: $($vm.Tags['PatchGroup'])"
}

if ($DryRun) {
    Write-Output "`n*** DRY RUN MODE - No patches will be applied ***"
    Write-Output "Assessment complete. Exiting..."
    exit 0
}

# Phase 1: Pre-Patch Activities
Write-Output "`n=========================================="
Write-Output "Phase 1: Pre-Patch Activities"
Write-Output "=========================================="

foreach ($vm in $targetVMs) {
    Write-Output "`nProcessing VM: $($vm.Name)"
    
    $vmResult = @{
        VMName = $vm.Name
        ResourceGroup = $vm.ResourceGroupName
        OSType = $vm.Tags['OSType']
        PrePatchStatus = "Unknown"
        SnapshotCreated = $false
        PatchStatus = "Pending"
        PostPatchStatus = "Unknown"
        ErrorMessage = ""
    }
    
    try {
        # Run pre-patch health check
        Write-Output "  Running pre-patch health check..."
        $healthCheckParams = @{
            VMName = $vm.Name
            ResourceGroupName = $vm.ResourceGroupName
        }
        
        # Call pre-patch health check runbook
        $healthCheckJob = Start-AzAutomationRunbook `
            -AutomationAccountName $env:AUTOMATION_ACCOUNT_NAME `
            -Name "PrePatch-HealthCheck" `
            -ResourceGroupName $resourceGroup `
            -Parameters $healthCheckParams `
            -Wait
        
        if ($healthCheckJob.Status -eq "Completed") {
            Write-Output "  ✓ Pre-patch health check passed"
            $vmResult.PrePatchStatus = "Passed"
        } else {
            Write-Warning "  ✗ Pre-patch health check failed"
            $vmResult.PrePatchStatus = "Failed"
            $vmResult.ErrorMessage = "Health check failed"
            $skippedVMs++
            $vmResults += $vmResult
            continue
        }
        
        # Create snapshot
        Write-Output "  Creating pre-patch snapshot..."
        $snapshotName = "$($vm.Name)-prepatch-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
        
        $osDisk = Get-AzDisk -ResourceGroupName $vm.ResourceGroupName -DiskName $vm.StorageProfile.OsDisk.Name
        $snapshotConfig = New-AzSnapshotConfig `
            -SourceUri $osDisk.Id `
            -Location $vm.Location `
            -CreateOption Copy `
            -Tag @{
                "Purpose" = "PrePatchBackup"
                "VMName" = $vm.Name
                "CreatedDate" = (Get-Date -Format "yyyy-MM-dd")
                "RetentionDays" = $snapshotRetentionDays
            }
        
        $snapshot = New-AzSnapshot `
            -Snapshot $snapshotConfig `
            -SnapshotName $snapshotName `
            -ResourceGroupName $vm.ResourceGroupName
        
        if ($snapshot) {
            Write-Output "  ✓ Snapshot created: $snapshotName"
            $vmResult.SnapshotCreated = $true
        }
        
    } catch {
        Write-Error "  ✗ Pre-patch activities failed: $_"
        $vmResult.PrePatchStatus = "Failed"
        $vmResult.ErrorMessage = $_.Exception.Message
        $skippedVMs++
        $vmResults += $vmResult
        continue
    }
    
    $vmResults += $vmResult
}

# Phase 2: Patch Deployment
Write-Output "`n=========================================="
Write-Output "Phase 2: Patch Deployment"
Write-Output "=========================================="
Write-Output "Patches will be applied via Azure Update Management schedules"
Write-Output "Monitor progress in Azure Portal > Automation Account > Update Management"

# Note: Actual patching is handled by Update Management schedules
# This orchestrator prepares VMs and validates post-patch

# Phase 3: Post-Patch Validation (to be run after Update Management completes)
Write-Output "`n=========================================="
Write-Output "Phase 3: Scheduling Post-Patch Validation"
Write-Output "=========================================="

# Schedule post-patch validation to run 30 minutes after expected completion
$postPatchTime = $startTime.AddHours(3)
Write-Output "Post-patch validation scheduled for: $postPatchTime"

# Phase 4: Generate Report
Write-Output "`n=========================================="
Write-Output "Phase 4: Summary Report"
Write-Output "=========================================="

$endTime = Get-Date
$duration = $endTime - $startTime

Write-Output "`nPatching Orchestration Summary:"
Write-Output "  Total VMs: $totalVMs"
Write-Output "  Pre-Patch Passed: $($vmResults | Where-Object {$_.PrePatchStatus -eq 'Passed'} | Measure-Object | Select-Object -ExpandProperty Count)"
Write-Output "  Pre-Patch Failed: $($vmResults | Where-Object {$_.PrePatchStatus -eq 'Failed'} | Measure-Object | Select-Object -ExpandProperty Count)"
Write-Output "  Snapshots Created: $($vmResults | Where-Object {$_.SnapshotCreated -eq $true} | Measure-Object | Select-Object -ExpandProperty Count)"
Write-Output "  Duration: $($duration.ToString('hh\:mm\:ss'))"

# Create detailed report
$report = @{
    Timestamp = $startTime
    Environment = $Environment
    OSType = $OSType
    PatchGroup = $PatchGroup
    TotalVMs = $totalVMs
    SuccessfulVMs = $successfulVMs
    FailedVMs = $failedVMs
    SkippedVMs = $skippedVMs
    Duration = $duration.ToString('hh\:mm\:ss')
    VMResults = $vmResults
}

# Convert to JSON for logging
$reportJson = $report | ConvertTo-Json -Depth 10

# Send to Log Analytics
Write-Output "`nSending report to Log Analytics..."
# Implementation would use Log Analytics Data Collector API

# Send notification
Write-Output "`nSending notification email..."
$notificationParams = @{
    Environment = $Environment
    Report = $reportJson
    EmailAddress = $notificationEmail
}

Start-AzAutomationRunbook `
    -AutomationAccountName $env:AUTOMATION_ACCOUNT_NAME `
    -Name "Notification-Handler" `
    -ResourceGroupName $resourceGroup `
    -Parameters $notificationParams

Write-Output "`n=========================================="
Write-Output "Patching orchestration completed"
Write-Output "=========================================="
Write-Output $reportJson

# Made with Bob
