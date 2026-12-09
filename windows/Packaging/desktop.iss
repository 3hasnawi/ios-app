#define ProductName "محاسبي"

[Setup]
AppId=AnbarPayroll.Desktop
AppName={#ProductName}
AppVersion={#DesktopVersion}
SetupIconFile=..\Desktop\AppIcon.ico
DefaultDirName={localappdata}\Programs\AnbarPayroll
DefaultGroupName={#ProductName}
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
Compression=lzma2/max
SolidCompression=yes
OutputDir={#InstallerDir}
OutputBaseFilename=AnbarPayroll-Setup
UninstallDisplayIcon={app}\AnbarPayroll.exe
WizardStyle=modern

[Files]
Source: "{#WebBootstrapper}"; DestName: "MicrosoftEdgeWebview2Setup.exe"; Flags: dontcopy
Source: "{#PublishDir}\*"; DestDir: "{app}"; Excludes: "x86\tesseract50.dll,x86\leptonica-1.82.0.dll"; Flags: ignoreversion recursesubdirs createallsubdirs

[Run]
Filename: "{app}\AnbarPayroll.exe"; WorkingDir: "{app}"; Flags: nowait; Check: IsAppUpdate

[Code]
function OpenUpdateParent(Access: LongWord; Inherit: Integer; PID: LongWord): THandle;
  external 'OpenProcess@kernel32.dll stdcall';
function OpenUpdateEvent(Access: LongWord; Inherit: Integer; Name: String): THandle;
  external 'OpenEventW@kernel32.dll stdcall';
function SignalUpdateEvent(Handle: THandle): Integer;
  external 'SetEvent@kernel32.dll stdcall';
function WaitForUpdateParent(Handle: THandle; Milliseconds: LongWord): LongWord;
  external 'WaitForSingleObject@kernel32.dll stdcall';
function CloseUpdateHandle(Handle: THandle): Integer;
  external 'CloseHandle@kernel32.dll stdcall';

function IsAppUpdate(): Boolean;
begin
  Result := ExpandConstant('{param:UPDATESESSION|}') <> '';
end;

function ReleaseApplication(): String;
var Session: String; Parent, Ready: THandle; PID, I: Integer;
begin
  Result := '';
  if not IsAppUpdate() then Exit;
  Result := 'تعذّر تسليم التحديث من محاسبي. أعد المحاولة من داخل التطبيق.';
  Session := ExpandConstant('{param:UPDATESESSION|}');
  if Length(Session) <> 32 then Exit;
  for I := 1 to Length(Session) do
    if Pos(Copy(Session, I, 1), '0123456789abcdef') = 0 then Exit;
  PID := StrToIntDef(ExpandConstant('{param:UPDATEPID|0}'), 0);
  if PID <= 0 then Exit;
  Parent := OpenUpdateParent($00100000, 0, PID);
  if Parent = 0 then Exit;
  try
    Ready := OpenUpdateEvent(2, 0, 'Local\Mahasibi.Update.' + Session);
    if Ready = 0 then Exit;
    try
      if (SignalUpdateEvent(Ready) <> 0) and (WaitForUpdateParent(Parent, $FFFFFFFF) = 0) then Result := '';
    finally
      CloseUpdateHandle(Ready);
    end;
  finally
    CloseUpdateHandle(Parent);
  end;
end;

function HasRuntime(Root: Integer): Boolean;
var Version: String;
begin
  Result := RegQueryStringValue(Root, 'Software\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}', 'pv', Version) and (Version <> '') and (Version <> '0.0.0.0');
end;

function RuntimeInstalled(): Boolean;
begin
  Result := HasRuntime(HKLM32) or HasRuntime(HKCU32);
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
var ExitCode: Integer;
begin
  Result := '';
  if RuntimeInstalled() then
  begin
    Log('WebView2 already present; skipping bootstrapper.');
    Result := ReleaseApplication();
    Exit;
  end;

  Log('WebView2 missing; running Microsoft bootstrapper.');
  ExtractTemporaryFile('MicrosoftEdgeWebview2Setup.exe');
  if not Exec(ExpandConstant('{tmp}\MicrosoftEdgeWebview2Setup.exe'), '/silent /install', '',
              SW_HIDE, ewWaitUntilTerminated, ExitCode) or not RuntimeInstalled() then
  begin
    Log(Format('WebView2 prerequisite failed (%d).', [ExitCode]));
    Result := 'تعذّر تثبيت Microsoft Edge WebView2 اللازم لمعاينة الكشوف. تحقق من اتصال الإنترنت ثم أعد المحاولة.';
  end;
  if Result = '' then Result := ReleaseApplication();
end;

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; Flags: unchecked

[InstallDelete]
Type: files; Name: "{userdesktop}\Anbar Payroll.lnk"; Tasks: desktopicon
Type: files; Name: "{userprograms}\Anbar Payroll.lnk"

[Icons]
Name: "{userdesktop}\{#ProductName}"; Filename: "{app}\AnbarPayroll.exe"; Tasks: desktopicon
Name: "{userprograms}\{#ProductName}"; Filename: "{app}\AnbarPayroll.exe"
