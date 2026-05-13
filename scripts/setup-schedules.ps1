<#
.SYNOPSIS
    Configure patching schedules in Azure Automation Account.

.DESCRIPTION
    This script creates monthly patching schedules for:
    - Non-PROD: 2nd Saturday of each month at 2:00 AM IST
    - PROD: 3rd Saturday of each month at 2:00 AM IST

.PARAMETER AutomationAccount
    Name of the Automation Account

.PARAMETER ResourceGroup
    Name of the resource group

.PARAMETER TimeZone
    Time zone for schedules (default: Asia/Calcutta)

.EXAMPLE
    .\setup-schedules.ps1 -AutomationAccount "aa-vm-patching" -ResourceGroup "rg-patching-automation"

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
    [string]$TimeZone = "Asia/Calcutta"
)

$ErrorActionPreference = "Stop"

Write-Host "=========================================="
Write-Host "Setup Patching Schedules"
Write-Host "=========================================="
Write-Host ""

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

# Calculate next schedule dates
$today = Get-Date
$currentMonth = $today.Month
$currentYear = $today.Year

# Function to get nth weekday of month
function Get-NthWeekdayOfMonth {
    param(
        [int]$Year,
        [int]$Month,
        [int]$WeekNumber,
        [DayOfWeek]$DayOfWeek
    )
    
    $firstDay = Get-Date -Year $Year -Month $Month -Day 1
    $firstWeekday = $firstDay
    
    while ($firstWeekday.DayOfWeek -ne $DayOfWeek) {
        $firstWeekday = $firstWeekday.AddDays(1)
    }
    
    return $firstWeekday.AddDays(7 * ($WeekNumber - 1))
}

# Calculate next Non-PROD schedule (2nd Saturday)
$nextNonProdDate = Get-NthWeekdayOfMonth -Year $currentYear -Month $currentMonth -WeekNumber 2 -DayOfWeek Saturday
if ($nextNonProdDate -lt $today) {
    # Move to next month
    if ($currentMonth -eq 12) {
        $nextNonProdDate = Get-NthWeekdayOfMonth -Year ($currentYear + 1) -Month 1 -WeekNumber 2 -DayOfWeek Saturday
    } else {
        $nextNonProdDate = Get-NthWeekdayOfMonth -Year $currentYear -Month ($currentMonth + 1) -WeekNumber 2 -DayOfWeek Saturday
    }
}
$nextNonProdDate = Get-Date -Year $nextNonProdDate.Year -Month $nextNonProdDate.Month -Day $nextNonProdDate.Day -Hour 2 -Minute 0 -Second 0

# Calculate next PROD schedule (3rd Saturday)
$nextProdDate = Get-NthWeekdayOfMonth -Year $currentYear -Month $currentMonth -WeekNumber 3 -DayOfWeek Saturday
if ($nextProdDate -lt $today) {
    # Move to next month
    if ($currentMonth -eq 12) {
        $nextProdDate = Get-NthWeekdayOfMonth -Year ($currentYear + 1) -Month 1 -WeekNumber 3 -DayOfWeek Saturday
    } else {
        $nextProdDate = Get-NthWeekdayOfMonth -Year $currentYear -Month ($currentMonth + 1) -WeekNumber 3 -DayOfWeek Saturday
    }
}
$nextProdDate = Get-Date -Year $nextProdDate.Year -Month $nextProdDate.Month -Day $nextProdDate.Day -Hour 2 -Minute 0 -Second 0

Write-Host "`nSchedule Information:"
Write-Host "  Time Zone: $TimeZone"
Write-Host "  Next Non-PROD Patching: $($nextNonProdDate.ToString('yyyy-MM-dd HH:mm'))"
Write-Host "  Next PROD Patching: $($nextProdDate.ToString('yyyy-MM-dd HH:mm'))"

# Define schedules
$schedules = @(
    @{
        Name = "NonPROD-Monthly-Patching"
        Description = "Monthly patching schedule for Non-PROD environment (2nd Saturday)"
        StartTime = $nextNonProdDate
        Environment = "NonPROD"
        RunbookName = "Main-PatchOrchestrator"
    },
    @{
        Name = "PROD-Monthly-Patching"
        Description = "Monthly patching schedule for PROD environment (3rd Saturday)"
        StartTime = $nextProdDate
        Environment = "PROD"
        RunbookName = "Main-PatchOrchestrator"
    }
)

Write-Host "`n=========================================="
Write-Host "Creating Schedules"
Write-Host "=========================================="

