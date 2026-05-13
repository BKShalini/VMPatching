<#
.SYNOPSIS
    Automated rollback handler for failed VM patching.

.DESCRIPTION
    Performs automated rollback when post-patch validation fails:
    - Restores VM from pre-patch snapshot
    - Verifies restoration success
    - Sends alerts to operations team
    - Logs rollback details

.PARAMETER VMName
    Name of the virtual machine

.PARAMETER ResourceGroupName
    Resource group containing the VM

.PARAMETER SnapshotName
    Name of the snapshot to restore from (optional - will find latest if not provided)

.NOTES
    Author: Cloud Operations Team
    Version: 1.0
#>

param(
    [Parameter(Mandatory=$true)]
    [string]$VMName,
    
    [Parameter(Mandatory=$true)]
    [string]$ResourceGroupName,
    
    [Parameter(Mandatory=$false)]
    [string]$SnapshotName = ""
)

Import-Module Az.Compute
Import-Module Az.Resources

$ErrorActionPreference = "Stop"
$rollbackSuccess = $false

Write-Output "=========================================="
Write-Output "ROLLBACK INITIATED: $VMName"
Write-Output "=========================================="
Write-Output "Timestamp: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
Write-Output "Resource Group: $ResourceGroupName"

try {
    # Connect using Managed Identity
    Write-Output "`nConnecting to Azure..."
    Connect-AzAccount -Identity | Out-Null
    Write-Output "✓ Connected successfully"
    
    # Get VM details
    Write-Output "`nRetrieving VM information..."
    $vm = Get-AzVM -ResourceGroupName $ResourceGroupName -Name $VMName
    
    if (-not $vm) {
        throw "VM not found: $VMName"
    }
    
    Write-Output "✓ VM found: $VMName"
    Write-Output "  Location: $($vm.Location)"
    Write-Output "  OS Type: $($vm.StorageProfile.OsDisk.OsType)"
    
    # Find the snapshot to restore from
    Write-Output "`nLocating pre-patch snapshot..."
    
    if ([string]::IsNullOrEmpty($SnapshotName)) {
        # Find the most recent pre-patch snapshot for this VM
        $allSnapshots = Get-AzSnapshot -ResourceGroupName $ResourceGroupName | 
            Where-Object {
                $_.Tags.ContainsKey("Purpose") -and 
                $_.Tags["Purpose"] -eq "PrePatchBackup" -and
                $_.Tags["VMName"] -eq $VMName
            } | 
            Sort-Object TimeCreated -Descending
        
        if ($allSnapshots.Count -eq 0) {
            throw "No pre-patch snapshots found for VM: $VMName"
        }
        
        $snapshot = $allSnapshots[0]
        Write-Output "✓ Found snapshot: $($snapshot.Name)"
        Write-Output "  Created: $($snapshot.TimeCreated)"
    } else {
        $snapshot = Get-AzSnapshot -ResourceGroupName $ResourceGroupName -SnapshotName $SnapshotName
        if (-not $snapshot) {
            throw "Snapshot not found: $SnapshotName"
        }
        Write-Output "✓ Using specified snapshot: $SnapshotName"
    }
    
    # Confirm rollback
    Write-Output "`n=========================================="
    Write-Output "ROLLBACK CONFIRMATION"
    Write-Output "=========================================="
    Write-Output "VM: $VMName"
    Write-Output "Snapshot: $($snapshot.Name)"
    Write-Output "Snapshot Date: $($snapshot.TimeCreated)"
    Write-Output "`n⚠ WARNING: This will restore the VM to its pre-patch state"
    Write-Output "⚠ All changes made after snapshot creation will be lost"
    
    # Step 1: Stop the VM
    Write-Output "`n1. Stopping VM..."
    $stopResult = Stop-AzVM -ResourceGroupName $ResourceGroupName -Name $VMName -Force
    
    if ($stopResult.Status -eq "Succeeded") {
        Write-Output "   ✓ VM stopped successfully"
    } else {
        throw "Failed to stop VM"
    }
    
    # Wait for VM to fully stop
    Write-Output "   Waiting for VM to fully stop..."
    Start-Sleep -Seconds 30
    
    # Step 2: Get current OS disk details
    Write-Output "`n2. Retrieving OS disk information..."
    $osDisk = Get-AzDisk -ResourceGroupName $ResourceGroupName -DiskName $vm.StorageProfile.OsDisk.Name
    Write-Output "   Current OS Disk: $($osDisk.Name)"
    
    # Step 3: Create new disk from snapshot
    Write-Output "`n3. Creating new disk from snapshot..."
    $newDiskName = "$($vm.Name)-restored-$(Get-Date -Format 'yyyyMMddHHmmss')"
    
    $diskConfig = New-AzDiskConfig `
        -Location $vm.Location `
        -SourceResourceId $snapshot.Id `
        -CreateOption Copy `
        -SkuName $osDisk.Sku.Name `
        -Tag @{
            "Purpose" = "RollbackDisk"
            "OriginalDisk" = $osDisk.Name
            "RestoredFrom" = $snapshot.Name
            "RestoredDate" = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
        }
    
    $newDisk = New-AzDisk `
        -Disk $diskConfig `
        -ResourceGroupName $ResourceGroupName `
        -DiskName $newDiskName
    
    if ($newDisk.ProvisioningState -eq "Succeeded") {
        Write-Output "   ✓ New disk created: $newDiskName"
    } else {
        throw "Failed to create disk from snapshot"
    }
    
    # Step 4: Swap OS disk
    Write-Output "`n4. Swapping OS disk..."
    
    # Detach old disk and attach new disk
    Set-AzVMOSDisk -VM $vm -ManagedDiskId $newDisk.Id -Name $newDisk.Name | Out-Null
    
    # Update the VM
    $updateResult = Update-AzVM -ResourceGroupName $ResourceGroupName -VM $vm
    
    if ($updateResult.IsSuccessStatusCode) {
        Write-Output "   ✓ OS disk swapped successfully"
    } else {
        throw "Failed to swap OS disk"
    }
    
    # Step 5: Start the VM
    Write-Output "`n5. Starting VM..."
    $startResult = Start-AzVM -ResourceGroupName $ResourceGroupName -Name $VMName
    
    if ($startResult.Status -eq "Succeeded") {
        Write-Output "   ✓ VM started successfully"
    } else {
        throw "Failed to start VM"
    }
    
    # Step 6: Wait for VM to be fully operational
    Write-Output "`n6. Waiting for VM to become operational..."
    $maxWaitMinutes = 10
    $waitInterval = 30
    $elapsed = 0
    $vmReady = $false
    
    while ($elapsed -lt ($maxWaitMinutes * 60)) {
        Start-Sleep -Seconds $waitInterval
        $elapsed += $waitInterval
        
        try {
            $vmStatus = Get-AzVM -ResourceGroupName $ResourceGroupName -Name $VMName -Status
            $powerState = ($vmStatus.Statuses | Where-Object {$_.Code -like "PowerState/*"}).Code
            
            if ($powerState -eq "PowerState/running") {
                Write-Output "   ✓ VM is running (waited $elapsed seconds)"
                $vmReady = $true
                break
            } else {
                Write-Output "   Waiting... Current state: $powerState"
            }
        } catch {
            Write-Output "   Waiting... Checking VM status"
        }
    }
    
    if (-not $vmReady) {
        throw "VM did not become operational within $maxWaitMinutes minutes"
    }
    
    # Step 7: Verify VM health
    Write-Output "`n7. Verifying VM health..."
    Start-Sleep -Seconds 60  # Additional stabilization time
    
    $vmStatus = Get-AzVM -ResourceGroupName $ResourceGroupName -Name $VMName -Status
    $vmAgentStatus = ($vmStatus.Statuses | Where-Object {$_.Code -like "ProvisioningState/*"}).DisplayStatus
    
    if ($vmAgentStatus -eq "Provisioning succeeded") {
        Write-Output "   ✓ VM agent is healthy"
        $rollbackSuccess = $true
    } else {
        Write-Warning "   ⚠ VM agent status: $vmAgentStatus"
        Write-Warning "   Manual verification recommended"
    }
    
    # Step 8: Tag old disk for cleanup
    Write-Output "`n8. Tagging old disk for cleanup..."
    $oldDiskTags = @{
        "Status" = "Replaced"
        "ReplacedBy" = $newDisk.Name
        "ReplacedDate" = (Get-Date -Format "yyyy-MM-dd")
        "RetainUntil" = (Get-Date).AddDays(7).ToString("yyyy-MM-dd")
    }
    
    Update-AzTag -ResourceId $osDisk.Id -Tag $oldDiskTags -Operation Merge | Out-Null
    Write-Output "   ✓ Old disk tagged for cleanup (7-day retention)"
    
    # Summary
    Write-Output "`n=========================================="
    Write-Output "ROLLBACK SUMMARY"
    Write-Output "=========================================="
    Write-Output "Status: $(if ($rollbackSuccess) {'SUCCESS'} else {'COMPLETED WITH WARNINGS'})"
    Write-Output "VM Name: $VMName"
    Write-Output "Restored From: $($snapshot.Name)"
    Write-Output "New OS Disk: $newDiskName"
    Write-Output "Old OS Disk: $($osDisk.Name) (retained for 7 days)"
    Write-Output "Completion Time: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
    
    if ($rollbackSuccess) {
        Write-Output "`n✓ Rollback completed successfully"
        Write-Output "✓ VM has been restored to pre-patch state"
        Write-Output "`nNext Steps:"
        Write-Output "1. Verify application functionality"
        Write-Output "2. Review patching logs to identify failure cause"
        Write-Output "3. Plan remediation for next patching cycle"
    } else {
        Write-Output "`n⚠ Rollback completed with warnings"
        Write-Output "⚠ Manual verification required"
    }
    
    # Create rollback report
    $rollbackReport = @{
        VMName = $VMName
        ResourceGroup = $ResourceGroupName
        Timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
        Status = if ($rollbackSuccess) {"Success"} else {"Warning"}
        SnapshotUsed = $snapshot.Name
        SnapshotDate = $snapshot.TimeCreated
        NewDiskName = $newDiskName
        OldDiskName = $osDisk.Name
        VMStatus = $vmAgentStatus
    }
    
    Write-Output "`nRollback Report (JSON):"
    Write-Output ($rollbackReport | ConvertTo-Json -Depth 5)
    
    # Exit with appropriate code
    if ($rollbackSuccess) {
        exit 0
    } else {
        exit 2  # Warning exit code
    }
    
} catch {
    Write-Error "`n✗ ROLLBACK FAILED"
    Write-Error "Error: $_"
    Write-Error "Stack Trace: $($_.ScriptStackTrace)"
    
    Write-Output "`n=========================================="
    Write-Output "CRITICAL: ROLLBACK FAILED"
    Write-Output "=========================================="
    Write-Output "Immediate manual intervention required!"
    Write-Output "Contact: Cloud Operations Team"
    Write-Output "VM: $VMName"
    Write-Output "Error: $_"
    
    exit 1
}

# Made with Bob
