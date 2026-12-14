; Установщик Burrow для Windows (Inno Setup 6).
; iscc /DAppVersion=0.1.42 /DSourceDir=..\..\build\windows\x64\runner\Release /DOutDir=..\..\dist burrow.iss

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#ifndef SourceDir
  #define SourceDir "..\..\build\windows\x64\runner\Release"
#endif
#ifndef OutDir
  #define OutDir "..\..\dist"
#endif

[Setup]
AppId={{6B1F3C2A-8E4D-4B7A-9C51-0D2E7F4A9B13}
AppName=Burrow
AppVersion={#AppVersion}
AppVerName=Burrow {#AppVersion}
AppPublisher=SkrinVex
VersionInfoVersion={#AppVersion}
DefaultDirName={autopf}\Burrow
DefaultGroupName=Burrow
DisableProgramGroupPage=yes
; Без прав администратора ставится в профиль пользователя, с ними — в Program Files.
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir={#OutDir}
OutputBaseFilename=Burrow-{#AppVersion}-windows-x64-setup
SetupIconFile=..\..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\burrow.exe
UninstallDisplayName=Burrow
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
; Обновление поверх: запущенный Burrow закрывается сам.
CloseApplications=force
RestartApplications=no

[Languages]
Name: "ru"; MessagesFile: "compiler:Languages\Russian.isl"
Name: "en"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[InstallDelete]
; Старые файлы прошлой версии (ассеты, плагины) не мешают новой.
Type: filesandordirs; Name: "{app}\data"

[Icons]
Name: "{group}\Burrow"; Filename: "{app}\burrow.exe"; AppUserModelID: "Burrow.Messenger"
Name: "{group}\{cm:UninstallProgram,Burrow}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\Burrow"; Filename: "{app}\burrow.exe"; Tasks: desktopicon
Name: "{usersendto}\Burrow"; Filename: "{app}\burrow.exe"

[Registry]
; Ссылки burrow://{домен}/u|c|join/… открывают Burrow (HKA: HKCU без прав администратора, HKLM с ними).
Root: HKA; Subkey: "Software\Classes\burrow"; ValueType: string; ValueName: ""; ValueData: "URL:Burrow"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\burrow"; ValueType: string; ValueName: "URL Protocol"; ValueData: ""
Root: HKA; Subkey: "Software\Classes\burrow\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: """{app}\burrow.exe"",0"
Root: HKA; Subkey: "Software\Classes\burrow\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\burrow.exe"" ""%1"""

[Run]
Filename: "{app}\burrow.exe"; Description: "{cm:LaunchProgram,Burrow}"; Flags: nowait postinstall skipifsilent
