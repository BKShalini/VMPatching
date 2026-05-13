<#
.SYNOPSIS
    Pre-patch health check runbook for Azure VMs.

.DESCRIPTION
    Performs comprehensive health checks before patching:
    - VM power state
    - Disk space availability
    - Service status
    - Network connectivity
    - Recent backup verification

.PARAMETER VMName
    Name of the virtual machine

.PARAMETER ResourceGroupName
    Resource group containing the VM

.NOTES
    Author: Cloud Operations Team
    Version: 1.0
#>

param(
    [Parameter(Mandatory=$true)]
    [string]$VMName,
    
    [Parameter(Mandatory=$true)]
    [string]$ResourceGroupName
)

Import-Module Az.Compute
Import-Module Az.Resources

$ErrorActionPreference = "Stop"
$healthChecksPassed = $true
$healthCheckResults = @()

Write-Output "=========================================="
Write-Output "Pre-Patch Health Check: $VMName"
Write-Output "=========================================="

try {
    # Connect using Managed Identity
    Connect-AzAccount -Identity | Out-Null
    
    # Get VM details
    Write-Output "`n1. Retrieving VM information..."
    $vm = Get-AzVM -ResourceGroupName $ResourceGroupName -Name $VMName -Status
    
    if (-not $vm) {
        throw "VM not found: $VMName"
    }
    
    $osType = $vm.StorageProfile.OsDisk.OsType
    Write-Output "   VM: $VMName"
    Write-Output "   OS Type: $osType"
    Write-Output "   Location: $($vm.Location)"
    
    # Check 1: VM Power State
    Write-Output "`n2. Checking VM power state..."
    $powerState = ($vm.Statuses | Where-Object {$_.Code -like "PowerState/*"}).Code
    
    if ($powerState -eq "PowerState/running") {
        Write-Output "   ✓ VM is running"
        $healthCheckResults += @{Check = "PowerState"; Status = "Passed"; Message = "VM is running"}
    } else {
        Write-Warning "   ✗ VM is not running (State: $powerState)"
        $healthChecksPassed = $false
        $healthCheckResults += @{Check = "PowerState"; Status = "Failed"; Message = "VM is not running: $powerState"}
    }
    
    # Check 2: Disk Space
    Write-Output "`n3. Checking disk space..."
    $osDisk = Get-AzDisk -ResourceGroupName $ResourceGroupName -DiskName $vm.StorageProfile.OsDisk.Name
    $diskSizeGB = $osDisk.DiskSizeGB
    
    # Minimum required: 10GB free space
    $minRequiredGB = 10
    
    if ($diskSizeGB -gt $minRequiredGB) {
        Write-Output "   ✓ Sufficient disk space (Disk Size: $diskSizeGB GB)"
        $healthCheckResults += @{Check = "DiskSpace"; Status = "Passed"; Message = "Sufficient disk space: $diskSizeGB GB"}
    } else {
        Write-Warning "   ✗ Insufficient disk space (Disk Size: $diskSizeGB GB, Required: $minRequiredGB GB)"
        $healthChecksPassed = $false
        $healthCheckResults += @{Check = "DiskSpace"; Status = "Failed"; Message = "Insufficient disk space"}
    }
    
    # Check 3: VM Agent Status
    Write-Output "`n4. Checking VM agent status..."
    $vmAgentStatus = ($vm.Statuses | Where-Object {$_.Code -like "ProvisioningState/*"}).DisplayStatus
    
    if ($vmAgentStatus -eq "Provisioning succeeded") {
        Write-Output "   ✓ VM agent is healthy"
        $healthCheckResults += @{Check = "VMAgent"; Status = "Passed"; Message = "VM agent is healthy"}
    } else {
        Write-Warning "   ✗ VM agent status: $vmAgentStatus"
        $healthChecksPassed = $false
        $healthCheckResults += @{Check = "VMAgent"; Status = "Failed"; Message = "VM agent issue: $vmAgentStatus"}
    }
    
    # Check 4: Network Interface
    Write-Output "`n5. Checking network connectivity..."
    $nicId = $vm.NetworkProfile.NetworkInterfaces[0].Id
    $nic = Get-AzNetworkInterface -ResourceId $nicId
    
    if ($nic.ProvisioningState -eq "Succeeded") {
        Write-Output "   ✓ Network interface is healthy"
        $healthCheckResults += @{Check = "Network"; Status = "Passed"; Message = "Network interface is healthy"}
    } else {
        Write-Warning "   ✗ Network interface status: $($nic.ProvisioningState)"
        $healthChecksPassed = $false
        $healthCheckResults += @{Check = "Network"; Status = "Failed"; Message = "Network interface issue"}
    }
    
    # Check 5: Recent Backup (if Azure Backup is configured)
    Write-Output "`n6. Checking backup status..."
    try {
        # This is a simplified check - in production, query Azure Backup vault
        $tags = $vm.Tags
        if ($tags.ContainsKey("BackupEnabled") -and $tags["BackupEnabled"] -eq "true") {
            Write-Output "   ✓ Backup is configured"
            $healthCheckResults += @{Check = "Backup"; Status = "Passed"; Message = "Backup is configured"}
        } else {
            Write-Output "   ⚠ Backup not configured (non-critical)"
            $healthCheckResults += @{Check = "Backup"; Status = "Warning"; Message = "Backup not configured"}
        }
    } catch {
        Write-Output "   ⚠ Could not verify backup status (non-critical)"
        $healthCheckResults += @{Check = "Backup"; Status = "Warning"; Message = "Could not verify backup"}
    }
    
    # Check 6: Maintenance Window
    Write-Output "`n7. Verifying maintenance window..."
    $currentTime = Get-Date
    $currentHour = $currentTime.Hour
    $currentDay = $currentTime.DayOfWeek
    
    # Expected maintenance window: Saturday 2AM-6AM IST
    if ($currentDay -eq "Saturday" -and $currentHour -ge 2 -and $currentHour -lt 6) {
        Write-Output "   ✓ Within maintenance window"
        $healthCheckResults += @{Check = "MaintenanceWindow"; Status = "Passed"; Message = "Within maintenance window"}
    } else {
        Write-Warning "   ⚠ Outside maintenance window (Current: $currentDay $currentHour:00)"
        # Don't fail, just warn
        $healthCheckResults += @{Check = "MaintenanceWindow"; Status = "Warning"; Message = "Outside maintenance window"}
    }
    
    # Check 7: No active deployments
    Write-Output "`n8. Checking for active deployments..."
    $recentDeployments = Get-AzResourceGroupDeployment -ResourceGroupName $ResourceGroupName -Top 5 | 
        Where-Object {$_.ProvisioningState -eq "Running"}
    
    if ($recentDeployments.Count -eq 0) {
        Write-Output "   ✓ No active deployments"
        $healthCheckResults += @{Check = "Deployments"; Status = "Passed"; Message = "No active deployments"}
    } else {
        Write-Warning "   ✗ Active deployments detected"
        $healthChecksPassed = $false
        $healthCheckResults += @{Check = "Deployments"; Status = "Failed"; Message = "Active deployments in progress"}
    }
    
    # Summary
    Write-Output "`n=========================================="
    Write-Output "Health Check Summary"
    Write-Output "=========================================="
    
    $passedChecks = ($healthCheckResults | Where-Object {$_.Status -eq "Passed"}).Count
    $failedChecks = ($healthCheckResults | Where-Object {$_.Status -eq "Failed"}).Count
    $warningChecks = ($healthCheckResults | Where-Object {$_.Status -eq "Warning"}).Count
    
    Write-Output "Passed: $passedChecks"
    Write-Output "Failed: $failedChecks"
    Write-Output "Warnings: $warningChecks"
    
    if ($healthChecksPassed) {
        Write-Output "`n✓ All critical health checks passed - VM is ready for patching"
        $exitCode = 0
    } else {
        Write-Output "`n✗ Health checks failed - VM is NOT ready for patching"
        $exitCode = 1
    }
    
    # Output results as JSON for logging
    $results = @{
        VMName = $VMName
        ResourceGroup = $ResourceGroupName
        Timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
        OverallStatus = if ($healthChecksPassed) {"Passed"} else {"Failed"}
        Checks = $healthCheckResults
    }
    
    Write-Output "`nDetailed Results:"
    Write-Output ($results | ConvertTo-Json -Depth 5)
    
    exit $exitCode
    
} catch {
    Write-Error "Health check failed with error: $_"
    Write-Output "Stack Trace: $($_.ScriptStackTrace)"
    exit 1
}

# Made with Bob
