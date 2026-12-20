; Inno Setup Script for Solar Planner Pro (Windows x64)
; Builds a full Windows Installer EXE (Program Files, UAC prompt, Firewall rule,
; Start Menu & Desktop shortcuts, optional Startup entry, proper Uninstaller).

#ifndef MyAppVersion
  #define MyAppVersion "0.1.0"
#endif
#ifndef MyBuildNum
  #define MyBuildNum "1"
#endif
#ifndef MyInstDir
  #define MyInstDir "."
#endif
#ifndef MySourceDir
  #define MySourceDir "..\..\build\windows\x64\runner\Release"
#endif
#ifndef MyOutputDir
  #define MyOutputDir "..\..\dist-windows"
#endif

#define MyAppName "Solar Planner Pro"
#define MyAppPublisher "Gen Solar"
#define MyAppExeName "solar_plant.exe"
#define MyAppURL "https://github.com"

[Setup]
AppId={{B4E7F8A2-4C91-4E53-A1D6-7F2B90C3E451}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppVerName={#MyAppName} {#MyAppVersion} (Build {#MyBuildNum})
AppPublisher={#MyAppPublisher}
AppPublisherURL={#MyAppURL}
AppSupportURL={#MyAppURL}
AppUpdatesURL={#MyAppURL}
DefaultDirName={autopf}\{#MyAppName}
DefaultGroupName={#MyAppName}
AllowNoIcons=yes
InfoBeforeFile={#MyInstDir}\PERMISSIONS_NOTICE.txt
OutputDir={#MyOutputDir}
OutputBaseFilename=SolarPlannerPro-v{#MyAppVersion}-build-{#MyBuildNum}-Windows-Setup
SetupIconFile={#MyInstDir}\app_icon.ico
UninstallDisplayIcon={app}\{#MyAppExeName}
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
PrivilegesRequired=admin
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
CloseApplications=yes
CloseApplicationsFilter={#MyAppExeName}
RestartApplications=no
SetupLogging=yes
VersionInfoVersion={#MyAppVersion}.{#MyBuildNum}
VersionInfoCompany={#MyAppPublisher}
VersionInfoDescription={#MyAppName} Setup Installer
VersionInfoProductName={#MyAppName}
VersionInfoProductVersion={#MyAppVersion}

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"
Name: "firewallrule"; Description: "Allow {#MyAppName} through Windows Firewall (recommended for inverter & server sync)"; GroupDescription: "Permissions & Network:"; Flags: checkedonce
Name: "startupicon"; Description: "Launch {#MyAppName} automatically when Windows starts"; GroupDescription: "Startup:"; Flags: unchecked

[Files]
Source: "{#MySourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "{#MyInstDir}\PERMISSIONS_NOTICE.txt"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#MyInstDir}\app_icon.ico"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{group}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; IconFilename: "{app}\app_icon.ico"; WorkingDir: "{app}"
Name: "{group}\Permissions & Privacy Notice"; Filename: "{app}\PERMISSIONS_NOTICE.txt"
Name: "{group}\{cm:UninstallProgram,{#MyAppName}}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; IconFilename: "{app}\app_icon.ico"; WorkingDir: "{app}"; Tasks: desktopicon
Name: "{userstartup}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; IconFilename: "{app}\app_icon.ico"; WorkingDir: "{app}"; Tasks: startupicon

[Run]
Filename: "netsh"; Parameters: "advfirewall firewall delete rule name=""Solar Planner Pro"""; Flags: runhidden waituntilterminated; Tasks: firewallrule; Check: IsAdminInstallMode
Filename: "netsh"; Parameters: "advfirewall firewall delete rule name=""Solar Planner Pro Outbound"""; Flags: runhidden waituntilterminated; Tasks: firewallrule; Check: IsAdminInstallMode
Filename: "netsh"; Parameters: "advfirewall firewall add rule name=""Solar Planner Pro"" dir=in action=allow program=""{app}\{#MyAppExeName}"" enable=yes profile=any"; Flags: runhidden waituntilterminated; Tasks: firewallrule; Check: IsAdminInstallMode
Filename: "netsh"; Parameters: "advfirewall firewall add rule name=""Solar Planner Pro Outbound"" dir=out action=allow program=""{app}\{#MyAppExeName}"" enable=yes profile=any"; Flags: runhidden waituntilterminated; Tasks: firewallrule; Check: IsAdminInstallMode
Filename: "{app}\{#MyAppExeName}"; Description: "{cm:LaunchProgram,{#StringChange(MyAppName, '&', '&&')}}"; Flags: nowait postinstall skipifsilent

[UninstallRun]
Filename: "netsh"; Parameters: "advfirewall firewall delete rule name=""Solar Planner Pro"""; Flags: runhidden waituntilterminated; RunOnceId: "RemoveFirewallIn"
Filename: "netsh"; Parameters: "advfirewall firewall delete rule name=""Solar Planner Pro Outbound"""; Flags: runhidden waituntilterminated; RunOnceId: "RemoveFirewallOut"

[Code]
procedure CurPageChanged(CurPageID: Integer);
begin
  if CurPageID = wpReady then
  begin
    WizardForm.NextButton.Caption := 'Install';
  end;
end;
