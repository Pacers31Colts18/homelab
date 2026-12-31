#Requires -RunAsAdministrator
# Builds CM01 (Windows Server/SQL/ConfigMgr) and joins it to an existing Hyper-V domain.

# region Parameters
$domain     = 'joeloveless.dev'
$switchName = 'JoeLoveless'
$subnet     = '192.168.12.0/24'
$dcName     = 'DC-01'
$dcIp       = '192.168.12.3'
$cmIp       = '192.168.12.20'
$gateway    = '192.168.12.1'
$sqlIso     = 'C:\LabSources\ISOs\SQLServer2019-x64-ENU.iso'
$sqlCu      = 'C:\LabSources\SoftwarePackages\SQLServer2019-KB5054833-x64.exe'
$os         = 'Windows Server 2022 Standard Evaluation (Desktop Experience)'
$vmPath     = 'C:\AutomatedLab-VMs'
$osDiskSize = 150GB
# region Parameters

$ErrorActionPreference = 'Stop'

$switch = Get-VMSwitch -Name $switchName
if ($switch.SwitchType -eq 'Private') {
    Write-Error "Switch '$switchName' is Private, so the host cannot reach the VMs."
}
if (-not (Test-Path $sqlIso)) { Write-Error "SQL ISO not found: $sqlIso" }
if (-not (Test-Path $sqlCu)) { Write-Error "SQL cumulative update not found: $sqlCu" }

$cred = Get-Credential -Message "Domain account allowed to join computers to $domain"
$user = ($cred.UserName -split '\\')[-1]
$pass = $cred.GetNetworkCredential().Password

New-LabDefinition -Name CMLab -DefaultVirtualizationEngine HyperV -VmPath $vmPath

$net = @{ Name = $switchName; AddressSpace = $subnet }
if ($switch.SwitchType -eq 'External') {
    $nic = (Get-NetAdapter -InterfaceDescription $switch.NetAdapterInterfaceDescription).Name
    $net.HyperVProperties = @{ SwitchType = 'External'; AdapterName = $nic }
}
Add-LabVirtualNetworkDefinition @net

Set-LabInstallationCredential -Username $user -Password $pass
Add-LabDomainDefinition -Name $domain -AdminUser $user -AdminPassword $pass

# Existing DC: registered, not built
Add-LabMachineDefinition -Name $dcName -DomainName $domain -Roles RootDC -OperatingSystem $os -SkipDeployment -IpAddress $dcIp -Network $switchName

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

# VM and SQL
Install-Lab -NetworkSwitches -BaseImages -VMs -SQLServers

# Grow C: from AutomatedLab's 50 GB default, which ConfigMgr updates fill
Stop-VM -Name CM-01
Resize-VHD -Path (Get-VMHardDiskDrive -VMName CM-01).Path -SizeBytes $osDiskSize
Start-LabVM -ComputerName CM-01 -Wait
Invoke-LabCommand -ComputerName CM-01 -ActivityName 'Extend C:' -ScriptBlock {
    $max = (Get-PartitionSupportedSize -DriveLetter C).SizeMax
    Resize-Partition -DriveLetter C -Size $max -ErrorAction Stop
}

# Patch SQL, which AutomatedLab installs without updates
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

# ODBC 18, required by ConfigMgr updates after 2203. Installed first so AutomatedLab's update step finds it.
Invoke-LabCommand -ComputerName CM-01 -ActivityName 'Install ODBC Driver 18' -ScriptBlock {
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'
    $vc = "$env:TEMP\vc_redist.x64.exe"
    $odbc = "$env:TEMP\msodbcsql18.msi"
    Invoke-WebRequest -Uri 'https://aka.ms/vs/17/release/vc_redist.x64.exe' -OutFile $vc -UseBasicParsing
    Invoke-WebRequest -Uri 'https://go.microsoft.com/fwlink/?linkid=2299909' -OutFile $odbc -UseBasicParsing

    foreach ($file in $vc, $odbc) {
        if ((Get-AuthenticodeSignature -FilePath $file).Status -ne 'Valid') { throw "Bad signature: $file" }
    }

    # 1638 = a newer VC++ runtime is already installed; 3010 = restart needed
    $p = Start-Process -FilePath $vc -ArgumentList '/install /quiet /norestart' -Wait -PassThru
    if ($p.ExitCode -notin 0, 1638, 3010) { throw "VC++ install failed: $($p.ExitCode)" }

    $msiArgs = "/i `"$odbc`" /qn /norestart IACCEPTMSODBCSQLLICENSETERMS=YES"
    $p = Start-Process -FilePath msiexec.exe -ArgumentList $msiArgs -Wait -PassThru
    if ($p.ExitCode -notin 0, 3010) { throw "ODBC install failed: $($p.ExitCode)" }
}
Restart-LabVM -ComputerName CM-01 -Wait

# ConfigMgr
# AutomatedLab's default ADK installer fails its hash check, so use the September 2026 one.
Set-PSFConfig -Module AutomatedLab -Name WindowsAdk -Value 'https://go.microsoft.com/fwlink/?linkid=2289980'
Set-PSFConfig -Module AutomatedLab -Name WindowsAdkPe -Value 'https://go.microsoft.com/fwlink/?linkid=2289981'
# AutomatedLab copies the ADK and CM files to C:\ but by default looks for them in the user profile.
$global:AL_DeployDebugFolder = 'C:\'
Install-Lab -ConfigurationManager -StartRemainingMachines -PostInstallations
Show-LabDeploymentSummary
