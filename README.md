# Azure VM Patching Agent

Automated monthly patching solution for Azure VMs (Windows & Linux) across PROD and Non-PROD environments.

## Overview

This solution provides automated, scheduled patching for Azure Virtual Machines using Azure Update Management and Azure Automation. It supports both Windows and Linux VMs with separate schedules for production and non-production environments.

## Features

- ✅ Automated monthly patching (2nd Saturday for Non-PROD, 3rd Saturday for PROD)
- ✅ Support for Windows and Linux VMs
- ✅ Pre-patch snapshots and health checks
- ✅ Phased rollout with wave-based deployment
- ✅ Automated post-patch validation
- ✅ Rollback capability on failure
- ✅ Comprehensive logging and notifications
- ✅ Compliance reporting and dashboards

## Architecture

```
Azure Automation Account
├── Runbooks
│   ├── Main-PatchOrchestrator.ps1
│   ├── PrePatch-HealthCheck.ps1
│   ├── PostPatch-Validation.ps1
│   └── Rollback-Handler.ps1
├── Schedules
│   ├── NonPROD-Monthly-Patching
│   └── PROD-Monthly-Patching
└── Variables & Credentials (Key Vault)

Azure Update Management
├── Update Assessments
├── Update Deployments
└── Compliance Reporting

Log Analytics Workspace
├── Patch Compliance Dashboard
├── Alert Rules
└── Audit Logs
```

## Prerequisites

- Azure subscription with appropriate permissions
- Azure Automation Account
- Log Analytics Workspace
- Azure Update Management enabled
- VMs tagged appropriately (see Tagging Strategy)

## Directory Structure

```
VMPatching/
├── README.md
├── infrastructure/
│   ├── automation-account.json          # ARM template for Automation Account
│   ├── log-analytics.json               # ARM template for Log Analytics
│   └── update-management.json           # ARM template for Update Management
├── runbooks/
│   ├── Main-PatchOrchestrator.ps1       # Main orchestration runbook
│   ├── PrePatch-HealthCheck.ps1         # Pre-patch validation
│   ├── PostPatch-Validation.ps1         # Post-patch validation
│   ├── Rollback-Handler.ps1             # Rollback automation
│   └── Notification-Handler.ps1         # Email/Teams notifications
├── config/
│   ├── patch-config.json                # Patching configuration
│   ├── vm-exclusions.json               # VMs excluded from patching
│   └── notification-config.json         # Notification settings
├── scripts/
│   ├── deploy-infrastructure.ps1        # Deploy Azure resources
│   ├── import-runbooks.ps1              # Import runbooks to Automation
│   └── setup-schedules.ps1              # Configure patching schedules
├── monitoring/
│   ├── dashboard.json                   # Azure Dashboard template
│   ├── alert-rules.json                 # Alert rule definitions
│   └── workbook.json                    # Azure Workbook for reporting
└── docs/
    ├── DEPLOYMENT.md                    # Deployment guide
    ├── OPERATIONS.md                    # Operations runbook
    └── TROUBLESHOOTING.md               # Troubleshooting guide
```

## Quick Start

### 1. Deploy Infrastructure

```powershell
# Login to Azure
Connect-AzAccount

# Set variables
$resourceGroup = "rg-patching-automation"
$location = "eastus"
$automationAccount = "aa-vm-patching"

# Deploy infrastructure
.\scripts\deploy-infrastructure.ps1 -ResourceGroup $resourceGroup -Location $location
```

### 2. Import Runbooks

```powershell
# Import all runbooks
.\scripts\import-runbooks.ps1 -AutomationAccount $automationAccount -ResourceGroup $resourceGroup
```

### 3. Configure Schedules

```powershell
# Setup monthly patching schedules
.\scripts\setup-schedules.ps1 -AutomationAccount $automationAccount -ResourceGroup $resourceGroup
```

### 4. Tag Your VMs

Apply required tags to your VMs:

```powershell
# Example: Tag a VM for automatic patching
$vm = Get-AzVM -ResourceGroupName "rg-prod-vms" -Name "vm-web-01"
$tags = @{
    "Environment" = "PROD"
    "PatchGroup" = "Wave1"
    "OSType" = "Windows"
    "AutoPatch" = "Enabled"
    "MaintenanceWindow" = "Saturday_2AM-6AM"
}
Update-AzTag -ResourceId $vm.Id -Tag $tags -Operation Merge
```

## Tagging Strategy

All VMs must have the following tags for automatic patching:

| Tag Name | Required | Values | Description |
|----------|----------|--------|-------------|
| Environment | Yes | PROD, NonPROD | Environment classification |
| PatchGroup | Yes | Wave1, Wave2, Wave3 | Deployment wave |
| OSType | Yes | Windows, Linux | Operating system type |
| AutoPatch | Yes | Enabled, Disabled | Enable/disable auto-patching |
| MaintenanceWindow | Yes | Saturday_2AM-6AM | Maintenance window |
| CriticalityLevel | No | High, Medium, Low | Business criticality |

## Patching Schedule

### Non-PROD Environment
- **Schedule**: 2nd Saturday of each month
- **Time**: 2:00 AM - 6:00 AM IST
- **Waves**:
  - Wave 1: 2:00 AM - 3:30 AM (Dev/Test VMs)
  - Wave 2: 3:30 AM - 5:00 AM (UAT VMs)
  - Wave 3: 5:00 AM - 6:00 AM (Pre-PROD VMs)

### PROD Environment
- **Schedule**: 3rd Saturday of each month
- **Time**: 2:00 AM - 6:00 AM IST
- **Waves**:
  - Wave 1: 2:00 AM - 3:30 AM (Non-critical PROD VMs)
  - Wave 2: 3:30 AM - 5:00 AM (Standard PROD VMs)
  - Wave 3: 5:00 AM - 6:00 AM (Critical PROD VMs)

## Patching Process Flow

1. **Pre-Patch Phase** (30 minutes before)
   - Health check validation
   - Create VM snapshots
   - Verify disk space
   - Check service status

2. **Patch Deployment**
   - Apply updates via Update Management
   - Monitor progress in real-time
   - Handle reboots automatically

3. **Post-Patch Phase** (30 minutes after)
   - Verify VM accessibility
   - Check service status
   - Validate application health
   - Generate compliance report

4. **Rollback (if needed)**
   - Restore from snapshot
   - Verify services
   - Alert operations team

## Monitoring & Alerts

### Dashboards
- Patch compliance dashboard in Azure Portal
- Real-time patching status
- Historical trends and analytics

### Alerts
- Patch deployment failures
- VM health check failures
- Compliance threshold breaches (<95%)
- Rollback events

### Notifications
- Email notifications to operations team
- Microsoft Teams channel updates
- ServiceNow ticket creation (optional)

## Security

- **Authentication**: Managed Identity for Azure Automation
- **Authorization**: RBAC with least privilege
- **Secrets**: Stored in Azure Key Vault
- **Audit**: All activities logged to Log Analytics
- **Compliance**: Monthly compliance reports

## Cost Estimation

For 100 VMs:
- Azure Update Management: Free (first 500 machines)
- Azure Automation: ~$50/month (runtime hours)
- Log Analytics: ~$100/month (data ingestion)
- Snapshots: ~$50/month (7-day retention)
- **Total**: ~$200-300/month

## Support & Troubleshooting

See [TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md) for common issues and solutions.

## Contributing

For changes or improvements, please follow the standard Git workflow:
1. Create a feature branch
2. Make changes
3. Test in Non-PROD
4. Submit pull request

## License

Internal use only - ICA Bobathon Project

## Contact

For questions or support, contact the Cloud Operations team.