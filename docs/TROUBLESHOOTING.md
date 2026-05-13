# Troubleshooting Guide - Azure VM Patching Agent

This guide provides solutions to common issues encountered with the Azure VM Patching Agent.

## Table of Contents
1. [Quick Diagnostics](#quick-diagnostics)
2. [Common Issues](#common-issues)
3. [Runbook Failures](#runbook-failures)
4. [VM-Specific Issues](#vm-specific-issues)
5. [Performance Issues](#performance-issues)
6. [Advanced Troubleshooting](#advanced-troubleshooting)

## Quick Diagnostics

### Health Check Script

Run this script to quickly diagnose common issues:

```powershell
# Quick health check
$resourceGroup = "rg-patching-automation"
$automationAccount = "aa-vm-patching"

Write-Host "=== Azure VM Patching Agent Health Check ===" -ForegroundColor Cyan

# 1. Check Automation Account
Write-Host "`n1. Checking Automation Account..." -ForegroundColor Yellow
try {
    $aa = Get-AzAutomationAccount -ResourceGroupName $resourceGroup -Name $automationAccount
    Write-Host "   ✓ Automation Account: OK" -ForegroundColor Green
    Write-Host "   Identity: $($aa.Identity.Type)" -ForegroundColor Gray
} catch {
    Write-Host "   ✗ Automation Account: FAILED" -ForegroundColor Red
    Write-Host "   Error: $_" -ForegroundColor Red
}

# 2. Check Runbooks
Write-Host "`n2. Checking Runbooks..." -ForegroundColor Yellow
$requiredRunbooks = @("Main-PatchOrchestrator", "PrePatch-HealthCheck", "PostPatch-Validation", "Rollback-Handler", "Notification-Handler")
foreach ($rb in $requiredRunbooks) {
    $runbook = Get-AzAutomationRunbook -ResourceGroupName $resourceGroup -AutomationAccountName $automationAccount -Name $rb -ErrorAction SilentlyContinue
    if ($runbook -and $runbook.State -eq "Published") {
        Write-Host "   ✓ $rb : Published" -ForegroundColor Green
    } else {
        Write-Host "   ✗ $rb : Missing or Not Published" -ForegroundColor Red
    }
}

# 3. Check Schedules
Write-Host "`n3. Checking Schedules..." -ForegroundColor Yellow
$schedules = Get-AzAutomationSchedule -ResourceGroupName $resourceGroup -AutomationAccountName $automationAccount
if ($schedules.Count -gt 0) {
    Write-Host "   ✓ Found $($schedules.Count) schedule(s)" -ForegroundColor Green
    foreach ($schedule in $schedules) {
        Write-Host "   - $($schedule.Name): Next run at $($schedule.NextRun)" -ForegroundColor Gray
    }
} else {
    Write-Host "   ✗ No schedules found" -ForegroundColor Red
}

# 4. Check Recent Jobs
Write-Host "`n4. Checking Recent Jobs..." -ForegroundColor Yellow
$recentJobs = Get-AzAutomationJob -ResourceGroupName $resourceGroup -AutomationAccountName $automationAccount -StartTime (Get-Date).AddDays(-7)
$failedJobs = $recentJobs | Where-Object {$_.Status -eq "Failed"}
if ($failedJobs.Count -eq 0) {
    Write-Host "   ✓ No failed jobs in last 7 days" -ForegroundColor Green
} else {
    Write-Host "   ⚠ Found $($failedJobs.Count) failed job(s)" -ForegroundColor Yellow
    $failedJobs | Select-Object -First 5 | Format-Table JobId, RunbookName, Status, StartTime
}

# 5. Check Modules
Write-Host "`n5. Checking PowerShell Modules..." -ForegroundColor Yellow
$requiredModules = @("Az.Accounts", "Az.Compute", "Az.Resources")
foreach ($mod in $requiredModules) {
    $module = Get-AzAutomationModule -ResourceGroupName $resourceGroup -AutomationAccountName $automationAccount -Name $mod -ErrorAction SilentlyContinue
    if ($module -and $module.ProvisioningState -eq "Succeeded") {
        Write-Host "   ✓ $mod : $($module.Version)" -ForegroundColor Green
    } else {
        Write-Host "   ✗ $mod : Not available or failed" -ForegroundColor Red
    }
}

Write-Host "`n=== Health Check Complete ===" -ForegroundColor Cyan
```

## Common Issues

### Issue 1: No VMs Found for Patching

**Symptoms:**
- Runbook completes but reports 0 VMs
- "No VMs found matching criteria" message

**Causes:**
- Incorrect VM tags
- Wrong environment parameter
- VMs in different subscription

**Solutions:**

```powershell
# 1. Verify VM tags
$vm = Get-AzVM -Name "vm-name"
$vm.Tags

# Expected tags:
# Environment: PROD or NonPROD
# PatchGroup: Wave1, Wave2, or Wave3
# OSType: Windows or Linux
# AutoPatch: Enabled

# 2. Fix missing or incorrect tags
$tags = @{
    "Environment" = "PROD"
    "PatchGroup" = "Wave1"
    "OSType" = "Windows"
    "AutoPatch" = "Enabled"
}
Update-AzTag -ResourceId $vm.Id -Tag $tags -Operation Merge

# 3. Verify subscription context
Get-AzContext
# Ensure you're in the correct subscription
```

### Issue 2: Runbook Fails with Permission Error

**Symptoms:**
- "Insufficient permissions" error
- "Access denied" messages
- HTTP 403 errors

**Causes:**
- Missing RBAC role assignments
- Managed Identity not configured
- Expired credentials

**Solutions:**

```powershell
# 1. Verify Managed Identity
$aa = Get-AzAutomationAccount -ResourceGroupName "rg-patching-automation" -Name "aa-vm-patching"
$principalId = $aa.Identity.PrincipalId

if (-not $principalId) {
    Write-Host "Managed Identity not enabled!"
    # Enable it via Azure Portal or recreate Automation Account
}

# 2. Check role assignments
Get-AzRoleAssignment -ObjectId $principalId

# 3. Assign required roles
$subscriptionScope = "/subscriptions/$((Get-AzContext).Subscription.Id)"

New-AzRoleAssignment `
    -ObjectId $principalId `
    -RoleDefinitionName "Virtual Machine Contributor" `
    -Scope $subscriptionScope

New-AzRoleAssignment `
    -ObjectId $principalId `
    -RoleDefinitionName "Log Analytics Contributor" `
    -Scope $subscriptionScope

New-AzRoleAssignment `
    -ObjectId $principalId `
    -RoleDefinitionName "Reader" `
    -Scope $subscriptionScope
```

### Issue 3: Module Import Failures

**Symptoms:**
- "Module not found" errors
- "Command not recognized" errors
- Runbook fails at import statement

**Causes:**
- Modules not imported
- Module import still in progress
- Module version conflicts

**Solutions:**

```powershell
# 1. Check module status
Get-AzAutomationModule `
    -ResourceGroupName "rg-patching-automation" `
    -AutomationAccountName "aa-vm-patching" `
    | Select-Object Name, Version, ProvisioningState

# 2. Reimport failed modules
$moduleName = "Az.Compute"
$moduleUri = "https://www.powershellgallery.com/api/v2/package/$moduleName"

New-AzAutomationModule `
    -ResourceGroupName "rg-patching-automation" `
    -AutomationAccountName "aa-vm-patching" `
    -Name $moduleName `
    -ContentLinkUri $moduleUri

# 3. Wait for import to complete (can take 5-10 minutes)
do {
    Start-Sleep -Seconds 30
    $module = Get-AzAutomationModule `
        -ResourceGroupName "rg-patching-automation" `
        -AutomationAccountName "aa-vm-patching" `
        -Name $moduleName
    Write-Host "Status: $($module.ProvisioningState)"
} while ($module.ProvisioningState -eq "Creating")
```

### Issue 4: Schedule Not Triggering

**Symptoms:**
- Scheduled patching doesn't run
- No jobs created at scheduled time

**Causes:**
- Schedule not linked to runbook
- Schedule disabled
- Incorrect timezone
- Schedule in the past

**Solutions:**

```powershell
# 1. Check schedule status
Get-AzAutomationSchedule `
    -ResourceGroupName "rg-patching-automation" `
    -AutomationAccountName "aa-vm-patching"

# 2. Verify schedule linkage
Get-AzAutomationScheduledRunbook `
    -ResourceGroupName "rg-patching-automation" `
    -AutomationAccountName "aa-vm-patching"

# 3. Recreate schedule if needed
$nextRun = Get-Date "2026-06-14 02:00:00"  # 2nd Saturday

New-AzAutomationSchedule `
    -ResourceGroupName "rg-patching-automation" `
    -AutomationAccountName "aa-vm-patching" `
    -Name "NonPROD-Monthly-Patching" `
    -StartTime $nextRun `
    -MonthInterval 1 `
    -TimeZone "Asia/Calcutta"

# 4. Link to runbook
Register-AzAutomationScheduledRunbook `
    -ResourceGroupName "rg-patching-automation" `
    -AutomationAccountName "aa-vm-patching" `
    -RunbookName "Main-PatchOrchestrator" `
    -ScheduleName "NonPROD-Monthly-Patching" `
    -Parameters @{
        Environment = "NonPROD"
        OSType = "Both"
        PatchGroup = "All"
        DryRun = $false
    }
```

## Runbook Failures

### Main-PatchOrchestrator Failures

**Error: "Failed to connect to Azure"**

```powershell
# Solution: Verify Managed Identity
$aa = Get-AzAutomationAccount -ResourceGroupName "rg-patching-automation" -Name "aa-vm-patching"
if ($aa.Identity.Type -ne "SystemAssigned") {
    Write-Host "Managed Identity not configured!"
    # Enable via Azure Portal: Automation Account > Identity > System assigned > On
}
```

**Error: "Automation variable not found"**

```powershell
# Solution: Create missing variables
$variables = @{
    "SubscriptionId" = (Get-AzContext).Subscription.Id
    "ResourceGroupName" = "rg-patching-automation"
    "PatchingEnabled" = "true"
    "SnapshotRetentionDays" = "7"
    "NotificationEmail" = "cloudops@company.com"
}

foreach ($varName in $variables.Keys) {
    New-AzAutomationVariable `
        -ResourceGroupName "rg-patching-automation" `
        -AutomationAccountName "aa-vm-patching" `
        -Name $varName `
        -Value $variables[$varName] `
        -Encrypted $false
}
```

### PrePatch-HealthCheck Failures

**Error: "VM not accessible"**

```powershell
# Solution: Verify VM status
$vm = Get-AzVM -ResourceGroupName "rg-vms" -Name "vm-name" -Status
$vm.Statuses | Format-Table Code, DisplayStatus

# Start VM if stopped
if ($vm.PowerState -ne "VM running") {
    Start-AzVM -ResourceGroupName "rg-vms" -Name "vm-name"
}
```

**Error: "Insufficient disk space"**

```powershell
# Solution: Check and expand disk
$vm = Get-AzVM -ResourceGroupName "rg-vms" -Name "vm-name"
$osDisk = Get-AzDisk -ResourceGroupName "rg-vms" -DiskName $vm.StorageProfile.OsDisk.Name

Write-Host "Current disk size: $($osDisk.DiskSizeGB) GB"

# Expand disk if needed (requires VM to be stopped)
Stop-AzVM -ResourceGroupName "rg-vms" -Name "vm-name" -Force
$osDisk.DiskSizeGB = 256
Update-AzDisk -ResourceGroupName "rg-vms" -Disk $osDisk -DiskName $osDisk.Name
Start-AzVM -ResourceGroupName "rg-vms" -Name "vm-name"
```

### PostPatch-Validation Failures

**Error: "VM not responding after patching"**

```powershell
# Solution: Check VM status and restart if needed
$vm = Get-AzVM -ResourceGroupName "rg-vms" -Name "vm-name" -Status

# Check power state
$powerState = ($vm.Statuses | Where-Object {$_.Code -like "PowerState/*"}).Code

if ($powerState -ne "PowerState/running") {
    Write-Host "VM is not running. Starting..."
    Start-AzVM -ResourceGroupName "rg-vms" -Name "vm-name"
    
    # Wait for VM to be ready
    Start-Sleep -Seconds 120
}

# If still not responding, consider rollback
```

### Rollback-Handler Failures

**Error: "Snapshot not found"**

```powershell
# Solution: List available snapshots
$snapshots = Get-AzSnapshot -ResourceGroupName "rg-vms" | Where-Object {
    $_.Tags.ContainsKey("VMName") -and $_.Tags["VMName"] -eq "vm-name"
} | Sort-Object TimeCreated -Descending

$snapshots | Format-Table Name, TimeCreated, DiskSizeGB

# Use specific snapshot
Start-AzAutomationRunbook `
    -ResourceGroupName "rg-patching-automation" `
    -AutomationAccountName "aa-vm-patching" `
    -Name "Rollback-Handler" `
    -Parameters @{
        VMName = "vm-name"
        ResourceGroupName = "rg-vms"
        SnapshotName = $snapshots[0].Name
    }
```

## VM-Specific Issues

### Windows VM Issues

**Issue: Windows Update Service Not Running**

```powershell
# Run command on VM to start service
$script = @'
Start-Service -Name wuauserv
Set-Service -Name wuauserv -StartupType Automatic
Get-Service -Name wuauserv
'@

Invoke-AzVMRunCommand `
    -ResourceGroupName "rg-vms" `
    -VMName "vm-windows" `
    -CommandId "RunPowerShellScript" `
    -ScriptString $script
```

**Issue: Pending Reboot Blocking Updates**

```powershell
# Check and clear pending reboot
$script = @'
# Check for pending reboot
$pendingReboot = Test-Path "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending"
if ($pendingReboot) {
    Write-Output "Pending reboot detected. Rebooting..."
    Restart-Computer -Force
}
'@

Invoke-AzVMRunCommand `
    -ResourceGroupName "rg-vms" `
    -VMName "vm-windows" `
    -CommandId "RunPowerShellScript" `
    -ScriptString $script
```

### Linux VM Issues

**Issue: Package Manager Lock**

```bash
# Run command on VM to clear lock
script='
# For Ubuntu/Debian
sudo rm /var/lib/apt/lists/lock
sudo rm /var/cache/apt/archives/lock
sudo rm /var/lib/dpkg/lock*

# For RHEL/CentOS
sudo rm -f /var/run/yum.pid
'

az vm run-command invoke \
    --resource-group rg-vms \
    --name vm-linux \
    --command-id RunShellScript \
    --scripts "$script"
```

**Issue: Insufficient Space in /boot**

```bash
# Clean old kernels
script='
# For Ubuntu/Debian
sudo apt-get autoremove --purge

# For RHEL/CentOS
sudo package-cleanup --oldkernels --count=2
'

az vm run-command invoke \
    --resource-group rg-vms \
    --name vm-linux \
    --command-id RunShellScript \
    --scripts "$script"
```

## Performance Issues

### Issue: Patching Takes Too Long

**Symptoms:**
- Patching exceeds 4-hour window
- Timeouts during patch deployment

**Solutions:**

1. **Optimize Wave Configuration**
   ```json
   // Adjust in config/patch-config.json
   {
     "waves": [
       {
         "name": "Wave1",
         "duration": 60,  // Reduce from 90
         "maxConcurrentVMs": 15  // Increase from 10
       }
     ]
   }
   ```

2. **Reduce Concurrent Operations**
   - Patch fewer VMs per wave
   - Increase number of waves
   - Stagger start times

3. **Check Network Performance**
   ```powershell
   # Test download speed from VM
   $script = 'Test-NetConnection -ComputerName download.windowsupdate.com -Port 443'
   Invoke-AzVMRunCommand -ResourceGroupName "rg-vms" -VMName "vm-name" -CommandId "RunPowerShellScript" -ScriptString $script
   ```

### Issue: High Resource Usage During Patching

**Solutions:**

1. **Monitor Resource Usage**
   ```powershell
   # Query performance metrics
   $query = @"
   Perf
   | where TimeGenerated > ago(1h)
   | where ObjectName == 'Processor' and CounterName == '% Processor Time'
   | summarize AvgCPU = avg(CounterValue) by Computer
   | where AvgCPU > 80
   "@
   
   Invoke-AzOperationalInsightsQuery -WorkspaceId "<workspace-id>" -Query $query
   ```

2. **Adjust VM Size**
   - Consider temporary scale-up during patching
   - Use Azure Automation to automate scaling

## Advanced Troubleshooting

### Enable Verbose Logging

```powershell
# Update runbook to enable verbose logging
Set-AzAutomationRunbook `
    -ResourceGroupName "rg-patching-automation" `
    -AutomationAccountName "aa-vm-patching" `
    -Name "Main-PatchOrchestrator" `
    -LogVerbose $true `
    -LogProgress $true
```

### Collect Diagnostic Logs

```powershell
# Export job logs
$job = Get-AzAutomationJob `
    -ResourceGroupName "rg-patching-automation" `
    -AutomationAccountName "aa-vm-patching" `
    -Id "<job-id>"

# Get all output streams
$streams = @("Output", "Warning", "Error", "Verbose")
foreach ($stream in $streams) {
    $output = Get-AzAutomationJobOutput `
        -ResourceGroupName "rg-patching-automation" `
        -AutomationAccountName "aa-vm-patching" `
        -Id $job.JobId `
        -Stream $stream
    
    $output | Out-File "job-$stream-$(Get-Date -Format 'yyyyMMdd').log"
}
```

### Test Connectivity

```powershell
# Test connectivity from Automation Account to VMs
$script = @'
param($VMName, $ResourceGroup)
$vm = Get-AzVM -ResourceGroupName $ResourceGroup -Name $VMName
Test-NetConnection -ComputerName $vm.Name -Port 443
'@

Start-AzAutomationRunbook `
    -ResourceGroupName "rg-patching-automation" `
    -AutomationAccountName "aa-vm-patching" `
    -Name "Test-Connectivity" `
    -Parameters @{VMName = "vm-name"; ResourceGroup = "rg-vms"}
```

## Getting Help

### Internal Support
1. Check this troubleshooting guide
2. Review [OPERATIONS.md](OPERATIONS.md)
3. Search Log Analytics for similar issues
4. Contact Cloud Operations team

### External Support
1. Azure Support Portal
2. Microsoft Documentation
3. Azure Community Forums
4. Stack Overflow (tag: azure-automation)

### Escalation Path
1. **L1**: Operations Team (cloudops@company.com)
2. **L2**: Cloud Operations Lead
3. **L3**: Infrastructure Manager
4. **L4**: Microsoft Azure Support

## Useful Commands Reference

```powershell
# Quick reference for common troubleshooting commands

# Check Automation Account health
Get-AzAutomationAccount -ResourceGroupName "rg-patching-automation"

# List recent jobs
Get-AzAutomationJob -ResourceGroupName "rg-patching-automation" -AutomationAccountName "aa-vm-patching" -StartTime (Get-Date).AddDays(-7)

# Get job output
Get-AzAutomationJobOutput -ResourceGroupName "rg-patching-automation" -AutomationAccountName "aa-vm-patching" -Id "<job-id>" -Stream Error

# Check VM status
Get-AzVM -Name "vm-name" -Status

# List snapshots
Get-AzSnapshot | Where-Object {$_.Tags.ContainsKey("Purpose") -and $_.Tags["Purpose"] -eq "PrePatchBackup"}

# Query Log Analytics
Invoke-AzOperationalInsightsQuery -WorkspaceId "<workspace-id>" -Query "Update | where TimeGenerated > ago(24h)"
```

## Prevention Best Practices

1. **Regular Health Checks**: Run daily health checks
2. **Proactive Monitoring**: Set up comprehensive alerts
3. **Documentation**: Keep runbooks and procedures updated
4. **Testing**: Test changes in Non-PROD first
5. **Backup**: Maintain regular backups
6. **Training**: Keep team trained on procedures
7. **Review**: Conduct post-incident reviews

## Related Documentation

- [DEPLOYMENT.md](DEPLOYMENT.md) - Initial deployment
- [OPERATIONS.md](OPERATIONS.md) - Day-to-day operations
- [README.md](../README.md) - Overview and quick start