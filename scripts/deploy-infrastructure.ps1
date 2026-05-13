<#
.SYNOPSIS
    Deploy Azure infrastructure for VM patching automation.

.DESCRIPTION
    This script deploys all required Azure resources:
    - Log Analytics Workspace
    - Automation Account with modules and variables
    - Update Management solution
    - RBAC role assignments

.PARAMETER ResourceGroup
    Name of the resource group (will be created if doesn't exist)

.PARAMETER Location
    Azure region for deployment

.PARAMETER SubscriptionId
    Azure subscription ID

.PARAMETER AutomationAccountName
    Name for the Automation Account

.PARAMETER WorkspaceName
    Name for the Log Analytics Workspace

.EXAMPLE
    .\deploy-infrastructure.ps1 -ResourceGroup "rg-patching-automation" -Location "eastus"

.NOTES
    Author: Cloud Operations Team
    Version: 1.0
    Prerequisites: Az PowerShell module, appropriate Azure permissions
#>

param(
    [Parameter(Mandatory=$true)]
    [string]$ResourceGroup,
    
    [Parameter(Mandatory=$true)]
    [string]$Location,
    
    [Parameter(Mandatory=$false)]
    [string]$SubscriptionId = "",
    
    [Parameter(Mandatory=$false)]
    [string]$AutomationAccountName = "aa-vm-patching",
    
    [Parameter(Mandatory=$false)]
    [string]$WorkspaceName = "law-vm-patching"
)

$ErrorActionPreference = "Stop"
$WarningPreference = "Continue"

Write-Host "=========================================="
Write-Host "Azure VM Patching Infrastructure Deployment"
Write-Host "=========================================="
Write-Host ""

# Check if Az module is installed
Write-Host "Checking prerequisites..."
if (-not (Get-Module -ListAvailable -Name Az.Accounts)) {
    Write-Error "Az.Accounts module not found. Please install: Install-Module -Name Az -AllowClobber -Scope CurrentUser"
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
    Write-Host "  Account: $($context.Account.Id)"
    Write-Host "  Subscription: $($context.Subscription.Name)"
} catch {
    Write-Error "Failed to connect to Azure: $_"
    exit 1
}

# Set subscription if provided
if ($SubscriptionId) {
    Write-Host "`nSetting subscription context..."
    Set-AzContext -SubscriptionId $SubscriptionId | Out-Null
    Write-Host "✓ Subscription set: $SubscriptionId" -ForegroundColor Green
}

# Create resource group if it doesn't exist
Write-Host "`nChecking resource group..."
$rg = Get-AzResourceGroup -Name $ResourceGroup -ErrorAction SilentlyContinue
if (-not $rg) {
    Write-Host "Creating resource group: $ResourceGroup"
    New-AzResourceGroup -Name $ResourceGroup -Location $Location -Tag @{
        "Purpose" = "VM-Patching-Automation"
        "ManagedBy" = "CloudOps"
        "Environment" = "Shared"
    } | Out-Null
    Write-Host "✓ Resource group created" -ForegroundColor Green
} else {
    Write-Host "✓ Resource group exists" -ForegroundColor Green
}

# Deploy Log Analytics Workspace
Write-Host "`n=========================================="
Write-Host "Deploying Log Analytics Workspace"
Write-Host "=========================================="

$lawParams = @{
    workspaceName = $WorkspaceName
    location = $Location
    sku = "PerGB2018"
    retentionInDays = 90
}

try {
    $lawDeployment = New-AzResourceGroupDeployment `
        -ResourceGroupName $ResourceGroup `
        -Name "law-deployment-$(Get-Date -Format 'yyyyMMddHHmmss')" `
        -TemplateFile "../infrastructure/log-analytics.json" `
        -TemplateParameterObject $lawParams `
        -Verbose
    
    if ($lawDeployment.ProvisioningState -eq "Succeeded") {
        Write-Host "✓ Log Analytics Workspace deployed successfully" -ForegroundColor Green
        $workspaceId = $lawDeployment.Outputs.workspaceId.Value
        Write-Host "  Workspace ID: $workspaceId"
    } else {
        throw "Deployment failed with state: $($lawDeployment.ProvisioningState)"
    }
} catch {
    Write-Error "Failed to deploy Log Analytics Workspace: $_"
    exit 1
}

# Deploy Automation Account
Write-Host "`n=========================================="
Write-Host "Deploying Automation Account"
Write-Host "=========================================="

$aaParams = @{
    automationAccountName = $AutomationAccountName
    location = $Location
    sku = "Basic"
    logAnalyticsWorkspaceId = $workspaceId
}

try {
    $aaDeployment = New-AzResourceGroupDeployment `
        -ResourceGroupName $ResourceGroup `
        -Name "aa-deployment-$(Get-Date -Format 'yyyyMMddHHmmss')" `
        -TemplateFile "../infrastructure/automation-account.json" `
        -TemplateParameterObject $aaParams `
        -Verbose
    
    if ($aaDeployment.ProvisioningState -eq "Succeeded") {
        Write-Host "✓ Automation Account deployed successfully" -ForegroundColor Green
        $automationAccountId = $aaDeployment.Outputs.automationAccountId.Value
        $managedIdentityPrincipalId = $aaDeployment.Outputs.managedIdentityPrincipalId.Value
        Write-Host "  Automation Account ID: $automationAccountId"
        Write-Host "  Managed Identity Principal ID: $managedIdentityPrincipalId"
    } else {
        throw "Deployment failed with state: $($aaDeployment.ProvisioningState)"
    }
} catch {
    Write-Error "Failed to deploy Automation Account: $_"
    exit 1
}

# Wait for modules to import
Write-Host "`nWaiting for PowerShell modules to import (this may take 5-10 minutes)..."
Start-Sleep -Seconds 30

# Deploy Update Management Solution
Write-Host "`n=========================================="
Write-Host "Deploying Update Management Solution"
Write-Host "=========================================="

$umParams = @{
    automationAccountName = $AutomationAccountName
    workspaceName = $WorkspaceName
    location = $Location
}

try {
    $umDeployment = New-AzResourceGroupDeployment `
        -ResourceGroupName $ResourceGroup `
        -Name "um-deployment-$(Get-Date -Format 'yyyyMMddHHmmss')" `
        -TemplateFile "../infrastructure/update-management.json" `
        -TemplateParameterObject $umParams `
        -Verbose
    
    if ($umDeployment.ProvisioningState -eq "Succeeded") {
        Write-Host "✓ Update Management solution deployed successfully" -ForegroundColor Green
    } else {
        throw "Deployment failed with state: $($umDeployment.ProvisioningState)"
    }
} catch {
    Write-Error "Failed to deploy Update Management: $_"
    exit 1
}

# Assign RBAC roles to Managed Identity
Write-Host "`n=========================================="
Write-Host "Configuring RBAC Permissions"
Write-Host "=========================================="

$subscriptionScope = "/subscriptions/$((Get-AzContext).Subscription.Id)"

# Assign Virtual Machine Contributor role
Write-Host "Assigning Virtual Machine Contributor role..."
try {
    New-AzRoleAssignment `
        -ObjectId $managedIdentityPrincipalId `
        -RoleDefinitionName "Virtual Machine Contributor" `
        -Scope $subscriptionScope `
        -ErrorAction SilentlyContinue | Out-Null
    Write-Host "✓ Virtual Machine Contributor role assigned" -ForegroundColor Green
} catch {
    Write-Warning "Role assignment may already exist or failed: $_"
}

# Assign Log Analytics Contributor role
Write-Host "Assigning Log Analytics Contributor role..."
try {
    New-AzRoleAssignment `
        -ObjectId $managedIdentityPrincipalId `
        -RoleDefinitionName "Log Analytics Contributor" `
        -Scope $subscriptionScope `
        -ErrorAction SilentlyContinue | Out-Null
    Write-Host "✓ Log Analytics Contributor role assigned" -ForegroundColor Green
} catch {
    Write-Warning "Role assignment may already exist or failed: $_"
}

# Assign Reader role at subscription level
Write-Host "Assigning Reader role..."
try {
    New-AzRoleAssignment `
        -ObjectId $managedIdentityPrincipalId `
        -RoleDefinitionName "Reader" `
        -Scope $subscriptionScope `
        -ErrorAction SilentlyContinue | Out-Null
    Write-Host "✓ Reader role assigned" -ForegroundColor Green
} catch {
    Write-Warning "Role assignment may already exist or failed: $_"
}

# Create additional Automation variables
Write-Host "`n=========================================="
Write-Host "Creating Additional Variables"
Write-Host "=========================================="

$variables = @{
    "SubscriptionId" = (Get-AzContext).Subscription.Id
    "ResourceGroupName" = $ResourceGroup
    "WorkspaceId" = $workspaceId
}

foreach ($varName in $variables.Keys) {
    Write-Host "Creating variable: $varName"
    try {
        New-AzAutomationVariable `
            -ResourceGroupName $ResourceGroup `
            -AutomationAccountName $AutomationAccountName `
            -Name $varName `
            -Value $variables[$varName] `
            -Encrypted $false `
            -ErrorAction SilentlyContinue | Out-Null
        Write-Host "✓ Variable created: $varName" -ForegroundColor Green
    } catch {
        Write-Warning "Variable may already exist: $varName"
    }
}

# Summary
Write-Host "`n=========================================="
Write-Host "Deployment Summary"
Write-Host "=========================================="
Write-Host "✓ Resource Group: $ResourceGroup" -ForegroundColor Green
Write-Host "✓ Location: $Location" -ForegroundColor Green
Write-Host "✓ Log Analytics Workspace: $WorkspaceName" -ForegroundColor Green
Write-Host "✓ Automation Account: $AutomationAccountName" -ForegroundColor Green
Write-Host "✓ Update Management: Configured" -ForegroundColor Green
Write-Host "✓ RBAC Permissions: Assigned" -ForegroundColor Green
Write-Host ""
Write-Host "Next Steps:" -ForegroundColor Cyan
Write-Host "1. Run import-runbooks.ps1 to import PowerShell runbooks"
Write-Host "2. Run setup-schedules.ps1 to configure patching schedules"
Write-Host "3. Tag your VMs with required tags (see README.md)"
Write-Host "4. Test with a small pilot group first"
Write-Host ""
Write-Host "Deployment completed successfully!" -ForegroundColor Green
Write-Host "=========================================="

# Made with Bob
