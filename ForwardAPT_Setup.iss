[Setup]
AppId=ForwardAPT
AppName=ForwardAPT
AppVersion=1.0.0
DefaultDirName={localappdata}\Programs\ForwardAPT
DefaultGroupName=ForwardAPT
OutputDir=D:\ForwardAPT\Installer
OutputBaseFilename=ForwardAPT_Setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
UninstallDisplayIcon={app}\forwardapt.exe

[Files]
Source: "D:\ForwardAPT\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Excludes: "*.lib,*.exp,*.pdb"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\ForwardAPT"; Filename: "{app}\forwardapt.exe"
Name: "{autodesktop}\ForwardAPT"; Filename: "{app}\forwardapt.exe"

[Run]
Filename: "{app}\forwardapt.exe"; Description: "Launch ForwardAPT"; Flags: nowait postinstall skipifsilent