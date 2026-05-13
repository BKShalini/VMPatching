<#
.SYNOPSIS
    Notification handler for patching operations.

.DESCRIPTION
    Sends notifications via email and Teams about patching status:
    - Pre-patch notifications
    - Post-patch summary reports
    - Failure alerts
    - Rollback notifications

.PARAMETER Environment
    Target environment (PROD/NonPROD)

.PARAMETER Report
    JSON report data

.PARAMETER EmailAddress
    Recipient email address

.PARAMETER NotificationType
    Type of notification: PrePatch, PostPatch, Failure, Rollback

.NOTES
    Author: Cloud Operations Team
    Version: 1.0
#>

param(
    [Parameter(Mandatory=$true)]
    [string]$Environment,
    
    [Parameter(Mandatory=$true)]
    [string]$Report,
    
    [Parameter(Mandatory=$true)]
    [string]$EmailAddress,
    
    [Parameter(Mandatory=$false)]
    [ValidateSet("PrePatch", "PostPatch", "Failure", "Rollback")]
    [string]$NotificationType = "PostPatch"
)

$ErrorActionPreference = "Continue"

Write-Output "=========================================="
Write-Output "Notification Handler"
Write-Output "=========================================="
Write-Output "Type: $NotificationType"
Write-Output "Environment: $Environment"
Write-Output "Recipient: $EmailAddress"

