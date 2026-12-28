#Requires -RunAsAdministrator
# Builds CM01 (Windows Server + SQL + ConfigMgr) and joins it to an existing Hyper-V domain.
# Checkpoint or back up the DC before running.

# ---- Fill these in ----
$domain     = 'joeloveless.dev'
$switchName = 'JoeLoveless'          # exact name from Get-VMSwitch
$subnet     = '192.168.12.0/24'
$dcName     = 'DC-01'               # DC's computer name
$dcIp       = '192.168.12.3'
$cmIp       = '192.168.12.20'      # free, outside any DHCP scope
$gateway    = '192.168.12.1'       # host NAT address; CM01 needs internet
$sqlIso     = 'C:\LabSources\ISOs\SQLServer2019-x64-ENU.iso'
$sqlCu      = 'C:\LabSources\SoftwarePackages\SQLServer2019-KB5054833-x64.exe'
$os         = 'Windows Server 2022 Standard Evaluation (Desktop Experience)'
# -----------------------

$ErrorActionPreference = 'Stop'

$switch = Get-VMSwitch -Name $switchName
if ($switch.SwitchType -eq 'Private') {
    throw "Switch '$switchName' is Private, so the host cannot reach the VMs. See notes before changing it."
}
if (-not (Test-Path $sqlIso)) { throw "SQL ISO not found: $sqlIso" }
if (-not (Test-Path $sqlCu)) { throw "SQL cumulative update not found: $sqlCu" }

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

Add-LabIsoImageDefinition -Name SQLServer2019 -Path $sqlIso

$sqlRole = Get-LabMachineRoleDefinition -Role SQLServer2019 -Properties @{
    Collation = 'SQL_Latin1_General_CP1_CI_AS'
    Features  = 'SQLENGINE'
}
$cmRole = Get-LabMachineRoleDefinition -Role ConfigurationManager -Properties @{
    Version = '2203'
    Branch  = 'CB'
}

$cm = @{
    Name            = 'CM-01'
    DomainName      = $domain
    Roles           = $sqlRole, $cmRole
    OperatingSystem = $os
    Memory          = 16GB
    Processors      = 4
    Network         = $switchName
    IpAddress       = $cmIp
    DnsServer1      = $dcIp
}
if ($gateway) { $cm.Gateway = $gateway }
Add-LabMachineDefinition @cm

# Stage 1: VM and SQL
Install-Lab -NetworkSwitches -BaseImages -VMs -SQLServers

# Stage 2: patch SQL, which AutomatedLab installs without updates
$patch = @{
    Path                = $sqlCu
    ComputerName        = 'CM-01'
    CommandLine         = '/quiet /IAcceptSQLServerLicenseTerms /Action=Patch /AllInstances'
    ExpectedReturnCodes = 0, 3010
    AsScheduledJob      = $true
}
Install-LabSoftwarePackage @patch
Restart-LabVM -ComputerName CM-01 -Wait

$level = Invoke-LabCommand -ComputerName CM-01 -PassThru -ScriptBlock {
    $key = 'HKLM:\SOFTWARE\Microsoft\Microsoft SQL Server\MSSQL15.MSSQLSERVER\Setup'
    (Get-ItemProperty -Path $key).PatchLevel
}
if ([version]$level -lt [version]'15.0.4043.0') { throw "SQL is at '$level', below CU5" }

# Stage 3: ConfigMgr
Install-Lab -ConfigurationManager -StartRemainingMachines -PostInstallations
Show-LabDeploymentSummary
