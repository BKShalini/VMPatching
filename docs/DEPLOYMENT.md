# Deployment Guide - Azure VM Patching Agent

This guide provides step-by-step instructions for deploying the Azure VM Patching Agent.

## Table of Contents
1. [Prerequisites](#prerequisites)
2. [Pre-Deployment Checklist](#pre-deployment-checklist)
3. [Deployment Steps](#deployment-steps)
4. [Post-Deployment Configuration](#post-deployment-configuration)
5. [Validation](#validation)
6. [Troubleshooting](#troubleshooting)

## Prerequisites

### Required Permissions
- **Azure Subscription**: Contributor or Owner role
- **Resource Group**: Ability to create and manage resources
- **RBAC**: Ability to assign roles at subscription level

### Required Tools
- Azure PowerShell Module (Az) version 8.0 or higher
- PowerShell 7.0 or higher (recommended)
- Azure CLI (optional, for alternative deployment)
- Git (for cloning repository)

### Install Azure PowerShell
```powershell
# Install Az module
Install-Module -Name Az -AllowClobber -Scope CurrentUser -Force

# Verify installation
Get-Module -ListAvailable Az
```

## Pre-Deployment Checklist

- [ ] Azure subscription identified
- [ ] Resource group name decided
- [ ] Azure region selected (e.g., eastus, westeurope)
- [ ] Naming conventions defined
- [ ] Network connectivity verified
- [ ] Required permissions confirmed
- [ ] Budget approved
- [ ] Change management ticket created (for PROD)

## Deployment Steps

### Step 1: Clone Repository

```powershell
# Clone the repository
git clone <repository-url>
cd VMPatching
```

### Step 2: Connect to Azure

```powershell
# Connect to Azure
Connect-AzAccount

# Select subscription
Set-AzContext -SubscriptionId "<your-subscription-id>"

# Verify context
Get-AzContext
```

### Step 3: Deploy Infrastructure

```powershell
# Navigate to scripts directory
cd scripts

# Deploy infrastructure
.\deploy-infrastructure.ps1 `
    -ResourceGroup "rg-patching-automation" `
    -Location "eastus" `
    -AutomationAccountName "aa-vm-patching" `
    -WorkspaceName "law-vm-patching"
```

**Expected Duration**: 10-15 minutes

**What Gets Deployed**:
- Resource Group (if doesn't exist)
- Log Analytics Workspace
- Automation Account with Managed Identity
- Required PowerShell modules
- Automation variables
- Update Management solution
- RBAC role assignments

### Step 4: Import Runbooks

```powershell
# Import all runbooks
.\import-runbooks.ps1 `
    -AutomationAccount "aa-vm-patching" `
    -ResourceGroup "rg-patching-automation"
```

**Expected Duration**: 5-10 minutes

**Runbooks Imported**:
- Main-PatchOrchestrator
- PrePatch-HealthCheck
- PostPatch-Validation
- Rollback-Handler
- Notification-Handler

### Step 5: Configure Schedules

```powershell
# Setup patching schedules
.\setup-schedules.ps1 `
    -AutomationAccount "aa-vm-patching" `
    -ResourceGroup "rg-patching-automation" `
    -TimeZone "Asia/Calcutta"
```

**Expected Duration**: 2-3 minutes

**Schedules Created**:
- Non-PROD: 2nd Saturday at 02:00 IST
- PROD: 3rd Saturday at 02:00 IST

### Step 6: Deploy Monitoring (Optional but Recommended)

```powershell
# Deploy dashboard
New-AzResourceGroupDeployment `
    -ResourceGroupName "rg-patching-automation" `
    -TemplateFile "../monitoring/dashboard.json" `
    -workspaceResourceId "/subscriptions/<sub-id>/resourceGroups/<rg>/providers/Microsoft.OperationalInsights/workspaces/<workspace-name>"
```

## Post-Deployment Configuration

### 1. Configure VM Tags

Tag your VMs with required tags for automatic patching:

```powershell
# Example: Tag a VM
$vm = Get-AzVM -ResourceGroupName "rg-prod-vms" -Name "vm-web-01"

$tags = @{
    "Environment" = "PROD"
    "PatchGroup" = "Wave1"
    "OSType" = "Windows"
    "AutoPatch" = "Enabled"
    "MaintenanceWindow" = "Saturday_2AM-6AM"
    "CriticalityLevel" = "High"
}

Update-AzTag -ResourceId $vm.Id -Tag $tags -Operation Merge
```

### 2. Update Configuration Files

#### a. Patch Configuration (`config/patch-config.json`)
- Review and update patching schedules
- Configure update classifications
- Set maintenance windows
- Configure health check parameters

#### b. VM Exclusions (`config/vm-exclusions.json`)
- Add VMs that should be excluded from auto-patching
- Define exclusion rules
- Set review dates

#### c. Notification Configuration (`config/notification-config.json`)
- Update email addresses
- Configure Teams webhook URLs
- Set up ServiceNow integration (if applicable)
- Configure SMS alerts (if required)

### 3. Configure Alert Rules

```powershell
# Create action groups and alert rules
# Review monitoring/alert-rules.json and deploy via Azure Portal or CLI
```

### 4. Enable VM Insights (Recommended)

```powershell
# Enable VM Insights for better monitoring
# This provides additional performance and health metrics
```

## Validation

### 1. Verify Infrastructure Deployment

```powershell
# Check resource group
Get-AzResourceGroup -Name "rg-patching-automation"

# Check Automation Account
Get-AzAutomationAccount -ResourceGroupName "rg-patching-automation"

# Check Log Analytics Workspace
Get-AzOperationalInsightsWorkspace -ResourceGroupName "rg-patching-automation"
```

### 2. Verify Runbooks

```powershell
# List all runbooks
Get-AzAutomationRunbook `
    -ResourceGroupName "rg-patching-automation" `
    -AutomationAccountName "aa-vm-patching"

# Check runbook status
Get-AzAutomationRunbook `
    -ResourceGroupName "rg-patching-automation" `
    -AutomationAccountName "aa-vm-patching" `
    -Name "Main-PatchOrchestrator"
```

### 3. Verify Schedules

```powershell
# List all schedules
Get-AzAutomationSchedule `
    -ResourceGroupName "rg-patching-automation" `
    -AutomationAccountName "aa-vm-patching"

# Check schedule linkage
Get-AzAutomationScheduledRunbook `
    -ResourceGroupName "rg-patching-automation" `
    -AutomationAccountName "aa-vm-patching"
```

### 4. Test Runbook Execution

```powershell
# Start a test job (DryRun mode)
Start-AzAutomationRunbook `
    -ResourceGroupName "rg-patching-automation" `
    -AutomationAccountName "aa-vm-patching" `
    -Name "Main-PatchOrchestrator" `
    -Parameters @{
        Environment = "NonPROD"
        OSType = "Both"
        PatchGroup = "Wave1"
        DryRun = $true
    }

# Monitor job status
Get-AzAutomationJob `
    -ResourceGroupName "rg-patching-automation" `
    -AutomationAccountName "aa-vm-patching" `
    | Sort-Object StartTime -Descending `
    | Select-Object -First 5
```

### 5. Verify RBAC Permissions

```powershell
# Get Managed Identity
$aa = Get-AzAutomationAccount `
    -ResourceGroupName "rg-patching-automation" `
    -Name "aa-vm-patching"

$principalId = $aa.Identity.PrincipalId

# Check role assignments
Get-AzRoleAssignment -ObjectId $principalId
```

## Pilot Testing

### Phase 1: Non-PROD Pilot (Week 1)

1. **Select Pilot VMs** (5-10 VMs)
   - Mix of Windows and Linux
   - Different workloads
   - Non-critical systems

2. **Tag Pilot VMs**
   ```powershell
   # Tag pilot VMs
   $pilotVMs = @("vm-test-01", "vm-test-02", "vm-test-03")
   
   foreach ($vmName in $pilotVMs) {
       $vm = Get-AzVM -Name $vmName
       $tags = @{
           "Environment" = "NonPROD"
           "PatchGroup" = "Wave1"
           "OSType" = "Windows"  # or "Linux"
           "AutoPatch" = "Enabled"
       }
       Update-AzTag -ResourceId $vm.Id -Tag $tags -Operation Merge
   }
   ```

3. **Run Test Patching**
   ```powershell
   # Manual test run
   Start-AzAutomationRunbook `
       -ResourceGroupName "rg-patching-automation" `
       -AutomationAccountName "aa-vm-patching" `
       -Name "Main-PatchOrchestrator" `
       -Parameters @{
           Environment = "NonPROD"
           OSType = "Both"
           PatchGroup = "Wave1"
           DryRun = $false
       }
   ```

4. **Monitor and Validate**
   - Check Azure Portal > Automation Account > Jobs
   - Review Log Analytics logs
   - Verify VM health post-patching
   - Validate notifications received

### Phase 2: Non-PROD Full Rollout (Week 2-3)

1. Tag all Non-PROD VMs
2. Monitor scheduled patching cycle
3. Review compliance reports
4. Address any issues

### Phase 3: PROD Pilot (Week 4)

1. Select 5-10 non-critical PROD VMs
2. Tag and test
3. Validate rollback procedures
4. Get stakeholder approval

### Phase 4: PROD Full Rollout (Week 5+)

1. Gradual rollout by waves
2. Continuous monitoring
3. Regular compliance reviews

## Troubleshooting

### Common Issues

#### Issue 1: Runbook Import Fails
**Symptom**: Error during runbook import
**Solution**:
```powershell
# Check module status
Get-AzAutomationModule `
    -ResourceGroupName "rg-patching-automation" `
    -AutomationAccountName "aa-vm-patching"

# Reimport modules if needed
```

#### Issue 2: Managed Identity Permissions
**Symptom**: Runbook fails with permission errors
**Solution**:
```powershell
# Verify and reassign roles
$aa = Get-AzAutomationAccount -ResourceGroupName "rg-patching-automation" -Name "aa-vm-patching"
$principalId = $aa.Identity.PrincipalId

New-AzRoleAssignment `
    -ObjectId $principalId `
    -RoleDefinitionName "Virtual Machine Contributor" `
    -Scope "/subscriptions/<subscription-id>"
```

#### Issue 3: VMs Not Detected
**Symptom**: No VMs found during patching
**Solution**:
- Verify VM tags are correct
- Check tag filter in runbook parameters
- Ensure VMs are in the same subscription

#### Issue 4: Schedule Not Triggering
**Symptom**: Scheduled patching doesn't run
**Solution**:
```powershell
# Check schedule status
Get-AzAutomationSchedule `
    -ResourceGroupName "rg-patching-automation" `
    -AutomationAccountName "aa-vm-patching"

# Verify schedule linkage
Get-AzAutomationScheduledRunbook `
    -ResourceGroupName "rg-patching-automation" `
    -AutomationAccountName "aa-vm-patching"
```

## Rollback Procedure

If deployment needs to be rolled back:

```powershell
# Remove schedules
Get-AzAutomationSchedule `
    -ResourceGroupName "rg-patching-automation" `
    -AutomationAccountName "aa-vm-patching" `
    | Remove-AzAutomationSchedule -Force

# Disable Update Management (if needed)
# Remove resource group (complete cleanup)
Remove-AzResourceGroup -Name "rg-patching-automation" -Force
```

## Next Steps

After successful deployment:

1. Review [OPERATIONS.md](OPERATIONS.md) for day-to-day operations
2. Set up regular compliance reviews
3. Schedule training for operations team
4. Document any customizations
5. Plan for continuous improvement

## Support

For issues or questions:
- Email: cloudops@company.com
- Teams: Cloud Operations Channel
- ServiceNow: Create incident ticket

## References

- [Azure Automation Documentation](https://docs.microsoft.com/azure/automation/)
- [Update Management Documentation](https://docs.microsoft.com/azure/automation/update-management/overview)
- [Azure PowerShell Documentation](https://docs.microsoft.com/powershell/azure/)