try {
    # Parse report JSON
    $reportData = $Report | ConvertFrom-Json
    
    # Build notification content based on type
    switch ($NotificationType) {
        "PrePatch" {
            $subject = "[$Environment] VM Patching - Pre-Patch Notification"
            $priority = "Normal"
            $color = "#0078D4"  # Blue
            
            $body = @"
<html>
<head>
    <style>
        body { font-family: 'Segoe UI', Tahoma, Geneva, Verdana, sans-serif; }
        .header { background-color: $color; color: white; padding: 20px; }
        .content { padding: 20px; }
        .summary { background-color: #f5f5f5; padding: 15px; margin: 10px 0; border-radius: 5px; }
        .vm-list { margin: 10px 0; }
        .vm-item { padding: 5px; border-left: 3px solid $color; margin: 5px 0; padding-left: 10px; }
        .footer { color: #666; font-size: 12px; margin-top: 20px; padding-top: 20px; border-top: 1px solid #ddd; }
    </style>
</head>
<body>
    <div class="header">
        <h2>🔧 VM Patching - Pre-Patch Notification</h2>
    </div>
    <div class="content">
        <p>Automated VM patching will begin shortly for the <strong>$Environment</strong> environment.</p>
        
        <div class="summary">
            <h3>Patching Schedule</h3>
            <p><strong>Environment:</strong> $Environment</p>
            <p><strong>Scheduled Time:</strong> $($reportData.Timestamp)</p>
            <p><strong>Total VMs:</strong> $($reportData.TotalVMs)</p>
            <p><strong>Maintenance Window:</strong> 4 hours</p>
        </div>
        
        <h3>Target VMs</h3>
        <div class="vm-list">
"@
            foreach ($vm in $reportData.VMResults) {
                $body += "<div class='vm-item'>$($vm.VMName) - $($vm.OSType)</div>"
            }
            
            $body += @"
        </div>
        
        <h3>What to Expect</h3>
        <ul>
            <li>Pre-patch snapshots will be created automatically</li>
            <li>VMs may reboot during the maintenance window</li>
            <li>Post-patch validation will be performed automatically</li>
            <li>You will receive a summary report upon completion</li>
        </ul>
        
        <div class="footer">
            <p>This is an automated notification from Azure VM Patching Agent.</p>
            <p>For questions or concerns, contact Cloud Operations Team.</p>
        </div>
    </div>
</body>
</html>
"@
        }
        
        "PostPatch" {
            $successRate = if ($reportData.TotalVMs -gt 0) { 
                [math]::Round(($reportData.SuccessfulVMs / $reportData.TotalVMs) * 100, 2) 
            } else { 0 }
            
            $statusColor = if ($successRate -ge 95) { "#28a745" } elseif ($successRate -ge 80) { "#ffc107" } else { "#dc3545" }
            $statusIcon = if ($successRate -ge 95) { "✅" } elseif ($successRate -ge 80) { "⚠️" } else { "❌" }
            
            $subject = "[$Environment] VM Patching - Summary Report ($successRate% Success)"
            $priority = if ($successRate -ge 95) { "Normal" } else { "High" }
            
            $body = @"
<html>
<head>
    <style>
        body { font-family: 'Segoe UI', Tahoma, Geneva, Verdana, sans-serif; }
        .header { background-color: $statusColor; color: white; padding: 20px; }
        .content { padding: 20px; }
        .summary { background-color: #f5f5f5; padding: 15px; margin: 10px 0; border-radius: 5px; }
        .metrics { display: flex; justify-content: space-around; margin: 20px 0; }
        .metric { text-align: center; padding: 15px; background: white; border-radius: 5px; box-shadow: 0 2px 4px rgba(0,0,0,0.1); }
        .metric-value { font-size: 32px; font-weight: bold; color: $statusColor; }
        .metric-label { color: #666; margin-top: 5px; }
        .vm-status { margin: 10px 0; }
        .success { color: #28a745; }
        .failed { color: #dc3545; }
        .footer { color: #666; font-size: 12px; margin-top: 20px; padding-top: 20px; border-top: 1px solid #ddd; }
    </style>
</head>
<body>
    <div class="header">
        <h2>$statusIcon VM Patching - Summary Report</h2>
    </div>
    <div class="content">
        <div class="summary">
            <h3>Patching Summary</h3>
            <p><strong>Environment:</strong> $Environment</p>
            <p><strong>Completion Time:</strong> $($reportData.Timestamp)</p>
            <p><strong>Duration:</strong> $($reportData.Duration)</p>
        </div>
        
        <div class="metrics">
            <div class="metric">
                <div class="metric-value">$($reportData.TotalVMs)</div>
                <div class="metric-label">Total VMs</div>
            </div>
            <div class="metric">
                <div class="metric-value" style="color: #28a745;">$($reportData.SuccessfulVMs)</div>
                <div class="metric-label">Successful</div>
            </div>
            <div class="metric">
                <div class="metric-value" style="color: #dc3545;">$($reportData.FailedVMs)</div>
                <div class="metric-label">Failed</div>
            </div>
            <div class="metric">
                <div class="metric-value" style="color: #ffc107;">$($reportData.SkippedVMs)</div>
                <div class="metric-label">Skipped</div>
            </div>
        </div>
        
        <h3>VM Status Details</h3>
        <div class="vm-status">
"@
            foreach ($vm in $reportData.VMResults) {
                $statusClass = if ($vm.PatchStatus -eq "Success") { "success" } else { "failed" }
                $statusIcon = if ($vm.PatchStatus -eq "Success") { "✓" } else { "✗" }
                $body += "<p class='$statusClass'>$statusIcon <strong>$($vm.VMName)</strong> - $($vm.PatchStatus)</p>"
            }
            
            $body += @"
        </div>
        
        <h3>Next Steps</h3>
        <ul>
"@
            if ($reportData.FailedVMs -gt 0) {
                $body += "<li><strong>Action Required:</strong> Review failed VMs and investigate issues</li>"
                $body += "<li>Check Azure Portal > Update Management for detailed logs</li>"
                $body += "<li>Consider manual patching for failed VMs</li>"
            } else {
                $body += "<li>All VMs patched successfully - no action required</li>"
                $body += "<li>Review compliance dashboard for verification</li>"
            }
            
            $body += @"
        </ul>
        
        <div class="footer">
            <p>This is an automated notification from Azure VM Patching Agent.</p>
            <p>View detailed logs in Azure Portal > Automation Account > Update Management</p>
        </div>
    </div>
</body>
</html>
"@
        }
        
        "Failure" {
            $subject = "[$Environment] VM Patching - FAILURE ALERT"
            $priority = "High"
            $color = "#dc3545"  # Red
            
            $body = @"
<html>
<head>
    <style>
        body { font-family: 'Segoe UI', Tahoma, Geneva, Verdana, sans-serif; }
        .header { background-color: $color; color: white; padding: 20px; }
        .content { padding: 20px; }
        .alert { background-color: #fff3cd; border-left: 4px solid #ffc107; padding: 15px; margin: 10px 0; }
        .error-details { background-color: #f8d7da; padding: 15px; margin: 10px 0; border-radius: 5px; }
        .footer { color: #666; font-size: 12px; margin-top: 20px; padding-top: 20px; border-top: 1px solid #ddd; }
    </style>
</head>
<body>
    <div class="header">
        <h2>❌ VM Patching - FAILURE ALERT</h2>
    </div>
    <div class="content">
        <div class="alert">
            <strong>⚠️ ATTENTION REQUIRED</strong><br>
            VM patching has failed for one or more systems in the <strong>$Environment</strong> environment.
        </div>
        
        <h3>Failure Details</h3>
        <div class="error-details">
            <p><strong>Environment:</strong> $Environment</p>
            <p><strong>Time:</strong> $($reportData.Timestamp)</p>
            <p><strong>Failed VMs:</strong> $($reportData.FailedVMs)</p>
        </div>
        
        <h3>Immediate Actions Required</h3>
        <ol>
            <li>Review Azure Portal > Automation Account > Jobs for error details</li>
            <li>Check VM health and accessibility</li>
            <li>Verify if rollback is needed</li>
            <li>Contact Cloud Operations team if assistance needed</li>
        </ol>
        
        <div class="footer">
            <p><strong>This is a critical alert requiring immediate attention.</strong></p>
            <p>Contact: Cloud Operations Team</p>
        </div>
    </div>
</body>
</html>
"@
        }
        
        "Rollback" {
            $subject = "[$Environment] VM Patching - ROLLBACK EXECUTED"
            $priority = "High"
            $color = "#ff6b6b"  # Red
            
            $body = @"
<html>
<head>
    <style>
        body { font-family: 'Segoe UI', Tahoma, Geneva, Verdana, sans-serif; }
        .header { background-color: $color; color: white; padding: 20px; }
        .content { padding: 20px; }
        .alert { background-color: #fff3cd; border-left: 4px solid #ffc107; padding: 15px; margin: 10px 0; }
        .rollback-info { background-color: #f5f5f5; padding: 15px; margin: 10px 0; border-radius: 5px; }
        .footer { color: #666; font-size: 12px; margin-top: 20px; padding-top: 20px; border-top: 1px solid #ddd; }
    </style>
</head>
<body>
    <div class="header">
        <h2>🔄 VM Patching - ROLLBACK EXECUTED</h2>
    </div>
    <div class="content">
        <div class="alert">
            <strong>⚠️ ROLLBACK NOTIFICATION</strong><br>
            Automated rollback has been executed for VM(s) in the <strong>$Environment</strong> environment due to post-patch validation failure.
        </div>
        
        <h3>Rollback Details</h3>
        <div class="rollback-info">
            <p><strong>Environment:</strong> $Environment</p>
            <p><strong>Time:</strong> $($reportData.Timestamp)</p>
            <p><strong>VM Name:</strong> $($reportData.VMName)</p>
            <p><strong>Status:</strong> $($reportData.Status)</p>
        </div>
        
        <h3>What Happened</h3>
        <ul>
            <li>Post-patch validation detected issues</li>
            <li>Automated rollback was triggered</li>
            <li>VM restored from pre-patch snapshot</li>
            <li>VM is now in pre-patch state</li>
        </ul>
        
        <h3>Required Actions</h3>
        <ol>
            <li>Verify VM functionality and accessibility</li>
            <li>Review patching logs to identify root cause</li>
            <li>Plan remediation for next patching cycle</li>
            <li>Update exclusion list if needed</li>
        </ol>
        
        <div class="footer">
            <p><strong>This is a critical notification requiring review.</strong></p>
            <p>Contact: Cloud Operations Team</p>
        </div>
    </div>
</body>
</html>
"@
        }
    }
    
    # Send email notification
    Write-Output "`nPreparing email notification..."
    Write-Output "Subject: $subject"
    Write-Output "Priority: $priority"
    
    # In production, this would use SendGrid, Azure Logic Apps, or similar
    # For now, we'll log the notification details
    
    $emailData = @{
        To = $EmailAddress
        Subject = $subject
        Body = $body
        Priority = $priority
        IsBodyHtml = $true
        Timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    }
    
    Write-Output "`n✓ Email notification prepared"
    Write-Output ($emailData | ConvertTo-Json -Depth 5)
    
    # Send Teams notification (webhook)
    Write-Output "`nPreparing Teams notification..."
    
    $teamsMessage = @{
        "@type" = "MessageCard"
        "@context" = "https://schema.org/extensions"
        "summary" = $subject
        "themeColor" = $color.TrimStart('#')
        "title" = $subject
        "sections" = @(
            @{
                "activityTitle" = "Azure VM Patching Agent"
                "activitySubtitle" = "Environment: $Environment"
                "activityImage" = "https://azure.microsoft.com/svghandler/automation/"
                "facts" = @(
                    @{
                        "name" = "Environment"
                        "value" = $Environment
                    },
                    @{
                        "name" = "Timestamp"
                        "value" = $reportData.Timestamp
                    },
                    @{
                        "name" = "Type"
                        "value" = $NotificationType
                    }
                )
            }
        )
        "potentialAction" = @(
            @{
                "@type" = "OpenUri"
                "name" = "View in Azure Portal"
                "targets" = @(
                    @{
                        "os" = "default"
                        "uri" = "https://portal.azure.com"
                    }
                )
            }
        )
    }
    
    Write-Output "✓ Teams notification prepared"
    Write-Output ($teamsMessage | ConvertTo-Json -Depth 10)
    
    Write-Output "`n=========================================="
    Write-Output "Notification Handler Completed"
    Write-Output "=========================================="
    Write-Output "✓ Notifications prepared and logged"
    Write-Output "Note: In production, integrate with SendGrid/Logic Apps for actual delivery"
    
} catch {
    Write-Error "Failed to send notification: $_"
    Write-Output "Stack Trace: $($_.ScriptStackTrace)"
}

# Made with Bob
