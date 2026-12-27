#Requires -RunAsAdministrator
# Builds CM01 (Windows Server + SQL) and joins it to an existing Hyper-V domain.
# Checkpoint or back up the DC before running.

# ---- Fill these in ----
$domain     = 'joeloveless.dev'
$switchName = 'JoeLoveless'          # exact name from Get-VMSwitch
$subnet     = '192.168.12.0/24'
$dcName     = 'DC-01'               # DC's computer name
$dcIp       = '192.168.12.3'
$cmIp       = '192.168.12.20'      # free, outside any DHCP scope
$gateway    = ''                   # router IP, or leave empty
$sqlIso     = "C:\LabSources\ISOs\26100.32230.260111-0550.lt_release_svc_refresh_SERVER_EVAL_x64FRE_en-us.iso"
$os         = 'Windows Server 2025 Standard Evaluation (Desktop Experience)'
# -----------------------

$ErrorActionPreference = 'Stop'

$switch = Get-VMSwitch -Name $switchName
if ($switch.SwitchType -eq 'Private') {
    throw "Switch '$switchName' is Private, so the host cannot reach the VMs. See notes before changing it."
}
if (-not (Test-Path $sqlIso)) { throw "SQL ISO not found: $sqlIso" }

$cred = Get-Credential -Message "Domain account allowed to join computers to $domain"
$user = ($cred.UserName -split '\\')[-1]
$pass = $cred.GetNetworkCredential().Password

New-LabDefinition -Name CMLab -DefaultVirtualizationEngine HyperV

$net = @{ Name = $switchName; AddressSpace = $subnet }
if ($switch.SwitchType -eq 'External') {
    $nic = (Get-NetAdapter -InterfaceDescription $switch.NetAdapterInterfaceDescription).Name
    $net.HyperVProperties = @{ SwitchType = 'External'; AdapterName = $nic }
}
Add-LabVirtualNetworkDefinition @net

Set-LabInstallationCredential -Username $user -Password $pass
Add-LabDomainDefinition -Name $domain -AdminUser $user -AdminPassword $pass

# Existing DC: registered, not built
Add-LabMachineDefinition -Name $dcName -DomainName $domain -Roles RootDC `
    -SkipDeployment -IpAddress $dcIp -Network $switchName

Add-LabIsoImageDefinition -Name SQLServer2025 -Path $sqlIso
Add-LabDiskDefinition -Name CM01-Data -DiskSizeInGb 150

$cm = @{
    Name            = 'CM01'
    DomainName      = $domain
    Roles           = 'SQLServer2025'
    OperatingSystem = $os
    Memory          = 4GB
    Processors      = 2
    DiskName        = 'CM01-Data'
    Network         = $switchName
    IpAddress       = $cmIp
    DnsServer1      = $dcIp
}
if ($gateway) { $cm.Gateway = $gateway }
Add-LabMachineDefinition @cm

Install-Lab
Show-LabDeploymentSummary