foreach ($schedule in $schedules) {
    Write-Host "`nCreating schedule: $($schedule.Name)"
    Write-Host "  Environment: $($schedule.Environment)"
    Write-Host "  Start Time: $($schedule.StartTime)"
    
    try {
        # Check if schedule exists
        $existingSchedule = Get-AzAutomationSchedule `
            -ResourceGroupName $ResourceGroup `
            -AutomationAccountName $AutomationAccount `
            -Name $schedule.Name `
            -ErrorAction SilentlyContinue
        
        if ($existingSchedule) {
            Write-Host "  Schedule exists, removing old schedule..." -ForegroundColor Yellow
            Remove-AzAutomationSchedule `
                -ResourceGroupName $ResourceGroup `
                -AutomationAccountName $AutomationAccount `
                -Name $schedule.Name `
                -Force | Out-Null
        }
        
        # Create new schedule
        $newSchedule = New-AzAutomationSchedule `
            -ResourceGroupName $ResourceGroup `
            -AutomationAccountName $AutomationAccount `
            -Name $schedule.Name `
            -Description $schedule.Description `
            -StartTime $schedule.StartTime `
            -MonthInterval 1 `
            -TimeZone $TimeZone
        
        Write-Host "  ✓ Schedule created" -ForegroundColor Green
        
        # Link schedule to runbook
        Write-Host "  Linking to runbook: $($schedule.RunbookName)"
        
        $parameters = @{
            Environment = $schedule.Environment
            OSType = "Both"
            PatchGroup = "All"
            DryRun = $false
        }
        
        Register-AzAutomationScheduledRunbook `
            -ResourceGroupName $ResourceGroup `
            -AutomationAccountName $AutomationAccount `
            -RunbookName $schedule.RunbookName `
            -ScheduleName $schedule.Name `
            -Parameters $parameters | Out-Null
        
        Write-Host "  ✓ Runbook linked to schedule" -ForegroundColor Green
        
    } catch {
        Write-Error "  ✗ Failed to create schedule: $_"
    }
}

# Create test schedule (optional)
Write-Host "`n=========================================="
Write-Host "Test Schedule (Optional)"
Write-Host "=========================================="

$createTestSchedule = Read-Host "`nDo you want to create a test schedule for immediate testing? (Y/N)"

if ($createTestSchedule -eq "Y" -or $createTestSchedule -eq "y") {
    $testStartTime = (Get-Date).AddMinutes(10)
    
    Write-Host "`nCreating test schedule..."
    Write-Host "  Start Time: $testStartTime"
    
    try {
        # Remove existing test schedule if exists
        $existingTest = Get-AzAutomationSchedule `
            -ResourceGroupName $ResourceGroup `
            -AutomationAccountName $AutomationAccount `
            -Name "Test-Patching-Schedule" `
            -ErrorAction SilentlyContinue
        
        if ($existingTest) {
            Remove-AzAutomationSchedule `
                -ResourceGroupName $ResourceGroup `
                -AutomationAccountName $AutomationAccount `
                -Name "Test-Patching-Schedule" `
                -Force | Out-Null
        }
        
        # Create test schedule (one-time)
        New-AzAutomationSchedule `
            -ResourceGroupName $ResourceGroup `
            -AutomationAccountName $AutomationAccount `
            -Name "Test-Patching-Schedule" `
            -Description "One-time test schedule" `
            -StartTime $testStartTime `
            -OneTime `
            -TimeZone $TimeZone | Out-Null
        
        # Link to runbook with DryRun enabled
        $testParameters = @{
            Environment = "NonPROD"
            OSType = "Both"
            PatchGroup = "Wave1"
            DryRun = $true
        }
        
        Register-AzAutomationScheduledRunbook `
            -ResourceGroupName $ResourceGroup `
            -AutomationAccountName $AutomationAccount `
            -RunbookName "Main-PatchOrchestrator" `
            -ScheduleName "Test-Patching-Schedule" `
            -Parameters $testParameters | Out-Null
        
        Write-Host "  ✓ Test schedule created (DryRun mode)" -ForegroundColor Green
        Write-Host "  ⚠ This is a DRY RUN - no patches will be applied" -ForegroundColor Yellow
        
    } catch {
        Write-Warning "Failed to create test schedule: $_"
    }
}

# Summary
Write-Host "`n=========================================="
Write-Host "Setup Summary"
Write-Host "=========================================="
Write-Host "✓ Schedules configured successfully" -ForegroundColor Green
Write-Host ""
Write-Host "Configured Schedules:"
Write-Host "  • Non-PROD: 2nd Saturday at 02:00 $TimeZone"
Write-Host "  • PROD: 3rd Saturday at 02:00 $TimeZone"
Write-Host ""
Write-Host "Next Steps:" -ForegroundColor Cyan
Write-Host "1. Tag your VMs with required tags (see README.md)"
Write-Host "2. Review and update config/vm-exclusions.json"
Write-Host "3. Configure notification settings in config/notification-config.json"
Write-Host "4. Monitor first patching cycle in Azure Portal"
Write-Host ""
Write-Host "View schedules in:"
Write-Host "Azure Portal > Automation Account > Schedules"
Write-Host "=========================================="

# Made with Bob
