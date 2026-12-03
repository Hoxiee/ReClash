[Setup]
AppId={{APP_ID}}
AppVersion={{APP_VERSION}}
VersionInfoVersion={#GetVersionNumbersString("{{SOURCE_DIR}}\{{EXECUTABLE_NAME}}")}
VersionInfoProductTextVersion={{APP_VERSION}}
AppName={{DISPLAY_NAME}}
AppPublisher={{PUBLISHER_NAME}}
AppPublisherURL={{PUBLISHER_URL}}
AppSupportURL={{PUBLISHER_URL}}
AppUpdatesURL={{PUBLISHER_URL}}
DefaultDirName={{INSTALL_DIR_NAME}}
DisableProgramGroupPage=yes
OutputDir=.
OutputBaseFilename={{OUTPUT_BASE_FILENAME}}
Compression=lzma
SolidCompression=yes
SetupIconFile={{SETUP_ICON_FILE}}
SetupMutex=RainClashSetupMutex
RestartApplications=no
WizardStyle=modern
PrivilegesRequired={{PRIVILEGES_REQUIRED}}
MinVersion=10.0
UninstallDisplayName={{DISPLAY_NAME}}
UninstallDisplayIcon={app}\{{EXECUTABLE_NAME}}
ArchitecturesAllowed={% if ARCH == 'arm64' %}arm64{% else %}x64compatible{% endif %}
ArchitecturesInstallIn64BitMode={% if ARCH == 'arm64' %}arm64{% else %}x64compatible{% endif %}

[Code]
const
  ServiceMissing = 1060;
  ServiceNotActive = 1062;
  ServiceMarkedForDelete = 1072;
  QueryAndSynchronize = $00101000;
  WaitCompleted = 0;
  UninstallKey = 'Software\Microsoft\Windows\CurrentVersion\Uninstall\{{APP_ID}}_is1';

function EnumWindows(Callback: LongWord; Param: LongWord): Boolean;
  external 'EnumWindows@user32.dll stdcall';
function GetWindowThreadProcessId(Window: HWND; var Pid: LongWord): LongWord;
  external 'GetWindowThreadProcessId@user32.dll stdcall';
function OpenProcess(Access: LongWord; Inherit: Boolean; Pid: LongWord): THandle;
  external 'OpenProcess@kernel32.dll stdcall';
function QueryFullProcessImageName(Process: THandle; Flags: LongWord; Path: String; var Size: LongWord): Boolean;
  external 'QueryFullProcessImageNameW@kernel32.dll stdcall';
function WaitForSingleObject(Handle: THandle; Timeout: LongWord): LongWord;
  external 'WaitForSingleObject@kernel32.dll stdcall';
function CloseHandle(Handle: THandle): Boolean;
  external 'CloseHandle@kernel32.dll stdcall';
function RegisterWindowMessage(Name: String): LongWord;
  external 'RegisterWindowMessageW@user32.dll stdcall';
function PostMessage(Window: HWND; Message: LongWord; WParam: LongWord; LParam: LongWord): Boolean;
  external 'PostMessageW@user32.dll stdcall';

var
  ShutdownMessage: LongWord;
  ShutdownHandles: TArrayOfInteger;
  RelaunchHandled: Boolean;
  MachineWideAppPath: String;

function ShutdownInstalledWindow(Window: HWND; Param: LongWord): Boolean;
var
  Pid: LongWord;
  Process: THandle;
  Size: LongWord;
  Path: String;
  Count: Integer;
begin
  Result := True;
  GetWindowThreadProcessId(Window, Pid);
  Process := OpenProcess(QueryAndSynchronize, False, Pid);
  if Process = 0 then Exit;
  Size := 32768;
  SetLength(Path, Size);
  if QueryFullProcessImageName(Process, 0, Path, Size) then
  begin
    SetLength(Path, Size);
    if CompareText(Path, ExpandConstant('{app}\{{EXECUTABLE_NAME}}')) = 0 then
    begin
      Count := GetArrayLength(ShutdownHandles);
      SetArrayLength(ShutdownHandles, Count + 1);
      ShutdownHandles[Count] := Process;
      // A window closing as the app exits refuses the post; the wait on its process decides.
      PostMessage(Window, ShutdownMessage, 0, 0);
      Exit;
    end;
  end;
  CloseHandle(Process);
end;

function ShutdownInstalledApp(): Boolean;
var
  i: Integer;
begin
  SetArrayLength(ShutdownHandles, 0);
  ShutdownMessage := RegisterWindowMessage('RainClash.InstalledProductMaintenance');
  if ShutdownMessage = 0 then
  begin
    Result := False;
    Exit;
  end;
  Result := EnumWindows(CreateCallback(@ShutdownInstalledWindow), 0);
  for i := 0 to GetArrayLength(ShutdownHandles) - 1 do
  begin
    if WaitForSingleObject(ShutdownHandles[i], 20000) <> WaitCompleted then Result := False;
    CloseHandle(ShutdownHandles[i]);
  end;
  SetArrayLength(ShutdownHandles, 0);
end;

function RunServiceCommand(Command: String; var ResultCode: Integer): Boolean;
begin
  Result := Exec(ExpandConstant('{sys}\sc.exe'), Command + ' "RainClashHelperService"', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
end;

function UnregisterHelperService(): Boolean;
var
  Value: String;
  Expected: String;
  ResultCode: Integer;
  Attempt: Integer;
begin
  Result := True;
  if not RegKeyExists(HKLM, 'SYSTEM\CurrentControlSet\Services\RainClashHelperService') then Exit;
  if not RegQueryStringValue(HKLM, 'SYSTEM\CurrentControlSet\Services\RainClashHelperService', 'ImagePath', Value) then
  begin
    Result := False;
    Exit;
  end;
  Value := Trim(Value);
  if (Length(Value) > 0) and (Value[1] = '"') then
  begin
    Delete(Value, 1, 1);
    Attempt := Pos('"', Value);
    if Attempt = 0 then
    begin
      Result := False;
      Exit;
    end;
    Value := Copy(Value, 1, Attempt - 1);
  end
  else
  begin
    Attempt := Pos(' --', Value);
    if Attempt > 0 then Value := Copy(Value, 1, Attempt - 1);
  end;
  Expected := ExpandConstant('{app}\RainClashHelperService.exe');
  if CompareText(Value, Expected) <> 0 then
  begin
    Log('Leaving the legacy service registered outside this install: ' + Value);
    Exit;
  end;
  if not RunServiceCommand('stop', ResultCode) then
  begin
    Result := False;
    Exit;
  end;
  if (ResultCode <> 0) and (ResultCode <> ServiceMissing) and (ResultCode <> ServiceNotActive) and (ResultCode <> ServiceMarkedForDelete) then
  begin
    Result := False;
    Exit;
  end;
  if not RunServiceCommand('delete', ResultCode) then
  begin
    Result := False;
    Exit;
  end;
  if (ResultCode <> 0) and (ResultCode <> ServiceMissing) and (ResultCode <> ServiceMarkedForDelete) then
  begin
    Result := False;
    Exit;
  end;
  for Attempt := 1 to 200 do
  begin
    if not RunServiceCommand('query', ResultCode) then
    begin
      Result := False;
      Exit;
    end;
    if ResultCode = ServiceMissing then Exit;
    if (ResultCode <> 0) and (ResultCode <> ServiceMarkedForDelete) then
    begin
      Result := False;
      Exit;
    end;
    Sleep(100);
  end;
  Result := False;
end;

// A failed upgrade keeps the previous registration, whose bundle hashes the app
// no longer accepts as ready, so it only needs logging.
function RunRainClashService(Command: String): Boolean;
var
  ServicePath: String;
  ResultCode: Integer;
begin
  Result := True;
  ServicePath := ExpandConstant('{app}\RainClashService.exe');
  if not FileExists(ServicePath) then Exit;
  if not Exec(ServicePath, Command, '', SW_HIDE, ewWaitUntilTerminated, ResultCode) then
  begin
    Log(Format('RainClashService %s could not start: %s', [Command, SysErrorMessage(ResultCode)]));
    Result := False;
  end
  else if ResultCode <> 0 then
  begin
    Log(Format('RainClashService %s exited with code %d', [Command, ResultCode]));
    Result := False;
  end;
end;

procedure ClearStaleProxy;
var
  AppPath: String;
  ResultCode: Integer;
begin
  AppPath := ExpandConstant('{app}\{{EXECUTABLE_NAME}}');
  if FileExists(AppPath) then
  begin
    Exec(AppPath, '--clear-stale-proxy', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  end;
end;

function PointsIntoApp(Value: String): Boolean;
begin
  Result := Pos(Lowercase(AddBackslash(ExpandConstant('{app}'))), Lowercase(Value)) > 0;
end;

// Remove registrations only while their commands still point into this install.
procedure RemoveUserRegistrations;
var
  Schemes: TArrayOfString;
  Value: String;
  i: Integer;
begin
  if RegQueryStringValue(HKCU, 'Software\Microsoft\Windows\CurrentVersion\Run', '{{APP_NAME}}', Value) and PointsIntoApp(Value) then
  begin
    RegDeleteValue(HKCU, 'Software\Microsoft\Windows\CurrentVersion\Run', '{{APP_NAME}}');
    RegDeleteValue(HKCU, 'Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run', '{{APP_NAME}}');
  end;

  Schemes := ['clash', 'clashmeta', 'rainclash', 'incy', 'happ', 'hysteria', 'hysteria2', 'hy2', 'hysteria2+realm', 'hy2+realm', 'tuic', 'trojan', 'vless', 'vmess', 'ss', 'ssr', 'socks', 'socks5', 'socks5h', 'anytls', 'mierus'];
  for i := 0 to GetArrayLength(Schemes)-1 do
  begin
    if RegQueryStringValue(HKCU, 'Software\Classes\' + Schemes[i] + '\shell\open\command', '', Value) and PointsIntoApp(Value) then
    begin
      RegDeleteKeyIncludingSubkeys(HKCU, 'Software\Classes\' + Schemes[i]);
    end;
    if RegQueryStringValue(HKCU, 'Software\Classes\RainClash.Url.' + Schemes[i] + '\shell\open\command', '', Value) and PointsIntoApp(Value) then
    begin
      RegDeleteValue(HKCU, 'Software\Classes\' + Schemes[i] + '\OpenWithProgids', 'RainClash.Url.' + Schemes[i]);
      RegDeleteKeyIncludingSubkeys(HKCU, 'Software\Classes\RainClash.Url.' + Schemes[i]);
      RegDeleteValue(HKCU, 'Software\RainClash\UrlHandler\URLAssociations', Schemes[i]);
    end;
  end;
  if not RegKeyExists(HKCU, 'Software\Classes\RainClash.Url.rainclash') then
  begin
    RegDeleteValue(HKCU, 'Software\RegisteredApplications', 'RainClash');
    RegDeleteKeyIncludingSubkeys(HKCU, 'Software\RainClash\UrlHandler');
  end;
end;

function PrepareInstalledProduct(): String;
begin
  Result := '';
  if not ShutdownInstalledApp() then
  begin
    Result := FmtMessage(CustomMessage('CloseInstalledApp'), ['{{DISPLAY_NAME}}']);
    Exit;
  end;
  if IsAdmin and not UnregisterHelperService() then
    Result := FmtMessage(CustomMessage('LegacyServiceRemovalFailed'), ['{{DISPLAY_NAME}}']);
end;

function RemoveMachineWideInstall(): String;
var
  Uninstaller: String;
  ErrorCode: Integer;
  Attempt: Integer;
begin
  Result := '';
  if not RegQueryStringValue(HKLM64, UninstallKey, 'UninstallString', Uninstaller) then Exit;
  Uninstaller := RemoveQuotes(Uninstaller);
  if not FileExists(Uninstaller) then
  begin
    Log('Ignoring a machine-wide registration without its uninstaller: ' + Uninstaller);
    Exit;
  end;
  MachineWideAppPath := ExtractFilePath(Uninstaller) + '{{EXECUTABLE_NAME}}';
  if ShellExec('runas', Uninstaller, '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART', '', SW_HIDE, ewWaitUntilTerminated, ErrorCode) then
  begin
    // unins000.exe exits once its temporary copy takes over; only the key going away means done.
    for Attempt := 1 to 240 do
    begin
      if not RegKeyExists(HKLM64, UninstallKey) then Exit;
      Sleep(250);
    end;
    Log('The machine-wide uninstaller did not finish in time');
  end
  else
    Log('The machine-wide uninstaller did not start: ' + SysErrorMessage(ErrorCode));
  Result := FmtMessage(CustomMessage('MachineInstallRemovalFailed'), ['{{DISPLAY_NAME}}']);
end;

// The app closes its window before its Core, so the handshake alone can miss a process still holding files.
function WaitForUpdatingApp(): Boolean;
var
  Process: THandle;
begin
  Result := True;
  Process := OpenProcess(QueryAndSynchronize, False, StrToIntDef(ExpandConstant('{param:WAITPID|0}'), 0));
  if Process = 0 then Exit;
  Result := WaitForSingleObject(Process, 20000) = WaitCompleted;
  CloseHandle(Process);
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  Result := PrepareInstalledProduct();
  if (Result = '') and not WaitForUpdatingApp() then
    Result := FmtMessage(CustomMessage('CloseInstalledApp'), ['{{DISPLAY_NAME}}']);
  if Result = '' then Result := RemoveMachineWideInstall();
end;

function RelaunchRequested(): Boolean;
var
  i: Integer;
begin
  Result := False;
  if not WizardSilent then Exit;
  for i := 1 to ParamCount do
    if CompareText(ParamStr(i), '/RELAUNCH') = 0 then
    begin
      Result := True;
      Exit;
    end;
end;

procedure MarkRelaunched();
begin
  RelaunchHandled := True;
end;

function FindExistingApp(): String;
var
  Dir: String;
begin
  Dir := '';
  try
    Dir := ExpandConstant('{app}');
  except
    if not RegQueryStringValue(HKCU, UninstallKey, 'Inno Setup: App Path', Dir) then Dir := '';
  end;
  Result := AddBackslash(Dir) + '{{EXECUTABLE_NAME}}';
  if (Dir <> '') and FileExists(Result) then Exit;
  Result := MachineWideAppPath;
  if (Result <> '') and not FileExists(Result) then Result := '';
end;

procedure DeinitializeSetup();
var
  AppPath: String;
  ResultCode: Integer;
begin
  if RelaunchHandled or not RelaunchRequested() then Exit;
  MarkRelaunched();
  AppPath := FindExistingApp();
  if AppPath = '' then
    Log('No installed app to relaunch')
  else if not ExecAsOriginalUser(AppPath, '', ExtractFilePath(AppPath), SW_SHOWNORMAL, ewNoWait, ResultCode) then
    Log('Relaunch failed: ' + SysErrorMessage(ResultCode));
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  if CurStep = ssPostInstall then
  begin
    // Without elevation the app detects the stale service bundle and prompts when TUN next starts.
    if IsAdmin then RunRainClashService('upgrade');
    ClearStaleProxy;
  end;
end;

function InitializeUninstall(): Boolean;
var
  ErrorMessage: String;
begin
  ErrorMessage := PrepareInstalledProduct();
  Result := ErrorMessage = '';
  if not Result then
  begin
    Log(ErrorMessage);
    SuppressibleMsgBox(ErrorMessage, mbError, MB_OK, IDOK);
    Exit;
  end;
  ClearStaleProxy;
end;

// path_provider names these folders after CompanyName and ProductName in
// windows/runner/Runner.rc.
procedure RemoveUserData;
begin
  DelTree(ExpandConstant('{userappdata}\Hoxiee\RainClash'), True, True, True);
  DelTree(ExpandConstant('{localappdata}\Hoxiee\RainClash'), True, True, True);
  RemoveDir(ExpandConstant('{userappdata}\Hoxiee'));
  RemoveDir(ExpandConstant('{localappdata}\Hoxiee'));
end;

procedure RemoveRainClashServiceElevated;
var
  ErrorCode: Integer;
begin
  if not RegKeyExists(HKLM, 'SYSTEM\CurrentControlSet\Services\RainClashService') then Exit;
  if not ShellExec('runas', ExpandConstant('{app}\RainClashService.exe'), 'uninstall', '', SW_HIDE, ewWaitUntilTerminated, ErrorCode) then
    Log('Keeping the RainClash Service registered: ' + SysErrorMessage(ErrorCode));
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if CurUninstallStep = usUninstall then
  begin
    if not IsAdmin then
      RemoveRainClashServiceElevated
    else if not RunRainClashService('uninstall') then
      SuppressibleMsgBox(FmtMessage(CustomMessage('ServiceRemovalFailed'), ['{{DISPLAY_NAME}}']), mbError, MB_OK, IDOK);
  end;
  if CurUninstallStep = usPostUninstall then
  begin
    RemoveUserRegistrations;
    if not UninstallSilent and (MsgBox(CustomMessage('RemoveUserData'), mbConfirmation, MB_YESNO or MB_DEFBUTTON2) = IDYES) then
    begin
      RemoveUserData;
    end;
  end;
end;

[Languages]
{% for locale in LOCALES %}
{% if locale.lang == 'en' %}Name: "english"; MessagesFile: "compiler:Default.isl"{% endif %}
{% if locale.lang == 'hy' %}Name: "armenian"; MessagesFile: "compiler:Languages\Armenian.isl"{% endif %}
{% if locale.lang == 'bg' %}Name: "bulgarian"; MessagesFile: "compiler:Languages\Bulgarian.isl"{% endif %}
{% if locale.lang == 'ca' %}Name: "catalan"; MessagesFile: "compiler:Languages\Catalan.isl"{% endif %}
{% if locale.lang == 'zh' %}
Name: "chineseSimplified"; MessagesFile: {% if locale.file %}{{ locale.file }}{% else %}"compiler:Languages\ChineseSimplified.isl"{% endif %}
{% endif %}
{% if locale.lang == 'ko' %}Name: "korean"; MessagesFile: "{{ locale.file }}"{% endif %}
{% if locale.lang == 'co' %}Name: "corsican"; MessagesFile: "compiler:Languages\Corsican.isl"{% endif %}
{% if locale.lang == 'cs' %}Name: "czech"; MessagesFile: "compiler:Languages\Czech.isl"{% endif %}
{% if locale.lang == 'da' %}Name: "danish"; MessagesFile: "compiler:Languages\Danish.isl"{% endif %}
{% if locale.lang == 'nl' %}Name: "dutch"; MessagesFile: "compiler:Languages\Dutch.isl"{% endif %}
{% if locale.lang == 'fi' %}Name: "finnish"; MessagesFile: "compiler:Languages\Finnish.isl"{% endif %}
{% if locale.lang == 'fr' %}Name: "french"; MessagesFile: "compiler:Languages\French.isl"{% endif %}
{% if locale.lang == 'de' %}Name: "german"; MessagesFile: "compiler:Languages\German.isl"{% endif %}
{% if locale.lang == 'he' %}Name: "hebrew"; MessagesFile: "compiler:Languages\Hebrew.isl"{% endif %}
{% if locale.lang == 'is' %}Name: "icelandic"; MessagesFile: "compiler:Languages\Icelandic.isl"{% endif %}
{% if locale.lang == 'it' %}Name: "italian"; MessagesFile: "compiler:Languages\Italian.isl"{% endif %}
{% if locale.lang == 'ja' %}Name: "japanese"; MessagesFile: "compiler:Languages\Japanese.isl"{% endif %}
{% if locale.lang == 'no' %}Name: "norwegian"; MessagesFile: "compiler:Languages\Norwegian.isl"{% endif %}
{% if locale.lang == 'pl' %}Name: "polish"; MessagesFile: "compiler:Languages\Polish.isl"{% endif %}
{% if locale.lang == 'pt' %}Name: "portuguese"; MessagesFile: "compiler:Languages\Portuguese.isl"{% endif %}
{% if locale.lang == 'ru' %}Name: "russian"; MessagesFile: "compiler:Languages\Russian.isl"{% endif %}
{% if locale.lang == 'sk' %}Name: "slovak"; MessagesFile: "compiler:Languages\Slovak.isl"{% endif %}
{% if locale.lang == 'sl' %}Name: "slovenian"; MessagesFile: "compiler:Languages\Slovenian.isl"{% endif %}
{% if locale.lang == 'es' %}Name: "spanish"; MessagesFile: "compiler:Languages\Spanish.isl"{% endif %}
{% if locale.lang == 'tr' %}Name: "turkish"; MessagesFile: "compiler:Languages\Turkish.isl"{% endif %}
{% if locale.lang == 'uk' %}Name: "ukrainian"; MessagesFile: "compiler:Languages\Ukrainian.isl"{% endif %}
{% endfor %}

[CustomMessages]
english.RemoveUserData=Also delete your profiles and settings?
english.CloseInstalledApp=Close %1 running from this installation before continuing.
english.LegacyServiceRemovalFailed=The legacy %1 service could not be safely removed.
english.ServiceRemovalFailed=The %1 service could not be fully removed. See the setup log for details.
english.MachineInstallRemovalFailed=The previous system-wide installation of %1 must be removed first. Run setup again and approve the administrator prompt.
russian.RemoveUserData=Также удалить ваши профили и настройки?
russian.CloseInstalledApp=Чтобы продолжить, закройте %1, запущенный из этой папки установки.
russian.LegacyServiceRemovalFailed=Не удалось безопасно удалить службу предыдущей версии %1.
russian.ServiceRemovalFailed=Не удалось полностью удалить службу %1. Подробности в журнале установки.
russian.MachineInstallRemovalFailed=Сначала нужно удалить предыдущую установку %1 для всех пользователей. Запустите установку снова и подтвердите запрос администратора.
chineseSimplified.RemoveUserData=是否同时删除配置文件和设置？
chineseSimplified.CloseInstalledApp=请关闭从此安装目录运行的 %1，然后继续。
chineseSimplified.LegacyServiceRemovalFailed=无法安全移除旧版 %1 服务。
chineseSimplified.ServiceRemovalFailed=无法完全移除 %1 服务。详情请参阅安装日志。
chineseSimplified.MachineInstallRemovalFailed=必须先移除系统范围内安装的旧版 %1。请重新运行安装程序并批准管理员权限请求。
korean.RemoveUserData=프로필과 설정도 삭제하시겠습니까?
korean.CloseInstalledApp=계속하려면 이 설치 경로에서 실행 중인 %1을(를) 종료하세요.
korean.LegacyServiceRemovalFailed=설치된 이전 버전의 %1 서비스를 안전하게 제거하지 못했습니다.
korean.ServiceRemovalFailed=%1 서비스를 완전히 제거하지 못했습니다. 자세한 내용은 설치 로그를 확인하세요.
korean.MachineInstallRemovalFailed=먼저 시스템 전체에 설치된 이전 버전의 %1을(를) 제거해야 합니다. 설치 프로그램을 다시 실행하고 관리자 권한 요청을 승인하세요.

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: {% if CREATE_DESKTOP_ICON != true %}unchecked{% else %}checkedonce{% endif %}
[Files]
Source: "{{SOURCE_DIR}}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
; NOTE: Don't use "Flags: ignoreversion" on any shared system files

[InstallDelete]
Type: files; Name: "{app}\RainClashHelperService.exe"

[UninstallDelete]
Type: files; Name: "{app}\RainClashHelperService.exe"

[Icons]
Name: "{autoprograms}\{{DISPLAY_NAME}}"; Filename: "{app}\{{EXECUTABLE_NAME}}"
Name: "{autodesktop}\{{DISPLAY_NAME}}"; Filename: "{app}\{{EXECUTABLE_NAME}}"; Tasks: desktopicon
[Run]
Filename: "{app}\{{EXECUTABLE_NAME}}"; Description: "{cm:LaunchProgram,{{DISPLAY_NAME}}}"; Flags: runasoriginaluser nowait postinstall skipifsilent
; postinstall because plain entries run before ssPostInstall, which starts the app to clear a stale proxy.
Filename: "{app}\{{EXECUTABLE_NAME}}"; Check: RelaunchRequested; BeforeInstall: MarkRelaunched; Flags: runasoriginaluser nowait postinstall skipifnotsilent
