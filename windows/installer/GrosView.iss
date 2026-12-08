; Instalador de GrosView para Windows (Inno Setup 6).
; No se compila a mano: build.ps1 publica la app en dist\publish y después compila este archivo.
; Instalación por usuario en %LOCALAPPDATA%\Programs\GrosView, sin pedir permisos de administrador.

#define AppName "GrosView"
#define PublishDir AddBackslash(SourcePath) + "..\dist\publish"
; Versión "1.0" a partir de la del .exe (1.0.0.0), que sale de <Version> en GrosView.App.csproj.
#define VersionMajor
#define VersionMinor
#define VersionRev
#define VersionBuild
#expr GetVersionComponents(PublishDir + "\GrosView.exe", VersionMajor, VersionMinor, VersionRev, VersionBuild)
#define AppVersion Str(VersionMajor) + "." + Str(VersionMinor)

[Setup]
; El AppId identifica la app para actualizar y desinstalar: no cambiarlo nunca.
AppId={{2636122A-5C86-4D74-B459-61C2145BF42B}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
AppPublisher=GrosView
VersionInfoVersion={#AppVersion}
PrivilegesRequired=lowest
DefaultDirName={autopf}\{#AppName}
DisableDirPage=yes
DisableProgramGroupPage=yes
DisableReadyPage=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.17763
SetupIconFile=..\src\GrosView.App\Assets\GrosView.ico
UninstallDisplayIcon={app}\GrosView.exe
UninstallDisplayName={#AppName}
; Si la app está abierta al actualizar o desinstalar, se ofrece cerrarla.
CloseApplications=yes
RestartApplications=no
OutputDir=..\dist
OutputBaseFilename=GrosView-Setup
Compression=lzma2/ultra64
SolidCompression=yes
WizardStyle=modern

[Languages]
Name: "es"; MessagesFile: "compiler:Languages\Spanish.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#PublishDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\{#AppName}"; Filename: "{app}\GrosView.exe"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\GrosView.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\GrosView.exe"; Description: "{cm:LaunchProgram,{#AppName}}"; Flags: nowait postinstall skipifsilent

; Los favoritos y ajustes (%LOCALAPPDATA%\GrosView) no se borran al desinstalar.
