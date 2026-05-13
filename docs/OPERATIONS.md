# Operations Guide - Azure VM Patching Agent

This guide covers day-to-day operations, monitoring, and maintenance of the Azure VM Patching Agent.

## Table of Contents
1. [Daily Operations](#daily-operations)
2. [Monthly Patching Cycle](#monthly-patching-cycle)
3. [Monitoring and Alerts](#monitoring-and-alerts)
4. [Common Tasks](#common-tasks)
5. [Incident Response](#incident-response)
6. [Maintenance](#maintenance)

## Daily Operations

### Morning Checks (5 minutes)

1. **Review Overnight Jobs**
   ```powershell
   # Check recent automation jobs
   Get-AzAutomationJob `
       -ResourceGroupName "rg-patching-automation" `
       -AutomationAccountName "aa-vm-patching" `
       -StartTime (Get-Date).AddDays(-1) `
       | Where-Object {$_.Status -ne "Completed"} `
       | Select-Object JobId, RunbookName, Status, StartTime, Exception
   ```

2. **Check Compliance Dashboard**
   - Navigate to Azure Portal > Dashboards > VM-Patching-Dashboard
   - Verify compliance rate is above 95%
   - Review any failed deployments

3. **Review Alerts**
   - Check email for overnight alerts
   - Review Teams channel for notifications
   - Address any critical alerts immediately

### Weekly Tasks

#### Monday Morning (15 minutes)

1. **Compliance Report Review**
   - Generate weekly compliance report
   - Identify VMs with pending critical updates
   - Plan remediation for non-compliant VMs

2. **Exclusion List Review**
   - Review temporary exclusions
   - Remove expired exclusions
   - Update exclusion list if needed

#### Friday Afternoon (10 minutes)

1. **Pre-Weekend Check**
   - Verify no scheduled maintenance conflicts
   - Ensure on-call team has access
   - Review upcoming patching schedule

## Monthly Patching Cycle

### Week 1: Preparation (Before 2nd Saturday)

#### Monday-Wednesday
- [ ] Review patch releases from Microsoft
- [ ] Check for known issues with patches
- [ ] Update exclusion list if needed
- [ ] Verify VM tags are current
- [ ] Send pre-patch notification to stakeholders

#### Thursday-Friday
- [ ] Verify automation account health
- [ ] Check Log Analytics workspace capacity
- [ ] Ensure sufficient snapshot storage
- [ ] Confirm on-call schedule
- [ ] Review rollback procedures

### Week 2: Non-PROD Patching (2nd Saturday)

#### Saturday 02:00-06:00 IST
**Automated Process Runs:**
1. Pre-patch health checks (02:00)
2. Snapshot creation (02:15)
3. Wave 1 patching (02:30-04:00)
4. Wave 2 patching (04:00-05:30)
5. Wave 3 patching (05:30-06:00)
6. Post-patch validation (06:00-06:30)

#### On-Call Engineer Tasks:
```powershell
# Monitor patching progress
while ($true) {
    $jobs = Get-AzAutomationJob `
        -ResourceGroupName "rg-patching-automation" `
        -AutomationAccountName "aa-vm-patching" `
        -StartTime (Get-Date).Date
    
    $jobs | Format-Table JobId, RunbookName, Status, StartTime
    Start-Sleep -Seconds 300  # Check every 5 minutes
}
```

#### Sunday (Post-Patching)
- [ ] Review patching summary report
- [ ] Verify all VMs are operational
- [ ] Document any issues encountered
- [ ] Update exclusion list if needed
- [ ] Send summary report to stakeholders

### Week 3: PROD Patching (3rd Saturday)

#### Monday-Friday (Preparation)
- [ ] Review Non-PROD patching results
- [ ] Address any issues found in Non-PROD
- [ ] Get final approval for PROD patching
- [ ] Send pre-patch notification
- [ ] Verify change management ticket

#### Saturday 02:00-06:00 IST
**Same process as Non-PROD but with:**
- Increased monitoring
- Faster response time
- Executive notification on issues

#### Sunday (Post-Patching)
- [ ] Comprehensive validation
- [ ] Business application testing
- [ ] Detailed summary report
- [ ] Lessons learned documentation

### Week 4: Review and Optimization

#### Tasks:
- [ ] Analyze patching metrics
- [ ] Review compliance trends
- [ ] Update documentation
- [ ] Plan improvements
- [ ] Schedule exclusion reviews

## Monitoring and Alerts

### Critical Alerts (Immediate Response Required)

#### 1. Patch Deployment Failure
**Alert**: Multiple VMs failed patching
**Response**:
```powershell
# Identify failed VMs
$failedVMs = Get-AzAutomationJob `
    -ResourceGroupName "rg-patching-automation" `
    -AutomationAccountName "aa-vm-patching" `
    | Where-Object {$_.Status -eq "Failed"}

# Review error details
foreach ($job in $failedVMs) {
    Get-AzAutomationJobOutput `
        -ResourceGroupName "rg-patching-automation" `
        -AutomationAccountName "aa-vm-patching" `
        -Id $job.JobId `
        -Stream Error
}

# Initiate manual patching if needed
```

#### 2. Rollback Executed
**Alert**: Automated rollback triggered
**Response**:
1. Verify VM is operational
2. Review rollback logs
3. Identify root cause
4. Document incident
5. Plan remediation
6. Notify stakeholders

#### 3. Runbook Execution Failure
**Alert**: Orchestrator runbook failed
**Response**:
1. Check runbook logs
2. Verify permissions
3. Check module versions
4. Restart job if transient error
5. Escalate if persistent

### Warning Alerts (Response Within 1 Hour)

#### 1. Low Compliance Rate
**Alert**: Compliance below 95%
**Response**:
```powershell
# Identify non-compliant VMs
$query = @"
Update
| where TimeGenerated > ago(30d)
| where UpdateState == 'Needed'
| summarize MissingUpdates = count() by Computer
| order by MissingUpdates desc
"@

Invoke-AzOperationalInsightsQuery `
    -WorkspaceId "<workspace-id>" `
    -Query $query
```

#### 2. Health Check Failures
**Alert**: Pre-patch health checks failing
**Response**:
1. Review health check logs
2. Verify VM accessibility
3. Check disk space
4. Validate VM agent status
5. Add to exclusion list if needed

## Common Tasks

### Add VM to Patching

```powershell
# Tag VM for automatic patching
$vm = Get-AzVM -ResourceGroupName "rg-prod-vms" -Name "vm-new-01"

$tags = @{
    "Environment" = "PROD"
    "PatchGroup" = "Wave2"
    "OSType" = "Windows"
    "AutoPatch" = "Enabled"
    "MaintenanceWindow" = "Saturday_2AM-6AM"
    "CriticalityLevel" = "Medium"
}

Update-AzTag -ResourceId $vm.Id -Tag $tags -Operation Merge

Write-Host "VM tagged for patching. Will be included in next cycle."
```

### Exclude VM from Patching

```powershell
# Temporarily exclude VM
$vm = Get-AzVM -ResourceGroupName "rg-prod-vms" -Name "vm-exclude-01"

$tags = @{
    "AutoPatch" = "Disabled"
}

Update-AzTag -ResourceId $vm.Id -Tag $tags -Operation Merge

# Also update exclusion list in config/vm-exclusions.json
```

### Manual Patch Deployment

```powershell
# Trigger manual patching for specific VMs
Start-AzAutomationRunbook `
    -ResourceGroupName "rg-patching-automation" `
    -AutomationAccountName "aa-vm-patching" `
    -Name "Main-PatchOrchestrator" `
    -Parameters @{
        Environment = "PROD"
        OSType = "Windows"
        PatchGroup = "Wave1"
        DryRun = $false
    }

# Monitor job
$job = Get-AzAutomationJob `
    -ResourceGroupName "rg-patching-automation" `
    -AutomationAccountName "aa-vm-patching" `
    | Sort-Object StartTime -Descending `
    | Select-Object -First 1

# Get job output
Get-AzAutomationJobOutput `
    -ResourceGroupName "rg-patching-automation" `
    -AutomationAccountName "aa-vm-patching" `
    -Id $job.JobId `
    -Stream Output
```

### Generate Compliance Report

```powershell
# Query compliance data
$query = @"
Update
| where TimeGenerated > ago(30d)
| summarize 
    TotalVMs = dcount(Computer),
    CompliantVMs = dcountif(Computer, UpdateState != 'Needed'),
    PendingUpdates = countif(UpdateState == 'Needed'),
    CriticalPending = countif(UpdateState == 'Needed' and Classification == 'Critical Updates')
| extend ComplianceRate = round((CompliantVMs * 100.0) / TotalVMs, 2)
"@

$result = Invoke-AzOperationalInsightsQuery `
    -WorkspaceId "<workspace-id>" `
    -Query $query

$result.Results | Format-Table
```

### Manual Rollback

```powershell
# Initiate manual rollback
Start-AzAutomationRunbook `
    -ResourceGroupName "rg-patching-automation" `
    -AutomationAccountName "aa-vm-patching" `
    -Name "Rollback-Handler" `
    -Parameters @{
        VMName = "vm-failed-01"
        ResourceGroupName = "rg-prod-vms"
    }
```

## Incident Response

### Severity 1: Critical Production Impact

**Examples:**
- Multiple PROD VMs failed patching
- Rollback failed
- Business-critical application down

**Response Procedure:**
1. **Immediate (0-15 minutes)**
   - Acknowledge alert
   - Assess impact
   - Notify stakeholders
   - Initiate bridge call if needed

2. **Short-term (15-60 minutes)**
   - Identify root cause
   - Implement workaround
   - Document actions taken
   - Update stakeholders

3. **Resolution (1-4 hours)**
   - Implement permanent fix
   - Verify resolution
   - Update documentation
   - Conduct post-incident review

### Severity 2: Limited Impact

**Examples:**
- Single VM patching failure
- Health check warnings
- Compliance below threshold

**Response Procedure:**
1. Investigate within 1 hour
2. Document findings
3. Plan remediation
4. Implement fix during next maintenance window

### Severity 3: Informational

**Examples:**
- Reboot required notifications
- Scheduled maintenance reminders

**Response Procedure:**
1. Review during daily checks
2. Plan action if needed
3. Update documentation

## Maintenance

### Monthly Maintenance Tasks

1. **Review and Update Exclusions**
   - Remove expired temporary exclusions
   - Review permanent exclusions
   - Update exclusion documentation

2. **Module Updates**
   ```powershell
   # Check for module updates
   Get-AzAutomationModule `
       -ResourceGroupName "rg-patching-automation" `
       -AutomationAccountName "aa-vm-patching"
   
   # Update modules if needed (test in Non-PROD first)
   ```

3. **Cleanup Old Snapshots**
   ```powershell
   # List old snapshots
   $oldSnapshots = Get-AzSnapshot | Where-Object {
       $_.Tags.ContainsKey("Purpose") -and
       $_.Tags["Purpose"] -eq "PrePatchBackup" -and
       $_.TimeCreated -lt (Get-Date).AddDays(-30)
   }
   
   # Review and delete if appropriate
   $oldSnapshots | Remove-AzSnapshot -Force
   ```

4. **Review Compliance Trends**
   - Generate monthly compliance report
   - Identify trends
   - Plan improvements

### Quarterly Maintenance Tasks

1. **Disaster Recovery Test**
   - Test runbook restoration
   - Verify backup procedures
   - Document recovery time

2. **Security Review**
   - Review RBAC permissions
   - Audit access logs
   - Update credentials if needed

3. **Performance Optimization**
   - Review patching duration
   - Optimize wave configurations
   - Update resource sizing if needed

4. **Documentation Update**
   - Update operational procedures
   - Refresh training materials
   - Review and update runbooks

### Annual Maintenance Tasks

1. **Comprehensive Review**
   - Full system audit
   - Cost optimization review
   - Architecture review

2. **Training Refresh**
   - Update training materials
   - Conduct team training
   - Document lessons learned

3. **Compliance Audit**
   - Review against security standards
   - Update compliance documentation
   - Address audit findings

## Performance Metrics

### Key Performance Indicators (KPIs)

1. **Patch Compliance Rate**: Target >95%
2. **Automated Success Rate**: Target >98%
3. **Mean Time to Patch**: Target <4 hours
4. **Rollback Rate**: Target <2%
5. **Unplanned Downtime**: Target 0

### Monthly Reporting

Generate and distribute monthly report including:
- Compliance statistics
- Patching success rates
- Failed deployments analysis
- Rollback incidents
- Improvement recommendations

## Escalation Procedures

### Level 1: Operations Team
- Daily monitoring
- Routine tasks
- Initial incident response

### Level 2: Cloud Operations Lead
- Complex issues
- Multiple VM failures
- Runbook modifications

### Level 3: Infrastructure Manager
- Critical production impact
- Architectural changes
- Budget approvals

### Level 4: IT Director
- Business-critical incidents
- Major outages
- Executive reporting

## Contact Information

- **Operations Team**: cloudops@company.com
- **On-Call**: oncall@company.com
- **Teams Channel**: Cloud Operations
- **ServiceNow**: Create incident ticket
- **Emergency**: +91-1234567890

## References

- [DEPLOYMENT.md](DEPLOYMENT.md) - Deployment procedures
- [TROUBLESHOOTING.md](TROUBLESHOOTING.md) - Troubleshooting guide
- [Azure Update Management Docs](https://docs.microsoft.com/azure/automation/update-management/)